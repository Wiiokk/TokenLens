import Foundation
import Testing

@testable import TokenLens

struct PetStatsTests {
    private let now = Date(timeIntervalSince1970: 1_800_147_612)

    private func event(
        _ date: Date, _ client: Client = .codex, _ vendor: Vendor = .openai,
        _ kind: EventKind = .request, _ model: String = "gpt-test"
    ) -> UsageEvent {
        UsageEvent(
            date: date, sessionId: "THREAD", project: "private-name", model: model, vendor: vendor,
            client: client, input: 60, output: 20, write5m: 2, write1h: 3, cacheRead: 35, fast: false,
            kind: kind, thinking: 11)
    }

    @Test func scopedTodayUsesFullLedgerAndRequestSemantics() throws {
        let start = Calendar.current.startOfDay(for: now)
        var events = [event(start.addingTimeInterval(-1))]
        events.append(contentsOf: Array(repeating: event(start), count: 14))
        events += [
            event(now, .claudeCode, .openai, .background, "gpt-b"),
            event(now, .chat, .anthropic, .request, "claude-test"), event(now.addingTimeInterval(1)),
        ]
        let stats = PetStats.today(
            events: events, scope: .vendor(.openai), enabled: Set(Client.allCases),
            threadID: "thread", now: now)
        #expect(stats.total == 15 * 120)
        #expect(stats.requests == 14)
        #expect(stats.threadTokens == 14 * 120)
        #expect(stats.latestTokens == 120)
        #expect(stats.totals.hitRate == 0.35)
        #expect(stats.models.map(\.tokens) == [1680, 120])
        #expect(stats.clients.map(\.tokens) == [1680, 120])
        #expect(stats.composition.reduce(0) { $0 + $1.tokens } == stats.total)
        #expect(!String(describing: stats).contains("private-name"))
    }

    @Test func disabledSourcesDoNotLeakThroughStaleLedger() {
        let events = [event(now), event(now, .antigravity, .anthropic), event(now, .claudeCode, .anthropic)]
        let limited = PetStats.today(
            events: events, scope: .all, enabled: [.claudeCode], threadID: "thread", now: now)
        #expect(limited.threadTokens == nil)
        #expect(limited.total == 120)
        #expect(limited.clients.map(\.id) == [Client.claudeCode.rawValue])
        let ag = PetStats.today(
            events: events, scope: .antigravity, enabled: Set(Client.allCases), threadID: nil, now: now)
        #expect(ag.clients.map(\.id) == [Client.antigravity.rawValue])
        #expect(ag.total == 120)
        let empty = PetStats.today(events: events, scope: .all, enabled: [], threadID: nil, now: now)
        #expect(empty.loaded && empty.requests == 0 && empty.latestTokens == nil)
    }

    private func report(id: String, offset: Double, used: Double, reset: Double) -> ReportedQuota {
        let window = CodexQuota.Window(
            id: "primary", usedPercent: used, minutes: 10080,
            resetsAt: now.addingTimeInterval(reset))
        let reading = CodexQuota(observedAt: now.addingTimeInterval(offset), planType: nil, windows: [window])
        return ReportedQuota(id: id, label: id, snapshot: reading, direct: true)
    }

    @Test func quotaKeepsPoolsAndRejectsExpiredInvalidAndFutureSamples() {
        var pet = PetStats()
        pet.updateAllowances(
            [
                report(id: "chatgpt", offset: -20, used: 99, reset: 1000),
                report(id: "codex", offset: -20, used: 65.25, reset: 1000),
                report(id: "shared", offset: -60, used: 90, reset: 0),
                report(id: "shared", offset: -60, used: -2, reset: 1000),
                report(id: "shared", offset: 60, used: 91, reset: 1000),
            ], now: now)
        #expect(pet.allowances.map(\.remaining) == [1, 34.75])
        #expect(pet.allowances.map(\.label) == ["每周", "每周"])
        #expect(pet.remainingPercent == 34.75)
        pet.updateAllowances([report(id: "shared", offset: -3600, used: 99, reset: 1000)], now: now)
        #expect(pet.allowances.first?.stale == true && pet.remainingPercent == nil)
        pet.updateAllowances([report(id: "codex", offset: -10, used: 100, reset: 1000)], now: now)
        #expect(pet.remainingPercent == 0)
        pet.updateAllowances([], now: now)
        #expect(pet.allowances.isEmpty && pet.remainingPercent == nil)
    }

    @Test func claudeEstimatesStayDistinctFromOfficialReadingsAndNeverTriggerCodexAlerts() {
        let start = now.addingTimeInterval(-200)
        let end = now.addingTimeInterval(1800)
        var plan = PlanStatus(plan: .pro)
        plan.officialAt = start
        plan.session = PlanWindow(start: start, end: end, share: 0.95, source: .official)
        plan.week = PlanWindow(start: start, end: end, share: 0.75, source: .manual)
        var pet = PetStats(scope: .vendor(.anthropic))
        pet.updateClaude(plan, now: now)
        #expect(pet.allowances.map(\.remaining) == [5, 25])
        #expect(pet.allowances.map(\.estimated) == [false, true])
        #expect(pet.allowances.last?.reset == nil)
        #expect(pet.remainingPercent == nil)
        plan.officialAt = now.addingTimeInterval(-3600)
        pet.updateClaude(plan, now: now)
        #expect(pet.allowances.map(\.remaining) == [25])
        plan.officialAt = now.addingTimeInterval(1)
        pet.updateClaude(plan, now: now)
        #expect(pet.allowances.map(\.remaining) == [25])
        pet.updateClaude(plan, now: end)
        #expect(pet.allowances.isEmpty)
    }

    @Test func antigravityKeepsRemainingFractionsAndAbsoluteAmountsSeparate() {
        var pet = PetStats(scope: .antigravity)
        pet.updateAllowances([report(id: "codex", offset: -20, used: 96, reset: 800)], now: now)
        let snapshot = AntigravityQuota(observed: now, buckets: [
            .init(id: "gemini-weekly", fraction: 0.125, amount: nil, reset: nil, disabled: false),
            .init(id: "disabled", fraction: 0, amount: nil, reset: nil, disabled: true),
            .init(id: "expired", fraction: 0, amount: nil, reset: now, disabled: false),
            .init(id: "absolute", fraction: nil, amount: 42, reset: nil, disabled: false),
            .init(id: "invalid", fraction: -1, amount: nil, reset: nil, disabled: false)
        ], source: .usageCommand)
        pet.updateAntigravity(snapshot, now: now)
        #expect(pet.allowances.count == 2)
        #expect(pet.allowances.first?.remaining == 12.5)
        #expect(pet.allowances.last?.remaining == nil && pet.allowances.last?.amount == "42")
        #expect(pet.remainingPercent == nil)
        pet.updateAntigravity(snapshot, now: now.addingTimeInterval(3600))
        #expect(pet.allowances.allSatisfy { $0.stale })
        pet.updateAntigravity(snapshot, now: now.addingTimeInterval(-1))
        #expect(pet.allowances.isEmpty)
    }

    @MainActor @Test func deepSeekBalancesDoNotBecomeQuotaOrSurviveVendorChanges() throws {
        let name = "local.tokenlens.pet.balance.tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        let store = UsageStore(settings: settings, demo: true)
        settings.deepSeekBalance = DeepSeekBalance(is_available: true, balance_infos: [
            .init(currency: "USD", total_balance: "1.30", granted_balance: "0", topped_up_balance: "1.30"),
            .init(currency: "CNY", total_balance: "4.70", granted_balance: "0", topped_up_balance: "4.70")
        ])
        var pet = PetStats(scope: .vendor(.deepseek))
        pet.updateProviderAllowance(from: store, now: now)
        #expect(pet.allowances.map(\.label) == ["USD", "CNY"])
        #expect(pet.allowances.compactMap(\.amount) == ["1.30", "4.70"])
        #expect(pet.allowances.allSatisfy { $0.remaining == nil })
        #expect(pet.remainingPercent == nil)
        for vendor in [Vendor.google, .other] {
            pet.updateAllowances([report(id: "codex", offset: -20, used: 99, reset: 1000)], now: now)
            pet.scope = .vendor(vendor)
            pet.updateProviderAllowance(from: store, now: now)
            #expect(pet.allowances.isEmpty && pet.remainingPercent == nil)
        }
        settings.deepSeekBalance = nil
        pet.scope = .vendor(.deepseek)
        pet.updateProviderAllowance(from: store, now: now)
        #expect(pet.allowances.isEmpty && pet.quotaMessage.contains("DeepSeek"))
    }

    @MainActor @Test func storeMatchesMenuForDifferentDateRangesAndScopes() async throws {
        let name = "local.tokenlens.pet.usage.tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = UsageStore(settings: AppSettings(defaults: defaults), demo: true)
        for (scope, range) in [
            (UsageScope.all, TimeRange.month), (.antigravity, .week), (.vendor(.openai), .today),
        ] {
            store.selectScope(scope)
            store.select(range)
            let deadline = ContinuousClock.now.advanced(by: .seconds(15))
            while store.analysisGeneration == 0 || store.appliedRevision != store.revision {
                try #require(ContinuousClock.now < deadline)
                try await Task.sleep(for: .milliseconds(10))
            }
            let stats = PetStats.read(from: store)
            #expect(stats.loaded && stats.scope == store.scope)
            #expect(stats.requests == store.scopedToday.requests)
            #expect(stats.total == store.scopedToday.total)
            #expect(stats.models.reduce(0) { $0 + $1.tokens } == stats.total)
        }
    }
}
