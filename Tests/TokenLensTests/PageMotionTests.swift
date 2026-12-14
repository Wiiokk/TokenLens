import SwiftUI
import Testing
@testable import TokenLens

struct PageMotionTests {
    @Test func everyArrivalHasAnIdleAndAccessibleFallback() {
        for region in ArrivalRegion.allCases {
            #expect(region.animation(active: true, reduced: false, disabled: false) != nil)
            #expect(region.animation(active: false, reduced: false, disabled: false) == nil)
            #expect(region.animation(active: true, reduced: true, disabled: false) == nil)
            #expect(region.animation(active: true, reduced: false, disabled: true) == nil)
            #expect((0.2...0.4).contains(region.duration))
            #expect((0.5..<1).contains(region.opacity))
        }
    }

    @Test func boostCountsFromVisibleValueThroughInterruptionsAndCorrections() {
        let initial = 1_203_488_923.0
        let idle = Motion.CountCurve(from: initial, to: initial)
        #expect(idle.duration == 0 && idle.value(time: 0) == initial)
        let first = Motion.CountCurve(from: initial, to: initial + 10_000)
        let visible = first.value(time: 0.21)
        #expect(visible > initial && visible < initial + 10_000)
        let next = Motion.CountCurve(from: visible, to: initial + 23_362)
        #expect(next.value(time: 0) == visible)
        #expect(next.value(time: next.duration) == initial + 23_362)
        let adjustment = Motion.CountCurve(from: next.value(time: 0.18), to: 0.01)
        let samples = (0...100).map { adjustment.value(time: adjustment.duration * (Double($0) / 100)) }
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0 >= $1 })
        #expect(samples.last == 0.01)
    }

    @Test func boostStartsFastAndEachSuccessiveTimeSliceAddsLess() {
        let curve = Motion.CountCurve(from: 0, to: 1_000_000)
        let small = Motion.CountCurve(from: 0, to: 100)
        #expect(curve.duration > small.duration)
        #expect(curve.duration > 1)
        #expect(Motion.CountCurve(from: 0, to: 1e15).duration <= 1.65)
        let values = (0...20).map { curve.value(time: curve.duration * (Double($0) / 20)) }
        let increments = zip(values, values.dropFirst()).map { $1 - $0 }
        #expect(zip(increments, increments.dropFirst()).allSatisfy { $0 > $1 && $1 > 0 })
        #expect((630_000...640_000).contains(values[5]))
        #expect((910_000...920_000).contains(values[10]))
        #expect(values.last == 1_000_000)
        for hz in [60, 120, 144] {
            let step = 1 / Double(hz)
            #expect(abs(curve.value(time: Double(hz / 2) * step) - curve.value(time: 0.5)) < 0.001)
        }
    }

    @Test func onlyDigitPositionsBounceAndReturnToTheirBaseline() {
        #expect(Motion.digitLift(progress: 0.18, fromRight: 0) > Motion.digitLift(progress: 0.18, fromRight: 5))
        #expect(Motion.digitLift(progress: 0.71, fromRight: 0) < 0)
        for column in 0...12 {
            #expect(Motion.digitLift(progress: 0, fromRight: column) == 0)
            #expect(Motion.digitLift(progress: 1, fromRight: column) == 0)
        }
    }

    @MainActor @Test func liveDigitsPreferTheCurrentDisplaysPeakRefreshRate() {
        for hz in [48, 60, 75, 90, 120, 144, 165, 240] {
            let range = CountDisplayLink.range(maximum: hz)
            #expect(range.maximum == Float(hz))
            #expect(range.preferred == Float(hz))
            #expect(range.minimum <= range.maximum)
        }
        #expect(CountDisplayLink.range(maximum: 0) == .default)
    }

    @Test func boostWaveCoversTheFarthestCorner() {
        let size = CGSize(width: 960, height: 620)
        let origin = CGPoint(x: 751, y: 78)
        let radius = BoostWave.radius(from: origin, in: size)
        let centered = BoostWave.radius(from: CGPoint(x: 480, y: 310), in: size)
        #expect(abs(radius * radius - CGFloat(751 * 751 + 542 * 542)) < 0.0001)
        #expect(abs(centered * centered - CGFloat(480 * 480 + 310 * 310)) < 0.0001)
    }

    @Test func tablesAndFlowKeepHitTargetsAlignedWhileControlsMove() {
        #expect(ArrivalRegion.fixed.offset == 0)
        #expect(ArrivalRegion.heading.offset > 0)
        #expect(ArrivalRegion.page.offset > 0)
        #expect(ArrivalRegion.footer.duration > ArrivalRegion.heading.duration)
    }
}
