import Foundation
import Testing
@testable import TokenLens

struct AntigravityPaceTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func observation(_ minute: Int, _ remaining: Double, key: String? = "a",
                             id: String = "gemini-weekly", resetAfter: TimeInterval = 86_400) -> AntigravityQuota {
        let bucket = AntigravityQuota.Bucket(id: id, fraction: remaining / 100, amount: nil,
                                             reset: start.addingTimeInterval(resetAfter), disabled: false)
        return AntigravityQuota(observed: start.addingTimeInterval(Double(minute * 60)), buckets: [bucket],
                                source: .statusLine, accountKey: key)
    }

    private var baseline: [AntigravityQuota] { (0...3).map { observation($0, 90 - Double($0)) } }

    @Test func samePoolPredictsOnlyDuringVerifiedActivity() throws {
        let rows = baseline, last = try #require(rows.last)
        let fit = try #require(AntigravityPace.fit(rows, bucket: last.buckets[0]))
        #expect(fit.checks == 2 && fit.meanError < 0.0001)
        #expect(abs(fit.pointsPerHour - 60) < 0.0001)
        #expect(fit.projection(at: last.observed) == .exhausts(start.addingTimeInterval(5400)))
        #expect(fit.projection(at: last.observed.addingTimeInterval(60)) == nil)
        #expect(fit.projection(at: fit.reset) == nil)
        #expect(fit.projection(at: start) == nil)
        let unchanged = observation(4, 87)
        #expect(AntigravityPace.fit(rows + [unchanged], bucket: unchanged.buckets[0])?.projection(at: unchanged.observed) == nil)
    }

    @Test func rejectsUnknownLoginRecoveryOutliersAndWindowChanges() {
        let rows = baseline
        for sample in [observation(4, 86, key: "b"), observation(4, 86, key: nil),
                       observation(4, 97), observation(4, 86, id: "3p-weekly"),
                       observation(4, 86, resetAfter: 88_000), observation(4, 86, resetAfter: 10),
                       observation(29, 86), observation(4, 0)] {
            #expect(AntigravityPace.fit(rows + [sample], bucket: sample.buckets[0]) == nil)
        }
        let noisy = [observation(0, 95), observation(1, 72), observation(2, 71), observation(3, 70)]
        #expect(AntigravityPace.fit(noisy, bucket: noisy[3].buckets[0]) == nil)
        let after = observation(5, 84)
        #expect(AntigravityPace.fit(rows + [observation(4, 85, key: "b"), after], bucket: after.buckets[0]) == nil)
        let changed = observation(4, 86, resetAfter: 86_401)
        #expect(AntigravityPace.fit(rows + [changed], bucket: changed.buckets[0]) != nil)
    }

    @Test func accountIsolationDoesNotPersistContactOrWorkspace() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func sample(_ email: String, _ minute: Int) throws -> AntigravityQuota {
            let data = Data(#"{"product":"antigravity","email":"\#(email)","cwd":"private-path","plan_tier":"Google AI Pro","quota":{"gemini-weekly":{"remaining_fraction":0.9513}}}"#.utf8)
            let parsed = try AntigravityQuota.parse(data, at: start.addingTimeInterval(Double(minute * 60)))
            return try #require(parsed)
        }
        let one = try sample("user@example.invalid", 0), two = try sample("next@example.invalid", 1)
        let repeated = try sample("USER@example.invalid", 2)
        #expect(one.tier == "Google AI Pro" && one.accountKey != nil && one.accountKey == repeated.accountKey)
        #expect(one.accountKey != two.accountKey)
        try AntigravityQuota.save(one, root: root.path)
        try AntigravityQuota.save(two, root: root.path)
        #expect(AntigravityQuota.load(root: root.path) == two)
        let encoded = String(decoding: try JSONEncoder().encode(one), as: UTF8.self)
        #expect(!encoded.contains("example.invalid") && !encoded.contains("private-path"))
        #expect(one.historyReadings().percentages.first?.account == one.accountKey)
        try AntigravityQuota.invalidate(.authentication, root: root.path, at: repeated.observed)
        let history = CLIQuotaJournal.read(AntigravityQuota.self, beside: AntigravityQuota.file(root: root.path),
                                           in: DateInterval(start: start, duration: 3600))
        #expect(history.count == 3 && history.last?.buckets.isEmpty == true)
    }

    @Test func delayedCommandCannotReplaceNewerLoginOrClearLogout() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let newer = observation(1, 91, key: "b")
        let response = AntigravityQuota(observed: start.addingTimeInterval(180), buckets: baseline[0].buckets,
                                       source: .usageCommand)
        try AntigravityQuota.save(newer, root: root.path)
        try AntigravityQuota.save(response, root: root.path, requestedAt: start)
        #expect(AntigravityQuota.load(root: root.path) == newer)
        try AntigravityQuota.invalidate(.authentication, root: root.path, at: start.addingTimeInterval(120))
        try AntigravityQuota.save(response, root: root.path, requestedAt: start)
        #expect(AntigravityQuota.load(root: root.path) == nil)
        try AntigravityQuota.save(response, root: root.path, requestedAt: start.addingTimeInterval(160))
        #expect(AntigravityQuota.load(root: root.path) == response)
    }

    @Test func cliEstimateIsInclusiveAndRemainsSessionMetadata() throws {
        let data = Data(#"{"session_id":"s","agent_state":"working","artifact_count":2,"cycle_mode":"plan","cost":{"total_usd":0.4213,"subagent_usd":0.07,"estimated":false}}"#.utf8)
        let signal = try #require(AgentSignal.decode(data, client: .antigravity, now: start))
        let state = try #require(signal.antigravity)
        #expect(state.artifacts == 2 && state.cycleMode == "plan")
        #expect(state.listPriceUSD == 0.4213 && state.subagentUSD == 0.07)
        #expect(state.detail.contains("标价估算") && state.detail.contains("含子代理"))
        let mismatched = try #require(AntigravitySessionState(["cost": ["total_usd": 1, "subagent_usd": 2]]))
        #expect(mismatched.listPriceUSD == 1 && mismatched.subagentUSD == nil)
        #expect(AntigravitySessionState(["cycle_mode": "private", "artifact_count": true, "cost": ["total_usd": -1]]) == nil)
    }

    @Test func queuedMessagesAreNotApprovalsAndBackgroundWorkRemainsVisible() throws {
        let data = Data(#"{"product":"antigravity","session_id":"s","pending_input_count":1,"agent_state":"idle","task_count":2,"context_window":{"used_percentage":35.6,"context_window_size":1000000},"model":{"id":"Gemini 4","effort":"high"}}"#.utf8)
        let signal = try #require(AgentSignal.decode(data, client: .antigravity, now: start))
        #expect(signal.phase == .working && signal.antigravity?.tasks == 2 && signal.antigravity?.queued == 1)
        #expect(signal.antigravity?.contextPercent == 36 && signal.antigravity?.effort == "high")
        #expect(UsageScope.antigravity.includesSession(signal) && UsageScope.all.includesSession(signal))
        #expect(!UsageScope.vendor(.openai).includesSession(signal))
        let idle = Data(#"{"session_id":"s","agent_state":"idle","pending_input_count":2,"task_count":true,"context_window":{"used_percentage":0,"context_window_size":0}}"#.utf8)
        let finished = try #require(AgentSignal.decode(idle, client: .antigravity, now: start.addingTimeInterval(1)))
        #expect(finished.phase == .idle && finished.antigravity?.contextPercent == nil)
    }
}
