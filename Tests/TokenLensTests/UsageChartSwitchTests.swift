import SwiftUI
import Testing
@testable import TokenLens

struct UsageChartSwitchTests {
    @Test func quickReversalsKeepTheHistogramContinuousAndSwapAxesWhileHidden() {
        let sequence: [CGFloat] = [0, 0.25, 0.47, 0.61, 0.33, 0.47, 0.75, 1]
        let phases = sequence.map(UsageChartPhase.init)
        #expect(phases[2].maximumHeight(124) == phases[5].maximumHeight(124))
        #expect(phases[2].axisOpacity == 0 && phases[3].axisOpacity == 0)
        #expect(phases[2].mode == .cumulative && phases[3].mode == .interval)
        #expect(phases.dropFirst().dropLast().allSatisfy { !$0.settled })
        #expect(UsageChartPhase(-0.01).settled && UsageChartPhase(1.01).settled)
        var previous: CGFloat = 0
        for index in 0...100 {
            let phase = UsageChartPhase(CGFloat(index) / 100)
            let height = phase.maximumHeight(124)
            #expect(height >= previous && height <= 124)
            #expect((0...1).contains(phase.axisOpacity))
            previous = height
        }
    }

    @Test func consecutiveActivationsReadCurrentSelection() {
        var mode = UsageChartMode.cumulative
        let press = { mode.toggle() }
        for index in 1...25 {
            press()
            #expect(mode == (index.isMultiple(of: 2) ? .cumulative : .interval))
        }
    }
}
