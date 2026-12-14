import Foundation
import Testing
@testable import TokenLens

struct TrendInspectionTests {
    private var buckets: [Bucket] {
        var values = (0..<5).map { Bucket(date: Date(timeIntervalSince1970: Double($0) * 3600)) }
        values[1].totals.amount.add(0.0)
        values[2].totals.input = 20
        values[2].totals.amount.add(nil as Double?)
        values[4].totals.output = 10
        values[4].totals.amount.add(1.25)
        return values
    }

    @Test func gapsSplitCurvesWithoutResettingTotalsOrInventingZeroCost() {
        let tokens = TrendSeries(buckets, metric: .tokens)
        let fees = TrendSeries(buckets, metric: .cost)
        #expect(tokens.gaps == [.missing, nil, nil, .missing, nil])
        #expect(fees.gaps == [.missing, nil, .unpriced, .missing, nil])
        #expect(tokens.runs == [1..<3, 4..<5])
        #expect(fees.runs == [1..<2, 4..<5])
        #expect(tokens.value(4) == 30 && fees.value(4) == 1.25)
        #expect(TrendSeries([], metric: .cost).runs.isEmpty)
    }

    @MainActor @Test func cursorIgnoresLateExitAndTracksCentersAcrossDifferentWidths() {
        let series = TrendSeries(buckets, metric: .tokens).cumulative
        let cursor = TrendCursor()
        cursor.hover(series.index(at: 250, width: 500), from: .bars)
        #expect(cursor.selected == 2)
        cursor.hover(series.index(at: 150, width: 300), from: .cost)
        cursor.hover(nil, from: .bars)
        #expect(cursor.selected == 2)
        cursor.pin(2)
        cursor.hover(0, from: .tokens)
        #expect(cursor.selected == 2 && cursor.pinned)
        cursor.move(true, in: series)
        #expect(cursor.selected == 3)
        cursor.pin(3)
        #expect(cursor.selected == nil && !cursor.pinned)
        cursor.move(false, in: series)
        #expect(cursor.selected == 4)
        cursor.reset()
        #expect(cursor.selected == nil && !cursor.pinned)
    }
}
