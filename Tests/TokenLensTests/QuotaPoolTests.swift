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
        #expect(live.quotaHistory.map(\.used) == [67, 23])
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
        #expect(alone.quotaHistory.map(\.used) == [14])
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
        let latest = try #require(CodexQuota.latest(parsed.quotaHistory.filter { $0.pool == .chatgpt }))
        #expect(latest.windows.isEmpty && latest.observedAt == date.addingTimeInterval(2))
        #expect(parsed.codex?.quota?.windows.first?.usedPercent == 65)
        #expect(parsed.quotaHistory.count == 4)
    }

    @Test func newerReportsMergePerPoolWithinCurrentDirectAccountAndDirectory() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let a = base.appending(path: "a"), b = base.appending(path: "b")
        for root in [a, b] { try FileManager.default.createDirectory(at: root.appending(path: "sessions"), withIntermediateDirectories: true) }
        // A's log is 14 minutes newer. B has one observation in A's directory and one in another directory.
        let aRows = try row("codex", account: "A", used: 90, seconds: 840)
            + row("codex", account: "B", used: 80, seconds: 841)
            + row("obsolete", account: "A", used: 99, seconds: -1)
            + row("chatgpt", account: nil, used: 88, seconds: 900)
        try aRows.write(to: a.appending(path: "sessions/a.jsonl"))
        try row("codex", account: "A", used: 98, seconds: 1000).write(to: b.appending(path: "sessions/b.jsonl"))
        let result = load([a, b])
        let direct = try CodexAccountLimits.decode(["accountId": "A", "rateLimitsByLimitId": [
            "codex": ["primary": ["usedPercent": 20, "windowDurationMins": 10080]],
            "special": ["limitName": "专项", "primary": ["usedPercent": 7, "windowDurationMins": 10080]]]],
            root: result.quotaLog.root, at: date)
        let journal = CodexQuotaJournal(directory: base.appending(path: "observations"))
        _ = try journal.append(direct)
        _ = try journal.append(direct)
        let restored = try journal.read(result.quotaLog.root)
        #expect(restored.count == 1)
        #expect(try journal.read(SourceLocator.resolved(b.path)).isEmpty)
        let selected = result.quotaLog.reports(direct: restored.last)
        #expect(selected.map(\.id) == ["codex", "special"])
        #expect(selected.map { $0.snapshot.windows.first?.usedPercent } == [90, 7])
        #expect(selected.map(\.direct) == [false, true])
        let history = result.quotaLog.history(direct: restored)
        #expect(Set(history.compactMap(\.account)) == [LedgerIndex.key("A")])
        #expect(history.filter { $0.poolID == "codex" }.map(\.used) == [20, 90])
        #expect(Set(history.filter { $0.date == date }.map(\.windowKey)).count == 2)

        // An explicit account switch changes all three surfaces, even to an empty pool map.
        let empty = try CodexAccountLimits.decode(["accountId": "B", "rateLimitsByLimitId": [:] as [String: Any]],
            root: result.quotaLog.root, at: date.addingTimeInterval(1200))
        let switched = try journal.append(empty)
        #expect(result.quotaLog.reports(direct: switched.last).isEmpty)
        #expect(result.quotaLog.history(direct: switched).map(\.used) == [80])
    }

    @Test func anonymousDirectCannotJoinAnotherAccountOrDuplicateAnExactTime() throws {
        let root = "/unit"
        var log = CodexQuotaLog(root: root)
        let raw: [String: Any] = ["primary": ["used_percent": 12, "window_minutes": 10080], "account_id": "A"]
        log.add(try #require(CodexQuota.parse(raw, at: date)))
        var rpc: [String: Any] = ["rateLimits": ["limitId": "codex", "primary": ["usedPercent": 40, "windowDurationMins": 10080]]]
        let unknown = try CodexAccountLimits.decode(rpc, root: root, at: date.addingTimeInterval(-1))
        #expect(log.reports(direct: unknown).first?.snapshot.windows.first?.usedPercent == 40)
        #expect(log.history(direct: [unknown]).map(\.used) == [40])
        rpc["accountId"] = "A"
        let identified = try CodexAccountLimits.decode(rpc, root: root, at: date)
        #expect(log.reports(direct: identified).first?.direct == true)
        #expect(log.history(direct: [identified]).map(\.used) == [40])
    }

    @Test func equalTimeLogCollisionsSurviveReorderedScanAndTailHandoff() throws {
        let root = "/unit"
        func snapshot(_ primary: Int, _ secondary: Int, at time: Date) throws -> CodexQuota {
            let fields: [String: Any] = ["account_id": "A", "limit_id": "codex",
                "primary": ["window_minutes": 10080, "used_percent": primary],
                "secondary": ["window_minutes": 300, "used_percent": secondary]]
            return try #require(CodexQuota.parse(fields, at: time))
        }
        let a = try snapshot(9, 70, at: date), b = try snapshot(10, 60, at: date)
        let direct = try CodexAccountLimits.decode(["accountId": "A", "rateLimits": [
            "limitId": "codex", "primary": ["usedPercent": 8, "windowDurationMins": 10080]]], root: root, at: date)
        for (indexed, live) in [(a, b), (b, a)] {
            var log = CodexQuotaLog(root: root)
            log.add(indexed)
            var withTail = log
            withTail.add(live, history: false)
            #expect(withTail.reports(direct: nil).first?.snapshot == b)
            log.add(live)
            log.add(indexed)
            #expect(log.reports(direct: nil).first?.snapshot == b)
            #expect(log.history(direct: []).count == 4)
            #expect(log.reports(direct: direct).first?.snapshot.windows.first?.usedPercent == 8)
            #expect(log.reports(direct: direct).first?.direct == true)
            let correction = try snapshot(7, 50, at: date.addingTimeInterval(0.001))
            log.add(correction)
            #expect(log.reports(direct: direct).first?.snapshot == correction)
        }
    }

    @Test func simultaneousAPIErrorsKeepBothSessionsAndDeduplicateIndexedCopies() {
        let older = ApiError(date: date, sessionId: "a", category: "限流")
        let another = ApiError(date: date, sessionId: "b", category: "限流")
        let identified = ApiError(date: date, sessionId: "a", category: "限流", eventID: "event-1")
        let distinct = ApiError(date: date, sessionId: "a", category: "限流", eventID: "event-2")
        let all = ApiError.unique([older, identified, distinct, another, older, another, identified])
        #expect(all.count == 3)
        #expect(all.filter { $0.sessionId == "b" }.count == 1)
        #expect(ApiError.unique([older, another, older]).count == 2)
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
