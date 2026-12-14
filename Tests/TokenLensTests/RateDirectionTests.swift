import SwiftUI
import Testing
@testable import TokenLens

struct RateDirectionTests {
    private func trend(_ bins: [Int]) -> Pulse.RateDirection {
        var pulse = Pulse()
        pulse.perMinute = bins
        return pulse.rateDirection
    }

    @Test @MainActor func arrowMovesWithTheTrendAndSettlesInsideItsCell() {
        for direction in [Pulse.RateDirection.rising, .falling, .steady] {
            let timeline = KeyframeTimeline(initialValue: CGFloat.zero) { RateDirectionMark.bounce(for: direction) }
            let samples = (0...100).map { timeline.value(progress: Double($0) / 100) }
            #expect(samples.first == 0)
            #expect(abs(timeline.value(time: timeline.duration)) < 0.02)
            #expect(timeline.value(time: timeline.duration + 0.001) == 0)
            #expect(samples.allSatisfy { abs($0) <= 3.01 })
            if direction == .steady {
                #expect(timeline.duration == 0)
            } else {
                let sign: CGFloat = direction == .rising ? -1 : 1
                #expect(timeline.value(time: 0.11) * sign > 2.9)
                #expect(samples.contains { $0 * sign < -0.10 })
                #expect(timeline.duration < 0.5)
            }
        }
    }

    @Test func confirmsSuccessiveChangesOfTheRollingRate() {
        let rising = Array(1...21)
        #expect(trend(rising) == .rising)
        #expect(trend(Array(rising.reversed())) == .falling)
        #expect(trend(Array(repeating: 1_000, count: 39) + rising) == .rising)
        #expect(trend(Array(repeating: 0, count: 60)) == .steady)
    }

    @Test func doesNotDeclareATrendForNoiseOrASingleBurst() {
        #expect(trend((1...60).map { 1000 + $0 }) == .steady)
        #expect(trend((0..<60).map { $0.isMultiple(of: 2) ? 100 : 103 }) == .steady)
        for minute in 0..<21 {
            var burst = Array(repeating: 0, count: 21)
            burst[minute] = 1_000_000
            #expect(trend(burst) == .steady)
        }
        #expect(trend([]) == .steady)
    }
}
