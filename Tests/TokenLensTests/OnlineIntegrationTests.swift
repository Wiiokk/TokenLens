import Foundation
import Testing
@testable import TokenLens

struct OnlineIntegrationTests {
    private func rate(_ name: String, input: Double) -> PriceRule {
        PriceRule(pattern: name, vendor: .openai, input: input, output: 12, cacheRead: 0.25)
    }

    private func request(_ model: String, input: Int, cacheRead: Int, output: Int = 0, writes: Int = 0) -> UsageEvent {
        UsageEvent(date: .now, sessionId: "s", project: "p", model: model, vendor: .openai,
                   client: .codex, input: input, output: output, write5m: 0, write1h: 0,
                   cacheRead: cacheRead, fast: false, openAIWrites: .init(total: writes, thirtyMinutes: writes))
    }

    @Test func onlinePricesRespectOverridesAndIntentionalDeletions() {
        var local = Pricing.defaults
        local.removeAll { $0.pattern == "gpt-5" }
        if let i = local.firstIndex(where: { $0.pattern == "gpt-5.4" }) { local[i].input = 77 }
        let custom = PriceRule(pattern: "house-", match: .contains, vendor: .openai, input: 8, output: 9, cacheRead: 1)
        local.append(custom)
        let remote = ["gpt-5", "gpt-5-2026-11-18", "gpt-5.4", "gpt-5.5", "gpt-next", "gpt-house-new"]
            .map { rate($0, input: 42) }
        let book = PriceBook(rules: local, usdToCny: 7, display: .usd, online: remote)
        #expect(book.rule(for: "gpt-5") == nil)
        #expect(book.rule(for: "gpt-5-2026-11-18") == nil)
        #expect(book.rule(for: "gpt-5.4-20261118")?.input == 77)
        #expect(book.rule(for: "gpt-5.5")?.input == 42)
        #expect(book.rule(for: "gpt-house-new")?.input == 8)
        #expect(!book.onlinePriceIsEffective(for: "gpt-house-new"))
        #expect(book.onlinePriceIsEffective(for: "GPT-NEXT-2026-11-18"))
        #expect(book.rule(for: "gpt-next@20240229")?.input == 42)
        #expect(book.rule(for: "gpt-next-20260229") == nil)
        #expect(book.rule(for: "gpt-next-audio") == nil)
        #expect(book.rule(for: "gpt-5.4-nano-v2") == nil)
        #expect(book.rule(for: "未知模型-😀") == nil)
    }

    @MainActor @Test func astra63MigratesOnceAndKeepsUserChoices() async throws {
        let suite = "test.tokenlens.prices." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "gpt-6.3-astra"
        let old = Pricing.defaults.filter { $0.key != key }
        defaults.set(3, forKey: "priceRulesVersion")
        defaults.set(try JSONEncoder().encode(old), forKey: "rules")
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.hasCustomRules)
        #expect(settings.priceBook.rule(for: key)?.input == 8)
        #expect(AppSettings(defaults: defaults).rules == settings.rules)
        await settings.refreshOnlinePrices { [rate(key, input: 9)] }
        #expect(settings.priceBook.rule(for: key)?.input == 9)
        settings.rules.removeAll { $0.key == key }
        #expect(AppSettings(defaults: defaults).priceBook.rule(for: key) == nil)

        var wildcard = rate("6.3-astra", input: 12)
        wildcard.match = .contains
        for custom in [rate(key, input: 11), wildcard] {
            defaults.set(3, forKey: "priceRulesVersion")
            defaults.set(try JSONEncoder().encode(old + [custom]), forKey: "rules")
            let migrated = AppSettings(defaults: defaults)
            #expect(migrated.rules == old + [custom])
            #expect(migrated.priceBook.rule(for: key) == custom)
        }
    }

    @MainActor @Test func cacheIsAtomicAndFailuresKeepLastValidTable() async throws {
        let suite = "test.tokenlens.prices." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        var changes = 0
        settings.onChange = { changes += 1 }
        let name = "gpt-future"
        await settings.refreshOnlinePrices { [rate(name, input: 1)] }
        let timestamp = try #require(settings.onlinePricesUpdatedAt)
        let row = try #require(settings.onlinePrices.first)
        #expect(settings.priceBook.rule(for: name)?.input == 1)
        await settings.refreshOnlinePrices { throw URLError(.notConnectedToInternet) }
        #expect(settings.onlinePrices == [row])
        #expect(settings.onlinePricesUpdatedAt == timestamp)
        #expect(settings.onlinePricesError != nil)
        await settings.refreshOnlinePrices { [rate(name, input: 2), rate(name, input: 3)] }
        #expect(settings.onlinePrices == [row])
        await settings.refreshOnlinePrices { [rate(name, input: 1)] }
        #expect(settings.onlinePrices == [row])
        #expect(settings.onlinePricesError == nil)
        #expect(changes == 1)
        let restarted = AppSettings(defaults: defaults)
        #expect(restarted.onlinePrices == [row])
        #expect(restarted.onlinePricesUpdatedAt == settings.onlinePricesUpdatedAt)
        #expect(restarted.priceBook.rule(for: name)?.input == 1)

        restarted.rules.removeAll { $0.pattern == Pricing.terra61.pattern }
        await restarted.refreshOnlinePrices { [rate(Pricing.terra61.pattern, input: 4)] }
        #expect(AppSettings(defaults: defaults).priceBook.rule(for: Pricing.terra61.pattern) == nil)
    }

    @Test func onlineLongRatesApplyAtTheBoundaryAndReconcileInDisplayCurrency() throws {
        var quote = rate("gpt-next", input: 1)
        quote.longThreshold = 100
        quote.cacheWrite = 2
        quote.longCacheWrite = 4
        quote.longInput = 2
        quote.longOutput = 24
        quote.longCacheRead = 0.5
        let book = PriceBook(rules: [], usdToCny: 7, display: .cny, online: [quote])
        let short = try #require(book.cost(request("gpt-next", input: 40, cacheRead: 50, output: 20, writes: 10)))
        #expect(abs(short - 312.5 * 7 / 1_000_000) < 1e-12)
        let e = request("gpt-next", input: 41, cacheRead: 50, output: 20, writes: 10)
        let long = try #require(book.cost(e))
        #expect(abs(long - 627 * 7 / 1_000_000) < 1e-12)
        var incomplete = quote
        incomplete.longCacheWrite = nil
        let missing = PriceBook(rules: [], usdToCny: 7, display: .cny, online: [incomplete])
        #expect(missing.cost(e) == nil)
        #expect(missing.components(e) == nil)
        let parts = try #require(book.components(e))
        #expect(abs(long - parts.reduce(0) { $0 + $1.amount }) < 1e-12)
    }

    @Test func missingCacheReadAppliesOnlyToRequestsAndTiersThatNeedIt() throws {
        var pro = rate("gpt-next-pro", input: 1)
        pro.cacheRead = 0
        pro.cacheReadUnavailable = true
        pro.longThreshold = 100
        pro.longInput = 2
        pro.longCacheRead = 0.2
        func book(_ rule: PriceRule) -> PriceBook {
            PriceBook(rules: [], usdToCny: 7, display: .usd, online: [rule])
        }
        let shortMissing = book(pro)
        #expect(shortMissing.cost(request(pro.pattern, input: 99, cacheRead: 0)) == 99 / 1_000_000.0)
        let short = request(pro.pattern, input: 99, cacheRead: 1)
        #expect(shortMissing.cost(short) == nil)
        #expect(shortMissing.components(short) == nil)
        #expect(shortMissing.savings(short) == 0)
        #expect(shortMissing.conditions(short).contains { $0.contains("缓存读取单价") })
        let long = request(pro.pattern, input: 100, cacheRead: 1)
        #expect(shortMissing.cost(long) == 200.2 / 1_000_000)
        #expect(shortMissing.savings(long) == 1.8 / 1_000_000)

        var freeShortRate = pro
        freeShortRate.cacheReadUnavailable = nil
        freeShortRate.longCacheReadUnavailable = true
        #expect(!pro.hasSameTerms(as: freeShortRate))
        let longMissing = book(freeShortRate)
        #expect(longMissing.cost(long) == nil)
        #expect(longMissing.components(long) == nil)
        #expect(longMissing.savings(long) == 0)
        #expect(longMissing.cost(short) == 99 / 1_000_000.0)
        #expect(longMissing.savings(short) == 1 / 1_000_000.0)
    }

    @MainActor @Test func priceBookUpdatesOnlyForPricingChanges() async throws {
        let suite = "test.tokenlens.revision." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.currency = .usd
        settings.usdToCny = 7
        let baseline = settings.pricingRevision
        settings.aurora.toggle()
        settings.currency = .usd
        #expect(settings.pricingRevision == baseline)
        settings.currency = .cny
        settings.usdToCny = 8
        let quote = rate("gpt-revision-test", input: 1)
        await settings.refreshOnlinePrices { [quote] }
        await settings.refreshOnlinePrices { [quote] }
        #expect(settings.pricingRevision == baseline + 3)
        #expect(settings.priceBook.convert(1, from: .usd) == 8)
        let oldBook = settings.priceBook
        settings.rules.append(rate(quote.pattern, input: 3))
        #expect(settings.pricingRevision == baseline + 4)
        #expect(settings.priceBook.rule(for: quote.pattern)?.input == 3)
        #expect(oldBook.rule(for: quote.pattern)?.input == 1)
    }
}
