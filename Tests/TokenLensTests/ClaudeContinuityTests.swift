import Foundation
import Testing
@testable import TokenLens

struct ClaudeContinuityTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let book = PriceBook(rules: Pricing.defaults, usdToCny: 7, display: .usd)

    @Test func exactClaudeVersionAndDatedSnapshots() {
        for family in ["fable", "mythos"] {
            let base = "claude-\(family)-5"
            #expect(book.rule(for: base)?.cacheRead == 1)
            #expect(book.rule(for: base + "-1")?.cacheRead == 0.25)
            let next = book.rule(for: base + "-2-20261212")
            #expect(next?.input == 8 && next?.output == 40 && next?.cacheRead == 0.2)
            #expect(book.rule(for: base + "-2@20261212") == next)
            #expect(book.rule(for: base + "-3") == nil)
            #expect(book.rule(for: base + "-2-20260229") == nil)
            #expect(book.rule(for: base + "-2-fast") == nil)
        }
        #expect(book.rule(for: "claude-sonnet-5-5")?.cacheRead == 0.1)
    }

    @MainActor @Test func ruleUpgradePreservesUserOverridesAndDeletions() throws {
        let suite = "local.tokenlens.claude-migration." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let prior = Pricing.defaults.filter { !Pricing.claude52.contains($0) }.map { rule -> PriceRule in
            var old = rule
            if old.key == Pricing.sonnet55.key { old.cacheRead = 0.20 }
            return old
        }
        prefs.set(4, forKey: "priceRulesVersion")
        prefs.set(try JSONEncoder().encode(prior), forKey: "rules")
        let settings = AppSettings(defaults: prefs)
        #expect(!settings.hasCustomRules)
        #expect(settings.rules.first { $0.key == Pricing.sonnet55.key }?.id == Pricing.sonnet55.id)
        settings.rules.removeAll { $0.key == "claude-fable-5-2" }
        #expect(AppSettings(defaults: prefs).priceBook.rule(for: "claude-fable-5-2") == nil)
        var customized = Pricing.sonnet55
        customized.cacheRead = 0.17
        let custom = PriceRule(pattern: "fable", match: .contains, vendor: .anthropic, input: 1, output: 1, cacheRead: 1)
        let updated = Pricing.migrateClaude52([customized, custom])
        #expect(updated.contains(customized) && updated.contains(custom))
        #expect(!updated.contains { $0.key == "claude-fable-5-2" })
    }

    @Test func subscriptionHintsAndFastSeparation() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        for (json, expected) in [
            (#"{"organizationType":"claude_max","userRateLimitTier":"default_claude_max_20x"}"#, ClaudePlan.max20),
            (#"{"organizationType":"claude_max"}"#, .maxUnknown),
            (#"{"subscriptionType":"pro"}"#, .pro),
            (#"{"organizationType":"unknown"}"#, .api)
        ] {
            try Data(("{\"oauthAccount\":" + json + "}").utf8).write(to: file)
            #expect(ClaudePlan.profile(file: file).plan == expected)
        }
        let events = [true, false].map { fast in
            UsageEvent(date: now.addingTimeInterval(-30), sessionId: "s", project: "p", model: "claude-fable-5-2",
                       vendor: .anthropic, client: .claudeCode, input: 1_000_000, output: 0, write5m: 0, write1h: 0,
                       cacheRead: 0, fast: fast)
        }
        let costs = events.map(book.charge)
        #expect(costs == [.complete(16), .complete(8)])
        let hit = LimitHit(date: now, type: "seven_day_opus", resetsAt: now.addingTimeInterval(86400))
        let status = UsageStore.planStatus(events: events, costs: costs, hits: [hit], plan: .pro, detected: true,
                                          priceUSD: 0, book: book, now: now)
        #expect(status.week?.cost == 8 && status.week?.requests == 1 && status.week?.share == nil)
        #expect(status.periodValue == 8 && status.session?.cost == 8)
        var served = events[1]
        served.mode.speed = "fast"
        #expect(served.usesClaudeFast && book.charge(served) == .complete(16))
        let official = OfficialUsage(sevenDay: .init(percent: 17, resetsAt: nil), fetchedAt: now)
        let detected = UsageStore.planStatus(events: [], costs: [], hits: [], plan: .api, detected: true,
                                            priceUSD: 0, official: official, book: book, now: now)
        #expect(detected.active && detected.week?.share == 0.17 && detected.monthlyPrice == 0)
    }

    @Test func directoryDisconnectionPreservesWarmAndColdSnapshotsButNotDeletions() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = root.appending(path: "sessions")
        let offline = root.appending(path: "offline")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let file = sessions.appending(path: "rollout-test.jsonl")
        let transcript = """
        {"type":"session_meta","payload":{"id":"session"}}
        {"type":"token_usage_record","timestamp":"2026-12-09T12:00:00Z","payload":{"response_id":"r","model":"gpt-5.4","usage":{"input_tokens":100}}}
        """ + "\n"
        try Data(transcript.utf8).write(to: file)
        let index = LedgerIndex(directory: root.appending(path: "index"))
        let config = LoadConfig(claudeEnabled: false, claudePath: "", codexEnabled: true, codexPath: root.path,
                                codexArchived: false, harnessEnabled: false, harnessPath: "", chatEnabled: false)
        func load(_ old: [String: FileParse], _ mode: LedgerIndex.Mode = .refresh) -> LoadResult {
            UsageLoader.load(config: config, cache: old, codexRoots: [root.path], index: index, mode: mode)
        }
        let first = load([:])
        let stamp = try #require(index.previousScan(config: config))
        #expect(first.events.count == 1)
        try FileManager.default.moveItem(at: sessions, to: offline)
        for lost in [load(first.cache), load([:], .previous), load([:], .rebuild)] {
            #expect(lost.events.first?.total == 100)
            #expect(lost.sources.first { $0.client == .codex }?.failed == 1)
            #expect(lost.sources.first { $0.client == .codex }?.note?.contains("保留") == true)
            #expect(index.previousScan(config: config) == stamp)
        }
        try FileManager.default.moveItem(at: offline, to: sessions)
        let restored = load(first.cache)
        #expect(restored.sources.first { $0.client == .codex }?.failed == 0)
        try FileManager.default.removeItem(at: file)
        #expect(load(restored.cache).events.isEmpty)
        #expect(index.previousLocations().isEmpty)
    }

    @Test func promptCallbacksDoNotStoreAnswersOrCloseAnotherTool() throws {
        func signal(_ event: String, _ tool: String, _ delay: TimeInterval) -> AgentSignal? {
            let json = #"{"session_id":"demo","hook_event_name":"\#(event)","tool_name":"\#(tool)","tool_input":{"private":"my answer"}}"#
            return AgentSignal.decode(Data(json.utf8), client: .claudeCode, now: now.addingTimeInterval(delay))
        }
        #expect(signal("PreToolUse", "Read", 0) == nil)
        for (start, tool, end) in [("PreToolUse", "AskUserQuestion", "PostToolUse"),
                                   ("PermissionRequest", "Bash", "PostToolUseFailure"),
                                   ("Elicitation", "", "ElicitationResult")] {
            var ledger = ConsentLedger()
            let pending = try #require(signal(start, tool, 0))
            #expect(pending.phase == .waiting)
            let pendingChanged = ledger.apply(pending)
            #expect(pendingChanged)
            let other = try #require(signal("PostToolUse", "Read", 1))
            let otherChanged = ledger.apply(other)
            #expect(!otherChanged)
            #expect(ledger.live(at: now.addingTimeInterval(2)).count == 1)
            let answer = try #require(signal(end, tool, 3))
            let answerChanged = ledger.apply(answer)
            #expect(answerChanged)
            #expect(ledger.live(at: now.addingTimeInterval(4)).isEmpty && ledger.spans.count == 1)
            #expect(!String(decoding: try JSONEncoder().encode(ledger), as: UTF8.self).contains("my answer"))
        }
    }

    @Test func desktopHistoryDoesNotAssignAnonymousSamplesToTheNextAccount() {
        let rows: [[String: Any]] = [
            ["t": 100.0, "u": ["sd": 55.0]],
            ["t": 200.0, "u": ["sd": 5.0], "org": "A"],
            ["t": 300.0, "u": ["sd": 8.0], "org": "B"]
        ]
        #expect(DesktopPlanHistory.scopedSamples(rows, organization: nil).isEmpty)
        #expect(DesktopPlanHistory.scopedSamples(rows, organization: "B").compactMap(\.sevenDay) == [8])
        #expect(DesktopPlanHistory.scopedSamples(Array(rows.prefix(2)), organization: nil).compactMap(\.sevenDay) == [5])
    }

    @MainActor @Test func chatLedgerIsNeverSharedAcrossMemberships() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let org = UUID().uuidString
        let id = UUID().uuidString
        let first = try #require(ClaudeAccount.identity([["uuid": org, "membership": ["account_uuid": "a"]]], preferred: nil))
        let second = try #require(ClaudeAccount.identity([["uuid": org, "membership": ["account_uuid": "b"]]], preferred: nil))
        #expect(ClaudeAccount.identity([["uuid": org]], preferred: nil) == nil)
        let one = ClaudeAccount.identity([["uuid": org]], preferred: nil, login: "abc")
        let two = ClaudeAccount.identity([["uuid": org]], preferred: nil, login: "def")
        #expect(one?.scope != two?.scope)
        #expect(ClaudeAccount.identity([["uuid": org], ["uuid": UUID().uuidString]], preferred: nil) == nil)
        #expect(ClaudeAccount.identity([["uuid": "../../bad"]], preferred: nil) == nil)
        let a = try #require(ChatLedger(scope: first.scope, root: root))
        let b = try #require(ChatLedger(scope: second.scope, root: root))
        #expect(a.directory != b.directory && ChatLedger(scope: nil) == nil)
        #expect(a.write(conversation: ["uuid": id, "chat_messages": []], id: id))
        a.saveIndex([id: "today"])
        #expect(a.loadIndex()[id] == "today" && b.loadIndex().isEmpty)
        #expect(!b.write(conversation: ["uuid": UUID().uuidString, "chat_messages": []], id: id))

        let usage = try #require(OfficialUsage.parse(Data(#"{"seven_day":{"utilization":13}}"#.utf8), at: now))
        let interval = DateInterval(start: now.addingTimeInterval(-1), duration: 2)
        let legacy = LedgerIndex.key(org)
        WebQuotaHistory.append(usage, account: legacy, directory: root)
        WebQuotaHistory.append(usage, account: first.scope, directory: root)
        #expect(WebQuotaHistory.observations(in: interval, account: second.scope, directory: root).isEmpty)
        #expect(WebQuotaHistory.observations(in: interval, account: first.scope, directory: root).count == 1)
        #expect(WebQuotaHistory.observations(in: interval, account: legacy, directory: root).count == 1)
    }

    @MainActor private final class DelayedReader: ClaudeWebReader {
        var waiting: CheckedContinuation<(status: Int, text: String)?, Never>?
        var requests = 0
        func read(_ address: String) async -> (status: Int, text: String)? {
            requests += 1
            guard requests == 1 else { return (401, "") }
            return await withCheckedContinuation { waiting = $0 }
        }
        func fetch(_ path: String) async -> (status: Int, text: String)? { nil }
        func disconnect() async {}
    }

    @MainActor @Test func disconnectInvalidatesInFlightLoginAndRescanCannotReconnect() async throws {
        let suite = "local.tokenlens.claude-disconnect." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let reader = DelayedReader()
        let account = ClaudeAccount(reader: reader, defaults: prefs)
        let task = Task { await account.refresh(manual: true, signingIn: true) }
        while reader.waiting == nil { await Task.yield() }
        await account.disconnect()
        reader.waiting?.resume(returning: (401, ""))
        await task.value
        await account.refresh(manual: true)
        #expect(reader.requests == 1 && account.status == .disconnected && account.chatScope == nil)
        #expect(account.chatSync == .idle && account.chatCount == 0 && account.usage == nil)
    }
}
