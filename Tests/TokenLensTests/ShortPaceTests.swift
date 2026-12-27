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
        #expect(f.refreshDates(at: end, paceWindow: .long).contains(end.addingTimeInterval(30)))
        #expect(f.projection(window: full, observed: end, now: end, paceWindow: .long).rate == p.rate)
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

    @Test func frequentReceiptsPublishOnlyTheNewestAtTheSweepBoundary() {
        let start = ContinuousClock.now
        var rotation = QuotaPaceRotation()
        for second in 0..<30 {
            let incoming = sample(second)
            rotation.receive(.init(fallback: incoming, horizons: nil, boosted: false),
                             now: incoming.observed, at: start.advanced(by: .seconds(second)))
            #expect(rotation.active == sample(0))
            if second > 0 { #expect(rotation.deadline == start.advanced(by: .seconds(30))) }
        }
        rotation.flush(now: end.addingTimeInterval(30), at: start.advanced(by: .seconds(30)))
        #expect(rotation.scanOrigin == sample(0) && rotation.active == sample(29))
        rotation.receive(.init(fallback: sample(31), horizons: nil, boosted: false),
                         now: end.addingTimeInterval(31), at: start.advanced(by: .seconds(31)))
        rotation.receive(.init(fallback: nil, horizons: nil, boosted: false),
                         now: end.addingTimeInterval(32), at: start.advanced(by: .seconds(32)))
        rotation.flush(now: end.addingTimeInterval(60), at: start.advanced(by: .seconds(60)))
        #expect(rotation.active == nil && rotation.scanOrigin == nil && rotation.deadline == nil)
    }

    @Test func incompleteWindowsWaitWithoutDelayingTheFirstReliableReading() {
        let start = ContinuousClock.now
        var state = QuotaPaceRotation()
        for item in [sample(0, period: 15), sample(1, direction: nil), sample(2, period: 30)] {
            state.receive(.init(fallback: item, horizons: nil, boosted: false),
                          now: item.observed, at: start.advanced(by: .seconds(item.observed.timeIntervalSince(end))))
            if item.period == 30 { #expect(state.active == item) }
            else { #expect(state.active == nil && state.deadline == nil) }
        }
    }

    @Test func changingBoostCancelsThePreviousClockAndKeepsEarlySamplesUnrated() {
        let start = ContinuousClock.now
        var state = QuotaPaceRotation()
        func update(_ second: Int, boost: Bool) {
            let value = sample(second, period: 15, direction: nil)
            state.receive(.init(fallback: value, horizons: nil, boosted: boost),
                          now: value.observed, at: start.advanced(by: .seconds(second)))
        }
        update(0, boost: false)
        #expect(state.active == nil)
        update(1, boost: true)
        update(4, boost: true)
        #expect(state.active?.observed == sample(1).observed && state.active?.direction == nil)
        #expect(state.deadline == start.advanced(by: .seconds(31)))
        state.flush(now: end.addingTimeInterval(31), at: start.advanced(by: .seconds(31)))
        #expect(state.active?.observed == sample(4).observed)
        update(32, boost: true)
        update(33, boost: false)
        state.flush(now: end.addingTimeInterval(61), at: start.advanced(by: .seconds(61)))
        #expect(state.active == nil && state.deadline == nil)
    }

    @Test func consecutiveMeasuredReadingsKeepTheLastFrameForTheSweep() {
        let start = ContinuousClock.now
        var state = QuotaPaceRotation()
        let first = sample(0, period: 30, unit: .quota)
        let second = sample(29, period: 30, unit: .quota)
        state.receive(.init(fallback: first, horizons: nil, boosted: false), now: end, at: start)
        state.receive(.init(fallback: second, horizons: nil, boosted: false),
                      now: second.observed, at: start.advanced(by: .seconds(29)))
        state.flush(now: end.addingTimeInterval(30.04), at: start.advanced(by: .milliseconds(30040)))
        #expect(state.active == second && state.scanOrigin == first)
    }

    @Test func expiryReturnsToSamplingAndNeverPublishesExpiredWork() {
        let start = ContinuousClock.now
        var state = QuotaPaceRotation()
        let early = sample(0, period: 30, unit: .quota)
        let later = sample(18, unit: .quota)
        state.receive(.init(fallback: early, horizons: nil, boosted: false), now: end, at: start)
        state.receive(.init(fallback: later, horizons: nil, boosted: false),
                      now: later.observed, at: start.advanced(by: .seconds(18)))
        #expect(state.deadline == start.advanced(by: .seconds(30)))
        state.flush(now: end.addingTimeInterval(30), at: start.advanced(by: .seconds(30)))
        #expect(state.active == later && state.scanOrigin == early)
        state.receive(.init(fallback: sample(31), horizons: nil, boosted: false),
                      now: end.addingTimeInterval(31), at: start.advanced(by: .seconds(31)))
        state.flush(now: end.addingTimeInterval(300), at: start.advanced(by: .seconds(300)))
        #expect(state.active == nil && state.deadline == nil)
    }

    @MainActor private func cue(_ bars: [Double], scale: CGFloat = 2,
                                unit: QuotaPaceComparison.Unit = .tokens) -> QuotaPaceBars.Cue {
        .init(.init(observed: end, period: 60, bars: bars, direction: .steady,
                    recentRateIsReliable: false, unit: unit), scale: scale)
    }

    @MainActor @Test func sweepHasOneTravellingCrestAndOverlappingTails() {
        let frame = cue(Array(repeating: 40, count: 12))
        let pass = QuotaPaceBars.Sweep(from: frame, to: frame)
        #expect((1.25...1.32).contains(pass.duration))
        func extensionAt(_ i: Int, _ seconds: Double) -> CGFloat {
            pass.column(at: i, progress: seconds / pass.duration).height - frame.heights[i]
        }
        for i in frame.heights.indices {
            let peak = Double(i) * QuotaPaceBars.Sweep.stride + QuotaPaceBars.Sweep.crest
            #expect(extensionAt(i, 0) == 0 && extensionAt(i, pass.duration) == 0)
            #expect((1.5...1.9).contains(extensionAt(i, peak)))
            #expect(extensionAt(i, peak + 0.105) < 0)
            #expect(pass.column(at: i, progress: peak / pass.duration).scan > 0.99)
            if i < 11 {
                let handoff = peak + QuotaPaceBars.Sweep.stride / 2
                #expect(extensionAt(i, handoff) > 0.65 && extensionAt(i + 1, handoff) > 0.65)
                #expect(pass.column(at: i, progress: handoff / pass.duration).scan > 0)
                #expect(pass.column(at: i + 1, progress: handoff / pass.duration).scan > 0)
                // The next bar has started by the crest, but remains low.
                let next = extensionAt(i + 1, peak)
                #expect(next > 0 && next < 0.15)
                #expect(pass.column(at: i + 1, progress: peak / pass.duration).scan > 0)
            }
        }
        // Check the whole interval, including between keyframes. A dead frame
        // here is the visible pause between consecutive columns.
        let firstPeak = QuotaPaceBars.Sweep.crest
        let lastPeak = firstPeak + Double(frame.heights.count - 1) * QuotaPaceBars.Sweep.stride
        for hz in [60, 120] {
            for tick in 0...Int(pass.duration * Double(hz)) {
                let time = Double(tick) / Double(hz)
                let offsets = frame.heights.indices.map { extensionAt($0, time) }
                #expect(offsets.filter { $0 > 0 }.count <= 2)
                if (firstPeak...lastPeak).contains(time) {
                    #expect((offsets.max() ?? 0) > 0.8)
                    let glow = frame.heights.indices.map { pass.column(at: $0, progress: time / pass.duration).scan }
                    #expect((glow.max() ?? 0) > 0.65)
                }
            }
        }
    }

    @MainActor @Test func scanStaysOnTheBarAndNeverFlashesAtTheEnds() {
        let frame = cue([1, 4, 9, 16, 25, 36, 49, 64, 72, 81, 90, 100])
        let pass = QuotaPaceBars.Sweep(from: frame, to: frame)
        for i in frame.heights.indices {
            var last: CGFloat = 0
            for step in 0...240 {
                let column = pass.column(at: i, progress: Double(step) / 240)
                #expect(column.height - frame.heights[i] <= 3.07)
                #expect(column.opacity == 1 && (0...1).contains(column.scan))
                #expect(abs(column.scan - last) < 0.2)
                if step == 0 || step == 240 { #expect(column.scan == 0) }
                last = column.scan
            }
        }
    }

    @MainActor @Test func sweepSkipsUnobservedAndZeroBinsWithoutPausing() {
        var sample = QuotaPaceComparison(observed: end, period: 60,
            bars: [0, 25, 0, 25, 0, 0, 0, 0, 25, 0, 0, 0], direction: .steady, recentRateIsReliable: false)
        sample.unobservedBins = 1
        let frame = QuotaPaceBars.Cue(sample, scale: 2)
        let pass = QuotaPaceBars.Sweep(from: frame, to: frame)
        #expect(abs(pass.duration - (2 * QuotaPaceBars.Sweep.stride + QuotaPaceBars.Sweep.settle)) < 1e-6)
        for (rank, i) in [1, 3, 8].enumerated() {
            let t = (Double(rank) * QuotaPaceBars.Sweep.stride + QuotaPaceBars.Sweep.crest) / pass.duration
            #expect(pass.column(at: i, progress: t).height > frame.heights[i])
        }
        for step in 0...80 {
            for i in [0, 2, 4, 5, 6, 7, 9, 10, 11] {
                let column = pass.column(at: i, progress: Double(step) / 80)
                #expect(column.height == frame.heights[i] && column.opacity == frame.opacity(at: i))
                #expect(column.scan == 0)
            }
        }
    }

    @MainActor @Test func readingChangesSettleInOrderAndStayWithinTheChart() {
        let old = cue([30, 0, 3, 18, 30, 6, 40, 20, 5, 0, 3, 100])
        let new = cue([31, 9, 3, 0, 60, 6, 40, 20, 5, 0, 33, 100])
        let pass = QuotaPaceBars.Sweep(from: old, to: new)
        #expect(pass.compatible)
        for i in new.heights.indices {
            #expect(pass.column(at: i, progress: 0) == .init(height: old.heights[i], opacity: old.opacity(at: i)))
            #expect(pass.column(at: i, progress: 1) == .init(height: new.heights[i], opacity: new.opacity(at: i)))
            for step in 1..<100 {
                let column = pass.column(at: i, progress: Double(step) / 100)
                #expect((0...new.baseline).contains(column.height) && (0...1).contains(column.opacity))
            }
        }
        let other = cue([3, 8], unit: .quota)
        let different = QuotaPaceBars.Sweep(from: old, to: other)
        #expect(!different.compatible)
        #expect(different.column(at: 0, progress: 0).height == other.heights[0])
        let smaller = cue([36, 100])
        let shrinking = QuotaPaceBars.Sweep(from: cue([49, 100]), to: smaller)
        let steady = QuotaPaceBars.Sweep(from: smaller, to: smaller)
        let peak = QuotaPaceBars.Sweep.crest / shrinking.duration
        #expect(shrinking.column(at: 0, progress: peak).height < steady.column(at: 0, progress: peak).height)
    }

    @MainActor @Test func onlyAnObservedIsolatedZeroGetsAFaintBridge() {
        let readings: [Double] = [0, 25, 0, 16, 0, 0, 25, 100, 0, 25, 25, 0]
        var sample = QuotaPaceComparison(observed: end, period: 60, bars: readings,
                                         direction: .slower, recentRateIsReliable: false, unit: .tokens)
        sample.unobservedBins = 1
        let cue = QuotaPaceBars.Cue(sample, scale: 2)
        #expect(cue.heights[0] == 0 && cue.opacity(at: 0) == 0)
        #expect(cue.heights[2] == 2.5 && cue.opacity(at: 2) == 0.38)
        #expect(cue.heights[8] == 3 && cue.opacity(at: 8) < cue.opacity(at: 7))
        #expect(cue.heights[4] == 1 && cue.heights[5] == 1 && cue.heights[11] == 1)
        #expect(sample.plotBars == readings && sample.previous == 41 && sample.recent == 175)
        sample.unobservedBins = 2
        #expect(QuotaPaceBars.Cue(sample, scale: 2).heights[2] == 1)
    }

    @MainActor @Test func sweepTintsTheFillWithoutAWhiteEdgeOrSpill() throws {
        let frame = cue(Array(repeating: 25, count: 12))
        let pass = QuotaPaceBars.Sweep(from: frame, to: frame)
        let peak = (7 * QuotaPaceBars.Sweep.stride + QuotaPaceBars.Sweep.crest) / pass.duration
        for scheme in [ColorScheme.light, .dark] {
            func bitmap(_ progress: CGFloat) throws -> NSBitmapImageRep {
                let plot = QuotaPaceBars.plot(pass, progress: progress, scale: 2)
                    .frame(width: 47, height: 18).environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: plot)
                renderer.scale = 2
                return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            }
            let rest = try bitmap(0)
            let lit = try bitmap(peak)
            // At 2x the eighth column occupies x=56…61, followed by a 2 px gap.
            let base = try #require(rest.colorAt(x: 59, y: 16)?.usingColorSpace(.sRGB))
            let fill = try #require(lit.colorAt(x: 59, y: 16)?.usingColorSpace(.sRGB))
            #expect(fill != base && fill.alphaComponent == base.alphaComponent)
            for x in 56...61 {
                let pixel = try #require(lit.colorAt(x: x, y: 16)?.usingColorSpace(.sRGB))
                #expect(pixel.blueComponent > pixel.redComponent)
            }
            #expect(lit.colorAt(x: 62, y: 16)?.alphaComponent == 0)
        }
    }

    @MainActor @Test func barFeetStayOnOnePixelRowEvenWhenReadingsChange() throws {
        for scale: CGFloat in [1, 2] {
            let old = cue(Array(repeating: 25, count: 12), scale: scale)
            let new = cue([25, 100, 25, 16, 25, 16, 25, 16, 25, 25, 25, 25], scale: scale)
            let pass = QuotaPaceBars.Sweep(from: old, to: new)
            #expect(old.baseline == new.baseline && new.baseline * scale == (new.baseline * scale).rounded())
            #expect(new.baseline >= (new.heights.max() ?? 0) + 2)
            #expect(abs(new.baseline - 11 / 2.0 - 9) <= 0.5 / scale)
            for step in 0...40 {
                let plot = QuotaPaceBars.plot(pass, progress: CGFloat(step) / 40, scale: scale)
                    .frame(width: 47, height: 18)
                let renderer = ImageRenderer(content: plot)
                renderer.scale = scale
                let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
                for i in new.heights.indices {
                    let x = Int((CGFloat(i) * 4 + 1.5) * scale)
                    let foot = (0..<bitmap.pixelsHigh).last { y in
                        (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.25
                    }
                    #expect(foot == Int(new.baseline * scale) - 1)
                }
            }
        }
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
