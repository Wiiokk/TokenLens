import SwiftUI
import Testing
@testable import TokenLens

struct ShortPaceTests {
    private let end = Date(timeIntervalSince1970: 1_800_000_000)
    private var reset: Date { end.addingTimeInterval(86400) }

    private func receipt(_ secondsAgo: Double, tokens: Int = 200) -> CodexQuotaWork {
        .init(id: String(secondsAgo), date: end.addingTimeInterval(-secondsAgo), tokens: tokens, model: "test")
    }

    private func chart(_ items: [CodexQuotaWork], since: Double = 3600) -> QuotaPaceComparison? {
        .localTrend(items, since: end.addingTimeInterval(-since), now: end)
    }

    private func forecast(_ items: [CodexQuotaWork], series: [Double], step: Double = 5) -> (CodexQuotaForecast, CodexQuota.Window) {
        let window = CodexQuota.Window(id: "weekly", usedPercent: series.last!, minutes: 10_080, resetsAt: reset)
        let snapshot = CodexQuota(observedAt: end, planType: "pro", windows: [window], accountKey: "a")
        let readings = series.dropLast().enumerated().map { index, used in
            QuotaReading(source: "local", account: "a", window: "weekly", minutes: 10_080,
                         date: end.addingTimeInterval(Double(index + 1 - series.count) * step),
                         used: used, reset: reset, poolID: "codex", direct: true)
        }
        let result = CodexQuotaForecast.build(report: .init(id: "codex", label: "Codex", snapshot: snapshot),
                                              window: window, root: "local", readings: readings, work: items, at: end)
        return (result, window)
    }

    @Test func immediateLocalChartCannotSpendQuotaOrPredictAnETA() throws {
        let (f, window) = forecast([receipt(2)], series: [8])
        let projection = f.projection(window: window, observed: end, now: end)
        let local = try #require(projection.comparison)
        #expect(local.unit == .tokens && local.direction == nil && local.recent == 200)
        #expect(local.unobservedBins == 11 && local.bars.count == 12)
        #expect(projection.hasContent && projection.outcome == nil && projection.rate == nil)
        #expect(!f.projection(window: window, observed: end, now: end, paceWindow: .long).hasContent)
        #expect(!f.projection(window: window, observed: end, now: end.addingTimeInterval(118)).hasContent)
        let (flat, same) = forecast([receipt(1)], series: [8, 8, 8], step: 900)
        let steady = flat.projection(window: same, observed: end, now: end)
        #expect(steady.outcome == .steady && steady.comparison?.unit == .tokens)
    }

    @Test func receiptsStayInsideTheCurrentCycleAndRequireConfirmation() throws {
        var provisional = receipt(10)
        provisional.provisional = true
        var late = receipt(5)
        late.confirmedAt = end.addingTimeInterval(1)
        #expect(chart([receipt(120), provisional, late, receipt(-1)]) == nil)
        let filtered = try #require(chart([receipt(80), provisional, late, receipt(0)], since: 60))
        #expect(filtered.previous + filtered.recent == 200 && filtered.direction == nil)
        let (f, _) = forecast([receipt(25), receipt(1)], series: [92, 92, 5, 5], step: 10)
        #expect(f.shortComparison?.bars.reduce(0, +) == 200)
    }

    @Test func shortBurstsCompareEqualPeriodsAndPreserveRawAmounts() throws {
        for (span, expected) in [(30, 15), (60, 30), (120, 60)] {
            let items = (0...12).map { i in
                receipt(Double(span) * Double(12 - i) / 12, tokens: i <= 6 ? 100 : 200)
            }
            let local = try #require(chart(items))
            #expect(local.direction == .faster && local.period == Double(expected))
            #expect(local.previous == 600 && local.recent == 1_200)
            #expect(local.unobservedBins == 0 && !local.recentRateIsReliable)
        }
        let sparse = try #require(chart([receipt(125), receipt(80), receipt(50), receipt(0, tokens: 100_000)]))
        #expect(sparse.direction == nil && sparse.plotFraction(0) == 0)
        #expect(sparse.plotFraction(1_000) == 0.1 && sparse.plotFraction(100_000) == 1)
    }

    @Test func shortMeasurementsArriveBeforeTheOldCutoffWithoutExtrapolatingOneStep() throws {
        let (brief, window) = forecast([receipt(1)], series: (0...6).map { 20 + Double($0) * 0.1 })
        let early = brief.projection(window: window, observed: end, now: end)
        #expect(early.comparison?.period == 15 && early.comparison?.unit == .quota)
        #expect(early.outcome == nil && early.rate == nil)
        let (f, full) = forecast([receipt(1)], series: (0...12).map { 20 + Double($0) * 0.1 })
        let p = f.projection(window: full, observed: end, now: end)
        #expect(p.rateDuration == 60 && p.outcome != nil && p.comparison?.direction == .steady)
        #expect(f.refreshDates(at: end, paceWindow: .short).contains(end.addingTimeInterval(30)))
        #expect(!f.refreshDates(at: end, paceWindow: .long).contains(end.addingTimeInterval(30)))
        let (step, updated) = forecast([receipt(0)], series: Array(repeating: 10, count: 12) + [11])
        let result = step.projection(window: updated, observed: end, now: end)
        #expect(result.outcome == nil && result.comparison?.unit == .tokens)
    }

    @Test func shortAndLongUseSameReliableWeeklyETA() throws {
        let values = (0...30).map { 10 + Double($0 / 5) }
        let (f, window) = forecast([receipt(90), receipt(50), receipt(10), receipt(0)], series: values, step: 60)
        let short = f.projection(window: window, observed: end, now: end)
        let long = f.projection(window: window, observed: end, now: end, paceWindow: .long)
        #expect(short.comparison?.unit == .tokens && long.comparison?.period == 900)
        #expect(short.rate == long.rate && short.outcome == long.outcome && short.rateDuration == 1800)
        #expect(short.weightedRate && long.weightedRate)
    }

    @Test func twelveDisplaySlotsPreserveBothRawPeriodsAndRejectSamplingGaps() throws {
        for count in [4, 8, 12] {
            let readings = (0...count).map { i in
                CodexQuotaForecast.Point(date: end.addingTimeInterval(Double(i - count) * 120 / Double(count)),
                                         used: Double(i + i / 2))
            }
            let value = try #require(QuotaPaceComparison.shortTrend(readings))
            #expect(value.bars.count == count && value.plotBars.count == 12)
            #expect(abs(value.plotBars.prefix(6).reduce(0, +) - value.previous) < 1e-7)
            #expect(abs(value.plotBars.suffix(6).reduce(0, +) - value.recent) < 1e-7)
        }
        let interrupted = [120, 110, 100, 90, 0].enumerated().map { i, age in
            CodexQuotaForecast.Point(date: end.addingTimeInterval(-Double(age)), used: Double(i))
        }
        #expect(QuotaPaceComparison.shortTrend(interrupted) == nil)
    }

    private func sample(_ second: Int, period: Double = 60, unit: QuotaPaceComparison.Unit = .tokens,
                        direction: QuotaPaceComparison.Direction? = .faster) -> QuotaPaceComparison {
        .init(observed: end.addingTimeInterval(Double(second)), period: period, bars: [10, 20 + Double(second)],
              direction: direction, recentRateIsReliable: false, unit: unit)
    }

    @Test func frequentReceiptsPublishOnlyTheNewestAtTheMinuteBoundary() {
        let start = ContinuousClock.now
        var cadence = QuotaPaceCadence()
        cadence.receive(sample(0), now: end, at: start)
        #expect(cadence.displayed == sample(0))
        for second in 1..<60 {
            let tick = start.advanced(by: .seconds(second))
            let incoming = sample(second)
            cadence.receive(incoming, now: incoming.observed, at: tick)
            #expect(cadence.displayed == sample(0))
            #expect(cadence.deadline == start.advanced(by: .seconds(60)))
        }
        cadence.flush(now: end.addingTimeInterval(60), at: start.advanced(by: .seconds(60)))
        #expect(cadence.previous == sample(0) && cadence.displayed == sample(59))
        cadence.receive(sample(61), now: end.addingTimeInterval(61), at: start.advanced(by: .seconds(61)))
        cadence.receive(nil, now: end.addingTimeInterval(62), at: start.advanced(by: .seconds(62)))
        cadence.flush(now: end.addingTimeInterval(120), at: start.advanced(by: .seconds(120)))
        #expect(cadence.displayed == nil && cadence.previous == nil && cadence.deadline == nil)
    }

    @Test func incompleteWindowsWaitWithoutDelayingTheFirstReliableReading() {
        let start = ContinuousClock.now
        var cadence = QuotaPaceCadence()
        cadence.receive(sample(0, period: 15), now: end, at: start)
        #expect(cadence.displayed == nil && cadence.deadline == nil)
        cadence.receive(sample(1, direction: nil), now: end.addingTimeInterval(1), at: start.advanced(by: .seconds(1)))
        #expect(cadence.displayed == nil)
        let ready = sample(2, period: 30)
        cadence.receive(ready, now: ready.observed, at: start.advanced(by: .seconds(2)))
        #expect(cadence.displayed == ready)
    }

    @Test func changingBoostCancelsThePreviousClockAndKeepsEarlySamplesUnrated() {
        let start = ContinuousClock.now
        var cadence = QuotaPaceCadence()
        func update(_ second: Int, boost: Bool) {
            let value = sample(second, period: 15, direction: nil)
            cadence.receive(value, now: value.observed, at: start.advanced(by: .seconds(second)), boosted: boost)
        }
        update(0, boost: false)
        #expect(cadence.displayed == nil)
        update(1, boost: true)
        update(4, boost: true)
        #expect(cadence.displayed?.observed == sample(1).observed && cadence.displayed?.direction == nil)
        #expect(cadence.deadline == start.advanced(by: .seconds(6)))
        cadence.flush(now: end.addingTimeInterval(6), at: start.advanced(by: .seconds(6)))
        #expect(cadence.displayed?.observed == sample(4).observed)
        update(7, boost: true)
        update(8, boost: false)
        cadence.flush(now: end.addingTimeInterval(11), at: start.advanced(by: .seconds(11)))
        #expect(cadence.displayed == nil && cadence.deadline == nil)
    }

    @Test func consecutiveMeasuredMinutesKeepTheLastFrameForTheSweep() {
        let start = ContinuousClock.now
        var cadence = QuotaPaceCadence()
        let first = sample(0, unit: .quota)
        let second = sample(59, unit: .quota)
        cadence.receive(first, now: end, at: start)
        cadence.receive(second, now: second.observed, at: start.advanced(by: .seconds(59)))
        cadence.flush(now: end.addingTimeInterval(60.04), at: start.advanced(by: .milliseconds(60040)))
        #expect(cadence.displayed == second && cadence.previous == first)
    }

    @Test func expiryReturnsToSamplingAndNeverPublishesExpiredWork() {
        let start = ContinuousClock.now
        var cadence = QuotaPaceCadence()
        let early = sample(0, period: 30, unit: .quota)
        let later = sample(18, unit: .quota)
        cadence.receive(early, now: end, at: start)
        cadence.receive(later, now: later.observed, at: start.advanced(by: .seconds(18)))
        #expect(cadence.deadline == start.advanced(by: .seconds(30)))
        cadence.flush(now: end.addingTimeInterval(30), at: start.advanced(by: .seconds(30)))
        #expect(cadence.displayed == nil && cadence.deadline == start.advanced(by: .seconds(60)))
        cadence.flush(now: end.addingTimeInterval(60), at: start.advanced(by: .seconds(60)))
        #expect(cadence.displayed == later && cadence.previous == nil)
        cadence.receive(sample(61), now: end.addingTimeInterval(61), at: start.advanced(by: .seconds(61)))
        cadence.flush(now: end.addingTimeInterval(300), at: start.advanced(by: .seconds(300)))
        #expect(cadence.displayed == nil && cadence.deadline == nil)
    }

    @MainActor @Test func onlyOneChangedColumnTravelsAtATimeInLeftToRightOrder() {
        func cue(_ bars: [Double], unit: QuotaPaceComparison.Unit = .tokens) -> QuotaPaceBars.Cue {
            .init(.init(observed: end, period: 60, bars: bars, direction: .faster,
                        recentRateIsReliable: false, unit: unit), scale: 2)
        }
        let a = cue([30, 0, 3, 18, 30, 6, 40, 20, 5, 0, 3, 100])
        let b = cue([31, 9, 3, 0, 60, 6, 40, 20, 5, 0, 33, 100])
        let sequence = QuotaPaceBars.Sweep(from: a, to: b)
        let moving = a.heights.indices.filter { a.heights[$0] != b.heights[$0] }
        #expect(moving.count >= 4)
        for index in moving {
            let t = (CGFloat(index) + 0.5) / CGFloat(a.heights.count)
            for i in a.heights.indices {
                let phase = sequence.phase(at: i, progress: t)
                let expected: CGFloat = i == index ? 0.5 : i < index || !moving.contains(i) ? 1 : 0
                #expect(abs(phase - expected) < 1e-7)
                if i != index {
                    #expect(sequence.bounce(8, at: i, progress: t, baseline: 14) == .init(height: 8))
                }
            }
        }
        #expect(QuotaPaceBars.Sweep(from: a, to: a).phase(at: 0, progress: 0.1) == 1)
        #expect(!QuotaPaceBars.Sweep(from: a, to: cue([1, 3], unit: .quota)).compatible)
    }

    @MainActor @Test func scanMovesStationaryColumnsWithoutReplayingOldValues() {
        func cue(_ bars: [Double]) -> QuotaPaceBars.Cue {
            .init(.init(observed: end, period: 60, bars: bars, direction: .steady,
                        recentRateIsReliable: false), scale: 2)
        }
        let a = cue(Array(repeating: 40, count: 12))
        let b = cue([10] + Array(repeating: 40, count: 11))
        let sweep = QuotaPaceBars.Sweep(from: a, to: b)
        #expect(sweep.duration > 1.8)
        for i in 1..<12 {
            let t = (CGFloat(i) + 0.58) / 12
            #expect(sweep.phase(at: i, progress: t) == 1)
            #expect(sweep.bounce(8, at: i, progress: t, baseline: 14).lift > 2)
            let unchanged = QuotaPaceBars.Sweep(from: b, to: b)
            #expect(unchanged.bounce(8, at: i, progress: t, baseline: 14).lift > 2)
        }
    }

    @MainActor @Test func twelveBarSweepMovesOnlyOneBarAtOnce() {
        func cue(_ bars: [Double]) -> QuotaPaceBars.Cue {
            .init(.init(observed: end, period: 60, bars: bars, direction: .steady,
                        recentRateIsReliable: false), scale: 2)
        }
        let bars: [Double] = (0..<12).map { $0.isMultiple(of: 2) ? 10 : 40 }
        let sweep = QuotaPaceBars.Sweep(from: cue(bars), to: cue(Array(bars.reversed())))
        #expect(abs(sweep.duration - 1.92) < 0.001)
        func lift(_ i: Int, _ t: CGFloat) -> CGFloat {
            sweep.bounce(8, at: i, progress: t, baseline: 14).lift
        }
        for index in bars.indices {
            #expect(lift(index, 0) == 0 && lift(index, 1) == 0)
            let progress = (CGFloat(index) + 0.51) / CGFloat(bars.count)
            #expect(lift(index, progress) > 0)
            for other in bars.indices where other != index {
                #expect(lift(other, progress) == 0)
            }
        }
        #expect(lift(1, 1.51 / 12) < lift(0, 0.51 / 12))
        let handoff: CGFloat = 1 / 12
        #expect(lift(0, handoff) == 0)
        #expect(sweep.phase(at: 0, progress: handoff) == 1 && sweep.phase(at: 1, progress: handoff) == 0)
    }

    @MainActor @Test func onlyAnObservedIsolatedZeroGetsAFaintBridge() {
        let readings: [Double] = [0, 25, 0, 16, 0, 0, 25, 100, 0, 25, 25, 0]
        var sample = QuotaPaceComparison(observed: end, period: 60, bars: readings,
                                         direction: .slower, recentRateIsReliable: false, unit: .tokens)
        sample.unobservedBins = 1
        let cue = QuotaPaceBars.Cue(sample, scale: 2)
        #expect(cue.heights[0] == 0 && cue.opacity(at: 0) == 0)
        #expect(cue.heights[2] == 2.5 && cue.opacity(at: 2) == 0.38)
        #expect(cue.heights[8] == 3.5 && cue.opacity(at: 8) < cue.opacity(at: 7))
        #expect(cue.heights[4] == 1 && cue.heights[5] == 1 && cue.heights[11] == 1)
        #expect(sample.plotBars == readings && sample.previous == 41 && sample.recent == 175)
        sample.unobservedBins = 2
        #expect(QuotaPaceBars.Cue(sample, scale: 2).heights[2] == 1)
    }

    @MainActor @Test func chartInkSharesTheLabelCenterEvenWithOneTallSpike() {
        let examples: [[Double]] = [
            [22, 19, 20, 21, 21, 22, 19, 20, 21, 21, 22, 32],
            [18, 18, 18, 30, 28, 28, 28, 30, 28, 28, 28, 32],
            Array(repeating: 24, count: 12),
            Array(repeating: 0, count: 12)
        ]
        for scale: CGFloat in [1, 2] {
            for example in examples {
                let sample = QuotaPaceComparison(observed: end, period: 60,
                    bars: example.map { $0 * $0 }, direction: .steady, recentRateIsReliable: false)
                let cue = QuotaPaceBars.Cue(sample, scale: scale)
                let area = cue.heights.reduce(0, +)
                let center = cue.baseline - cue.heights.reduce(0) { $0 + $1 * $1 } / (2 * area)
                #expect(abs(center - 9) <= 0.5 / scale)
                #expect(cue.baseline * scale == (cue.baseline * scale).rounded())
                #expect(cue.heights.allSatisfy { $0 <= cue.baseline && cue.baseline <= 18 })
            }
        }
    }

    @MainActor @Test func scanCompressesSpringsAndSettlesOneRealBarAtATime() {
        let sample = QuotaPaceComparison(observed: end, period: 60,
            bars: [25, 25, 0, 25, 100, 25, 25, 25, 25, 25, 25, 25],
            direction: .steady, recentRateIsReliable: false)
        let cue = QuotaPaceBars.Cue(sample, scale: 2)
        let pass = QuotaPaceBars.Sweep(from: cue, to: cue)
        func pose(_ i: Int, _ t: CGFloat) -> QuotaPaceBars.Sweep.Pose {
            pass.bounce(cue.heights[i], at: i, progress: t, baseline: cue.baseline)
        }
        #expect(pose(0, 0.2 / 12).height < cue.heights[0])
        let peak = pose(0, 0.51 / 12)
        #expect(peak.lift > 2 && peak.height > cue.heights[0])
        #expect(pose(0, 1.0 / 12) == .init(height: cue.heights[0]))
        for step in 0...240 {
            let t = CGFloat(step) / 240
            let offsets = cue.heights.indices.map { pose($0, t) }
            #expect(offsets[2] == .init(height: cue.heights[2]))
            #expect(offsets.allSatisfy { $0.lift >= 0 && $0.height + $0.lift <= cue.baseline + 1e-6 })
            #expect(offsets.indices.filter { offsets[$0] != .init(height: cue.heights[$0]) }.count <= 1)
        }
    }

    @MainActor @Test func barsTravelFromTheirOwnHeightAndBounceOnlyOnGrowth() {
        func heights(_ start: CGFloat, _ end: CGFloat, grew: Bool) -> [CGFloat] {
            (0...100).map { QuotaPaceBars.height(from: start, to: end, grew: grew, progress: CGFloat($0) / 100, limit: 16) }
        }
        let rise = heights(3, 12, grew: true)
        #expect(rise.first == 3 && rise.last == 12 && rise[64] > 12)
        #expect(rise[64] - 12 > heights(11, 12, grew: true)[64] - 12)
        #expect(heights(4, 16, grew: true).allSatisfy { (4...16).contains($0) })
        let fall = heights(14, 4, grew: false)
        #expect(fall.first == 14 && fall.last == 4 && fall == fall.sorted(by: >))
        #expect(heights(8, 8, grew: false).allSatisfy { $0 == 8 })
        #expect(heights(3, 10, grew: false).allSatisfy { (3...10).contains($0) })
    }

    @MainActor @Test func trendBadgeShowsTheSameStateForLocalAndMeasuredSamples() throws {
        // A change in the source should update the tooltip, not replace the status badge.
        for direction: QuotaPaceComparison.Direction? in [.faster, .steady, .slower, nil] {
            func row(_ unit: QuotaPaceComparison.Unit) throws -> Data {
                let sample = QuotaPaceComparison(observed: end, period: 60, bars: [2, 4, 3, 1],
                                                 direction: direction, recentRateIsReliable: false, unit: unit)
                let line = QuotaPaceLine(comparison: sample, scenario: nil, now: end, basis: "")
                    .frame(width: 154, height: 18, alignment: .leading)
                    .environment(\.motionDisabled, true)
                // Compare glyphs and placement, independent of display color conversion.
                let renderer = ImageRenderer(content: line)
                renderer.scale = 2
                let image = try #require(renderer.cgImage)
                let bitmap = NSBitmapImageRep(cgImage: image)
                var mask = Data()
                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide {
                        let alpha = bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
                        mask.append(UInt8((alpha * 255).rounded()))
                    }
                }
                return mask
            }
            let local = try row(.tokens)
            let measured = try row(.quota)
            #expect(local.contains(where: { $0 > 0 }))
            #expect(local == measured)
        }
    }

    @MainActor @Test func compactLayoutPreservesRowHeight() throws {
        let result = try #require(chart((0...12).map { receipt(Double(12 - $0) * 10) }))
        for width: CGFloat in [154, 173, 192, 330] {
            for outcome: QuotaPaceLine.Scenario? in [nil, .until(end.addingTimeInterval(6900)), .throughReset(98.3)] {
                let row = QuotaPaceLine(comparison: result, scenario: outcome, now: end, basis: "测试")
                    .frame(width: width, alignment: .leading)
                let image = try #require(ImageRenderer(content: row).cgImage)
                #expect(image.height == 18 && image.width == Int(width))
            }
        }
    }

    @MainActor @Test func changingChartWindowDoesNotRequestALedgerReload() throws {
        let suite = "TokenLens.ShortPace." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.quotaPaceWindow == .automatic)
        var changes = 0
        settings.onChange = { changes += 1 }
        settings.quotaPaceWindow = .long
        #expect(changes == 0)
        #expect(AppSettings(defaults: defaults).quotaPaceWindow == .long)
    }
}
