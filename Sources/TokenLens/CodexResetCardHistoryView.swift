import SwiftUI

struct CodexResetCardHistoryView: View {
    let history: CodexResetCardHistory
    @ViewState private var presented = false

    var body: some View {
        Button {
            presented.toggle()
        } label: {
            HStack(spacing: 7) {
                Label("重置卡", systemImage: "ticket").fontWeight(.semibold)
                if let available = history.available { Text("可用 \(available) 张") }
                if history.redeemed > 0 { Text("· 本期确认兑换 \(history.redeemed) 张") }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
            }
            .font(.callout).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $presented) {
            VStack(alignment: .leading, spacing: 10) {
                Text("账户重置卡与使用点数").font(.headline)
                if let date = history.inventoryDate, let count = history.available {
                    HStack {
                        Text("可用 \(count) 张")
                        Spacer()
                        Text(date, format: .dateTime.month().day().hour().minute()).foregroundStyle(.secondary)
                    }
                }
                if history.redeemedWithoutDate > 0 {
                    Text("另有 " + String(history.redeemedWithoutDate) + " 张已兑换，具体日期未知")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if history.events.isEmpty {
                    Text("所选时段未观察到变动").foregroundStyle(.secondary)
                } else {
                    Divider()
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(history.events) { event in
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(title(event.kind)).fontWeight(.medium)
                                        Spacer()
                                        Text(event.date, format: .dateTime.month().day().hour().minute())
                                    }
                                    if let previous = event.previousObservation {
                                        Text("前次依据 " + previous.formatted(.dateTime.month().day().hour().minute()) + " · 本次账户直读确认")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    .frame(height: min(220, CGFloat(history.events.count) * 44))
                }
            }
            .font(.callout)
            .padding(14).frame(width: 340)
        }
    }

    private func title(_ kind: CodexResetCardHistory.Event.Kind) -> String {
        switch kind {
        case .granted: "官方发放重置卡"
        case .redeemed: "确认已兑换重置卡"
        case let .inventoryChange(from, to): "可用库存 \(from) → \(to) 张 · 原因未披露"
        case let .balanceIncrease(pool, amount): "\(pool) 点数余额增加 \(amount.formatted())"
        }
    }
}
