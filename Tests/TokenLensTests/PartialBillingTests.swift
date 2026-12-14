import Foundation
import Testing
@testable import TokenLens

struct PartialBillingTests {
    @Test func verifiedTokenAndSearchSubtotalsSurvivePendingEvidenceEverywhere() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let now = date.addingTimeInterval(60)
        let price = PriceRule(pattern: "deepseek-test", vendor: .deepseek, currency: .cny,
                              input: 10, output: 0, cacheRead: 0)
        let book = PriceBook(officialRules: [price], usdToCny: 7, display: .cny)
        var event = UsageEvent(recordID: "receipt-record", date: date, sessionId: "s", project: "p",
                               model: price.pattern, vendor: .deepseek, client: .harness,
                               input: 1_000_000, output: 0, write5m: 0, write1h: 0, cacheRead: 0, fast: false)
        var web = DeepSeekWebUsage()
        web.directSearches = 200
        web.unverified = 1
        event.deepSeekWeb = web
        let charge = book.charge(event)
        #expect(charge.exact == nil)
        #expect(abs(try #require(charge.known) - 11) < 1e-12)
        let parts = book.knownComponents(event, charge: charge)
        #expect(parts.map(\.category) == [.input, .search])
        #expect(abs(parts.reduce(0) { $0 + $1.amount } - 11) < 1e-12)
        let home = UsageStore.build(events: [event], costs: [charge], savings: [0], metas: [:], range: .month,
                                    vendor: nil, now: now, modelOrder: [:], book: book)
        let budget = UsageStore.budget(events: [event], costs: [charge], now: now)
        let records = ExplorationSnapshot.build(events: [event], costs: [charge], metas: [:], interval: home.interval,
                                                vendor: nil, book: book, now: now)
        for amount in [home.totals.amount, budget.amount, records.weekly.totals.amount] {
            #expect(abs(amount.value - 11) < 1e-12)
            #expect(amount.unpriced == 1 && amount.pricedRecords == 1 && amount.partialRecords == 1)
        }
        #expect(budget.forecast == nil)
        #expect(abs(records.costFlow.total - 11) < 1e-12 && records.costFlow.unpriced == 1)
        let csv = UsageStore.requestCSV(events: [event], costs: [charge], interval: home.interval, vendor: nil, currency: .cny)
        #expect(csv.hasSuffix("部分已核,11.00000"))
        #expect(UsageStore.csvDaily(home.buckets, unit: .day, currency: .cny).contains(",11.0000,0,1"))
        event.model = "unknown-model"
        #expect(book.charge(event) == .partial(1))
        event.deepSeekWeb?.directSearches = 0
        #expect(book.charge(event) == .unknown)
    }

    @Test func missingCacheRatesKeepIndependentlyPricedComponentsAndDistinguishFreeFromUnknown() throws {
        var rule = PriceRule(pattern: "partial-cache", vendor: .openai, input: 2, output: 0, cacheRead: 0,
                             cacheWrite: 4, cacheReadUnavailable: true)
        var event = UsageEvent(date: .now, sessionId: "s", project: "p", model: rule.pattern, vendor: .openai,
                               client: .codex, input: 0, output: 0, write5m: 0, write1h: 0, cacheRead: 1_000_000, fast: false)
        let book = PriceBook(officialRules: [rule], usdToCny: 7, display: .usd)
        #expect(book.charge(event) == .unknown)
        event.openAIWrites = CacheWriteRetention(total: 1_000_000, thirtyMinutes: 500_000, twelveHours: 500_000)
        #expect(book.charge(event) == .partial(2))
        #expect(book.knownComponents(event, charge: book.charge(event)).map(\.category) == [.cacheWrite])
        rule.cacheWrite = 0
        let freeWrites = PriceBook(officialRules: [rule], usdToCny: 7, display: .usd)
        #expect(freeWrites.charge(event) == .partial(0))
    }

    @Test @MainActor func currencySwitchPublishesMatchingCostsBeforeBudgetAndExportBecomeReady() async throws {
        let suite = "TokenLensReprice-" + UUID().uuidString
        let d = try #require(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        d.set(7.0, forKey: "usdToCny")
        let settings = AppSettings(defaults: d)
        let store = UsageStore(settings: settings, demo: true)
        func awaitMatchingSnapshot() async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(20))
            while !store.pricingIsCurrent {
                try #require(ContinuousClock.now < deadline)
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        try await awaitMatchingSnapshot()
        let before = store.month.spent
        #expect(before > 0)
        let frozen = try #require(await store.weeklyReport())
        #expect(frozen.currency == .cny)
        settings.currency = .usd
        #expect(!store.pricingIsCurrent && settings.displayBook.display == .cny)
        try await awaitMatchingSnapshot()
        #expect(settings.displayBook.display == .usd)
        #expect(ReportPresentation(report: frozen, privacy: ReportPrivacy(amounts: true)).money?.contains("¥") == true)
        #expect(abs(store.month.spent * 7 - before) < 1e-7)
        #expect(store.csvRequests().split(separator: "\n").first?.hasSuffix("已计费用(USD)") == true)
    }

    @Test @MainActor func migratedBudgetPreservesDenominationAndAlertThreshold() throws {
        let suite = "TokenLensTests-" + UUID().uuidString
        let d = try #require(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        d.set(700.0, forKey: "monthlyBudget")
        d.set(Currency.cny.rawValue, forKey: "currency")
        d.set(7.0, forKey: "usdToCny")
        let settings = AppSettings(defaults: d)
        settings.budgetNotify = true
        #expect(settings.monthlyBudget == 700)
        #expect(settings.shouldNotifyBudget(spent: 560, monthKey: "2027-01"))
        #expect(!settings.shouldNotifyBudget(spent: 559, monthKey: "2027-01"))
        settings.currency = .usd
        #expect(settings.monthlyBudget == 100)
        #expect(settings.shouldNotifyBudget(spent: 80, monthKey: "2027-01"))
        #expect(!settings.shouldNotifyBudget(spent: 79, monthKey: "2027-01"))
        settings.usdToCny = 0
        #expect(settings.usdToCny == 7 && settings.monthlyBudget == 100)
        settings.usdToCny = 5
        #expect(settings.monthlyBudget == 140)
        let restored = AppSettings(defaults: d)
        #expect(restored.currency == .usd && restored.monthlyBudget == 140)
        restored.monthlyBudget = 110
        restored.currency = .cny
        #expect(restored.monthlyBudget == 550)
        restored.usdToCny = 8
        #expect(restored.monthlyBudget == 880)
        restored.lastAlertMonth = "2027-02"
        #expect(!restored.shouldNotifyBudget(spent: 880, monthKey: "2027-02"))
        #expect(restored.shouldNotifyBudget(spent: 880, monthKey: "2027-03"))
    }
}
