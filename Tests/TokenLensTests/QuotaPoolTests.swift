import Foundation
import Testing
@testable import TokenLens

/// Fully synthetic logs. Supplying codexRoots keeps discovery inside the test directory.
struct QuotaPoolTests {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func row(_ pool: String, account: String?, used: Int?, seconds: Int) throws -> Data {
        var limits: [String: Any] = ["limit_id": pool, "plan_type": "pro"]
        limits["account_id"] = account
        if let used {
            limits["primary"] = ["used_percent": used, "window_minutes": 10080]
        } else {
            limits["primary"] = NSNull()
        }
        return try UsageTests().line("event_msg", ["type": "token_count", "rate_limits": limits],
                                     at: date.addingTimeInterval(Double(seconds)))
    }

    private func load(_ roots: [URL], index: LedgerIndex? = nil, mode: LedgerIndex.Mode = .refresh) -> LoadResult {
        let config = LoadConfig(claudeEnabled: false, claudePath: "", codexEnabled: true, codexPath: roots[0].path,
                                codexArchived: false, harnessEnabled: false, harnessPath: "", chatEnabled: false)
        return UsageLoader.load(config: config, cache: [:], codexRoots: roots.map(\.path), index: index, mode: mode)
    }

    @Test func requiresExplicitChatPoolAndFingerprintsPoolAndAccount() throws {
        var raw: [String: Any] = ["primary": ["used_percent": 0, "window_minutes": 10080], "account_id": "one"]
        let legacy = try #require(CodexQuota.parse(raw, at: date))
        #expect(legacy.pool == .codex && legacy.windows.count == 1)
        #expect(CodexQuota.parse(raw, at: date, for: .chatgpt) == nil)
        for id: Any in ["codex_review", "chatgpt_other", "ChatGPT", NSNull(), true] {
            raw["limit_id"] = id
            #expect(CodexQuota.parse(raw, at: date) == nil)
            #expect(CodexQuota.parse(raw, at: date, for: .chatgpt) == nil)
        }
        raw["limit_id"] = "chatgpt"
        #expect(CodexQuota.parse(raw, at: date) == nil)
        let chat = try #require(CodexQuota.parse(raw, at: date, for: .chatgpt))
        #expect(chat.pool == .chatgpt && chat.windows.first?.usedPercent == 0)
        #expect(chat.fingerprint != legacy.fingerprint)
        raw["account_id"] = "two"
        let other = try #require(CodexQuota.parse(raw, at: date, for: .chatgpt))
        #expect(chat.fingerprint != other.fingerprint)
        raw["account_id"] = "  "
        #expect(CodexQuota.parse(raw, at: date, for: .chatgpt)?.accountKey == nil)
    }

    @Test func onlyAnExplicitlyMatchingAccountAndRootCanPairAcrossFiles() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let a = base.appending(path: "a"), b = base.appending(path: "b")
        for folder in [a.appending(path: "sessions"), a.appending(path: "archived_sessions"), b.appending(path: "sessions")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let account = "synthetic-account-42"
        let codex = a.appending(path: "sessions/codex.jsonl")
        let chat = a.appending(path: "archived_sessions/chat.jsonl")
        try row("codex", account: account, used: 67, seconds: 0).write(to: codex)
        try row("chatgpt", account: account, used: 91, seconds: 80).write(to: b.appending(path: "sessions/other.jsonl"))
        let unrelated = try row("chatgpt", account: "other", used: 81, seconds: 70)
            + row("chatgpt", account: nil, used: 76, seconds: 60)
        try unrelated.write(to: chat)
        #expect(load([a, b]).chatGPTQuota == nil)
        try (row("chatgpt", account: account, used: 23, seconds: 10) + unrelated).write(to: chat)
        let index = LedgerIndex(directory: base.appending(path: "cache"))
        let live = load([a, b], index: index)
        #expect(live.codexQuota?.windows.first?.usedPercent == 67)
        #expect(live.chatGPTQuota?.windows.first?.usedPercent == 23)
        #expect(live.quotaHistory.map(\.used) == [67])
        #expect(live.events.isEmpty)
        let restored = load([a, b], index: index, mode: .previous)
        #expect(restored.cache.values.allSatisfy { $0.fromIndex })
        #expect(restored.chatGPTQuota == live.chatGPTQuota && restored.codexQuota == live.codexQuota)
        #expect(restored.quotaHistory == live.quotaHistory)
        let path = try #require(live.cache.keys.first { $0.hasSuffix("/chat.jsonl") })
        let bytes = try Data(contentsOf: index.directory.appending(path: index.entryName(path, kind: .codex)))
        #expect(bytes.range(of: Data(account.utf8)) == nil)
    }

    @Test func standaloneChatCanBeAnonymousButCannotJoinAnonymousCodex() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "usage.jsonl")
        let chat = try row("chatgpt", account: nil, used: 14, seconds: 0)
        try chat.write(to: file)
        let alone = load([root])
        #expect(alone.codexQuota == nil && alone.chatGPTQuota?.windows.first?.usedPercent == 14)
        #expect(alone.quotaHistory.isEmpty)
        try (chat + row("codex", account: nil, used: 46, seconds: 1)).write(to: file)
        let both = load([root])
        #expect(both.codexQuota?.windows.first?.usedPercent == 46 && both.chatGPTQuota == nil)
    }

    @Test func emptyChatSnapshotReplacesOnlyItsOwnPoolAndOlderRowsCannotReviveIt() throws {
        var parsed = FileParse(modified: date, size: 0)
        let original = try row("chatgpt", account: "a", used: 23, seconds: 1)
        for line in [try row("codex", account: "a", used: 65, seconds: 0), original,
                     try row("chatgpt", account: "a", used: nil, seconds: 2), original] {
            UsageLoader.consume(line, into: &parsed, kind: .codex)
        }
        let latest = try #require(parsed.chatGPTByAccount[LedgerIndex.key("a")])
        #expect(latest.windows.isEmpty && latest.observedAt == date.addingTimeInterval(2))
        #expect(parsed.codex?.quota?.windows.first?.usedPercent == 65)
        #expect(parsed.quotaHistory.count == 1)
    }

    @Test func oldIndexWithNoPoolFieldsRemainsCodexOnly() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "v2.jsonl")
        try Data("legacy\n".utf8).write(to: url)
        let index = LedgerIndex(directory: root.appending(path: "cache"))
        let identity = try #require(LedgerFileIdentity(url))
        let old = CodexQuota(observedAt: date, planType: "pro",
                             windows: [.init(id: "primary", usedPercent: 66, minutes: 10080, resetsAt: nil)])
        var file = FileParse(modified: date, size: Int(identity.bytes))
        file.codex = CodexState(quota: old)
        file.quotaHistory = [old]
        index.write(file, path: url.path, kind: .codex, identity: identity)
        let bytes = try Data(contentsOf: index.directory.appending(path: index.entryName(url.path, kind: .codex)))
        #expect(bytes.range(of: Data("limitID".utf8)) == nil)
        #expect(bytes.range(of: Data("chatGPTByAccount".utf8)) == nil)
        let restored = try #require(index.read(path: url.path, kind: .codex, identity: identity))
        #expect(restored.codex?.quota?.pool == .codex)
        #expect(restored.chatGPTByAccount.isEmpty && restored.quotaHistory == [old])
    }
}
