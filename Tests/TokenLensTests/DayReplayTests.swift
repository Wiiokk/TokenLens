import Foundation
import Testing
@testable import TokenLens

struct DayReplayTests {
    let midnight = Date(timeIntervalSince1970: 1_728_000_000)
    private var utc: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func event(_ id: String, _ offset: Double, _ model: String = "gpt-6-sol",
                       session: String = "s", project: String = "A", vendor: Vendor = .openai,
                       client: Client = .codex, kind: EventKind = .request) -> UsageEvent {
        var e = UsageEvent(recordID: id, turnID: "turn-" + id, date: midnight.addingTimeInterval(offset),
            sessionId: session, project: project, model: model, vendor: vendor, client: client,
            input: 10, output: 2, write5m: 0, write1h: 0, cacheRead: 0, fast: false)
        e.kind = kind
        return e
    }

    @Test func observedEventsUseHalfOpenDayAndExplicitToolIntervals() throws {
        let events = [event("before", -15), event("request", 10, "gpt-6.2-sol"),
                      event("estimate", 12, kind: .compactionEstimate),
                      event("chat", 13, client: .chat), event("tomorrow", 86400)]
        var ledger = ExecutionLedger()
        func activity(_ id: String, _ start: Double?, _ end: Double) -> ExecutionActivity {
            ExecutionActivity(id: id, threadID: "s", turnID: "turn-before", kind: .command,
                startedAt: start.map { midnight.addingTimeInterval($0) }, endedAt: midnight.addingTimeInterval(end))
        }
        for op in [activity("overlap", -30, 5), activity("prior", -30, 0), activity("no-start", nil, 100)] {
            ledger.activities[op.id] = op
        }
        ledger.compactions["real"] = ExecutionCompaction(id: "real", threadID: "s", turnID: "turn-before",
                                                         date: midnight.addingTimeInterval(20))
        let replay = DayReplay.build(day: midnight, calendar: utc, events: events, ledger: ledger,
                                     compactions: [], vendor: .openai)
        #expect(replay.requests == 1)
        #expect(replay.marks.map(\.kind) == [.activity, .switchModel, .request, .compaction])
        #expect(replay.lanes.map(\.project) == ["A"])
        #expect(replay.marks.first?.date == midnight)
        #expect(replay.marks.first?.end == midnight.addingTimeInterval(5))
        #expect(replay.activeTools(at: midnight).map(\.id) == ["a|overlap"])
        #expect(replay.activeTools(at: midnight.addingTimeInterval(5)).isEmpty)
        #expect(replay.index(at: midnight.addingTimeInterval(9)) == 0)
        #expect(replay.index(at: midnight.addingTimeInterval(10)) == 2)
    }

    @Test func filtersRespectProjectsAndDoNotGuessOwnershipOfMixedThreads() throws {
        let events = [event("one", 1), event("two", 2, "deepseek-v4", project: "B", vendor: .deepseek)]
        var ledger = ExecutionLedger()
        ledger.activities["unlinked"] = ExecutionActivity(id: "unlinked", threadID: "s", turnID: "other",
            kind: .edit, startedAt: midnight, endedAt: midnight.addingTimeInterval(4))
        let scoped = DayReplay.build(day: midnight, calendar: utc, events: events, ledger: ledger,
                                     compactions: [], vendor: .openai)
        #expect(scoped.marks.map(\.id) == ["r|one"])
        #expect(scoped.index(at: midnight) == nil)
        let all = DayReplay.build(day: midnight, calendar: utc, events: events, ledger: ledger,
                                  compactions: [], vendor: nil)
        #expect(all.marks.first?.project == "")
        #expect(all.lanes.count == 3)
    }

    @Test func playbackRespectsDSTDayLength() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let spring = try #require(calendar.date(from: DateComponents(year: 2025, month: 3, day: 9)))
        let empty = DayReplay.build(day: spring, calendar: calendar, events: [], ledger: ExecutionLedger(),
                                    compactions: [], vendor: nil)
        #expect(empty.interval.duration == 23 * 3600)
        #expect(empty.marks.isEmpty && empty.index(at: spring) == nil)
    }
}
