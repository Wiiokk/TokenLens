import Foundation
import Testing
@testable import TokenLens

struct LiveTaskTests {
    let base = Date(timeIntervalSince1970: 1_700_000_000)

    private func signal(_ sid: String, _ project: String = "Demo", client: Client = .codex,
                        phase: AgentSignal.Phase = .working) -> AgentSignal {
        AgentSignal(client: client, session: sid, project: project, phase: phase,
                    agents: 0, observed: base, since: base)
    }

    private func event(_ tid: String, _ sid: String, client: Client = .codex) -> UsageEvent {
        UsageEvent(turnID: tid, date: base, sessionId: sid, project: "Demo", model: "model",
                   vendor: .openai, client: client, input: 20, output: 5, write5m: 0, write1h: 0,
                   cacheRead: 10, fast: false)
    }

    @Test func latestTurnHasOnlyDirectChargesAndNeverRevivesACompletedOne() throws {
        let current = ExecutionTurnRecord(id: "now", threadID: "root", startedAt: base, observedAt: base,
                                          effort: "high", requestedSpeed: "fast")
        let old = ExecutionTurnRecord(id: "old", threadID: "root", startedAt: base.addingTimeInterval(-60),
                                      observedAt: base.addingTimeInterval(1))
        var ledger = ExecutionLedger(turns: ["now": current, "old": old])
        var last = event("now", "root")
        last.mode.speed = "standard"
        let events = [event("old", "root"), event("now", "child"), event("now", "root", client: .harness), last]
        func project() -> LiveTaskRow? {
            LiveTaskProjection.build(signals: [signal("root")], ledger: ledger, events: events,
                costs: [.complete(5), .complete(6), .complete(4), .partial(2)], now: base).first?.rows.first
        }
        let row = try #require(project())
        #expect(row.totals.total == 35)
        #expect(row.totals.requests == 1)
        #expect(row.totals.cost == 2)
        #expect(row.totals.amount.partialRecords == 1)
        #expect(row.mode.speed == "standard")
        #expect(row.mode.requestedSpeed == "fast")
        #expect(row.mode.effort == "high")
        ledger.turns["now"]?.endedAt = base
        #expect(project()?.turn == nil)
        #expect(project()?.totals.requests == 0)
    }

    @Test func sessionFamiliesKeepWaitingProjectsFirstAndRejectInvalidSignals() throws {
        let signals = [signal("child", "Work", phase: .waiting), signal("main", "Work"),
                       signal("other", "A"), signal("idle", phase: .idle)]
        let ledger = ExecutionLedger(threads: [
            "child": .init(id: "child", parentID: "main"), "main": .init(id: "main", forkParentID: "other")
        ])
        let groups = LiveTaskProjection.build(signals: signals, ledger: ledger, events: [], costs: [], now: base)
        #expect(groups.map(\.id) == ["Work", "A"])
        let group = try #require(groups.first)
        #expect(group.rows.map(\.thread) == ["main", "child"])
        #expect(group.rows[0].parentID == nil)
        #expect(group.rows[1].nested)
        #expect(group.waiting == 1)
        let expired = LiveTaskProjection.build(signals: signals, ledger: ledger, events: [], costs: [],
                                                now: base.addingTimeInterval(ConsentLedger.freshness + 1))
        #expect(expired.isEmpty)
    }

    @Test func codexUpdatesPlansAndFileCountsWithoutRetainingContent() throws {
        var file = FileParse(modified: base, size: 0)
        func add(_ type: String, _ payload: [String: Any]) throws {
            let line = try JSONSerialization.data(withJSONObject: [
                "timestamp": ISO8601DateFormatter().string(from: base), "type": type, "payload": payload
            ]) + Data([10])
            CodexParser.parse(line, into: &file)
        }
        try add("session_meta", ["id": "root", "source": ["subagent": ["thread_spawn": ["parent_thread_id": "origin"]]]])
        try add("event_msg", ["type": "task_started", "turn_id": "turn"])
        let before = file.execution.fingerprint
        try add("response_item", ["type": "function_call", "name": "update_plan",
            "arguments": #"{"plan":[{"step":"PRIVATE_task","status":"completed"},{"status":"in_progress"}]}"#])
        #expect(before != file.execution.fingerprint)
        try add("event_msg", ["type": "item_completed", "turn_id": "turn",
            "item": ["type": "FileChange", "id": "edit", "changes": [["path": "PRIVATE_filename"]]]])
        try add("event_msg", ["type": "item_completed", "turn_id": "turn",
            "item": ["type": "CommandExecution", "id": "bad", "exit_code": 1]])
        try add("event_msg", ["type": "stream_error", "will_retry": true, "message": "PRIVATE_error"])
        let encoded = try JSONEncoder().encode(file.execution)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("PRIVATE_"))
        let ledger = try JSONDecoder().decode(ExecutionLedger.self, from: encoded)
        let groups = LiveTaskProjection.build(signals: [signal("root")], ledger: ledger, events: [], costs: [], now: base)
        let row = try #require(groups.first?.rows.first)
        #expect(row.turn?.plan?.completed == 1)
        #expect(row.turn?.plan?.total == 2)
        #expect(row.parentID == "origin")
        #expect(row.files == 1)
        #expect(row.retries == 1)
        #expect(row.failures == 1)
    }

    @Test func claudeTodosUseOnlyStructuredStatuses() throws {
        var parser = ClaudeExecution(), ledger = ExecutionLedger()
        _ = parser.observe(["type": "user", "uuid": "prompt", "promptId": "p", "message": [:]],
                           session: "c", at: base, ledger: &ledger)
        let block: [String: Any] = ["type": "tool_use", "name": "TodoWrite", "id": "activity",
            "input": ["todos": [["content": "PRIVATE_text", "status": "pending"]]]]
        _ = parser.observe(["type": "assistant", "uuid": "response", "parentUuid": "prompt",
                            "message": ["content": [block]]], session: "c", at: base, ledger: &ledger)
        #expect(ledger.turns.values.first?.plan?.total == 1)
        #expect(ledger.turns.values.first?.plan?.completed == 0)
        #expect(ExecutionPlanProgress([["status": "unclear"]], at: base) == nil)
        let encoded = try JSONEncoder().encode(ledger)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("PRIVATE_"))
    }

    @Test func antigravityUsesNamespacedLedgerKeyAndIgnoresOtherClients() throws {
        let active = signal("conversation", client: .antigravity)
        let sid = active.destination.ledgerID
        let ledger = ExecutionLedger(turns: ["turn": .init(id: "turn", threadID: sid, observedAt: base)],
                                      threads: [sid: .init(id: sid, client: .antigravity)])
        let charges = [event("turn", sid), event("turn", sid, client: .antigravity)]
        let groups = LiveTaskProjection.build(signals: [active], ledger: ledger, events: charges, costs: [], now: base)
        let row = try #require(groups.first?.rows.first)
        #expect(row.totals.requests == 1)
        #expect(row.totals.unpriced == 1)
    }

    @Test func currentReceiptsRespectCatalogDisambiguationAndExplicitOwnership() throws {
        var ledger = ExecutionLedger()
        var events: [UsageEvent] = []
        for sid in ["a", "b"] {
            let turn = sid + "-turn"
            ledger.turns[turn] = .init(id: turn, threadID: sid, ownerIsExplicit: true, observedAt: base)
            var row = event(turn, "shared")
            row.sourceProjectID = sid
            row.project = "Demo · " + sid
            events.append(row)
        }
        let projects = LiveTaskProjection.build(signals: [signal("a"), signal("b")], ledger: ledger,
                                                 events: events, costs: [.complete(1), .complete(2)], now: base)
        #expect(projects.map(\.id) == ["Demo · a", "Demo · b"])
        #expect(projects.flatMap(\.rows).map { $0.totals.cost } == [1, 2])
    }

    @Test func heartbeatsKeepActiveDetailsAndNeverRetainEndedOrRestartedTurns() throws {
        let first = signal("a"), second = signal("b")
        let t = base.addingTimeInterval(3)
        let heartbeat = AgentSignal(client: .codex, session: "a", project: "Demo",
                                    phase: .working, agents: 3, observed: t, since: base)
        let key = LiveTaskProjection.Revision([first, second])
        #expect(key == LiveTaskProjection.Revision([second, heartbeat]))
        let ledger = ExecutionLedger(turns: ["a1": .init(id: "a1", threadID: "a", observedAt: base)])
        let old = LiveTaskProjection.build(signals: [first, second], ledger: ledger,
                                            events: [event("a1", "a")], costs: [.complete(2)], now: base)
        let next = LiveTaskProjection.current(signals: [signal("c", "Other"), heartbeat], reusing: old, now: t)
        let rows = next.flatMap(\.rows)
        #expect(rows.map(\.signal.session) == ["a", "c"])
        #expect(rows.first?.totals.cost == 2)
        #expect(rows.first?.signal.agents == 3)
        #expect(rows.last?.turn == nil)
        var restarted = heartbeat
        restarted.since = t
        #expect(key != LiveTaskProjection.Revision([second, restarted]))
        let waiting = signal("a", phase: .waiting)
        #expect(key != LiveTaskProjection.Revision([second, waiting]))
        for fresh in [restarted, waiting, signal("a", "Elsewhere")] {
            let updated = LiveTaskProjection.current(signals: [fresh], reusing: old, now: t)
            let row = try #require(updated.first?.rows.first)
            #expect(row.signal == fresh)
            #expect(row.totals.requests == 0)
            #expect(row.turn == nil)
        }
        #expect(LiveTaskProjection.current(signals: [heartbeat], reusing: next, now: heartbeat.validThrough).isEmpty)
    }
}
