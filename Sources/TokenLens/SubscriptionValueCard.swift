import SwiftUI

/// A comparison against a monthly fee, never a savings claim or a billing total.
/// The budget ledger remains untouched, including charges excluded from this view.
struct SubscriptionValue {
    enum Basis { case custom, reference, metered, missing }
    let amount: PricedAmount
    let basis: Basis
    let fee: Double?

    static func includes(_ event: UsageEvent) -> Bool {
        switch event.client {
        case .codex: event.vendor == .openai
        case .claudeCode, .chat: event.vendor == .anthropic && !event.usesClaudeFast
        case .harness: event.vendor == .deepseek
        case .antigravity: true // Can use multiple vendors in one plan.
        }
    }

    init(provider: HomeProvider, month: MonthBudget, book: PriceBook, fees: [String: Double],
         claudePriceUSD: Double, plan: ClaudePlan, apiOnly: Bool) {
        let clients: [Client] = switch provider {
        case .chatgpt: [.codex]
        case .claude: [.claudeCode, .chat]
        case .antigravity: [.antigravity]
        case .deepseek: [.harness]
        }
        var usage = PricedAmount()
        for client in clients {
            if let row = month.byClient[client] { usage.merge(row) }
        }
        amount = usage
        let custom = provider == .claude ? claudePriceUSD : fees[provider.rawValue] ?? 0
        let reference = provider == .claude ? plan.monthlyUSD : 0
        let converted = book.convert(custom > 0 ? custom : reference, from: .usd)
        if provider == .claude && apiOnly {
            basis = .metered
            fee = nil
        } else if custom.isFinite, custom >= 0, converted.isFinite, converted > 0 {
            basis = custom > 0 ? .custom : .reference
            fee = converted
        } else {
            basis = provider == .deepseek ? .metered : .missing
            fee = nil
        }
    }

    var hasUsage: Bool { amount.pricedRecords > 0 || amount.unpriced > 0 }
    var multiple: Double? {
        guard let fee, amount.pricedRecords > 0, amount.unpriced == 0, amount.partialRecords == 0,
              amount.value >= 0, (amount.value / fee).isFinite else { return nil }
        return amount.value / fee
    }

    /// Blank restores the default. Reject ambiguous grouping and invalid numbers
    /// instead of silently saving a zero or a value in a different locale.
    static func parseUSD(_ text: String) -> Double? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return 0 }
        guard value.wholeMatch(of: #/[0-9]+([.,][0-9]{1,2})?/#) != nil,
              let number = Double(value.replacingOccurrences(of: ",", with: ".")), number.isFinite else { return nil }
        return number
    }
}

struct SubscriptionValueCard: View {
    let month: MonthBudget
    @Environment(AppSettings.self) private var settings
    @Environment(UsageStore.self) private var store
    @ViewState private var editing = false
    @ViewState private var explaining = false
    @ViewState private var changed: Set<HomeProvider> = []
    @ViewState private var draft: [HomeProvider: String] = [:]

    private var apiOnly: Bool { settings.planOverride == .api }
    private var plan: ClaudePlan { settings.planOverride == .auto ? store.plan.plan : settings.planOverride }

    private var explanation: String {
        tr("倍数按 API 等价金额除以月费计算，已排除 Claude Fast。部分计价时不显示倍数，实际扣费以账单为准。")
    }

    var body: some View {
        let book = settings.displayBook
        GlassCard(padding: 18, spacing: 12) {
            CardHeader(title: tr("月费对比"), subtitle: month.monthKey + " · " + tr("本机全部账户 · 按自然月统计"),
                       symbol: "creditcard") {
                Button { explaining.toggle() } label: { Image(systemName: "info.circle") }
                    .buttonStyle(.plain).help(explanation).accessibilityLabel(explanation)
                    .popover(isPresented: $explaining) {
                        Text(explanation).font(.callout).fixedSize(horizontal: false, vertical: true).frame(width: 260).padding()
                    }
                Button(tr("设置月费")) {
                    changed.removeAll()
                    for provider in HomeProvider.allCases {
                        let fee = provider == .claude ? settings.planPriceUSD : settings.monthlyFees[provider.rawValue] ?? 0
                        draft[provider] = fee > 0 && fee.isFinite ?
                            fee.formatted(.number.locale(AppLanguage.displayLocale).grouping(.never).precision(.fractionLength(0...2))) : ""
                    }
                    editing = true
                }
                .buttonStyle(.glass).controlSize(.small)
                .popover(isPresented: $editing) { editor }
            }
            Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 9) {
                GridRow {
                    Text(tr("来源")).gridColumnAlignment(.leading)
                    Text(tr("月费来源")).gridColumnAlignment(.leading)
                    Text(tr("月费"))
                    Text(tr("本月 API 等价"))
                    Text(tr("月费倍数"))
                }
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(HomeProvider.allCases) { provider in
                    let value = SubscriptionValue(provider: provider, month: month, book: book,
                        fees: settings.monthlyFees, claudePriceUSD: settings.planPriceUSD, plan: plan, apiOnly: apiOnly)
                    GridRow {
                        HStack(spacing: 7) {
                            if let mark = ProviderMarks.image(for: provider) {
                                Image(nsImage: mark).resizable().frame(width: 18, height: 18).accessibilityHidden(true)
                            }
                            Text(provider.label).font(.system(size: 12, weight: .medium))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        basis(value.basis)
                        Text(value.fee.map { Fmt.money($0, digits: 2, currency: book.display) } ?? "—")
                        Text(value.hasUsage ? Fmt.coveredMoney(value.amount, currency: book.display) : tr("暂无记录"))
                        if let multiple = value.multiple {
                            let style = FloatingPointFormatStyle<Double>.number.locale(AppLanguage.displayLocale).precision(.fractionLength(2))
                            let text = multiple > 0 && multiple < 0.01 ? "<" + 0.01.formatted(style) : multiple.formatted(style)
                            Text(text + "×")
                                .fontWeight(.semibold).foregroundStyle(Palette.accent)
                        } else {
                            Text("—").foregroundStyle(.secondary)
                        }
                    }
                    .font(.mono(12)).monospacedDigit()
                }
            }
        }
    }

    @ViewBuilder private func basis(_ value: SubscriptionValue.Basis) -> some View {
        switch value {
        case .custom: TagLabel(text: tr("自定义"), color: Palette.accent)
        case .reference: TagLabel(text: tr("套餐参考价") + " · " + plan.label)
        case .metered: Text(tr("按量计费")).font(.caption).foregroundStyle(.secondary)
        case .missing: Text(tr("未设置")).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var editable: [HomeProvider] { HomeProvider.allCases.filter { !apiOnly || $0 != .claude } }

    private var editor: some View {
        let valid = editable.allSatisfy { SubscriptionValue.parseUSD(draft[$0] ?? "") != nil }
        return VStack(alignment: .leading, spacing: 12) {
            Text(tr("月费（USD）")).font(.headline)
            ForEach(editable) { provider in
                HStack {
                    Text(provider.label)
                    Spacer()
                    let prompt = provider == .claude && plan.monthlyUSD > 0 ?
                        Fmt.money(plan.monthlyUSD, currency: .usd) : tr("未设置")
                    TextField(provider.label, text: Binding(get: { draft[provider] ?? "" },
                        set: { draft[provider] = $0; changed.insert(provider) }), prompt: Text(prompt))
                        .labelsHidden().multilineTextAlignment(.trailing).frame(width: 120)
                }
            }
            Text(valid ? tr("留空恢复默认。Claude 与套餐设置共用月费。") : tr("请输入非负金额，最多两位小数。"))
                .font(.caption).foregroundStyle(valid ? Color.secondary : Palette.critical)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(tr("取消")) { editing = false }.keyboardShortcut(.cancelAction)
                Button(tr("保存")) { save() }.disabled(!valid).keyboardShortcut(.defaultAction)
            }
        }
        .padding(16).frame(width: 300)
    }

    private func save() {
        var fees = settings.monthlyFees
        for provider in editable where changed.contains(provider) {
            guard let amount = SubscriptionValue.parseUSD(draft[provider] ?? "") else { return }
            if provider == .claude {
                if amount != settings.planPriceUSD { settings.planPriceUSD = amount }
            } else {
                fees[provider.rawValue] = amount > 0 ? amount : nil
            }
        }
        if fees != settings.monthlyFees { settings.monthlyFees = fees }
        editing = false
    }
}
