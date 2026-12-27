import Foundation
import SQLite3
import Testing
@testable import TokenLens

struct DesktopWorkTests {
    private let a = "019b1234-0001-7000-8000-000000000001"
    private let b = "019b1234-0002-7000-8000-000000000002"
    private let c = "019b1234-0003-7000-8000-000000000003"

    @Test func receiptRequiresTheSameOrLaterPublishedTurn() {
        #expect(ReplyReceipt.codex(turn: b, first: nil, last: a) == .unknown)
        #expect(ReplyReceipt.codex(turn: b, first: c, last: c) == .seen)
        #expect(ReplyReceipt.codex(turn: b, first: a, last: c) == .unread)
        #expect(ReplyReceipt.codex(turn: b, first: b, last: b) == .unread)
        #expect(ReplyReceipt.codex(turn: b, first: nil, last: b) == .seen)
        #expect(ReplyReceipt.codex(turn: b, first: c, last: b) == .unknown)
        #expect(ReplyReceipt.codex(turn: b, first: "", last: b) == .unknown)
        #expect(ReplyReceipt.codex(turn: a, first: nil, last: "unknown") == .unknown)
    }

    @Test func sqliteLookupIsReadOnlyAndThreadScoped() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "state_5.sqlite")
        let row = WorkReply(client: .codex, session: a, turn: b, project: "", date: .now, outcome: .completed)
        #expect(ReplyReceipt.codexRows([row], root: root.path).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        var db: OpaquePointer?
        try #require(sqlite3_open(file.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE thread_read_receipts(thread_id TEXT PRIMARY KEY, first_unread_turn TEXT, last_published_turn TEXT);
            INSERT INTO thread_read_receipts VALUES ('\(a)', '\(b)', '\(c)'), ('\(c)', NULL, '\(b)');
            """
        try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        #expect(ReplyReceipt.codexRows([row], root: root.path)[row.id] == .unread)
        try #require(sqlite3_exec(db, "UPDATE thread_read_receipts SET first_unread_turn=NULL", nil, nil, nil) == SQLITE_OK)
        #expect(ReplyReceipt.codexRows([row], root: root.path)[row.id] == .seen)
    }

    @Test func inlineAnnotationExcludesTitlesAndAmbiguousProducts() throws {
        let text = #"title:"test \"last_user_view_time:{seconds:1234567890}\"" last_user_view_time:{seconds:1760000000 nanos:500000000}"#
        let time = try #require(ReplyReceipt.viewTime(text))
        #expect(time.timeIntervalSince1970 == 1760000000.5)
        #expect(ReplyReceipt.viewTime(#"title:"abc last_user_view_time:{seconds:1234567890}""#) == nil)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let row = WorkReply(client: .antigravity, session: a, turn: b, project: "",
                            date: time.addingTimeInterval(-1), outcome: .completed)
        for product in ["antigravity", "antigravity-ide"] {
            let annotations = root.appending(path: product + "/annotations")
            try FileManager.default.createDirectory(at: annotations, withIntermediateDirectories: true)
            try text.write(to: annotations.appending(path: a + ".pbtxt"), atomically: true, encoding: .utf8)
            let config = ReplySources(paths: [.antigravity: root.appending(path: product).path])
            #expect(ReplyReceipt.check([row], sources: config, now: time)[row.id] == .seen)
        }
        let config = ReplySources(paths: [.antigravity: root.path])
        #expect(ReplyReceipt.check([row], sources: config, now: time)[row.id] == nil)
    }

    @Test func delayedEndCannotRetireSuccessorOrPublishSubagent() {
        let now = Date.now
        var ledger = ExecutionLedger()
        ledger.threads[a] = ExecutionThread(id: a)
        ledger.threads[c] = ExecutionThread(id: c, parentID: a)
        ledger.turns[a] = ExecutionTurnRecord(id: a, threadID: a, startedAt: now.addingTimeInterval(-10),
            endedAt: now, observedAt: now, status: "completed")
        ledger.turns[b] = ExecutionTurnRecord(id: b, threadID: a, startedAt: now.addingTimeInterval(-2), observedAt: now)
        ledger.turns[c] = ExecutionTurnRecord(id: c, threadID: c, endedAt: now, observedAt: now, status: "failed")
        let rows = WorkReply.recent(ledger, events: [], now: now)
        #expect(rows.map(\.turn) == [b])
        #expect(rows.first?.outcome == .running)
        ledger.turns[b]?.status = "branched"
        ledger.turns[a]?.status = "recorded"
        #expect(WorkReply.recent(ledger, events: [], now: now).isEmpty)
    }

    @MainActor @Test func inboxHasNoStartupStormAndNeverResurrectsADismissedTurn() {
        let now = Date.now
        let center = ReplyCenter(start: now)
        let config = ReplySources(paths: [.harness: "/demo", .claudeCode: "/demo"])
        func reply(_ id: String, _ offset: TimeInterval, _ state: WorkReply.Outcome) -> WorkReply {
            WorkReply(client: .harness, session: a, turn: id, project: "", date: now.addingTimeInterval(offset), outcome: state)
        }
        let old = reply(a, -1, .completed), fresh = reply(b, 1, .completed), next = reply(c, 2, .failed)
        let t = now.addingTimeInterval(3)
        center.ingest([old, fresh], sources: config, now: t)
        center.apply([fresh.id: .unread], now: t)
        #expect(center.items.map(\.turn) == [b])
        #expect(center.items.first?.unread == true)
        center.dismiss(fresh)
        center.ingest([old, fresh], sources: config, now: t)
        center.apply([:], now: t)
        #expect(center.items.isEmpty)
        center.ingest([next], sources: config, now: t)
        center.apply([fresh.id: .seen], now: t)
        #expect(center.items == [next])
        center.configure(ReplySources(paths: [.harness: "/new"]), now: t)
        #expect(center.items.isEmpty)
        center.ingest([next], sources: ReplySources(paths: [.harness: "/new"]), now: t)
        center.apply([:], now: t)
        #expect(center.items.isEmpty)
    }

    @MainActor @Test func runningAndCompletionAreIndependentOfWaitReceipts() {
        let now = Date.now
        let center = ReplyCenter(start: now)
        let sources = ReplySources(paths: [.claudeCode: "/demo"])
        let row = WorkReply(client: .claudeCode, session: a, turn: b, project: "P",
                            date: now.addingTimeInterval(-20), outcome: .running, observed: now)
        center.ingest([row], sources: sources, now: now)
        #expect(center.running.map(\.session) == [a])
        center.ingest([row], sources: sources, now: now.addingTimeInterval(190))
        #expect(center.running.isEmpty && center.items.isEmpty)
        let done = WorkReply(client: .claudeCode, session: a, turn: b, project: "P", date: now, outcome: .completed)
        center.ingest([done], sources: sources, now: now)
        center.apply([:], now: now)
        #expect(center.items == [done])
        center.apply([done.id: .seen], now: now)
        #expect(center.items.isEmpty)
    }
}

struct EdgeHUDTests {
    @Test func hoveringPreservesOuterEdgeAndFitsOffsetDisplays() {
        for visible in [CGRect(x: 0, y: 30, width: 1440, height: 800), CGRect(x: -1920, y: 600, width: 1920, height: 1080)] {
            for edge in HUDPosition.allCases {
                let normal = edge.frame(visible: visible, notch: nil, expanded: false)
                let hover = edge.frame(visible: visible, notch: nil, expanded: true)
                #expect(hover.contains(normal))
                #expect(visible.contains(hover))
                #expect(edge.vertical ? hover.midY == normal.midY : hover.midX == normal.midX)
            }
        }
    }

    @Test func expiredWindowsAndBalancesNeverBecomePercentageRings() {
        let now = Date.now
        func item(_ id: String, _ percent: Double?, _ reset: Date?, _ stale: Bool) -> PetStats.Allowance {
            PetStats.Allowance(id: id, pool: "", label: "Demo", remaining: percent, reset: reset, observed: now,
                               direct: true, stale: stale, codex: false, amount: percent == nil ? "20" : nil)
        }
        let money = item("money", nil, nil, false)
        let items = [item("stale", 0, nil, true), item("expired", 1, now, false), money]
        #expect(HUDItem.tightest(items, now: now)?.remaining == nil)
        #expect(HUDItem.tightest(items + [item("b", 11, nil, false), item("a", 15, nil, false)], now: now)?.id == "b")
    }
}

extension DesktopWorkTests {
    @MainActor @Test func parsedIssuesWaitForConfirmationAndRecoverWithoutExtraNotifications() throws {
        let t = Date.now
        let center = ReplyCenter(start: t.addingTimeInterval(-10))
        defer { center.configure(.init(paths: [:])) }
        let sources = ReplySources(paths: [.harness: "fixture"])
        var state = HarnessActivityState()
        var ledger = ExecutionLedger()
        ledger.threads["demo"] = ExecutionThread(id: "demo", client: .harness)
        func take(_ event: String, _ offset: Double, turn: Int = 1, reason: String = "") {
            let date = t.addingTimeInterval(offset)
            state.consume(event, data: ["turn": turn, "reason": ["kind": reason]],
                          date: date, thread: "demo", session: "demo", cwd: nil, model: "demo", into: &ledger)
            let current = WorkReply.recent(ledger, events: [], now: date)
            center.ingest(current, sources: sources, now: date)
            center.apply([:], now: date)
        }
        take("turn/start", -2)
        take("turn/end", 0, reason: "error")
        #expect(center.items.isEmpty)
        take("turn/start", 3)
        #expect(center.running.count == 1)
        center.apply([:], now: t.addingTimeInterval(9))
        #expect(center.items.isEmpty)
        take("turn/end", 10, reason: "stop")
        #expect(center.items.map(\.outcome) == [.completed])
        take("turn/start", 11, turn: 2)
        take("turn/end", 12, turn: 2, reason: "failed")
        center.apply([:], now: t.addingTimeInterval(19))
        #expect(center.items.isEmpty)
        center.apply([:], now: t.addingTimeInterval(20))
        #expect(center.items.map(\.outcome) == [.failed])
        let issue = try #require(center.items.first)
        take("turn/end", 22, turn: 2, reason: "completed")
        #expect(center.items.map(\.outcome) == [.completed])
        #expect(center.correctedIssues["reply|" + issue.id] != nil)
        center.ingest([issue], sources: sources, now: t.addingTimeInterval(24))
        center.apply([:], now: t.addingTimeInterval(24))
        #expect(center.items.map(\.outcome) == [.completed])
    }

    @MainActor @Test func anInterruptionCanBeCancelledOnlyByTheRightSessionOrAnExplicitRead() {
        let t = Date.now
        let center = ReplyCenter(start: t.addingTimeInterval(-20))
        let sources = ReplySources(paths: [.codex: "fixture"])
        defer { center.configure(.init(paths: [:])) }
        func issue(_ session: String) -> WorkReply {
            WorkReply(client: .codex, session: session, turn: b, project: "Same name", date: t,
                      outcome: .interrupted, began: t.addingTimeInterval(-10), observed: t)
        }
        let restart = WorkReply(client: .codex, session: a, turn: c, project: "Same name",
                                date: t.addingTimeInterval(3), outcome: .running, began: t.addingTimeInterval(3))
        center.ingest([issue(a), issue(b), issue(c)], sources: sources, now: t)
        center.apply([issue(c).id: .seen], now: t)
        center.ingest([restart], sources: sources, now: t.addingTimeInterval(4))
        center.apply([:], now: t.addingTimeInterval(7.99))
        #expect(center.items.isEmpty)
        center.apply([:], now: t.addingTimeInterval(8))
        #expect(center.items.map(\.session) == [b])
    }
}
