import Foundation
import Testing
@testable import TokenLens

struct ProviderExecutionTests {
    @Test func claudeLinksByAncestryAndMatchesOnlyObservedToolResults() throws {
        var file = FileParse(modified: .now, size: 0)
        let base = "2026-12-11T00:00:0"
        func row(_ type: String, _ id: String, _ parent: String?, _ sec: Int, _ message: [String: Any],
                 prompt: String? = nil) throws -> Data {
            var json: [String: Any] = ["type": type, "sessionId": "session", "uuid": id,
                "message": message, "timestamp": base + String(sec) + "Z"]
            json["parentUuid"] = parent
            json["promptId"] = prompt
            return try JSONSerialization.data(withJSONObject: json) + Data([10])
        }
        let response: [String: Any] = ["id": "response", "model": "claude-sonnet-4-6",
            "usage": ["input_tokens": 500, "output_tokens": 40], "stop_reason": "tool_use",
            "content": [["type": "tool_use", "id": "a", "name": "Bash"], ["type": "tool_use", "id": "b", "name": "Read"]]]
        let input = try row("user", "u", nil, 0, ["content": "Example"], prompt: "p")
        let attachment = try row("attachment", "metadata", "u", 0, [:])
        ClaudeParser.parse(input + attachment + (try row("assistant", "a1", "metadata", 1, response)), into: &file)
        ClaudeParser.parse(try row("user", "u2", "a1", 2, ["content": [["type": "tool_result", "tool_use_id": "a", "is_error": true]]]), into: &file)
        var final = response
        final["id"] = "response-2"; final["stop_reason"] = "end_turn"; final["content"] = []
        ClaudeParser.parse(try row("assistant", "a2", "u2", 3, final), into: &file)
        // A second branch has no known user prompt; never attach it by file order.
        final["id"] = "orphan"
        ClaudeParser.parse(try row("assistant", "a3", "unknown", 4, final), into: &file)
        #expect(file.events.count == 3)
        #expect(file.events[2].event.turnID == nil)
        let turn = try #require(file.execution.turns.values.first)
        #expect(file.execution.turns.count == 1 && turn.durationMs == 3000)
        #expect(file.execution.activities.values.map(\.status).sorted() == ["failed", "requested"])
        #expect(file.execution.activities.values.allSatisfy { $0.durationMs == nil })
        let snap = ExecutionSnapshot.build(ledger: file.execution, events: file.events.map(\.event),
            costs: [], interval: DateInterval(start: .distantPast, end: .distantFuture), vendor: .anthropic)
        #expect(snap.tools.map(\.kind) == [.command])
        #expect(snap.coverage.linkedResponses == 2 && snap.coverage.responses == 3)
        ClaudeParser.parse(try row("user", "sibling", nil, 6, ["content": "Retry"], prompt: "p"), into: &file)
        let branched = try #require(file.execution.turns[turn.id])
        #expect(branched.status == "branched" && branched.endedAt == nil && branched.durationMs == nil)
    }

    @Test func clientScopeExcludesOtherToolsAndHiddenLedgerCharges() {
        let now = Date.now
        var ledger = ExecutionLedger()
        ledger.threads["g"] = ExecutionThread(id: "g", client: .antigravity)
        ledger.threads["c"] = ExecutionThread(id: "c")
        ledger.turns["gt"] = ExecutionTurnRecord(id: "gt", threadID: "g", observedAt: now, model: "gemini-4-hydrogen")
        ledger.turns["ct"] = ExecutionTurnRecord(id: "ct", threadID: "c", observedAt: now, model: "gpt-test")
        func event(_ source: Client, _ thread: String, _ turn: String, _ kind: EventKind) -> UsageEvent {
            var e = UsageEvent(date: now, sessionId: thread, project: "Fixture", model: "gpt-test", vendor: .openai,
                client: source, input: 100, output: 30, write5m: 0, write1h: 0, cacheRead: 0, fast: false)
            e.recordID = source.rawValue + kind.rawValue; e.turnID = turn; e.kind = kind
            return e
        }
        let events = [event(.antigravity, "g", "gt", .request), event(.codex, "c", "ct", .request),
                      event(.antigravity, "g", "gt", .background)]
        let snapshot = ExecutionSnapshot.build(ledger: ledger, events: events, costs: [],
            interval: DateInterval(start: .distantPast, end: .distantFuture), vendor: nil, client: .antigravity)
        #expect(snapshot.turns.map(\.id) == ["gt"])
        #expect(snapshot.turns.first?.totals.total == 130)
        #expect(snapshot.coverage.responses == 1)
    }
}
