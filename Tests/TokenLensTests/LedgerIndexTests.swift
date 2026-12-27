import CryptoKit
import Foundation
import Testing
@testable import TokenLens

struct LedgerIndexTests {
    @Test func onlyRetainLegacyTotalsUntilADetailedResponseArrives() throws {
        let writer = UsageTests()
        let now = Date().addingTimeInterval(-90)
        let header = try writer.line("session_meta", ["id": "sample", "model_provider": "openai",
            "account_scoped": true, "creator_account_id": "owner"], at: now)
        func counter(_ n: Int) throws -> Data {
            try writer.line("event_msg", ["type": "token_count",
                "rate_limits": ["limit_id": "codex", "primary": ["used_percent": n, "window_minutes": 10080]],
                "info": ["last_token_usage": ["input_tokens": n, "output_tokens": 10],
                         "total_token_usage": ["total_tokens": 200 + n]]], at: now.addingTimeInterval(Double(n)))
        }
        let response = try writer.line("token_usage_record", ["response_id": "first", "model": "gpt-5",
            "usage": ["input_tokens": 31, "output_tokens": 10]], at: now.addingTimeInterval(30))
        var parsed = FileParse(modified: now, size: 0)
        UsageLoader.consume(try header + counter(29), into: &parsed, kind: .codex)
        #expect(parsed.fallback.first?.event.total == 39)
        UsageLoader.consume(response, into: &parsed, kind: .codex)
        #expect(parsed.fallback.isEmpty)
        UsageLoader.consume(try counter(31), into: &parsed, kind: .codex)
        #expect(parsed.fallback.isEmpty)
        #expect(parsed.events.count == 1 && parsed.events.first?.event.total == 41)
        #expect(parsed.quotaHistory.count == 2)
        #expect(parsed.quotaWork.contains { $0.status == .confirmed })
    }

    @Test func mixedV2RestoresOnlyBillableRowsAndLegacyTotalsStillRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let file = sessions.appending(path: "history.jsonl")
        let index = LedgerIndex(directory: root.appending(path: "index"))
        let config = LoadConfig(claudeEnabled: false, claudePath: "", codexEnabled: true, codexPath: root.path,
                                codexArchived: false, harnessEnabled: false, harnessPath: "", chatEnabled: false)
        func read(_ mode: LedgerIndex.Mode) -> LoadResult {
            UsageLoader.load(config: config, cache: [:], codexRoots: [root.path], index: index, mode: mode)
        }
        let writer = UsageTests()
        let legacy = try writer.line("session_meta", ["id": "session"]) + writer.line("event_msg",
            ["type": "token_count", "info": ["total_token_usage": ["total_tokens": 100],
                                               "last_token_usage": ["input_tokens": 100]]])
        try legacy.write(to: file)
        #expect(read(.refresh).events.map(\.total) == [100])
        let original = read(.previous)
        #expect(original.events.map(\.total) == [100])
        #expect(original.cache.values.first?.fromIndex == true)
        let dir = try FileManager.default.contentsOfDirectory(at: index.directory, includingPropertiesForKeys: nil)
        let entry = try #require(dir.first { $0.pathExtension == "entry" })
        func payload() throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: Data(contentsOf: entry).dropFirst(32)) as? [String: Any])
        }
        let fallback = try #require(try payload()["fallback"] as? [Any])
        #expect(fallback.count == 1)
        let detailed = try writer.line("token_usage_record", ["response_id": "native", "model": "gpt-5",
            "usage": ["input_tokens": 23, "output_tokens": 7]])
        try (legacy + detailed).write(to: file)
        #expect(read(.rebuild).events.map(\.total) == [30])
        var early = try payload()
        #expect((early["fallback"] as? [Any])?.count == 0)
        // Re-create the v2 shape written before fallback pruning.
        early["fallback"] = fallback
        let data = try JSONSerialization.data(withJSONObject: early)
        try (Data(SHA256.hash(data: data)) + data).write(to: entry)
        for mode in [LedgerIndex.Mode.previous, .refresh] {
            let restored = read(mode)
            #expect(restored.cache.values.first?.fromIndex == true)
            #expect(restored.cache.values.first?.fallback.isEmpty == true)
            #expect(restored.events.map(\.total) == [30])
        }
    }

    @Test func restoresStatisticsWithoutPrivateTextAndReadsOriginalDetails() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "history.jsonl")
        let index = LedgerIndex(directory: root.appending(path: "index"))
        let config = LoadConfig(claudeEnabled: false, claudePath: "", codexEnabled: false, codexPath: "",
                                codexArchived: false, harnessEnabled: true, harnessPath: root.path, chatEnabled: false)
        func fixture(_ output: Int) -> Data {
            let rows = [
                #"{"type":"session","id":"sid","cwd":"/synthetic/sample"}"#,
                #"{"type":"user/message","data":{"message":{"content":[{"type":"text","text":"PRIVATE_PROMPT_TITLE"}]}}}"#,
                #"{"type":"assistant/message","time":1750000000000,"data":{"usage":{"inputTokens":30,"outputTokens":\#(output)},"message":{"id":"r1","content":[{"type":"text","text":"PRIVATE_BODY_TEXT"},{"type":"tool_use","name":"shell","input":{"command":"PRIVATE_TOOL_COMMAND"}}]}}}"#
            ]
            return Data((rows.joined(separator: "\n") + "\n").utf8)
        }
        try fixture(12).write(to: file)
        let first = UsageLoader.load(config: config, cache: [:], index: index)
        let sourcePath = try #require(first.cache.keys.first)
        let previous = UsageLoader.load(config: config, cache: [:], index: index, mode: .previous)
        let e = try #require(previous.events.first)
        #expect(previous.cache[sourcePath]?.fromIndex == true)
        #expect(first.events.first?.total == e.total)
        #expect(previous.metas["sid"]?.firstPrompt == "PRIVATE_PROMPT_TITLE")
        #expect(previous.metas["sid"]?.firstPrompt == first.metas["sid"]?.firstPrompt)
        #expect(e.detail?.text == nil && e.detail?.tools.isEmpty == true)
        #expect(UsageLoader.originalDetail(for: e)?.text == "PRIVATE_BODY_TEXT")
        #expect(UsageLoader.originalDetail(for: e)?.tools.first?.contains("PRIVATE_TOOL_COMMAND") == true)
        let saved = index.directory.appending(path: index.entryName(sourcePath, kind: .harness))
        let bytes = try Data(contentsOf: saved)
        for secret in ["PRIVATE_PROMPT_TITLE", "PRIVATE_BODY_TEXT", "PRIVATE_TOOL_COMMAND"] {
            #expect(bytes.range(of: Data(secret.utf8)) == nil)
        }

        let mtime = try #require(first.cache[sourcePath]?.modified)
        try fixture(19).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: file.path)
        #expect(UsageLoader.originalDetail(for: e) == nil)
        let changed = UsageLoader.load(config: config, cache: previous.cache, index: index)
        #expect(changed.events.first?.output == 19)
        try Data("bad index".utf8).write(to: saved)
        let repaired = UsageLoader.load(config: config, cache: [:], index: index)
        #expect(repaired.events.first?.output == 19 && repaired.cache[sourcePath]?.fromIndex == false)
        try FileManager.default.removeItem(at: file)
        #expect(UsageLoader.load(config: config, cache: repaired.cache, index: index).events.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: saved.path))
    }

    @Test func inPlaceRewritePastTheOldEndInvalidatesPriorRows() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sessions = folder.appending(path: "sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let file = sessions.appending(path: "ledger.jsonl")
        let index = LedgerIndex(directory: folder.appending(path: "index"))
        let config = LoadConfig(claudeEnabled: false, claudePath: "", codexEnabled: false, codexPath: "",
                                codexArchived: false, harnessEnabled: true, harnessPath: folder.path, chatEnabled: false)
        let header = #"{"type":"session","id":"s"}"# + "\n"
        func row(_ name: String, count: Int) -> String {
            #"{"type":"assistant/message","time":1750000000000,"data":{"usage":{"outputTokens":\#(count)},"message":{"id":"\#(name)"}}}"# + "\n"
        }
        try Data((header + row("old", count: 2)).utf8).write(to: file)
        let first = UsageLoader.load(config: config, cache: [:], index: index)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data((header + row("new", count: 12) + row("next", count: 3)).utf8))
        try handle.close()
        let next = UsageLoader.load(config: config, cache: first.cache, index: index)
        #expect(Set(next.events.map(\.recordID)) == ["dsh|new", "dsh|next"])
        #expect(next.events.map(\.output).reduce(0, +) == 15)
    }

    @Test func oldCodexResponsePricingIndexIsRebuiltEvenWhenSourceHasNotChanged() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "rollout-model.jsonl")
        let input = """
        {"type":"session_meta","payload":{"id":"session"}}
        {"type":"turn_context","payload":{"model":"gpt-5.4"}}
        {"type":"token_usage_record","timestamp":"2026-12-09T12:00:00Z","payload":{"response_id":"r","model":"gpt-5.4-mini","usage":{"input_tokens":100}}}
        """ + "\n"
        try Data(input.utf8).write(to: file)
        let index = LedgerIndex(directory: root.appending(path: "index"))
        let config = LoadConfig(claudeEnabled: false, claudePath: "", codexEnabled: true, codexPath: root.path,
                                codexArchived: false, harnessEnabled: false, harnessPath: "", chatEnabled: false)
        let first = UsageLoader.load(config: config, cache: [:], codexRoots: [root.path], index: index)
        #expect(first.events.first?.model == "gpt-5.4-mini")
        let sourcePath = try #require(first.cache.keys.first)
        let entries = try FileManager.default.contentsOfDirectory(at: index.directory, includingPropertiesForKeys: nil)
        let entry = try #require(entries.first { $0.pathExtension == "entry" })
        var old = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: entry).dropFirst(32)) as? [String: Any])
        old["billingSchema"] = 1
        let previous = try JSONSerialization.data(withJSONObject: old)
        try (Data(SHA256.hash(data: previous)) + previous).write(to: entry)
        #expect(index.read(path: sourcePath, kind: .codex, identity: nil) == nil)
        let refreshed = UsageLoader.load(config: config, cache: [:], codexRoots: [root.path], index: index)
        #expect(refreshed.events.first?.model == "gpt-5.4-mini")
        #expect(refreshed.cache.values.first?.fromIndex == false)
        #expect(index.read(path: sourcePath, kind: .codex, identity: LedgerFileIdentity(file))?.fromIndex == true)
    }

    @Test func quotaHistoryDeduplicatesCopiesAndSeparatesSourcesAndAccounts() {
        let at = Date(timeIntervalSince1970: 1_750_000_000)
        let reset = at.addingTimeInterval(3600)
        let first = CodexQuota(observedAt: at, planType: "pro", windows: [.init(id: "primary", usedPercent: 35, minutes: 300, resetsAt: reset)], accountKey: "first")
        var second = first; second.accountKey = "second"
        let next = CodexQuota(observedAt: at.addingTimeInterval(7200), planType: "pro",
                              windows: [.init(id: "secondary", usedPercent: 5, minutes: 300, resetsAt: reset.addingTimeInterval(18000))])
        var a = CodexQuotaLog(root: "/a"), c = CodexQuotaLog(root: "/c")
        for sample in [first, next, first, second] { a.add(sample) }
        c.add(first)
        let identity = CodexAccountLimits(root: "/a", observedAt: at, accountKey: "first", buckets: [])
        let rows = a.history(direct: [identity]) + c.history(direct: [])
        #expect(rows.count == 2 && Set(rows.map(\.scope)).count == 2)
        #expect(a.history(direct: []).map(\.used) == [5])
        #expect(QuotaHistoryData.build(readings: rows, events: [], interval: DateInterval(start: at, end: reset), vendor: .openai).readings.count == 2)
    }
}
