import Foundation
import Testing
@testable import TokenLens

struct CodexQuotaWorkTests {
    private let now = Date()
    private let account = LedgerIndex.key("account-A")

    @Test func cachedOrderIsIsolatedAcrossAccountsReplacementsAndExpiredWork() {
        func receipt(_ id: String, age: Double, _ status: CodexWorkReceipt.Status, owner: String? = nil,
                     observed: Double = 0) -> CodexWorkReceipt {
            let work = CodexQuotaWork(id: id, date: now.addingTimeInterval(-age), tokens: 300, model: "fixture")
            return .init(account: owner ?? account, work: work, status: status, observed: now.addingTimeInterval(observed))
        }
        var ledger = CodexWorkLedger()
        let original = [receipt("a", age: 4, .provisional, observed: -3), receipt("c", age: 10, .confirmed),
                        receipt("e", age: 4, .provisional), receipt("b", age: 10, .confirmed),
                        receipt("c", age: 12, .excluded, owner: "other")]
        for row in original { ledger.add(row) }
        ledger.prepareForLiveUpdates()
        func ids(_ source: CodexWorkLedger, _ pending: [CodexWorkReceipt] = [], after delay: Double = 0,
                 early: Bool = true) -> [String]? {
            source.evidence(account: account, adding: pending, allowProvisional: early,
                            now: now.addingTimeInterval(delay))?.map(\.id)
        }
        #expect(ids(ledger) == ["b", "c", "a", "e"])
        #expect(ids(ledger, early: false) == ["b", "c"])
        #expect(ids(ledger, after: 900) == ["b", "c"])
        #expect(ids(ledger, after: 48 * 3600) == [])
        let changes = [receipt("a", age: 20, .confirmed), receipt("a", age: 2, .provisional),
                       receipt("b", age: 10, .excluded), receipt("x", age: 6, .confirmed),
                       receipt("c", age: 1, .uncovered, owner: "other")]
        var copy = ledger
        for row in changes { copy.add(row) }
        #expect(ids(ledger, changes) == ["a", "c", "x", "e"])
        #expect(ids(copy) == ids(ledger, changes))
        #expect(ids(ledger, [receipt("pending", age: 1, .uncovered)]) == nil)
        #expect(ids(ledger) == ["b", "c", "a", "e"])
    }

    private func starting(review: Bool = false) -> CodexQuotaOwner {
        var owner = CodexQuotaOwner()
        owner.header(["id": "mine", "account_scoped": true, "creator_account_id": "account-A", "model_provider": "openai",
                      "thread_source": review ? "automatic_review" : "user"])
        owner.context(["model": "gpt-5", "turn_id": "turn"])
        return owner
    }

    private func response(_ id: String, _ input: Int, _ output: Int, model: String? = nil) -> [String: Any] {
        var row: [String: Any] = ["response_id": id, "thread_id": "mine", "turn_id": "turn",
                                  "usage": ["input_tokens": input, "output_tokens": output, "cached_input_tokens": input / 2,
                                            "reasoning_output_tokens": output / 2, "total_tokens": input + output]]
        row["model"] = model
        return row
    }

    private func observe(_ owner: inout CodexQuotaOwner, at seconds: Double, pool: String = "codex",
                         counts: [Int] = [1, 1], account: String? = nil) throws -> [CodexWorkReceipt] {
        var raw: [String: Any] = ["limit_id": pool, "primary": ["window_minutes": 10080, "used_percent": 25]]
        raw["account_id"] = account
        let q = try #require(owner.identified(raw, at: now.addingTimeInterval(seconds)))
        return owner.confirm(q, info: ["last_token_usage": ["input_tokens": counts[0], "output_tokens": counts[1]]])
    }

    @Test func receiptCorrelatesAmountsAndModelsWithoutDoubleCounting() throws {
        var owner = starting(), ledger = CodexWorkLedger()
        let start = now.addingTimeInterval(-90)
        #expect(owner.usage(response("one", 80, 20), at: start).isEmpty)
        let measured = try #require(observe(&owner, at: -89, counts: [80, 20]).first)
        #expect(measured.status == .confirmed && measured.work.model == "gpt-5" && measured.work.tokens == 100)
        #expect(measured.work.cachedInput == 40 && measured.work.output == 20)
        // The full index and the incremental reader can overlap on the same response.
        ledger.add(measured)
        let two = owner.usage(response("two", 160, 40), at: now.addingTimeInterval(-80))
        let three = owner.usage(response("three", 250, 50), at: now.addingTimeInterval(-79))
        let rows = ledger.history(account: account, adding: [measured] + two + three, allowProvisional: true, now: now)
        #expect(rows.map(\.tokens) == [100, 200, 300])
        #expect(rows.map(\.provisional) == [false, true, true])
        #expect(ledger.history(account: account, adding: two + three, allowProvisional: false, now: now).count == 1)
        let approved = try observe(&owner, at: -78, counts: [250, 50])
        let rejected = try observe(&owner, at: -77, pool: "codex_review")
        let reconciled = ledger.history(account: account, adding: two + three + approved + rejected, allowProvisional: true, now: now)
        #expect(reconciled.map(\.id) == ["one", "three"])
        #expect(ledger.history(account: "different", adding: approved, allowProvisional: true, now: now).isEmpty)
        #expect(owner.usage(response("four", 12, 9), at: now).isEmpty)
        #expect(try observe(&owner, at: 0, counts: [12, 8]).isEmpty)
    }

    @Test func internalReviewMismatchedThreadsAndMissingIdentityStayOutOfTheMeter() throws {
        var review = starting(review: true)
        #expect(!review.mayContributeWork && CodexQuotaOwner().mayContributeWork)
        _ = try observe(&review, at: -120)
        #expect(review.usage(response("internal", 500, 100, model: "gpt-5"), at: now).isEmpty)
        var owner = starting()
        _ = try observe(&owner, at: -120)
        #expect(owner.usage(response("review", 80, 20, model: "codex-auto-review"), at: now).isEmpty)
        #expect(owner.usage(response("third", 80, 20, model: "deepseek-v4"), at: now).isEmpty)
        var other = response("wrong-thread", 80, 20, model: "gpt-5")
        other["thread_id"] = "someone-else"
        #expect(owner.usage(other, at: now).isEmpty)
        _ = owner.usage(response("mine", 1, 1), at: now)
        _ = try observe(&owner, at: -1, account: "account-B")
        #expect(owner.usage(response("no-cross", 80, 20), at: now).isEmpty)
        var legacy = CodexQuotaOwner()
        legacy.header(["id": "mine", "creator_account_id": "account-A", "model_provider": "openai"])
        #expect(!legacy.mayContributeWork)
        _ = try observe(&legacy, at: -1)
        #expect(legacy.usage(response("anonymous", 80, 20), at: now).isEmpty)
    }

    @Test func burstWithoutPoolReceiptsFallsBackUntilReconciled() throws {
        var owner = starting(), ledger = CodexWorkLedger()
        _ = try observe(&owner, at: -100)
        for i in 0..<257 {
            let rows = owner.usage(response("rapid-\(i)", 9, 1), at: now.addingTimeInterval(-80 + Double(i) / 100))
            for row in rows { ledger.add(row) }
        }
        #expect(ledger.history(account: account, adding: [], allowProvisional: true, now: now).isEmpty)
        #expect(ledger.evidence(account: account, adding: [], allowProvisional: true, now: now) == nil)
        #expect(ledger.evidence(account: "other", adding: [], allowProvisional: true, now: now)?.isEmpty == true)
    }

    @Test func indexedAndLiveWorkAgreeAcrossBurstsArchiveDuplicatesAndRootChanges() async throws {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let a = base.appending(path: "a"), b = base.appending(path: "b")
        for dir in [a.appending(path: "sessions"), a.appending(path: "archived_sessions"), b.appending(path: "sessions")] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let index = LedgerIndex(directory: base.appending(path: "index"))
        func load(_ roots: [URL], mode: LedgerIndex.Mode = .refresh) -> LoadResult {
            let cfg = LoadConfig(claudeEnabled: false, claudePath: "", codexEnabled: true, codexPath: roots[0].path,
                                 codexArchived: true, harnessEnabled: false, harnessPath: "", chatEnabled: false)
            return UsageLoader.load(config: cfg, cache: [:], codexRoots: roots.map(\.path), index: index, mode: mode)
        }
        let t = now.addingTimeInterval(-90), writer = UsageTests()
        let hdr = try writer.line("session_meta", ["id": "mine", "account_scoped": true, "model_provider": "openai",
                                                   "creator_account_id": "account-A"], at: t)
        func receipt(_ id: String, count: Int, at date: Date) throws -> Data {
            let native = try writer.line("token_usage_record", response(id, count, 10, model: "gpt-5"), at: date)
            return try native + writer.line("event_msg", ["type": "token_count",
                "rate_limits": ["limit_id": "codex", "primary": ["used_percent": 15, "window_minutes": 10080]],
                "info": ["last_token_usage": ["input_tokens": count, "output_tokens": 10]]], at: date)
        }
        let src = a.appending(path: "sessions/live.jsonl")
        let first = try hdr + receipt("same", count: 90, at: t)
        let filler = Data(("{\"type\":\"fixture\",\"padding\":\"" + String(repeating: "x", count: 970) + "\"}\n").utf8)
        var big = hdr
        for _ in 0..<10_000 { big.append(filler) }
        big.append(try receipt("same", count: 90, at: t))
        try big.write(to: src)
        try first.write(to: a.appending(path: "archived_sessions/duplicate.jsonl"))
        try (hdr + receipt("same", count: 990, at: t)).write(to: b.appending(path: "sessions/other.jsonl"))
        let initial = load([a, b])
        func work(_ r: LoadResult) -> [CodexQuotaWork] {
            r.quotaLog.work.history(account: account, adding: [], allowProvisional: true, now: now)
        }
        #expect(work(initial).map(\.tokens) == [100])
        #expect(work(load([a, b], mode: .previous)) == work(initial))
        let reader = CodexQuotaTail()
        let primed = try #require(await reader.read([src.path], root: a.path).first)
        let cached = try #require(initial.cache.values.first { $0.offset == big.count })
        #expect(primed.requiredPrefix > 0 && primed.covered(by: cached, through: primed.requiredPrefix))
        var burst = Data()
        for i in 0..<128 { burst.append(try receipt("rapid-\(i)", count: 40, at: t.addingTimeInterval(Double(i) / 4))) }
        let fd = try FileHandle(forWritingTo: src)
        defer { try? fd.close() }
        try fd.seekToEnd()
        try fd.write(contentsOf: burst)
        let stamp = ProcessInfo.processInfo.systemUptime
        let update = try #require(await reader.read([src.path], root: a.path).first)
        let elapsed = Int((ProcessInfo.processInfo.systemUptime - stamp) * 1000)
        let read = await reader.lastReadBytes
        #expect(update.requiredPrefix == 0 && read == burst.count + 24_576)
        #expect(update.work.count == 128 && update.work.allSatisfy { $0.status == .confirmed })
        let overlay = initial.quotaLog.work.history(account: account, adding: update.work, allowProvisional: true, now: now)
        #expect(overlay.count == 129 && overlay.reduce(0) { $0 + $1.tokens } == 6500)
        let refreshed = load([a, b])
        #expect(work(refreshed) == overlay)
        #expect(work(load([a, b], mode: .previous)) == overlay)
        #expect(work(load([b, a])).map(\.tokens) == [1000])
        #expect(await reader.read([src.path], root: b.path).isEmpty)
        var huge = try receipt("inside-skipped-prefix", count: 7, at: t.addingTimeInterval(65))
        for _ in 0..<400 { huge.append(filler) }
        huge.append(try receipt("final", count: 11, at: t.addingTimeInterval(70)))
        try fd.write(contentsOf: huge)
        let clipped = try #require(await reader.read([src.path], root: a.path).first)
        #expect(clipped.requiredPrefix > cached.offset && !clipped.covered(by: cached, through: clipped.requiredPrefix))
        let physical = BoostTail.Root(path: a.path, client: .codex)
        let expected = 6500 + 17 + 21
        let underlying = refreshed.quotaLog.work
        let bridge = try #require(await reader.work(updates: [clipped], root: physical, cache: refreshed.cache, account: account))
        let pending = underlying.evidence(account: account, adding: bridge, allowProvisional: true, now: now)
        #expect(pending?.reduce(0) { $0 + $1.tokens } == expected)
        #expect(await reader.work(updates: [clipped], root: physical, cache: [:], account: account) == nil)
        #expect(await reader.work(updates: [clipped], root: physical, cache: [:], account: "another-account")?.isEmpty == true)
        var corrupt = try #require(physical.cachedFile(clipped.path, in: refreshed.cache))
        corrupt.appendWitness = Data("wrong-prefix".utf8)
        #expect(await reader.work(updates: [clipped], root: physical, cache: [clipped.path: corrupt], account: account) == nil)
        let caughtUp = load([a, b])
        let newest = try #require(caughtUp.cache.values.first { $0.offset == big.count + burst.count + huge.count })
        #expect(clipped.covered(by: newest, through: clipped.requiredPrefix))
        var oldSchema = newest
        oldSchema.quotaSchemaCurrent = false
        #expect(!clipped.covered(by: oldSchema, through: clipped.requiredPrefix))
        #expect(work(caughtUp) == pending)
        #expect(work(caughtUp).reduce(0) { $0 + $1.tokens } == expected)
        let gap = try #require(CodexQuotaTail.MissingWork(clipped, at: now))
        #expect(!gap.resolved(by: cached, scanStarted: now))
        #expect(gap.resolved(by: newest, scanStarted: now.addingTimeInterval(-10)))
        print("quota_work file_bytes=\(big.count) burst_requests=128 appended=\(burst.count) read=\(read) ms=\(elapsed)")
    }
}
