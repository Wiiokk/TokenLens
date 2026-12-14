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

    private func freeQuestion(_ id: String, options: [String] = [], at second: Int = 2) throws -> Data {
        let args = try JSONSerialization.data(withJSONObject: ["questions": [["question": "Synthetic prompt", "options": options]]])
        return try line("response_item", ["type": "function_call", "name": "request_user_input_async",
                                          "call_id": id, "arguments": String(decoding: args, as: UTF8.self)], second)
    }

    private func userItem(_ content: [[String: Any]], thread: String? = nil, turn: String = "t1", at second: Int) throws -> Data {
        try line("event_msg", ["type": "item_completed", "thread_id": thread ?? sid, "turn_id": turn,
                               "item": ["type": "UserMessage", "content": content]], second)
    }

    @Test func deliveredFreeQuestionYieldsToSameTurnTextOrImageWithoutInventingADuration() throws {
        for content in [[["type": "text", "text": "  Yes please  "]], [["type": "local_image", "path": "/synthetic/private.png"]]] {
            var full = FileParse(modified: base, size: 0)
            var tail = CodexState()
            func both(_ bytes: Data, waiting: Bool) {
                UsageLoader.consume(bytes, into: &full, kind: .codex)
                CodexWaitState.scan(bytes, state: &tail)
                for state in [full.codex, tail] {
                    let waits = state?.waits
                    #expect((waits?.signal(session: sid, project: "Atlas", at: base.addingTimeInterval(30)) != nil) == waiting)
                    #expect(waits?.spans.isEmpty == true)
                }
            }
            try both(meta() + freeQuestion("one") + userItem(content, at: 3), waiting: true)
            try both(output("one", #"{"accepted":true}"#, at: 4) + userItem(content, thread: "other", at: 5)
                + userItem(content, turn: "different", at: 6), waiting: true)
            try both(userItem([["type": "text", "text": "   "]], at: 7)
                + userItem([["type": "text", "text": "<environment_context>...</environment_context>"]], at: 8)
                + userItem([["type": "text", "text": "<send_user_message_question_reply>[]</send_user_message_question_reply>"]], at: 9),
                waiting: true)
            try both(userItem(content, at: 10), waiting: false)
            #expect(tail.waits?.dismissals?["one"] == base.addingTimeInterval(2))
            try both(answer(0, id: "another", at: 11), waiting: false)
            #expect(tail.waits?.pending["one"] != nil)
            try both(answer(0, id: "one", at: 12), waiting: false)
            #expect(tail.waits?.pending.isEmpty == true)
        }
    }

    @Test func uncorrelatedInputCannotDismissChoicesMultipleQuestionsOrApprovals() throws {
        let receipt = try output("one", #"{"accepted":true}"#, at: 3)
        let approval = try line("event_msg", ["type": "exec_approval_request", "call_id": "approval", "turn_id": "t1"], 4)
        let cases = try [freeQuestion("one", options: ["A", "B"]) + receipt,
                         ask("one") + receipt + answer(0, id: "one", at: 4),
                         freeQuestion("one") + receipt + freeQuestion("two", at: 4),
                         freeQuestion("one") + receipt + approval,
                         approval]
        for questions in cases {
            var state = CodexState()
            CodexWaitState.scan(try meta() + questions + userItem([["type": "text", "text": "OK"]], at: 5), state: &state)
            #expect(state.waits?.signal(session: sid, project: "Atlas", at: base.addingTimeInterval(6)) != nil)
            #expect(state.waits?.dismissals == nil)
            #expect(state.waits?.spans.isEmpty == true)
        }
    }

    @Test func staleAsyncCheckpointReplaysQuestionAndReceiptAfterUpgrade() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "sessions/resumed.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let second = Int(Date.now.timeIntervalSince(base)) - 10
        let bytes = try line("session_meta", ["id": sid], second) + line("turn_context", ["turn_id": "t1"], second)
            + freeQuestion("legacy", at: second + 1) + output("legacy", #"{"accepted":true}"#, at: second + 2)
            + userItem([["type": "text", "text": "go"]], at: second + 3)
        try bytes.write(to: url)
        let identity = try #require(LedgerFileIdentity(url))
        var file = FileParse(modified: .now, size: bytes.count)
        UsageLoader.consume(bytes, into: &file, kind: .codex)
        file.indexIdentity = identity
        let known = try #require(file.codex?.waits)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(known)) as? [String: Any])
        var pending = try #require(json["pending"] as? [String: [String: Any]])
        pending["legacy"]?.removeValue(forKey: "replyMode")
        json["pending"] = pending
        json["dismissals"] = nil
        file.codex?.waits = try JSONDecoder().decode(CodexWaitState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(file.codex?.waits?.needsQuestionReplay == true)
        let index = LedgerIndex(directory: root.appending(path: "index"))
        index.write(file, path: url.path, kind: .codex, identity: identity)
        #expect(index.read(path: url.path, kind: .codex, identity: identity) == nil)
        let feed = CodexWaitFeed(root: root.path)
        let report = await feed.checkpoints([url.path: file])
        #expect(report.waiting.isEmpty && report.spans.isEmpty)
        file.codex?.waits = known
        index.write(file, path: url.path, kind: .codex, identity: identity)
        #expect(index.read(path: url.path, kind: .codex, identity: identity)?.codex?.waits?.needsQuestionReplay == false)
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
        #expect(await feed.changed([path.path], cache: [:], now: now).waiting.isEmpty)
        let fd = try FileHandle(forWritingTo: path)
        try fd.seekToEnd(); try fd.write(contentsOf: Data([10]))
        let physical = try #require(realpath(path.path, nil))
        let resolved = String(cString: physical)
        free(physical)
        let next = await feed.changed([resolved], cache: [:], now: now)
        #expect(next.waiting.map(\.session) == [sid])
        #expect(next.waiting.first?.project == "Atlas")
        var checkpoint = FileParse(modified: base, size: bytes.count)
        UsageLoader.consume(bytes, into: &checkpoint, kind: .codex)
        checkpoint.indexIdentity = LedgerFileIdentity(path)
        checkpoint.appendWitness = UsageLoader.appendWitness(url: path, through: bytes.count)
        let cold = CodexWaitFeed(root: root.path), other = CodexWaitFeed(root: dir.appending(path: "other").path)
        #expect(await cold.checkpoints([path.path: checkpoint], now: now).waiting.count == 1)
        #expect(await other.changed([path.path], cache: [:], now: now).waiting.isEmpty)
        try fd.write(contentsOf: output("a", #"{"answers":{}}"#, at: 3))
        try fd.close()
        #expect(await cold.changed([path.path], cache: [path.path: checkpoint], now: now).waiting.isEmpty)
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
        #expect(open.waiting.map(\.session) == [sid] && open.waiting.first?.project == "Atlas")
        try writer.write(contentsOf: answer(0, id: "live", at: 4))
        #expect(await feed.changed(paths, cache: [:], now: now).waiting.count == 1)
        try writer.write(contentsOf: answer(1, id: "live", at: 5))
        let closed = await feed.changed(paths, cache: [:], now: now)
        #expect(closed.waiting.isEmpty && closed.spans.last?.end == base.addingTimeInterval(5))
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
        #expect(await feed.checkpoints([url.path: legacy], now: now).waiting.count == 1)
        file.appendWitness = try #require(UsageLoader.appendWitness(url: url, through: file.offset))
        index.write(file, path: url.path, kind: .codex, identity: identity)
        #expect(index.read(path: url.path, kind: .codex, identity: identity)?.appendWitness == file.appendWitness)
        let writer = try FileHandle(forWritingTo: url)
        defer { try? writer.close() }
        try writer.seekToEnd()
        try writer.write(contentsOf: line("event_msg", ["type": "token_count"], 4))
        #expect(await feed.changed([url.path], cache: [url.path: legacy], now: now).waiting.count == 1)
        // The full scan raced an append. Its validated prefix can supply a question
        // older than the live reader's tail, even without a stable EOF identity.
        let second = CodexWaitFeed(root: root.path)
        #expect(await second.checkpoints([url.path: file], now: now).waiting.count == 1)
        try writer.write(contentsOf: line("event_msg", ["type": "task_complete", "turn_id": "t1"], 5))
        #expect(await feed.changed([url.path], cache: [url.path: legacy], now: now).waiting.isEmpty)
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
        #expect(await feed.changed([old.path], cache: [:], now: now).waiting.count == 1)
        #expect(await feed.changed([resumed.path], cache: [:], now: now).waiting.isEmpty)
        #expect(await feed.changed([old.path], cache: [:], now: now).waiting.isEmpty)
    }

    @Test func partialResumeKeepsFreeReplyDismissedAfterLateCorrelatedAnswer() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = folder.appending(path: "old.jsonl"), resumed = folder.appending(path: "resume.jsonl")
        let prompt = try line("turn_context", ["turn_id": "t1"], 1) + freeQuestion("one")
            + output("one", #"{"accepted":true}"#, at: 3)
        try (meta() + prompt).write(to: old)
        try (meta() + Data(repeating: 32, count: 2_100_000) + Data([10]) + prompt
            + userItem([["type": "text", "text": "Done"]], at: 4)).write(to: resumed)
        let now = base.addingTimeInterval(20), feed = CodexWaitFeed(root: root.path)
        #expect(await feed.changed([old.path], cache: [:], now: now).waiting.count == 1)
        #expect(await feed.changed([resumed.path], cache: [:], now: now).waiting.isEmpty)
        let writer = try FileHandle(forWritingTo: resumed)
        defer { try? writer.close() }
        try writer.seekToEnd()
        try writer.write(contentsOf: answer(0, id: "one", at: 5))
        let report = await feed.changed([resumed.path], cache: [:], now: now)
        #expect(report.waiting.isEmpty && report.spans.isEmpty)
    }

    @Test func oversizedUnterminatedAppendKeepsKnownWaitAndFindsNextCompleteReply() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "sessions/current.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (meta() + ask("open", async: false)).write(to: url)
        let feed = CodexWaitFeed(root: root.path), now = base.addingTimeInterval(12)
        #expect(await feed.changed([url.path], cache: [:], now: now).waiting.count == 1)
        let writer = try FileHandle(forWritingTo: url)
        defer { try? writer.close() }
        try writer.seek(toOffset: 48 * 1024 * 1024)
        try writer.write(contentsOf: Data([32]))
        #expect(await feed.changed([url.path], cache: [:], now: now).waiting.count == 1)
        let reply = try output("open", #"{"answers":{}}"#, at: 5)
        try writer.write(contentsOf: Data([10]) + reply.dropLast())
        #expect(await feed.changed([url.path], cache: [:], now: now).waiting.count == 1)
        try writer.write(contentsOf: Data([10]))
        let closed = await feed.changed([url.path], cache: [:], now: now)
        #expect(closed.waiting.isEmpty && closed.spans.last?.end == base.addingTimeInterval(5))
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
        #expect(report.waiting.count == 1 && report.waiting.first?.since == base.addingTimeInterval(2))
        #expect(report.spans.count == 1 && report.spans.first?.signal.since == base.addingTimeInterval(4))
    }

    @Test func activeTurnFollowsOwnedLifecycleAndSurvivesPermissionRoundTrip() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appending(path: "current.jsonl")
        try meta().write(to: path)
        let feed = CodexWaitFeed(root: root.path), now = base.addingTimeInterval(12)
        func report() async -> CodexWaitFeed.Report { await feed.changed([path.path], cache: [:], now: now) }
        #expect(await report().sessions.map(\.phase) == [.working])
        let fd = try FileHandle(forWritingTo: path)
        defer { try? fd.close() }
        try fd.seekToEnd()
        try fd.write(contentsOf: ask("confirm", async: false))
        #expect(await report().sessions.map(\.phase) == [.waiting])
        try fd.write(contentsOf: output("confirm", #"{"answers":{}}"#, at: 3))
        #expect(await report().sessions.map(\.phase) == [.working])
        try fd.write(contentsOf: line("event_msg", ["type": "task_complete", "turn_id": "old"], 4)
            + line("event_msg", ["type": "turn_aborted", "thread_id": "other", "turn_id": "t1"], 5))
        #expect(await report().sessions.map(\.phase) == [.working])
        let expired = await feed.changed([path.path], cache: [:], now: now.addingTimeInterval(ConsentLedger.freshness))
        #expect(expired.sessions.isEmpty)
        try fd.write(contentsOf: line("event_msg", ["type": "turn_aborted", "turn_id": "t1"], 6)
            + line("token_usage_record", ["thread_id": sid, "turn_id": "t1"], 7))
        #expect(await report().sessions.isEmpty)
    }

    @Test func completedWaitInPartialCopyRetiresTheMatchingEpisode() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let original = folder.appending(path: "original.jsonl"), copy = folder.appending(path: "copy.jsonl")
        let prompt = try ask("decision", async: false, at: 3)
        try (meta() + prompt).write(to: original)
        try (meta() + Data(repeating: 32, count: 2_100_000) + Data([10]) + prompt
             + output("decision", #"{"answers":{}}"#, at: 4)).write(to: copy)
        let feed = CodexWaitFeed(root: root.path)
        let report = await feed.changed([original.path, copy.path], cache: [:], now: base.addingTimeInterval(8))
        #expect(report.spans.count == 1)
        #expect(report.waiting.isEmpty)
        #expect(report.working.map(\.session) == [sid])
    }

    @Test func resumedCopiesCloseOnlyTheirTurnRegardlessOfOrder() {
        func run(_ id: String, _ start: Int?, _ end: Int?) -> CodexRunningTurn {
            let started = start.map { base.addingTimeInterval(Double($0)) }
            let ended = end.map { base.addingTimeInterval(Double($0)) }
            return CodexRunningTurn(id: id, started: started, ended: ended, observed: ended ?? started!)
        }
        let permutations = [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]
        for closed in ["first", "second"] {
            let copies = [run("first", 1, nil), run("second", 5, nil), run(closed, nil, 8)]
            for order in permutations {
                let latest = CodexRunningTurn.latest(in: order.map { copies[$0] })
                #expect(latest?.id == "second")
                #expect((latest?.ended != nil) == (closed == "second"))
            }
        }
        let unmatched = CodexRunningTurn.latest(in: [run("other", nil, 10), run("second", 5, nil)])
        #expect(unmatched?.id == "second" && unmatched?.ended == nil)
    }

    @Test func forkWithCopiedStartAndForeignProgressDoesNotReportAParentAsWorking() throws {
        let now = base.addingTimeInterval(30)
        var state = CodexState()
        let foreign = try line("session_meta", ["id": "child", "parent_thread_id": sid], 1)
            + line("event_msg", ["type": "task_started", "turn_id": "parent-turn"], 3)
            + line("token_usage_record", ["turn_id": "parent-turn", "thread_id": sid], 4)
        CodexWaitState.scan(foreign, state: &state)
        #expect(state.waits?.runningTurn?.signal(session: "child", project: "", at: now) == nil)
        let child = try line("event_msg", ["type": "task_started", "turn_id": "child-turn"], 5)
            + line("event_msg", ["type": "item_completed", "turn_id": "child-turn", "thread_id": "child"], 6)
            + line("event_msg", ["type": "turn_aborted", "turn_id": "child-turn", "session_id": sid], 7)
        CodexWaitState.scan(child, state: &state)
        #expect(state.waits?.runningTurn?.signal(session: "child", project: "", at: now)?.phase == .working)
    }

    @Test func resumedTerminalOutranksCopiedRunAndQuotaSnapshotsCannotStartTasks() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = folder.appending(path: "a.jsonl"), copy = folder.appending(path: "b.jsonl")
        let child = folder.appending(path: "child.jsonl"), now = base.addingTimeInterval(20)
        try meta().write(to: old)
        try (line("session_meta", ["id": sid], 0)
            + line("event_msg", ["type": "task_complete", "turn_id": "t1"], 8)).write(to: copy)
        try (line("session_meta", ["id": "child", "forked_from_id": sid], 10)
            + line("event_msg", ["type": "task_started", "turn_id": "parent"], 3)
            + line("event_msg", ["type": "token_count", "rate_limits": ["used_percent": 0]], 11)
            + line("token_usage_record", ["thread_id": sid, "turn_id": "parent"], 12)).write(to: child)
        for paths in [[old.path, copy.path, child.path], [copy.path, child.path, old.path]] {
            let feed = CodexWaitFeed(root: root.path)
            for path in paths { _ = await feed.changed([path], cache: [:], now: now) }
            #expect(await feed.changed([], cache: [:], now: now).sessions.isEmpty)
        }

        var file = FileParse(modified: base, size: 0)
        let bytes = try meta() + line("token_usage_record", ["thread_id": sid, "turn_id": "t1"], 9)
        try bytes.write(to: old)
        UsageLoader.consume(bytes, into: &file, kind: .codex)
        file.codex?.waits?.runningTurn = nil // Checkpoint saved before running sessions were tracked.
        file.indexIdentity = LedgerFileIdentity(old)
        let cold = CodexWaitFeed(root: root.path)
        let restored = await cold.checkpoints([old.path: file], now: now)
        #expect(restored.sessions.map(\.phase) == [.working])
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
