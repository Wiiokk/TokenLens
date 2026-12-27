import Foundation
import Testing
@testable import TokenLens

struct SubscriptionValueTests {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)
    private func event(_ client: Client, _ vendor: Vendor, fast: Bool = false) -> UsageEvent {
        UsageEvent(date: date, sessionId: "s", project: "p", model: "m", vendor: vendor, client: client,
                   input: 10, output: 1, write5m: 0, write1h: 0, cacheRead: 0, fast: fast)
    }

    private func value(_ provider: HomeProvider, _ month: MonthBudget, usd: Double = 0,
                       currency: Currency = .usd, plan: ClaudePlan = .auto) -> SubscriptionValue {
        let book = PriceBook(rules: [], usdToCny: 7, display: currency)
        return SubscriptionValue(provider: provider, month: month, book: book,
                                 fees: [provider.rawValue: usd], claudePriceUSD: usd, plan: plan, apiOnly: plan == .api)
    }

    @Test func comparesEachClientOnceAndLeavesExtraChargesInBudget() {
        let events = [event(.claudeCode, .anthropic), event(.chat, .anthropic),
                      event(.claudeCode, .anthropic, fast: true), event(.claudeCode, .deepseek),
                      event(.codex, .openai), event(.antigravity, .anthropic), event(.harness, .deepseek)]
        let month = UsageStore.budget(events: events, costs: [10, 30, 90, 90, 25, 50, 60].map { .complete($0) }, now: date)
        #expect(month.spent == 355)
        let claude = value(.claude, month, plan: .pro)
        #expect(claude.amount.value == 40 && claude.basis == .reference && claude.multiple == 2)
        #expect(value(.chatgpt, month, usd: 10).multiple == 2.5)
        #expect(value(.antigravity, month, usd: 20).multiple == 2.5)
        #expect(value(.deepseek, month).basis == .metered)
        #expect(value(.deepseek, month, usd: 20).multiple == 3)
    }

    @Test func usesDisplayCurrencyAndOverridesOnlyWhenAppropriate() {
        let month = UsageStore.budget(events: [event(.claudeCode, .anthropic)], costs: [.complete(350)], now: date)
        let custom = value(.claude, month, usd: 25, currency: .cny, plan: .max5)
        #expect(custom.fee == 175 && custom.multiple == 2 && custom.basis == .custom)
        #expect(value(.claude, month, usd: 25, plan: .api).multiple == nil)
        #expect(value(.claude, month, plan: .maxUnknown).fee == nil)
        #expect(value(.claude, month, usd: .infinity).fee == nil)
        #expect(value(.claude, month, usd: -5).fee == nil)
    }

    @Test func incompleteAmountsNeverImplyAFullMultiple() {
        let item = event(.codex, .openai)
        for costs: [LedgerCharge] in [[], [.unknown], [.partial(5)], [.complete(7), .unknown]] {
            let month = UsageStore.budget(events: Array(repeating: item, count: costs.count), costs: costs, now: date)
            #expect(value(.chatgpt, month, usd: 10).multiple == nil)
        }
        let free = UsageStore.budget(events: [item], costs: [.complete(0)], now: date)
        #expect(value(.chatgpt, free, usd: 10).multiple == 0)
    }

    @Test func parsesLocalDecimalWithoutSilentlyAcceptingGroupingOrInvalidValues() {
        #expect(SubscriptionValue.parseUSD(" 10.95 ") == 10.95)
        #expect(SubscriptionValue.parseUSD("10,95") == 10.95)
        #expect(SubscriptionValue.parseUSD("") == 0)
        for raw in ["1,000", "-20", "1e4", "12.5.0", "NaN", "inf", "$10", "3.450"] {
            #expect(SubscriptionValue.parseUSD(raw) == nil)
        }
    }
}
