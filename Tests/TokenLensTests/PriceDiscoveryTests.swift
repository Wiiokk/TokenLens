import Foundation
import Testing
@testable import TokenLens

struct PriceDiscoveryTests {
    private let excerpt = """
    # Pricing
    For models with **Long** rates, use **Short** for requests with up to 312,000 input tokens, including cached input. Above 312,000 input tokens, Long rates apply to every token.
    Prices per 1M tokens.
    Standard
    ### Standard pricing data
    | Model | Short context input | Short context output | Short context cached input | Short context 30m write | Short context 12h write | Long context input | Long context output | Long context cached input | Long context 30m write | Long context 12h write |
    | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
    | gpt-next | $8 | $40 | $0.40 | $10 | $20 | $16 | $60 | $0.80 | $20 | $40 |
    | Model | Input | Output | Cached input |
    | --- | --- | --- | --- |
    | gpt-next-mini | $1 | $4 | - |
    <a id="background-completion-windows"></a>
    An explanation of background discounts.
    Fast
    ### Fast pricing data
    | Model | Input | Output | Cached input |
    | --- | --- | --- | --- |
    | gpt-next-mini | $2 | $8 | - |
    """

    @Test func publishedProseAnchorsAndNewModelsAreHandledWithoutGuessing() throws {
        let rules = try OnlinePricing.parse(excerpt, requireBoundary: true)
        #expect(rules.map(\.key) == ["gpt-next", "gpt-next-mini"])
        #expect(rules.first?.longThreshold == 312_000)
        #expect(rules.last?.input == 1)
        for corrupted in [
            excerpt.replacingOccurrences(of: "Above 312,000", with: "Above 310,000"),
            excerpt.replacingOccurrences(of: "312,000", with: "31,2000"),
            excerpt.replacingOccurrences(of: "An explanation", with: "| extras | $4 | $5 | $1 |\nAn explanation"),
            excerpt.replacingOccurrences(of: "Standard\n### Standard", with: "Standard\n### Standard pricing data\n### Standard"),
            excerpt.components(separatedBy: "<a id").first!,
            excerpt.replacingOccurrences(of: "| --- | --- | --- | --- |\n| gpt-next-mini", with: "| gpt-next-mini")
        ] {
            #expect(throws: OnlinePricing.Failure.self) { try OnlinePricing.parse(corrupted, requireBoundary: true) }
        }
    }

    @Test func fastIsOptionalAndMustAgreeAcrossAllColumns() throws {
        let pricing = excerpt + "\nUltrafast\n### Ultrafast pricing data\n"
        let valid = try OnlinePricing.parse(pricing, requireBoundary: true)
        #expect(valid.first?.publishedFastFactor == nil)
        #expect(valid.last?.publishedFastFactor == 2)
        for replacement in ["$2 | $7", "$2 | $8 | $0.25", "– | –"] {
            let source = pricing.replacingOccurrences(of: "$2 | $8", with: replacement)
            let standard = try OnlinePricing.parse(source, requireBoundary: true)
            #expect(standard.last?.publishedFastFactor == nil)
            #expect(standard.last?.input == 1 && standard.last?.output == 4)
        }
    }

    @Test func verifyDownloadedPriceSheetWhenSupplied() throws {
        guard let path = ProcessInfo.processInfo.environment["LENS_PRICE_QA"] else { return }
        let rules = try OnlinePricing.parse(String(contentsOfFile: path, encoding: .utf8), requireBoundary: true)
        let astra = try #require(rules.first { $0.key == "gpt-6.3-astra" })
        print("Standard · \(rules.count) models · \(astra.key) · \(astra.input)/\(astra.output) · \(astra.longThreshold ?? 0)")
        #expect(astra.input == 8 && astra.output == 40)
        #expect(astra.publishedFastFactor == 2)
        #expect(astra.longThreshold == 272_000 && astra.longInput == 16 && astra.longOutput == 60)
    }
}

@MainActor
struct PassiveWalletTests {
    @Test func passiveVisitsNeverRequestASecretAndManualAccessIsReusable() async throws {
        let suite = "test.tokenlens.wallet." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults, deepSeekKeyExists: { true })
        let forbidden: @Sendable () -> String? = { Issue.record("unexpected Keychain access"); return nil }
        func fetch(_ key: String) async throws(DeepSeekBalance.BalanceError) -> DeepSeekBalance {
            #expect(key == "test-only")
            return DeepSeekBalance(is_available: true, balance_infos: [])
        }
        for _ in 0..<12 { await settings.refreshDeepSeekBalance(manual: false, readSecret: forbidden, fetch: fetch) }
        #expect(settings.deepSeekBalance == nil && settings.deepSeekError == nil)
        await settings.refreshDeepSeekBalance(manual: true, readSecret: { nil }, fetch: fetch)
        #expect(settings.deepSeekError != nil)
        await settings.refreshDeepSeekBalance(manual: false, readSecret: forbidden, fetch: fetch)
        await settings.refreshDeepSeekBalance(manual: true, readSecret: { "test-only" }, fetch: fetch)
        await settings.refreshDeepSeekBalance(manual: true, readSecret: forbidden, fetch: fetch)
        #expect(settings.deepSeekBalance?.is_available == true && settings.deepSeekError == nil)
    }
}

extension PriceDiscoveryTests {
    @Test func dailyChecksCanAdvanceForANewIDButNeverPollPerReceipt() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var policy = PriceCheckPolicy()
        let cached = start.addingTimeInterval(-600)
        #expect(!policy.due(lastSuccess: cached, now: start))
        policy.missing = ["old": start.addingTimeInterval(-86401), "future": start.addingTimeInterval(9000)]
        #expect(!policy.due(lastSuccess: cached, now: start))
        policy.missing["gpt-next"] = start
        #expect(policy.due(lastSuccess: cached, now: start))
        policy.recordAttempt(at: start)
        policy.missing["gpt-next"] = start.addingTimeInterval(40)
        #expect(!policy.due(lastSuccess: start, now: start.addingTimeInterval(300)))
        #expect(policy.due(lastSuccess: start, now: start.addingTimeInterval(3601)))
        policy.missing["gpt-other"] = start.addingTimeInterval(40)
        #expect(!policy.due(lastSuccess: start, now: start.addingTimeInterval(60)))
        #expect(policy.due(lastSuccess: start, now: start.addingTimeInterval(121)))
        policy.missing = [:]
        #expect(!policy.due(lastSuccess: start, now: start.addingTimeInterval(86000)))
        #expect(policy.due(lastSuccess: start, now: start.addingTimeInterval(86400)))
    }

    @Test func onlyMissingOpenAIModelRatesTriggerDiscoveryAndReprice() {
        let now = Date()
        func event(_ model: String, vendor: Vendor = .openai) -> UsageEvent {
            UsageEvent(date: now, sessionId: "", project: "", model: model, vendor: vendor, client: .codex,
                       input: 100, output: 20, write5m: 0, write1h: 0, cacheRead: 0, fast: false)
        }
        let events = [event("gpt-next"), event("gpt-6.3-astra"), event("other", vendor: .other)]
        let old = PriceBook(rules: Pricing.defaults, usdToCny: 1, display: .usd)
        let result = LedgerPricing.build(events: events, book: old, reconciliation: .init())
        #expect(result.missingOpenAI == ["gpt-next": now])
        let new = PriceBook(rules: Pricing.defaults, usdToCny: 1, display: .usd, online: [
            PriceRule(pattern: "gpt-next", vendor: .openai, input: 1, output: 2, cacheRead: 0.2)
        ])
        let corrected = LedgerPricing.build(events: events, book: new, reconciliation: .init())
        #expect(corrected.missingOpenAI.isEmpty && corrected.costs.first?.exact == 0.00014)
        #expect(corrected.costs.last?.exact == nil)
    }
}
