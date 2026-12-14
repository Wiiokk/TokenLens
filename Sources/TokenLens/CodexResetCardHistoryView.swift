import SwiftUI

struct CodexResetCardHistoryView: View {
    let history: CodexResetCardHistory
    @ViewState private var presented = false

    private var counts: String {
        var parts: [String] = []
        if let count = history.available { parts.append(tr("可用 \(count) 张")) }
        var uses: [String] = []
        if history.redeemed > 0 { uses.append(tr("官方已兑换 \(history.redeemed) 张")) }
        if history.inferredRedemptions > 0 { uses.append(tr("疑似用卡 \(history.inferredRedemptions) 张")) }
        if !uses.isEmpty { parts.append(tr("本期") + uses.joined(separator: " · ")) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Button { presented.toggle() } label: {
            HStack(spacing: 8) {
                Label(tr("重置卡"), systemImage: "ticket").fontWeight(.semibold).fixedSize()
                if !counts.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        Text(counts).fixedSize()
                        VStack(alignment: .leading, spacing: 2) {
                            if let count = history.available { Text(tr("可用 \(count) 张")) }
                            if history.redeemed > 0 { Text(tr("本期官方已兑换 \(history.redeemed) 张")) }
                            if history.inferredRedemptions > 0 { Text(tr("本期疑似用卡 \(history.inferredRedemptions) 张")) }
                        }
                    }
                    .monospacedDigit()
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").imageScale(.small)
            }
            .font(.callout).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("账户重置卡明细"))
        .accessibilityValue(counts)
        .popover(isPresented: $presented) { details }
    }

    var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("账户重置卡与使用点数")).font(.headline)
            if let date = history.inventoryDate, let count = history.available {
                HStack {
                    Text(tr("可用 \(count) 张")).monospacedDigit()
                    Spacer()
                    Text(date, format: .dateTime.month().day().hour().minute()).foregroundStyle(.secondary)
                }
            }
            if history.redeemedWithoutDate > 0 {
                Text(tr("另有 \(history.redeemedWithoutDate) 张官方已兑换，日期未知"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if history.events.isEmpty {
                Text(tr("所选时段未观察到变动")).foregroundStyle(.secondary)
            } else {
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(history.events) { event in
                            eventRow(event)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(235, CGFloat(history.events.count) * 70))
            }
        }
        .font(.callout)
        .padding(14).frame(width: 360)
    }

    private func eventRow(_ event: CodexResetCardHistory.Event) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(title(event.kind)).fontWeight(.semibold)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Text(event.date, format: .dateTime.month().day().hour().minute()).monospacedDigit().fixedSize()
            }
            switch event.kind {
            case .inferredRedemption:
                Text(tr("两次账户直读之间，一张未到期的卡消失，Codex 额度提前恢复。"))
            case .redeemed:
                if let confirmed = event.confirmedAt {
                    Text(tr("官方回执 ") + confirmed.formatted(.dateTime.month().day().hour().minute().second()))
                } else {
                    Text(tr("官方卡状态已标为已兑换。"))
                }
            default:
                EmptyView()
            }
            if let previous = event.previousObservation {
                Text(tr("观测 ") + previous.formatted(.dateTime.month().day().hour().minute().second()) + " → "
                     + event.date.formatted(.dateTime.month().day().hour().minute().second()))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func title(_ kind: CodexResetCardHistory.Event.Kind) -> String {
        switch kind {
        case .granted: tr("官方发放重置卡")
        case .redeemed: tr("官方已兑换")
        case .inferredRedemption: tr("疑似用卡")
        case let .inventoryChange(from, to): tr("可用库存 \(from) → \(to) 张 · 原因未披露")
        case let .balanceIncrease(pool, amount): tr("\(pool) 点数余额增加 \(amount.formatted())")
        }
    }
}
