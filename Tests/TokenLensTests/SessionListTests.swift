import Foundation
import Testing
@testable import TokenLens

struct SessionListTests {
    @Test func snapshotOrderFilteringAndSummaryAgreeWithDisplayedRows() throws {
        let date = Date(timeIntervalSince1970: 1_750_000_000)
        func row(_ id: String, _ client: Client, _ n: Int) -> SessionRow {
            var totals = Totals()
            totals.input = n * 10; totals.requests = n; totals.amount.add(Double(n))
            if n == 1 { totals.amount.add(nil) }
            return SessionRow(id: id, title: id, project: "P", branch: "main", client: client, vendor: .openai,
                              start: date, end: date.addingTimeInterval(Double(n)), totals: totals,
                              models: [n % 2 == 0 ? "Alpha" : "Beta"], file: nil, active: Double(10 - n))
        }
        let rows = [row("C", .codex, 3), row("B", .claudeCode, 2), row("A", .codex, 1)]
        var filter = SessionLogFilter()
        #expect(filter.apply(to: rows).map(\.id) == ["C", "B", "A"])
        filter.client = .codex; filter.query = "BETA"
        filter.sort = [KeyPathComparator(\SessionRow.title)]
        let result = SessionListResult(rows: filter.apply(to: rows))
        #expect(result.rows.map(\.id) == ["A", "C"])
        #expect(result.indices == ["A": 0, "C": 1] && result.perClient == [.codex: 2])
        #expect(result.requests == 4 && result.cost == 4 && result.unpriced)
        #expect(result.biggest?.id == "C" && result.longest?.id == "A")
    }
    @Test func timelineSamplesClosedZoomRangeAndKeepsFullRequestIndices() {
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        var timeline = SessionTimeline()
        for i in 0..<4000 {
            var e = UsageTests().event(vendor: .openai, at: start.addingTimeInterval(Double(i)), input: i == 3990 ? 100_000 : 10)
            e.model = i < 2000 ? "first" : "second"
            if i == 700 { e.kind = .background }
            timeline.records.append(AnalysisRecord(id: String(i), event: e, charge: LedgerCharge(Double(i % 8)), parts: [], title: "sample"))
        }
        let plot = TimelinePlotRows(timeline)
        #expect(plot.rows.count == 3999 && plot.indices["700"] == nil)
        #expect(plot.switches.map(\.id) == ["2000"])
        #expect(plot.overview.map(\.id) == SessionTimeline.sampled(timeline.requests).map(\.id))
        let range = start.addingTimeInterval(699)...start.addingTimeInterval(702)
        #expect(plot.sample(in: range).map(\.id) == ["699", "701", "702"])
        #expect(plot.sample(in: start...start).map(\.id) == ["0"])
    }

}
