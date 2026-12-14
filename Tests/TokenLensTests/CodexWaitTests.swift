import Foundation
import Testing
@testable import TokenLens

struct CodexWaitTests {
    let sid = "32fec9fc-f9d3-42c3-8138-f9c271b30fb0"
    let base = Date(timeIntervalSince1970: 1_800_000_000)

    func line(_ type: String, _ payload: [String: Any], _ second: Int) throws -> Data {
        let date = base.addingTimeInterval(Double(second))
        return try JSONSerialization.data(withJSONObject: ["type": type, "timestamp": ISO8601DateFormatter().string(from: date),
                                                           "payload": payload], options: [.sortedKeys]) + Data([10])
    }
    func meta() throws -> Data {
        try line("session_meta", ["id": sid, "cwd": "/private/secret/Atlas"], 0)
            + line("event_msg", ["type": "task_started", "turn_id": "t1"], 1)
    }
    func ask(_ id: String, async: Bool = true, at second: Int = 2) throws -> Data {
        try line("response_item", ["type": "function_call", "name": async ? "request_user_input_async" : "request_user_input",
                                  "call_id": id, "arguments": #"{"questions":[{"title":"SECRET1"},{"title":"SECRET2"}]}"#], second)
    }
    func answer(_ index: Int, id: String, role: String = "user", at second: Int) throws -> Data {
        let key = String(decoding: try JSONSerialization.data(withJSONObject: ["request_user_input_async",id,index]), as: UTF8.self)
        let body = String(decoding: try JSONSerialization.data(withJSONObject: [["questionItemId": key, "answer": "PRIVATE"]]), as: UTF8.self)
        return try line("response_item", ["type": "message", "role": role, "content": [["type":"input_text", "text":
            "<send_user_message_question_reply>\n" + body + "\n</send_user_message_question_reply>"]]], second)
    }
    func output(_ id: String, _ text: String, at second: Int) throws -> Data {
        try line("response_item", ["type":"function_call_output","call_id":id,"output":text], second)
    }

    @Test func asyncDeliveryWaitsForEveryCorrelatedAnswerAndSurvivesNormalTurnEnd() throws {
        var f = FileParse(modified: base, size: 0)
        let bytes = try meta() + ask("a") + ask("b", async: false, at: 3)
            + output("a", #"{"accepted":true}"#, at: 4) + output("b", #"{"answers":{}}"#, at: 5)
            + answer(0, id: "a", at: 6) + answer(1, id: "a", role: "assistant", at: 7)
            + line("event_msg", ["type":"task_complete","turn_id":"t1"], 8)
        UsageLoader.consume(bytes, into: &f, kind: .codex)
        let waits = try #require(f.codex?.waits)
        #expect(waits.pending["a"]?.unanswered == [1] && waits.pending.count == 1)
        #expect(waits.signal(session: sid, project: "Atlas", at: base.addingTimeInterval(7200))?.phase == .waiting)
        #expect(waits.signal(session: sid, project: "Atlas", at: base.addingTimeInterval(90000)) == nil)
        let stored = String(decoding: try JSONEncoder().encode(waits), as: UTF8.self)
        #expect(!stored.contains("SECRET") && !stored.contains("PRIVATE"))
        UsageLoader.consume(try answer(1, id: "other", at: 9) + answer(1, id: "a", at: 10), into: &f, kind: .codex)
        #expect(f.codex?.waits?.pending.count == 0 && f.codex?.waits?.spans.last?.end == base.addingTimeInterval(10))
    }

    @Test func normalTextOrShellEscalationIsNotAWaitAndAbortingRetiresTheRightTurn() throws {
        var f = FileParse(modified: base, size: 0)
        let bytes = try meta() + line("response_item", ["type":"message", "role":"assistant", "content":[["text":"request_user_input_async exec_approval_request 你觉得呢？"]]], 2)
            + line("response_item", ["type": "function_call", "name":"exec_command", "call_id":"command","arguments":"request_user_input require_escalated"], 3)
        UsageLoader.consume(bytes, into: &f, kind: .codex)
        #expect(f.codex?.waits?.pending.isEmpty == true)
        UsageLoader.consume(try ask("a", at: 4) + line("event_msg", ["type":"turn_aborted","turn_id":"other"], 5), into: &f, kind: .codex)
        #expect(f.codex?.waits?.pending.count == 1)
        UsageLoader.consume(try line("event_msg", ["type":"turn_aborted","turn_id":"t1"], 6), into: &f, kind: .codex)
        #expect(f.codex?.waits?.pending.isEmpty == true)
        UsageLoader.consume(try ask("b", at: 7) + output("b", #"{"accepted":false}"#, at: 8)
            + ask("c", at: 9) + output("c", "Synthetic delivery failure: unknown tool", at: 10),
            into: &f, kind: .codex)
        #expect(f.codex?.waits?.pending.isEmpty == true)
    }

    @Test func appendSplitRestartAndRootIsolation() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appending(path: "root")
        let path = root.appending(path: "sessions/s.jsonl")
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = try meta() + ask("a", async: false)
        try bytes.dropLast().write(to: path)
        let feed = CodexWaitFeed(root: root.path)
        let now = base.addingTimeInterval(30)
        #expect(await feed.changed([path.path], cache: [:], now: now).sessions.isEmpty)
        let fd = try FileHandle(forWritingTo: path)
        try fd.seekToEnd(); try fd.write(contentsOf: Data([10]))
        let physical = try #require(realpath(path.path, nil))
        let resolved = String(cString: physical)
        free(physical)
        let next = await feed.changed([resolved], cache: [:], now: now)
        #expect(next.sessions.map(\.session) == [sid])
        #expect(next.sessions.first?.project == "Atlas")
        var checkpoint = FileParse(modified: base, size: bytes.count)
        UsageLoader.consume(bytes, into: &checkpoint, kind: .codex)
        checkpoint.indexIdentity = LedgerFileIdentity(path)
        checkpoint.appendWitness = UsageLoader.appendWitness(url: path, through: bytes.count)
        let cold = CodexWaitFeed(root: root.path), other = CodexWaitFeed(root: dir.appending(path: "other").path)
        #expect(await cold.checkpoints([path.path: checkpoint], now: now).sessions.count == 1)
        #expect(await other.changed([path.path], cache: [:], now: now).sessions.isEmpty)
        try fd.write(contentsOf: output("a", #"{"answers":{}}"#, at: 3))
        try fd.close()
        #expect(await cold.changed([path.path], cache: [path.path: checkpoint], now: now).sessions.isEmpty)
    }

    @Test @MainActor func storeFeedsDashboardAndMenuFromAppendWithoutWaitingForUsageReload() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appending(path: "sessions/current.jsonl")
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let suite = "local.tokenlens.wait.integration." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.codexEnabled = true
        let store = UsageStore(settings: settings, demo: true)
        store.codexWaitRoot = root.path
        store.codexWaitFeed = CodexWaitFeed(root: root.path)
        let at = Int(Date.now.timeIntervalSince(base)) - 3
        try (line("session_meta", ["id": sid, "cwd": "/synthetic/Atlas"], at)
            + ask("a", at: at + 1)).write(to: path)
        func expectWait(_ expected: Bool) async throws {
            let limit = ContinuousClock.now.advanced(by: .seconds(6))
            while store.waitingAgents.contains(where: { $0.session == sid }) != expected {
                try #require(ContinuousClock.now < limit)
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        store.updateCodexWaitFiles([path.path])
        try await expectWait(true)
        #expect(store.waitingAgents.first(where: { $0.session == sid })?.destination.ledgerID == sid)
        let fd = try FileHandle(forWritingTo: path)
        try fd.seekToEnd(); try fd.write(contentsOf: answer(0, id: "a", at: at+2) + answer(1, id: "a", at: at+3)); try fd.close()
        store.updateCodexWaitFiles([path.path])
        try await expectWait(false)
    }

    @Test func hookOnlyClearsMatchingPermissionAndPreservesConfiguration() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let hook = CodexPermissionHook(root: dir.path, directory: dir.appending(path: "signal"), executable: "/test/App")
        let cfg = dir.appending(path: "hooks.json")
        let original: [String:Any] = ["description":"keep", "hooks":["Stop":[["hooks":[["type":"command","command":"true"]]]]]]
        try JSONSerialization.data(withJSONObject: original).write(to: cfg)
        try hook.setEnabled(true); try hook.setEnabled(true)
        #expect(try hook.installed())
        func payload(_ phase: String, _ tool: String) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["hook_event_name":phase,"session_id":sid,"turn_id":"synthetic","tool_name":"Bash",
                "tool_input":["command": tool], "cwd":"/private/work/Atlas"])
        }
        try hook.receive(payload("PermissionRequest","SECRET ONE"), now:base)
        try hook.receive(payload("PermissionRequest","SECRET TWO"), now:base.addingTimeInterval(1))
        try hook.receive(payload("PostToolUse","unrelated"), now:base.addingTimeInterval(2))
        #expect(try hook.read().count == 2)
        try hook.receive(payload("PostToolUse","SECRET TWO"), now:base.addingTimeInterval(3))
        let entries = try hook.read()
        #expect(entries.count == 1 && entries[0].signal.project == "Atlas")
        #expect(!String(decoding: try JSONEncoder().encode(entries), as: UTF8.self).contains("SECRET"))
        try hook.receive(payload("Interrupt",""), now:base.addingTimeInterval(4))
        #expect(try hook.read().isEmpty)
        try hook.setEnabled(false)
        #expect(try NSDictionary(dictionary: ClaudeUserSettings.read(cfg)).isEqual(to:original))
    }
}
