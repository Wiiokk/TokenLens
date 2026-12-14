import Foundation
import Testing
@testable import TokenLens

struct ToolPartnerTests {
    let base = Date(timeIntervalSince1970: 1_750_000_000)

    @Test func countsActualCrossCategoryOverlapOnceWithinEachTurn() throws {
        func item(_ id: String, _ kind: ExecutionActivityKind, _ start: Double?, _ end: Double) -> ExecutionActivity {
            ExecutionActivity(id: id, threadID: "session", turnID: "a", kind: kind,
                              startedAt: start.map(base.addingTimeInterval), endedAt: base.addingTimeInterval(end))
        }
        var turn = ExecutionTurn(id: "a", threadID: "session", date: base)
        turn.activities = [item("1", .edit, 0, 5), item("2", .edit, 2, 4), item("3", .search, 3, 5),
                           item("4", .command, 5, 9), item("5", .agent, nil, 7), item("6", .model, 0, 7)]
        var stray = item("outside", .other, 1, 3)
        stray.threadID = "unrelated"
        turn.activities.append(stray)
        let sample = ToolPartners(turns: [turn])
        let editSearch = try #require(ToolPair(.search, .edit))
        #expect(editSearch == ToolPair(.edit, .search))
        #expect(sample.together.count == 6)
        #expect(sample.overlapping == [editSearch: [0]])
        #expect(sample.toolTurns == 1 && sample.timedTurns == 1)
        #expect(!sample.kinds.contains(.model) && !sample.kinds.contains(.other))
    }

    @Test func scopedIndicesStillLocateTheCorrectTurn() throws {
        let pair = try #require(ToolPair(.edit, .search))
        let turns = ["s1", "s2"].map { sid in
            var turn = ExecutionTurn(id: sid + "-turn", threadID: sid, date: base)
            turn.activities = [ExecutionActivityKind.search, .edit].map { kind in
                ExecutionActivity(id: sid + kind.rawValue, threadID: sid, turnID: turn.id, kind: kind,
                                  startedAt: nil, endedAt: base)
            }
            return turn
        }
        let both = ExecutionSnapshot(turns: turns, partners: ToolPartners(turns: turns))
        #expect(both.partners.together[pair] == [0, 1])
        let one = both.scoped(to: "s2")
        #expect(one.partners.together[pair] == [0] && one.turns.first?.id == "s2-turn")
        #expect(one.partners.overlapping.isEmpty && one.partners.timedTurns == 0)
    }
}
