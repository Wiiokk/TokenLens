import Foundation
import Testing
@testable import TokenLens

struct LedgerPricingTests {
    @Test func sessionListHidesPreviousClientUntilItsNewResultIsReady() {
        let codex = SessionListQuery(filter: SessionLogFilter(), interval: DateInterval(), vendor: .openai,
                                     client: .codex, currency: .cny, generation: 1)
        let all = SessionListQuery(filter: codex.filter, interval: codex.interval, vendor: codex.vendor,
                                   client: nil, currency: codex.currency, generation: 1)
        #expect(!codex.sharesScope(with: all))
    }

    @Test func navigationKeepsSharedWorkUntilItsLastConsumerLeaves() {
        func load(_ page: Page, generation: Int = 12, records: Int = 11) -> NavigationAnalysisLoad {
            NavigationAnalysisLoad(page: page, generation: generation, recordsGeneration: records)
        }
        #expect(load(.requests).records == 12 && load(.requests).records == load(.flow).records)
        #expect(load(.requests, records: 12).records == nil)
        #expect(load(.flow, records: 12).records == nil)
        #expect(load(.flow).detail == nil)
        #expect(load(.flow, records: 12).detail == .init(page: .flow, generation: 12))
        #expect(load(.flow, generation: 13, records: 12).detail == nil)
        #expect(load(.execution).detail == .init(page: .execution, generation: 12))
        #expect(load(.execution).detail == load(.sources).detail)
        #expect(load(.execution).records == nil)
        #expect(load(.overview).detail == nil && load(.overview).records == nil)
    }

    private let book = PriceBook(rules: Pricing.defaults, usdToCny: 7, display: .cny)

    private func event(_ second: Int, client: Client = .codex) -> UsageEvent {
        var event = UsageEvent(date: Date(timeIntervalSince1970: Double(second)), sessionId: "session",
                               project: "project", model: "gpt-6.2-astra", vendor: .openai, client: client,
                               input: 500, output: 200, write5m: 0, write1h: 0, cacheRead: 100, fast: false)
        event.recordID = "request-\(second)"
        return event
    }

    @Test func appendLateArrivalAndRevisedReceiptMatchFullRepricing() {
        var original = [event(1), event(3), event(5, client: .antigravity), event(6)]
        original[1].openAIWrites = CacheWriteRetention(total: 20)
        let initial = LedgerPricing.build(events: original, book: book, reconciliation: Reconciliation())
        var updated = original
        updated[0].project = "new display name"
        updated[1].openAIWrites = CacheWriteRetention(total: 20, twelveHours: 20)
        updated[2].deepSeekWeb = DeepSeekWebUsage()
        updated[2].deepSeekWeb?.directSearches = 1
        updated.removeLast()
        updated.insert(event(2), at: 1)
        updated.append(event(7))

        let full = LedgerPricing.build(events: updated, book: book, reconciliation: Reconciliation())
        let incremental = LedgerPricing.build(events: updated, book: book, reconciliation: Reconciliation(),
                                              previous: (original, initial.costs, initial.savings))
        #expect(incremental.costs == full.costs)
        #expect(incremental.savings == full.savings)
        #expect(incremental.antigravity.costs == full.antigravity.costs)
        #expect(incremental.antigravity.events.map(\.recordID) == [updated[3].recordID])
        #expect(incremental.recalculated == 4)
        #expect(full.recalculated == 5)
    }

    @Test func switchDelayFollowsInputCadenceOnlyWhileThePreviousResultIsUnfinished() {
        #expect(UsageStore.switchDelay(interval: nil, unfinished: true) == nil)
        #expect(UsageStore.switchDelay(interval: .milliseconds(65), unfinished: false) == nil)
        #expect(UsageStore.switchDelay(interval: .milliseconds(2), unfinished: true) == .milliseconds(32))
        #expect(UsageStore.switchDelay(interval: .milliseconds(18), unfinished: true) == .milliseconds(34))
        #expect(UsageStore.switchDelay(interval: .milliseconds(65), unfinished: true) == .milliseconds(81))
        #expect(UsageStore.switchDelay(interval: .milliseconds(117), unfinished: true) == .milliseconds(120))
        #expect(UsageStore.switchDelay(interval: .milliseconds(125), unfinished: true) == nil)
    }

    @Test @MainActor func rapidFilterChoicesPublishOnlyTheLastSelectionAndAppearanceKeepsItsIndex() async throws {
        let suite = "local.tokenlens.filter-burst." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let store = UsageStore(settings: settings, demo: true)
        func settle() async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(15))
            while store.analysisGeneration == 0 || store.appliedRevision != store.revision {
                try #require(ContinuousClock.now < deadline)
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        try await settle()
        let baseline = store.buildGeneration
        for _ in 0..<8 {
            store.select(.week)
            settings.homeProvider = .claude
            store.select(.today)
            settings.homeProvider = .deepseek
        }
        #expect(store.scope == .vendor(.deepseek) && store.range == .today)
        // A page visit between the click and its new aggregate must not index the old ledger selection.
        await store.prepareAnalysis(for: .flow)
        #expect(store.recordsGeneration < 0 && store.flowsGeneration < 0)
        try await settle()
        #expect(store.buildGeneration == baseline + 1)
        #expect(store.snapshot.range == .today && store.snapshot.vendor == .deepseek)
        await store.prepareAnalysis(for: .requests)
        let ready = store.recordsGeneration
        store.select(.today)
        store.selectScope(.vendor(.deepseek))
        settings.homeProvider = .deepseek
        settings.glassPanels.toggle()
        settings.theme = .dark
        settings.tint = 0.35
        settings.menuBarMode = .icon
        try await Task.sleep(for: .milliseconds(150))
        #expect(store.buildGeneration == baseline + 1 && store.recordsGeneration == ready)
        #expect(defaults.string(forKey: "theme") == ThemeMode.dark.rawValue && defaults.double(forKey: "tint") == 0.35)
    }

    @Test @MainActor func overviewDefersIndexesAndSwitchesPublishConsistentGenerations() async throws {
        let domain = "local.tokenlens.lazy-tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = UsageStore(settings: AppSettings(defaults: defaults), demo: true)
        func settle() async throws {
            let timeout = ContinuousClock.now.advanced(by: .seconds(20))
            while store.analysisGeneration == 0 || store.appliedRevision != store.revision {
                try #require(ContinuousClock.now < timeout)
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        store.selectScope(.all)
        try await settle()
        #expect(store.recordsGeneration < 0 && store.flowsGeneration < 0 && store.executionGeneration < 0)
        await store.prepareAnalysis(for: .requests)
        #expect(store.recordsGeneration == store.analysisGeneration && store.flowsGeneration < 0)
        let old = store.analysisGeneration
        let interrupted = Task { await store.prepareAnalysis(for: .flow) }
        interrupted.cancel()
        await interrupted.value
        #expect(store.flowsGeneration < 0)
        store.select(.today)
        store.select(.all)
        try await settle()
        await store.prepareAnalysis(for: .flow)
        #expect(store.flowsGeneration == store.analysisGeneration && store.recordsGeneration > old)
        #expect(Int(store.exploration.tokenFlow.total) == store.snapshot.totals.total)
        #expect(store.executionGeneration < 0)
        await store.prepareAnalysis(for: .execution)
        #expect(store.executionGeneration == store.analysisGeneration)

        // Reopening each destination reuses the same complete results.
        let ready = store.analysisGeneration
        for page in [Page.requests, .flow, .execution, .flow] { await store.prepareAnalysis(for: page) }
        #expect(store.analysisGeneration == ready)
        #expect(store.flowsGeneration == ready && store.recordsGeneration == ready && store.executionGeneration == ready)

        store.selectScope(.antigravity)
        try await settle()
        let originalGeneration = store.analysisGeneration
        let originalScope = Task {
            guard store.analysisGeneration == originalGeneration else { return }
            await store.prepareAnalysis(for: .flow)
        }
        await Task.yield()
        store.selectScope(.vendor(.deepseek))
        try await settle()
        await originalScope.value
        #expect(store.flowsGeneration < 0)
        await store.prepareAnalysis(for: .flow)
        #expect(!store.exploration.records.isEmpty)
        #expect(store.exploration.records.allSatisfy { $0.event.vendor == .deepseek })
    }
}
