import Foundation
import Testing
@testable import TokenLens

struct CodexQuotaLiveTests {
    let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func header(_ account: String, scoped: Bool, fork: Bool = false) throws -> Data {
        var fields: [String: Any] = ["id": "owner", "account_scoped": scoped, "creator_account_id": account, "model_provider": "openai"]
        if fork { fields["forked_from_id"] = "parent" }
        return try UsageTests().line("session_meta", fields, at: date)
    }
    private func request(thread: String) throws -> Data {
        try UsageTests().line("token_usage_record", ["thread_id": thread, "session_id": "owner", "model": "gpt-5",
                                  "usage": ["input_tokens": 800, "output_tokens": 2]], at: date)
    }
    private func reading(_ value: Int, explicit: String? = nil) throws -> Data {
        var limits: [String: Any] = ["limit_id": "codex", "primary": ["used_percent": value, "window_minutes": 300]]
        limits["account_id"] = explicit
        return try UsageTests().line("event_msg", ["type": "token_count", "rate_limits": limits], at: date.addingTimeInterval(Double(value)))
    }

    @Test func onlyCurrentAccountScopedThreadCanIdentifyAnAnonymousLog() throws {
        let a = LedgerIndex.key("account-A"), b = LedgerIndex.key("account-B")
        var p = FileParse(modified: date, size: 0)
        try CodexParser.parse(header("account-A", scoped: true, fork: true) + header("account-B", scoped: true)
                              + request(thread: "parent") + reading(5), into: &p)
        #expect(p.quotaHistory.last?.accountKey == nil)
        try CodexParser.parse(request(thread: "owner") + reading(9) + reading(12, explicit: "account-B"), into: &p)
        #expect(p.quotaHistory.map(\.accountKey) == [nil, a, b])
        #expect(p.codex?.quotaOwner?.lastUsage == date)
        var unscoped = FileParse(modified: date, size: 0)
        try CodexParser.parse(header("account-A", scoped: false) + request(thread: "owner") + reading(8), into: &unscoped)
        #expect(unscoped.quotaHistory.last?.accountKey == nil && unscoped.codex?.quotaOwner?.lastUsage == nil)
    }

    @Test func scopedHistoryAndFastTailAgreeAcrossPartialWritesAndReplacement() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "test.jsonl")
        let reader = CodexQuotaTail()
        let prefix = try header("a", scoped: true) + request(thread: "owner") + reading(17)
        try prefix.write(to: file)
        let first = try #require(await reader.read([file.path], root: root.path).first)
        #expect(first.samples.first?.accountKey == LedgerIndex.key("a") && first.usage == date)
        #expect(await reader.read([file.path], root: root.path).isEmpty)
        #expect(await reader.lastReadBytes == 0)
        let next = try reading(25)
        let fd = try FileHandle(forWritingTo: file)
        try fd.seekToEnd()
        try fd.write(contentsOf: next.dropLast())
        #expect(await reader.read([file.path], root: root.path).isEmpty)
        try fd.write(contentsOf: [10])
        try fd.close()
        let second = try #require(await reader.read([file.path], root: root.path).first)
        #expect(second.samples.map { $0.windows.first?.usedPercent } == [25])
        var parsed = FileParse(modified: date, size: 0)
        CodexParser.parse(prefix + next, into: &parsed)
        #expect(first.samples + second.samples == parsed.quotaHistory)

        try (header("b", scoped: true) + reading(2)).write(to: file, options: .atomic)
        let rotated = try #require(await reader.read([file.path], root: root.path).first)
        #expect(rotated.samples.first?.accountKey == LedgerIndex.key("b"))
        #expect(await reader.read([file.path], root: root.appending(path: "other").path).isEmpty)
    }

    @Test func boundedIOForTenMegabyteLedger() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "large.jsonl")
        let filler = Data(("{\"type\":\"fixture\",\"padding\":\"" + String(repeating: "x", count: 976) + "\"}\n").utf8)
        var bytes = try header("large", scoped: true)
        for _ in 0..<10_500 { bytes.append(filler) }
        bytes.append(try reading(10))
        try bytes.write(to: file)
        let tail = CodexQuotaTail()
        let initial = try #require(await tail.read([file.path], root: root.path).first)
        #expect(initial.samples.last?.accountKey == LedgerIndex.key("large"))
        #expect(await tail.lastReadBytes < 600_000)
        let fd = try FileHandle(forWritingTo: file)
        defer { try? fd.close() }
        try fd.seekToEnd()
        let quota = try reading(11)
        for (line, expected) in [(quota, 1), (filler, 0)] {
            try fd.write(contentsOf: line)
            let start = ProcessInfo.processInfo.systemUptime
            let update = try #require(await tail.read([file.path], root: root.path).first)
            let duration = (ProcessInfo.processInfo.systemUptime - start) * 1000
            let readBytes = await tail.lastReadBytes
            #expect(update.samples.count == expected)
            #expect(readBytes == line.count + 24_576)
            print("quota_tail synthetic_bytes=\(bytes.count) added=\(line.count) read=\(readBytes) quota=\(expected) ms=\(String(format: "%.2f", duration))")
        }
    }

    @Test func liveWatcherReadsAnOpenFileAcrossMacOSPathAliases() async throws {
        let root = URL(fileURLWithPath: "/tmp").appending(path: "tl-quota-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let physical = BoostTail.Root(path: root.path, client: .codex)
        let file = sessions.appending(path: "demo.jsonl")
        try header("test", scoped: true).write(to: file)
        let reader = CodexQuotaTail()
        let paths = await reader.recentPaths(root: root.path)
        #expect(paths.map(physical.canonical) == [physical.canonical(file.path)])
        let (events, continuation) = AsyncStream<CodexQuota>.makeStream()
        defer { continuation.finish() }
        let watch = BoostFileWatch { paths in
            Task {
                for update in await reader.read(paths.map(physical.canonical), root: root.path) {
                    for sample in update.samples { continuation.yield(sample) }
                }
            }
        }
        defer { withExtendedLifetime(watch) {} }
        watch.track(paths.map(physical.canonical))
        let writer = try FileHandle(forWritingTo: file)
        defer { try? writer.close() }
        try writer.seekToEnd()
        let mark = ProcessInfo.processInfo.systemUptime
        try writer.write(contentsOf: reading(42))
        let result = await withTaskGroup(of: CodexQuota?.self) { group in
            group.addTask { for await event in events { return event }; return nil }
            group.addTask { try? await Task.sleep(for: .seconds(5)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        #expect(result?.accountKey == LedgerIndex.key("test"))
        #expect(result?.windows.first?.usedPercent == 42)
        print("quota_watch append_to_new_sample_ms=\(Int((ProcessInfo.processInfo.systemUptime - mark) * 1000))")
    }

    @Test func freshLogsAvoidOfficialReadsAndFailuresBackOff() throws {
        let q = try #require(CodexQuota.parse(["primary": ["used_percent": 2, "resets_at": date.timeIntervalSince1970 + 180]],
                                              at: date))
        let report = ReportedQuota(id: "codex", label: "Codex", snapshot: q)
        var policy = CodexQuotaRefreshPolicy()
        #expect(!policy.shouldRead(reports: [report], at: date.addingTimeInterval(100)))
        #expect(policy.shouldRead(reports: [report], at: date.addingTimeInterval(181)))
        policy.started(at: date)
        #expect(!policy.shouldRead(reports: [], at: date.addingTimeInterval(119)))
        policy.finished(success: false, at: date)
        policy.finished(success: false, at: date)
        #expect(!policy.shouldRead(reports: [], at: date.addingTimeInterval(239)))
        #expect(policy.shouldRead(reports: [], at: date.addingTimeInterval(240)))
        policy.finished(success: true, at: date)
        #expect(policy.shouldRead(reports: [], at: date.addingTimeInterval(120)))
    }
}
