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

    @Test func launchFindsResumedGigabyteFileAndFollowsQuestionThroughAnswer() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "sessions/2020/01/01/resumed.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try meta().write(to: url)
        let writer = try FileHandle(forWritingTo: url)
        defer { try? writer.close() }
        // A sparse file exercises the production size boundary without allocating a GiB.
        try writer.seek(toOffset: 1 << 30)
        try writer.write(contentsOf: Data([10]) + ask("live") + output("live", #"{"accepted":true}"#, at: 3))
        let now = base.addingTimeInterval(30)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
        let feed = CodexWaitFeed(root: root.path)
        let paths = await feed.recentPaths(now: now)
        #expect(paths.count == 1)
        let open = await feed.changed(paths, cache: [:], now: now)
        #expect(open.sessions.map(\.session) == [sid] && open.sessions.first?.project == "Atlas")
        try writer.write(contentsOf: answer(0, id: "live", at: 4))
        #expect(await feed.changed(paths, cache: [:], now: now).sessions.count == 1)
        try writer.write(contentsOf: answer(1, id: "live", at: 5))
        let closed = await feed.changed(paths, cache: [:], now: now)
        #expect(closed.sessions.isEmpty && closed.spans.last?.end == base.addingTimeInterval(5))
    }

    @Test func diskCheckpointKeepsOldQuestionAcrossAppendAndRetiresItOnCompletion() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "sessions/resumed.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = try meta() + ask("old", async: false) + Data(repeating: 32, count: 2_100_000) + Data([10])
        try bytes.write(to: url)
        let index = LedgerIndex(directory: root.appending(path: "cache"))
        var file = FileParse(modified: base, size: bytes.count)
        UsageLoader.consume(bytes, into: &file, kind: .codex)
        let identity = try #require(LedgerFileIdentity(url))
        index.write(file, path: url.path, kind: .codex, identity: identity)
        let legacy = try #require(index.read(path: url.path, kind: .codex, identity: nil))
        let now = base.addingTimeInterval(30)
        let feed = CodexWaitFeed(root: root.path)
        #expect(await feed.checkpoints([url.path: legacy], now: now).sessions.count == 1)
        file.appendWitness = try #require(UsageLoader.appendWitness(url: url, through: file.offset))
        index.write(file, path: url.path, kind: .codex, identity: identity)
        #expect(index.read(path: url.path, kind: .codex, identity: identity)?.appendWitness == file.appendWitness)
        let writer = try FileHandle(forWritingTo: url)
        defer { try? writer.close() }
        try writer.seekToEnd()
        try writer.write(contentsOf: line("event_msg", ["type": "token_count"], 4))
        #expect(await feed.changed([url.path], cache: [url.path: legacy], now: now).sessions.count == 1)
        // The full scan raced an append. Its validated prefix can supply a question
        // older than the live reader's tail, even without a stable EOF identity.
        let second = CodexWaitFeed(root: root.path)
        #expect(await second.checkpoints([url.path: file], now: now).sessions.count == 1)
        try writer.write(contentsOf: line("event_msg", ["type": "task_complete", "turn_id": "t1"], 5))
        #expect(await feed.changed([url.path], cache: [url.path: legacy], now: now).sessions.isEmpty)
    }

    @Test func resumedCopyWithNewerAnswerWinsOverOlderPendingFile() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = folder.appending(path: "old.jsonl"), resumed = folder.appending(path: "new.jsonl")
        let open = try meta() + ask("prompt", async: false)
        try open.write(to: old)
        try (open + output("prompt", #"{"answers":{}}"#, at: 4)).write(to: resumed)
        let feed = CodexWaitFeed(root: root.path), now = base.addingTimeInterval(10)
        #expect(await feed.changed([old.path], cache: [:], now: now).sessions.count == 1)
        #expect(await feed.changed([resumed.path], cache: [:], now: now).sessions.isEmpty)
        #expect(await feed.changed([old.path], cache: [:], now: now).sessions.isEmpty)
    }

    @Test func oversizedUnterminatedAppendKeepsKnownWaitAndFindsNextCompleteReply() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "sessions/current.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (meta() + ask("open", async: false)).write(to: url)
        let feed = CodexWaitFeed(root: root.path), now = base.addingTimeInterval(12)
        #expect(await feed.changed([url.path], cache: [:], now: now).sessions.count == 1)
        let writer = try FileHandle(forWritingTo: url)
        defer { try? writer.close() }
        try writer.seek(toOffset: 48 * 1024 * 1024)
        try writer.write(contentsOf: Data([32]))
        #expect(await feed.changed([url.path], cache: [:], now: now).sessions.count == 1)
        let reply = try output("open", #"{"answers":{}}"#, at: 5)
        try writer.write(contentsOf: Data([10]) + reply.dropLast())
        #expect(await feed.changed([url.path], cache: [:], now: now).sessions.count == 1)
        try writer.write(contentsOf: Data([10]))
        let closed = await feed.changed([url.path], cache: [:], now: now)
        #expect(closed.sessions.isEmpty && closed.spans.last?.end == base.addingTimeInterval(5))
    }

    @Test func partialTailCannotRetireAnEarlierUnrelatedQuestion() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = folder.appending(path: "origin.jsonl"), copy = folder.appending(path: "resume.jsonl")
        try (meta() + ask("early", async: false)).write(to: first)
        let later = try ask("later", async: false, at: 4) + output("later", #"{"answers":{}}"#, at: 5)
        try (meta() + Data(repeating: 32, count: 2_100_000) + Data([10]) + later).write(to: copy)
        let now = base.addingTimeInterval(12), feed = CodexWaitFeed(root: root.path)
        let report = await feed.changed([first.path, copy.path], cache: [:], now: now)
        #expect(report.sessions.count == 1 && report.sessions.first?.since == base.addingTimeInterval(2))
        #expect(report.spans.count == 1 && report.spans.first?.signal.since == base.addingTimeInterval(4))
    }

    @Test @MainActor func overlappingWaitSourcesExposeOneSessionAndTheNewestPrompt() throws {
        let now = Date.now
        func wait(_ age: Double, validFor: Double) -> AgentSignal {
            AgentSignal(client: .codex, session: sid, project: "Atlas", phase: .waiting,
                        agents: 0, observed: now.addingTimeInterval(-age), since: now.addingTimeInterval(-age),
                        expires: now.addingTimeInterval(validFor))
        }
        let first = wait(60, validFor: 15), second = wait(10, validFor: 90)
        let monitor = ConsentMonitor()
        var callback = ConsentLedger()
        callback.sessions[first.id] = first
        monitor.replaceCodex(sessions: [second], spans: [])
        monitor.apply(callback, at: now)
        #expect(monitor.sessions.count == 1 && monitor.sessions.first?.since == first.since)
        #expect(monitor.sessions.first?.observed == second.observed)
        monitor.apply(callback, at: now.addingTimeInterval(20))
        #expect(monitor.sessions == [second])
        monitor.replaceCodex(sessions: [], spans: [])
        monitor.apply(callback, at: now.addingTimeInterval(20))
        #expect(monitor.sessions.isEmpty)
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
