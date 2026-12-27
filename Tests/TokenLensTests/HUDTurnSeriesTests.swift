import Foundation
import Testing
@testable import TokenLens

struct HUDTurnSeriesTests {
    private func row(_ n: Int, _ turn: String?, _ input: Int, _ read: Int, session: String = "parent",
                     root: String? = nil, cost: LedgerCharge = .complete(1)) -> AnalysisRecord {
        let event = UsageEvent(recordID: "row\(n)", turnID: turn, rootTurnID: root, contextWindow: 256_000,
                               date: Date(timeIntervalSince1970: Double(n)), sessionId: session,
                               project: "Test", model: "demo", vendor: .openai, client: .codex,
                               input: input, output: 20, write5m: 10, write1h: 0, cacheRead: read,
                               fast: false, thinking: 7)
        return .init(id: event.recordID, event: event, charge: cost, parts: [], title: "")
    }

    @Test func eachTurnAggregatesRequestsWithoutCountingCacheReadsOrReasoningTwice() {
        let rows = [row(1, "a", 50, 800), row(2, "a", 10, 500, cost: .partial(0.25)),
                    row(3, nil, 27, 500), row(4, "b", 100, 600)]
        let result = HUDTurnSeries.build(rows, session: "parent", ledger: .init())
        #expect(result.turnCount == 2)
        #expect(result.points.map(\.label) == ["T1", "R1", "T2"])
        let first = result.points[0]
        #expect(first.rows == [0, 1])
        #expect(first.added == 120)
        #expect(first.totals.thinking == 14)
        #expect(first.totals.cost == 1.25)
        #expect(first.totals.unpriced == 1)
        #expect(first.limit == 256_000)
        #expect(first.context == 520)
        #expect(first.peak == 860)
        #expect(!result.hasCompactions)
    }

    @Test func onlyExplicitChildrenAreIncludedAndContextRemainsPrimary() {
        var rows = [row(1, "a", 50, 800), row(4, "b", 10, 900)]
        let events = [row(3, "c", 800, 2800, session: "assistant", root: "a"),
                      row(2, "d", 300, 20, session: "assistant", root: "other")]
        HUDTurnSeries.includeChildren(in: &rows, events: events.map(\.event), costs: events.map(\.charge), ledger: .init())
        let result = HUDTurnSeries.build(rows, session: "parent", ledger: .init())
        #expect(result.totals.requests == 3)
        #expect(result.points[0].childAdded == 830)
        #expect(result.points[0].added == 910)
        #expect(result.points[0].context == 860)
        #expect(result.points[0].peak == 860)
        #expect(result.points[0].rows == [0, 1])
        #expect(!result.hasResends)
    }

    @Test func explicitCompressionSeparatesContextsAndCancelsPossibleResend() {
        let rows = [row(1, "a", 50, 800), row(3, "b", 1000, 0)]
        let before = HUDTurnSeries.build(rows, session: "parent", ledger: .init())
        #expect(before.hasResends)
        #expect(before.points[1].resent == 860)
        #expect(!before.hasCompactions)
        var ledger = ExecutionLedger()
        ledger.compactions["1"] = .init(id: "1", threadID: "parent", turnID: "a", date: Date(timeIntervalSince1970: 2))
        let after = HUDTurnSeries.build(rows, session: "parent", ledger: ledger)
        #expect(!after.hasResends)
        #expect(after.points[0].compressed)
        #expect(after.points[1].breakBefore)
        #expect(!after.points[1].compressed)
    }

    @Test func largeSessionDoesNotDropIntermediateReceipts() {
        let rows = (0..<10_000).map { row($0, String($0 / 5), 100, 100) }
        let result = HUDTurnSeries.build(rows, session: "parent", ledger: .init())
        #expect(result.turnCount == 2000)
        #expect(result.points.flatMap(\.rows) == Array(rows.indices))
        #expect(result.points.allSatisfy { $0.added == 650 && $0.resent == 0 })
        #expect(result.totals.requests == 10000)
    }
}
