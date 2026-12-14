import Foundation
import Testing
@testable import TokenLens

struct CostStoryTests {
    private let now = Date(timeIntervalSince1970: 1_795_000_000)
    private func rule(_ key: String, input: Double = 1) -> PriceRule {
        PriceRule(pattern: key, vendor: .openai, input: input, output: 2, cacheRead: 0)
    }
    private func event(_ time: Date, _ model: String, project: String, input: Int = 1_000_000, client: Client = .codex) -> UsageEvent {
        UsageEvent(date: time, sessionId: "session", project: project, model: model, vendor: .openai,
                   client: client, input: input, output: 0, write5m: 0, write1h: 0, cacheRead: 0, fast: false)
    }

    @Test func waterfallReconcilesTopOtherFeesAndOverlappingRows() throws {
        let a = DateInterval(start: now, duration: 20)
        let b = DateInterval(start: now.addingTimeInterval(10), duration: 15)
        let rules = [PriceRule(pattern: "claude-cost-test", vendor: .anthropic, input: 1, output: 2, cacheRead: 0.5)]
        let book = PriceBook(rules: rules, usdToCny: 7, display: .cny)
        var events = (0..<9).map { i in
            event(now, "claude-cost-test", project: "project-" + String(i), input: (i+1)*10_000)
        }
        var shared = event(now.addingTimeInterval(12), "claude-cost-test", project: "project-2")
        shared.searches = 12
        shared.recordID = "shared"
        shared.thinking = 120
        let unknown = event(now.addingTimeInterval(22), "missing", project: "unpriced")
        let excluded = event(now.addingTimeInterval(25), "claude-cost-test", project: "outside")
        events += [shared, unknown, excluded]
        let result = PeriodComparison.build(events: events, vendor: nil, first: a, second: b, book: book)
        let steps = WaterfallStep.make(result, expanded: false)
        #expect(steps.count == 9)
        #expect(steps[7].id == .others)
        #expect(steps[7].projects.count == 4)
        #expect(result.records.count == 11)
        #expect(result.records.filter { $0.inA && $0.inB }.map(\.id) == ["shared"])
        #expect(result.first.totals.unpriced == 0 && result.second.totals.unpriced == 1)
        #expect(abs(steps.dropFirst().dropLast().reduce(0) { $0 + $1.delta } - (result.second.totals.cost-result.first.totals.cost)) < 0.00000001)
        let charges = try #require(result.first.charges["project-2"])
        #expect(abs(charges.parts.values.reduce(0,+) - charges.coverage.value) < 0.000000001)
        #expect(abs((charges.parts[.search] ?? 0)-0.84) < 0.00000001)
        #expect(WaterfallStep.make(result, expanded: true).count == 12)
    }

    @Test func observationCapturesRevisionsAndDirectionsWithoutIdentityNoise() {
        let initial = [rule("seen"), rule("removed"), rule("cheaper", input: 2), rule("tier")]
        let baseline = OfficialSchedule.updating([], with: initial, at: now)
        var identical = initial.reversed().map { r in var v = r; v.id = UUID(); v.note = "updated prose"; return v }
        #expect(OfficialSchedule.updating(baseline, with: identical, at: now).count == 1)
        identical.removeAll { $0.key == "removed" }
        identical[0].longThreshold = 100_000
        identical[0].longInput = 2
        identical[1].input = 1
        identical[2].input = 2
        identical.append(rule("added"))
        let changes = QuoteChange.compare(initial, identical)
        #expect(changes.map(\.kind) == [.added, .reduced, .removed, .raised, .revised])
        #expect(OfficialSchedule.updating(baseline, with: identical, at: now).count == 2)
    }

    @Test func officialComparisonUsesSameMeasuredRequestsAndExactCoverage() {
        let at = now.addingTimeInterval(-60)
        let old = OfficialSchedule(observed: at, rules: [rule("gpt-6.1-sol"), rule("old"), rule("free", input: 0)])
        var costly = rule("gpt-6.1-sol", input: 2)
        costly.longThreshold = 999_999
        costly.longInput = 3
        let new = OfficialSchedule(observed: now, rules: [costly, rule("new"), rule("free", input: 0)])
        let local = PriceBook(rules: [rule("gpt-6.1-sol", input: 100)], usdToCny: 7, display: .cny)
        let ids = ["gpt-6.1-sol", "old", "new", "free", "unknown"]
        var events = ids.map { event(at, $0, project: "one") }
        var hidden = events[0]; hidden.kind = .background
        var wrongProvider = events[0]; wrongProvider.vendor = .other
        let estimate = event(at, ids[0], project: "one", client: .chat)
        events += [hidden, wrongProvider, estimate, event(now, ids[0], project: "outside")]
        let result = OfficialImpact.build(events: events, old: old, new: new, local: local, now: now)
        #expect(result.measured == 5 && result.comparable == 2 && result.manual == 1)
        #expect(result.previous == 7 && result.current == 21)
        #expect(result.onlyPrevious == 1 && result.onlyCurrent == 1 && result.neither == 1)
    }

    @MainActor @Test func upgradesExistingQuoteCacheAndPersistsChangedSchedulesOnly() async throws {
        let domain = "test.tokenlens.history." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        struct Legacy: Encodable { let checkedAt: Date; let rules: [PriceRule] }
        defaults.set(try JSONEncoder().encode(Legacy(checkedAt: now, rules: [rule("gpt-plain")])), forKey: "officialOpenAIPricing")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.officialHistory.map(\.observed) == [now])
        await settings.refreshOnlinePrices { [rule("gpt-plain")] }
        #expect(settings.officialHistory.count == 1)
        await settings.refreshOnlinePrices { [rule("gpt-plain", input: 5)] }
        await settings.refreshOnlinePrices { [] }
        let restored = AppSettings(defaults: defaults)
        #expect(restored.officialHistory.count == 2)
        #expect(restored.officialHistory.last?.rules.first?.input == 5)
    }
}
