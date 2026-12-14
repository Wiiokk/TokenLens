import SwiftUI
import Testing
@testable import TokenLens

struct PageMotionTests {
    @Test func rangeKeyboardNavigationStopsAtTheTwoEdges() {
        let ranges = TimeRange.allCases
        #expect(ranges.first?.neighbor(.left) == nil)
        #expect(ranges.last?.neighbor(.right) == nil)
        for (left, right) in zip(ranges, ranges.dropFirst()) {
            #expect(left.neighbor(.right) == right)
            #expect(right.neighbor(.left) == left)
            #expect(left.neighbor(.up) == nil)
        }
    }

    @Test func elapsedTimeShowsEveryBoostSecondWithoutRoundingUp() {
        #expect(LiveStrip.ago(-0.5, precise: true) == "0 秒前")
        #expect(LiveStrip.ago(9.8, precise: true) == "9 秒前")
        #expect(LiveStrip.ago(59.99, precise: true) == "59 秒前")
        #expect(LiveStrip.ago(60, precise: true) == "1分00秒前")
        #expect(LiveStrip.ago(123, precise: true) == "2分03秒前")
        #expect(LiveStrip.ago(3599, precise: true) == "59分59秒前")
        #expect(LiveStrip.ago(3600, precise: true) == "1 小时前")
        #expect(LiveStrip.ago(123) == "2 分钟前")
        #expect(LiveStrip.ago(.infinity, precise: true) == "—")
    }

    @MainActor @Test func navigationCentersIntrinsicPlaceholdersAndPreservesPageAlignment() throws {
        for size in [CGSize(width: 752, height: 560), CGSize(width: 1104, height: 720)] {
            // GeometryReader proposes the full split-view detail and anchors a smaller child at the top left.
            // Use a solid marker because ImageRenderer does not draw AppKit's progress indicator.
            let renderer = ImageRenderer(content: GeometryReader { _ in
                NavigationSurface(selection: Page.requests) {
                    Color.white.frame(width: 12, height: 12)
                }
            })
            renderer.proposedSize = ProposedViewSize(size)
            let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            #expect(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.alphaComponent == 1)
            #expect(bitmap.colorAt(x: 4, y: 4)?.alphaComponent == 0)

            let rows = ImageRenderer(content: GeometryReader { _ in
                NavigationSurface(selection: Page.requests) {
                    // A native table with a wide intrinsic minimum must keep its first column visible.
                    Color.white.frame(width: 12, height: 12)
                        .frame(width: 1400, height: 850, alignment: .topLeading)
                }
            })
            rows.proposedSize = ProposedViewSize(size)
            let rowBitmap = NSBitmapImageRep(cgImage: try #require(rows.cgImage))
            #expect(rowBitmap.colorAt(x: 4, y: 4)?.alphaComponent == 1)
            #expect(rowBitmap.colorAt(x: rowBitmap.pixelsWide / 2, y: rowBitmap.pixelsHigh / 2)?.alphaComponent == 0)
        }
    }

    @Test func everyArrivalHasAnIdleAndAccessibleFallback() {
        for region in ArrivalRegion.allCases where region != .fixed {
            #expect(region.animation(active: true, reduced: false, disabled: false) != nil)
            #expect(region.animation(active: false, reduced: false, disabled: false) == nil)
            #expect(region.animation(active: true, reduced: true, disabled: false) == nil)
            #expect(region.animation(active: true, reduced: false, disabled: true) == nil)
            #expect((0.2...0.4).contains(region.duration))
            #expect((0.5..<1).contains(region.opacity))
        }
    }

    @Test func rapidReversalsStayQuietUntilAFullIntervalAfterTheLastChange() {
        let gate = MotionCadence<Page>()
        #expect(gate.observe(.overview, at: 0) == .initial)
        let first = gate.observe(.requests, at: 1)
        #expect(first.animated && first.sequence == 1)
        #expect(!gate.observe(.overview, at: 1.10).animated)
        let reversed = gate.observe(.requests, at: 1.50)
        #expect(!reversed.animated && reversed.sequence == 3)
        #expect(gate.observe(.requests, at: 1.90) == reversed)
        #expect(!gate.observe(.overview, at: 2.149).animated)
        let boundary = 2.149 + MotionVisit.quietPeriod
        #expect(gate.observe(.requests, at: boundary).animated)
    }

    @Test func eachControlOwnsItsCooldownAndQuietVisitsNeverReplayOnRefresh() {
        let first = MotionCadence(initial: false), other = MotionCadence(initial: false)
        let opened = first.observe(true, at: 20)
        #expect(opened.permitsArrival(at: 20.02))
        #expect(!opened.permitsArrival(at: 20 + MotionVisit.quietPeriod))
        let returned = first.observe(false, at: 20.1)
        #expect(!returned.permitsArrival(at: 20.11))
        #expect(first.observe(false, at: 900) == returned)
        #expect(other.observe(true, at: 20.12).animated)
        let optional = MotionCadence<String?>(initial: nil)
        #expect(optional.observe(nil, at: 5) == .initial)
        #expect(optional.observe("one", at: 5.1).animated)
        #expect(!optional.observe(nil, at: 5.2).animated)
        #expect(optional.observe(nil, at: 6).sequence == 2)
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
        #expect(curve.duration < 1)
        #expect(Motion.CountCurve(from: 0, to: 1e15).duration <= 1.15)
        #expect(Motion.CountCurve(from: 100, to: 0).duration == small.duration)
        #expect(Motion.CountCurve(from: 1_000_000, to: 1_000_100).duration == small.duration)
        let values = (0...20).map { curve.value(time: curve.duration * (Double($0) / 20)) }
        let increments = zip(values, values.dropFirst()).map { $1 - $0 }
        #expect(zip(increments, increments.dropFirst()).allSatisfy { $0 > $1 && $1 > 0 })
        #expect((740_000...760_000).contains(values[5]))
        #expect((945_000...955_000).contains(values[10]))
        #expect(values.last == 1_000_000)
        for hz in [60, 120, 144] {
            let step = 1 / Double(hz)
            #expect(abs(curve.value(time: Double(hz / 2) * step) - curve.value(time: 0.5)) < 0.001)
        }
    }

    @Test func stopWhenRoundingAlreadyShowsTheFinalReading() throws {
        let curve = Motion.CountCurve(from: 100, to: 102)
        let format: (Double) -> String = { String(Int($0.rounded())) }
        let first = try #require(curve.frame(at: 0, finalText: "102", format: format))
        #expect(first == Motion.CountSample(value: 100, label: "100"))
        let halfway = curve.duration / 2
        #expect(curve.value(time: halfway) < 102)
        #expect(curve.frame(at: halfway, finalText: "102", format: format) == nil)
        #expect(curve.frame(at: curve.duration, finalText: "102", format: format) == nil)
    }

    @Test func amountFramesUseOnlyTheRealIntervalAndHonorPricingCoverage() throws {
        let amount = PricedAmount(value: 20.29, pricedRecords: 1, unpriced: 1)
        let format: (Double) -> String = { Fmt.coveredMoney(amount, value: $0, currency: .usd) }
        for (from, to) in [(10.01, 20.29), (20.29, 10.01)] {
            let curve = Motion.CountCurve(from: from, to: to)
            for step in 0...100 {
                let time = curve.duration * Double(step) / 100
                let sample = curve.value(time: time)
                #expect((10.01...20.29).contains(sample))
                if let frame = curve.frame(at: time, finalText: format(to), format: format) {
                    #expect(frame.value == sample && frame.label == format(sample))
                } else {
                    #expect(format(sample) == format(to))
                }
            }
            #expect(curve.value(time: -1) == from && curve.value(time: curve.duration + 1) == to)
        }
        let unknown = PricedAmount(unpriced: 1)
        let unpriced = Motion.CountCurve(from: 1, to: 2).frame(at: 0, finalText: "未定价") {
            Fmt.coveredMoney(unknown, value: $0, currency: .usd)
        }
        #expect(unpriced == nil)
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
        #expect(ArrivalRegion.fixed.offset == 0 && ArrivalRegion.fixed.opacity == 1)
        #expect(ArrivalRegion.fixed.animation(active: true, reduced: false, disabled: false) == nil)
        #expect(ArrivalRegion.heading.offset > 0)
        #expect(ArrivalRegion.page.offset > 0)
        #expect(ArrivalRegion.footer.duration > ArrivalRegion.heading.duration)
    }
}
