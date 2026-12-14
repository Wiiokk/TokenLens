import Foundation
import Testing
@testable import TokenLens

struct ProviderScopeTests {
    @Test func antigravityEffortResolvesOnlyVerifiedTextModelsAndPreservesTokenComponents() throws {
        let book = PriceBook(rules: Pricing.defaults, usdToCny: 7, display: .usd)
        for name in ["gemini-4-hydrogen-high", "google/gemini-4-hydrogen-low",
                     "models/gemini-4-hydrogen-xhigh", "Gemini 4 Hydrogen (Extra)"] {
            #expect(book.rule(for: name)?.key == "gemini-4-hydrogen")
        }
        for unknown in ["gemini-4-hydrogen-image-high", "gemini-4-hydrogen-fast", "gemini-4-carbon-xhigh",
                        "Gemini 4 Hydrogen (Minimal)", "gemini-pro-orchestrator", "gemini-4-hydrogen-20261112"] {
            #expect(book.rule(for: unknown) == nil)
        }
        #expect(Pricing.displayName("gemini-4-hydrogen-high") == "Gemini 4 Hydrogen (High)")
        #expect(book.rule(for: "gemini-3.8-flash-low")?.key == "gemini-3.8-flash")
        #expect(book.rule(for: "gemini-3.6-flash-high")?.key == "gemini-3.6-flash")
        #expect(book.rule(for: "gemini-3.7-flash-medium") == nil)
        #expect(Pricing.displayName("gemini-4-unpublished") == "gemini-4-unpublished")
        let date = try #require(ISO8601DateFormatter().date(from: "2026-12-11T12:00:00Z"))
        let row = #"{"step_index":0,"type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-11T12:00:00Z","model":"gemini-4-hydrogen-high","input_tokens":1000,"cache_read_tokens":2000,"output_tokens":300,"thinking_tokens":170}"#
        var parse = FileParse(modified: date, size: row.utf8.count)
        parse.antigravitySession = "sample"
        AntigravityParser.parse(Data((row + "\n").utf8), into: &parse)
        let event = try #require(parse.events.first?.event)
        #expect(event.model == "gemini-4-hydrogen-high" && event.vendor == .google)
        #expect(event.total == 3300 && event.thinking == 170)
        let ledger = LedgerPricing.build(events: [event], book: book, reconciliation: .init())
        let expected = (1000 * 1.5 + 2000 * 0.075 + 300 * 7.5) / 1_000_000
        #expect(abs(try #require(ledger.antigravity.costs.first?.known) - expected) < 1e-12)
        #expect(abs(try #require(book.components(event)).map(\.amount).reduce(0, +) - expected) < 1e-12)
    }

    @Test func labelsAndGeminiPricing() throws {
        #expect(Vendor.detect(model: "google/gemini-4-argon") == .google)
        #expect(GooglePricing.modelID("Gemini 4 Argon (Medium)") == "gemini-4-argon")
        #expect(GooglePricing.modelID("Gemini Unpublished") == "Gemini Unpublished")
        #expect(Vendor.detect(model: "antigravity-unknown") == .other)
        let book = PriceBook(rules: Pricing.defaults, usdToCny: 7, display: .usd)
        #expect(book.rule(for: "gemini-4-argon-image") == nil)
        #expect(book.rule(for: "google/gemini-4-argon")?.input == 4)
        func request(_ input: Int) -> UsageEvent {
            UsageEvent(date: .now, sessionId: "s", project: "p", model: "gemini-3.1-pro-preview",
                               vendor: .google, client: .antigravity, input: input, output: 10_000,
                               write5m: 0, write1h: 0, cacheRead: 10_000, fast: false)
        }
        var event = request(190_000)
        #expect(abs(try #require(book.cost(event)) - 0.502) < 1e-9)
        event = request(190_001)
        #expect(abs(try #require(book.cost(event)) - 0.944004) < 1e-9)
        #expect(abs(try #require(book.components(event)).map(\.amount).reduce(0, +) - (book.cost(event) ?? 0)) < 1e-9)
    }

    @Test func flashPromotionUsesEventDateAcrossCostAndSavings() throws {
        let book = PriceBook(rules: Pricing.defaults, usdToCny: 7, display: .usd)
        let cutoff = try #require(book.rule(for: "gemini-3.8-flash")?.rateChangeAt)
        func row(_ date: Date) -> UsageEvent {
            UsageEvent(date: date, sessionId: "s", project: "p", model: "gemini-3.8-flash",
                       vendor: .google, client: .antigravity, input: 100, output: 20,
                       write5m: 0, write1h: 0, cacheRead: 25, fast: false)
        }
        let before = row(cutoff.addingTimeInterval(-1)), after = row(cutoff)
        #expect(try #require(book.cost(after)) == 2 * #require(book.cost(before)))
        #expect(book.savings(after) == 2 * book.savings(before))
        #expect(abs(try #require(book.cost(after)) - #require(book.components(after)).map(\.amount).reduce(0,+)) < 1e-12)
    }

    @Test func quotaKeepsOfficialBucketsAndExcludesPrivateStatusFields() throws {
        let raw = Data(#"{"product":"antigravity","email":"private@example.invalid","cwd":"/private/workspace","context_window":{"total_input_tokens":1742},"quota":{"weekly":{"remaining_fraction":0,"reset_time":"2026-12-06T10:00:00Z"},"credits":{"remaining_amount":7.5},"other":{"remaining_fraction":6},"disabled":{"disabled":true}}}"#.utf8)
        let parsed = try AntigravityQuota.parse(raw, at: .now)
        let snapshot = try #require(parsed)
        #expect(snapshot.buckets.map(\.id) == ["credits", "disabled", "weekly"])
        #expect(snapshot.buckets.last?.fraction == 0 && snapshot.buckets.last?.reset != nil)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try AntigravityQuota.save(snapshot, root: root.path)
        #expect(AntigravityQuota.load(root: root.path) == snapshot)
        let persisted = try String(contentsOf: AntigravityQuota.file(root: root.path), encoding: .utf8)
        for value in ["private", "workspace", "1742", "email"] { #expect(!persisted.contains(value)) }
        let cleared = try AntigravityQuota.parse(Data(#"{"product":"antigravity","quota":{}}"#.utf8), at: .now)
        let empty = try #require(cleared)
        #expect(try AntigravityQuota.parse(Data(#"{"product":"antigravity"}"#.utf8), at: .now) == nil)
        try AntigravityQuota.save(empty, root: root.path)
        #expect(AntigravityQuota.load(root: root.path)?.buckets.isEmpty == true)
    }

    @MainActor @Test func antigravityClientAndVendorScopesStayDistinctAcrossViews() async throws {
        let domain = "local.tokenlens.scope.tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let settings = AppSettings(defaults: defaults)
        settings.homeProvider = .antigravity
        let store = UsageStore(settings: settings, demo: true)
        func settle() async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(15))
            while store.analysisGeneration == 0 || store.appliedRevision != store.revision {
                try #require(ContinuousClock.now < deadline)
                try await Task.sleep(for: .milliseconds(10))
            }
            await store.prepareAnalysis(for: .requests)
        }
        store.select(.all)
        try await settle()
        func verifyMenuTotals() throws {
            let start = try #require(store.lastWeek.first?.date)
            let today = try #require(store.lastWeek.last?.date)
            let entries = store.exploration.records.map(\.event)
            #expect(store.lastWeek.reduce(0) { $0 + $1.tokens } == entries.filter { $0.date >= start }.reduce(0) { $0 + $1.total })
            #expect(store.scopedToday.total == entries.filter { $0.date >= today }.reduce(0) { $0 + $1.total })
        }
        try verifyMenuTotals()
        let globalToday = store.today.total
        let records = store.exploration.records
        #expect(store.scope == .antigravity && store.snapshot.client == .antigravity)
        #expect(!records.isEmpty && records.allSatisfy { $0.event.client == .antigravity })
        #expect(Set(records.map { $0.event.vendor }) == [.anthropic, .google])
        #expect(store.snapshot.totals.total == records.reduce(0) { $0 + $1.event.total })
        #expect(store.exploration.newestRequests.scope?.client == .antigravity)
        let report = await store.weeklyReport()
        #expect(report?.scope.hasPrefix("Antigravity") == true)
        #expect(store.csvRequests().components(separatedBy: "\n").count == records.count + 1)
        let claude = try #require(records.first { $0.event.vendor == .anthropic }).event
        let history = QuotaHistoryData.build(readings: [], events: [claude], interval: store.snapshot.interval, vendor: .anthropic)
        #expect(history.activity.isEmpty)
        store.selectScope(.vendor(.deepseek))
        try await settle()
        try verifyMenuTotals()
        #expect(store.today.total == globalToday)
        #expect(Set(store.exploration.records.map { $0.event.client }) == [.harness, .claudeCode])
        store.selectScope(.all)
        try await settle()
        try verifyMenuTotals()
        #expect(store.scopedToday.total == globalToday)
        #expect(store.snapshot.client == nil && store.exploration.records.count > records.count)
    }
}
