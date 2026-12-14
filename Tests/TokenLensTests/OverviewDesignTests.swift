import SwiftUI
import Testing
@testable import TokenLens

struct OverviewDesignTests {
    @Test func pairedCardsLeaveBothChartsEnoughSpace() {
        #expect(DashboardColumns.detailWidth(for: 681) == nil)
        for width in stride(from: CGFloat(682), through: 2048, by: 0.5) {
            guard let side = DashboardColumns.detailWidth(for: width) else {
                Issue.record("Missing model column at \(width)")
                return
            }
            #expect((266...388).contains(side))
            #expect(side.rounded() == side)
            #expect(width - side - DashboardColumns.gutter >= DashboardColumns.minChartWidth)
        }
    }

    @Test func ringMatchesClockwiseTokenSharesAndIgnoresTheHole() {
        let scale = TokenCompositionScale(Totals(input: 50, output: 25, cacheRead: 25))
        #expect(scale.sectors.map(\.kind) == [.cacheRead, .output, .input])
        #expect(scale.sectors.map(\.start) == [0, 0.25, 0.5])
        #expect(scale.sectors.map(\.end) == [0.25, 0.5, 1])
        #expect(scale.largest == .input)
        func kind(_ x: CGFloat, _ y: CGFloat) -> TokenKind? {
            scale.kind(at: CGPoint(x: x, y: y), diameter: 100, stroke: 10)
        }
        #expect(kind(50, 5) == .cacheRead)
        #expect(kind(95, 50) == .output)
        #expect(kind(50, 95) == .input)
        #expect(kind(5, 50) == .input)
        #expect(kind(50, 50) == nil)
        #expect(kind(2, 2) == nil)
    }

    @Test func tinySharesAreKeptAndEmptyRangesHaveNoLeader() throws {
        let empty = TokenCompositionScale(Totals())
        #expect(empty.sectors.isEmpty && empty.largest == nil)
        let large = TokenCompositionScale(Totals(input: 1, output: 2, cacheRead: 1_000_000_000))
        #expect(large.largest == .cacheRead)
        let last = try #require(large.sectors.last)
        #expect(last.start < last.end && last.end == 1)
        #expect(large.sectors.count == 3)
    }

    @MainActor @Test func compositionKeepsItsFootprintAcrossThemesAndDataChanges() throws {
        for width: CGFloat in [234, 256, 259, 260, 270, 276, 356] {
            for totals in [Totals(), Totals(output: 47_000), Totals(input: 250_001, output: 33_001, cacheRead: 1_000_000_000)] {
                for scheme in [ColorScheme.light, .dark] {
                    let panel = TokenComposition(totals: totals).frame(width: width)
                        .environment(\.colorScheme, scheme).environment(\.motionDisabled, true)
                    let image = try #require(ImageRenderer(content: panel).cgImage)
                    #expect(image.width == Int(width))
                    #expect(image.height == 110)
                }
            }
        }
    }
}
