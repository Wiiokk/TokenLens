import SwiftUI
import Testing
@testable import TokenLens

struct PaceRotationTests {
    private let end = Date(timeIntervalSince1970: 1_800_000_000)
    private let start = ContinuousClock.now

    private func sample(_ seconds: Int, long: Bool) -> QuotaPaceComparison {
        .init(observed: end.addingTimeInterval(Double(seconds)), period: long ? 450 : 90,
              bars: Array(repeating: 1, count: 12), direction: long ? .faster : .steady,
              recentRateIsReliable: false, unit: .tokens)
    }

    private func pair(_ second: Int, boost: Bool = false) -> QuotaPaceRotation.Input {
        .init(fallback: nil, horizons: .init(short: sample(second, long: false), long: sample(second, long: true)), boosted: boost)
    }

    @Test func incomingWorkDoesNotPostponeRotationOrAccelerateTheRefresh() {
        for boost in [false, true] {
            var state = QuotaPaceRotation()
            for second in 0...125 {
                let t = start.advanced(by: .seconds(second))
                state.receive(pair(second, boost: boost), now: end.addingTimeInterval(Double(second)), at: t)
                #expect(state.showingLong == (60..<120).contains(second))
                let refresh = 30
                #expect(state.active?.observed == end.addingTimeInterval(Double(second / refresh * refresh)))
            }
        }
    }

    @Test func eachPublicationSweepsFromTheActualVisibleFrameEvenAtTheMinuteFlip() {
        for boost in [false, true] {
            var state = QuotaPaceRotation()
            for second in 0...125 {
                let tick = start.advanced(by: .seconds(second))
                let now = end.addingTimeInterval(Double(second))
                state.receive(pair(second, boost: boost), now: now, at: tick)
                state.flush(now: now, at: tick)
                #expect(state.scanNumber == second / 30)
                #expect(state.showingLong == (60..<120).contains(second))
                if second.isMultiple(of: 30), second > 0 {
                    let prior = second - 30
                    #expect(state.scanOrigin == sample(prior, long: (60..<120).contains(prior)))
                    #expect(state.active == sample(second, long: state.showingLong))
                }
            }
        }
    }

    @Test func noLightTimerWhenMotionIsOffOrWaitingForSamples() {
        var state = QuotaPaceRotation()
        var input = pair(0)
        input.motion = false
        state.receive(input, now: end, at: start)
        #expect(state.deadline == start.advanced(by: .seconds(60)))
        state.flush(now: end.addingTimeInterval(60), at: start.advanced(by: .seconds(60)))
        #expect(state.showingLong && state.scanNumber == 0)
        state.receive(.init(fallback: nil, horizons: nil, boosted: true), now: end, at: start)
        #expect(state.deadline == nil)
    }

    @Test func rotatesWithoutNewReceiptsAndStopsWhenStale() {
        var state = QuotaPaceRotation()
        state.receive(pair(0), now: end, at: start)
        #expect(state.deadline == start.advanced(by: .seconds(60)))
        for second in [59, 60, 119] {
            state.flush(now: end.addingTimeInterval(Double(second)), at: start.advanced(by: .seconds(second)))
            #expect(state.showingLong == (second >= 60))
            #expect(state.active?.direction == (second >= 60 ? .faster : .steady))
        }
        state.flush(now: end.addingTimeInterval(120), at: start.advanced(by: .seconds(120)))
        #expect(state.deadline == nil && state.active == nil)
    }

    @Test func losingOneSeriesDoesNotRestartTheSurvivingPhase() {
        for loseShort in [false, true] {
            var state = QuotaPaceRotation()
            state.receive(pair(0), now: end, at: start)
            let gap = loseShort ? 30 : 59
            let lone = QuotaPaceHorizons(short: loseShort ? nil : sample(gap, long: false),
                                         long: loseShort ? sample(gap, long: true) : nil)
            state.receive(.init(fallback: nil, horizons: lone, boosted: false),
                          now: end.addingTimeInterval(Double(gap)), at: start.advanced(by: .seconds(gap)))
            #expect(state.switchAt == nil && state.showingLong == loseShort)
            state.receive(pair(60), now: end.addingTimeInterval(60), at: start.advanced(by: .seconds(60)))
            #expect(state.showingLong)
            #expect(state.switchAt == start.advanced(by: .seconds(loseShort ? 90 : 120)))
        }
    }

    @Test func denseAccountReadingsPublishAtTheSweepBoundaryOnlyWhileSupported() {
        func reading(_ second: Int) -> QuotaPaceRotation.Input {
            let short = QuotaPaceComparison(observed: end.addingTimeInterval(Double(second)), period: 30,
                                             bars: Array(repeating: 0.1, count: 12), direction: .steady,
                                             recentRateIsReliable: true, unit: .quota)
            var long = sample(second, long: true)
            long.unit = .quota
            return .init(fallback: nil, horizons: .init(short: short, long: long), boosted: false)
        }
        var state = QuotaPaceRotation()
        for second in stride(from: 0, through: 55, by: 5) {
            let date = end.addingTimeInterval(Double(second))
            let tick = start.advanced(by: .seconds(second))
            state.flush(now: date, at: tick)
            state.receive(reading(second), now: date, at: tick)
            #expect(!state.showingLong && state.active?.observed == end.addingTimeInterval(second < 30 ? 0 : 25))
        }
        state.flush(now: end.addingTimeInterval(60), at: start.advanced(by: .seconds(60)))
        #expect(state.showingLong && state.displayed.short?.observed == end.addingTimeInterval(55))
        state.flush(now: end.addingTimeInterval(85), at: start.advanced(by: .seconds(85)))
        #expect(state.displayed.short == nil && state.switchAt == nil)
        state.flush(now: end.addingTimeInterval(120), at: start.advanced(by: .seconds(120)))
        #expect(state.showingLong)
    }

    @MainActor @Test func leavesAreStaggeredAndNeverMoveTheLabel() throws {
        #expect(QuotaFlapFace.phase(0.1, trailing: false) > 0)
        #expect(QuotaFlapFace.phase(0.1, trailing: true) == 0)
        for trailing in [false, true] {
            #expect(QuotaFlapFace.phase(0, trailing: trailing) == 0)
            #expect(QuotaFlapFace.phase(1, trailing: trailing) == 1)
        }
        for long in [false, true] {
            for t: CGFloat in [0, 0.2, 0.4, 0.7, 0.85, 1] {
                let view = QuotaFlapFace(long: long, progress: t)
                let image = try #require(ImageRenderer(content: view).cgImage)
                #expect(image.width == 29 && image.height == 16)
            }
        }
    }

    @Test func noRotationWithOneScaleOrMixedUnits() {
        let short = sample(0, long: false)
        var other = sample(0, long: true)
        other.unit = .quota
        for horizons in [QuotaPaceHorizons(short: short), .init(long: other), .init(short: short, long: other),
                         .init(short: short, long: short)] {
            var state = QuotaPaceRotation()
            state.receive(.init(fallback: nil, horizons: horizons, boosted: false), now: end, at: start)
            #expect(state.active != nil && state.switchAt == nil)
        }
    }

    @Test func dualLimitsShowComplementaryTrendsWithoutDuplicatingTheOnlySample() {
        let session = CodexQuota.Window(id: "primary", usedPercent: 31, minutes: 300, resetsAt: end.addingTimeInterval(300))
        let week = CodexQuota.Window(id: "secondary", usedPercent: 54, minutes: 10_080, resetsAt: end.addingTimeInterval(3600))
        let windows = [week, session]
        #expect(QuotaPacePlacement.codex(session, among: windows, at: end) == .shortOnly)
        #expect(QuotaPacePlacement.codex(week, among: windows, at: end) == .longOnly)
        #expect(QuotaPacePlacement.codex(week, among: windows, at: end.addingTimeInterval(300)) == .rotating)
        #expect(QuotaPacePlacement.codex(week, among: [week], at: end) == .rotating)
        let exhausted = CodexQuota.Window(id: "primary", usedPercent: 100, minutes: 300, resetsAt: session.resetsAt)
        #expect(QuotaPacePlacement.codex(week, among: [week, exhausted], at: end) == .rotating)

        for window in windows {
            var state = QuotaPaceRotation()
            var input = pair(0)
            input.placement = .codex(window, among: windows, at: end)
            state.receive(input, now: end, at: start)
            state.flush(now: end.addingTimeInterval(60), at: start.advanced(by: .seconds(60)))
            #expect(state.active == sample(0, long: window == week))
            #expect(state.switchAt == nil)
            let other = sample(0, long: window != week)
            let sparse = QuotaPaceRotation.Input(fallback: other, horizons: .init(), boosted: false, placement: input.placement)
            #expect(sparse.eligible(at: end) == .init())
            #expect(QuotaPaceRotation.Input(fallback: other, horizons: nil, boosted: false,
                                            placement: input.placement).eligible(at: end).short == other)
        }
    }

    @Test func displayWindowsNeverChangeTheAccountProjection() {
        let window = CodexQuota.Window(id: "weekly", usedPercent: 44, minutes: 10_080,
                                       resetsAt: end.addingTimeInterval(86400))
        var forecast = CodexQuotaForecast(sampleCount: 20, duration: 3600, pointsPerSecond: 0.002, trace: [])
        forecast.lastActivity = end
        forecast.horizons = pair(0).horizons!
        let auto = forecast.projection(window: window, observed: end, now: end, paceWindow: .automatic)
        let manual = forecast.projection(window: window, observed: end, now: end, paceWindow: .short)
        #expect(auto.horizons == forecast.horizons && manual.horizons == nil)
        #expect(auto.rate == manual.rate && auto.rateDuration == manual.rateDuration)
        #expect(auto.outcome != nil && auto.outcome == manual.outcome)
        var uncalibrated = CodexQuotaForecast(sampleCount: 20, duration: 3600, pointsPerSecond: nil, trace: [])
        uncalibrated.lastActivity = end
        uncalibrated.horizons = forecast.horizons
        #expect(uncalibrated.projection(window: window, observed: end, now: end, paceWindow: .automatic).outcome == nil)
    }

    @MainActor @Test func spansArePreciseAndFitNarrowMeters() throws {
        #expect(QuotaPaceLine.intervalLabel(90) == "1 分 30 秒")
        #expect(QuotaPaceLine.intervalLabel(450) == "7 分 30 秒")
        for width: CGFloat in [154, 173, 192, 304, 360] {
            for long in [false, true] {
                let value = sample(0, long: long)
                let view = QuotaPaceLine(comparison: value, scenario: .until(end.addingTimeInterval(6_120)),
                                         now: end, basis: "测试", horizons: long ? .init(long: value) : .init(short: value))
                    .frame(width: width, alignment: .leading).environment(\.motionDisabled, true)
                let image = try #require(ImageRenderer(content: view).cgImage)
                #expect(image.height == 18 && image.width == Int(width))
            }
        }
    }
}

extension PaceRotationTests {
    @Test func noEmptySweepsDuplicateCallbacksOrCatchUpBurst() {
        var state = QuotaPaceRotation()
        state.receive(pair(0), now: end, at: start)
        for second in [30, 45] {
            state.flush(now: end.addingTimeInterval(Double(second)), at: start.advanced(by: .seconds(second)))
            #expect(state.scanNumber == 0)
        }
        state.receive(pair(59), now: end.addingTimeInterval(59), at: start.advanced(by: .seconds(59)))
        #expect(state.deadline == start.advanced(by: .seconds(60)))
        #expect(state.scanNumber == 0)
        let boundary = start.advanced(by: .milliseconds(60_043))
        state.flush(now: end.addingTimeInterval(60.043), at: boundary)
        state.receive(pair(60), now: end.addingTimeInterval(60.043), at: boundary)
        #expect(state.scanNumber == 1 && state.showingLong)
        #expect(state.scanOrigin == sample(0, long: false))
        #expect(state.active == sample(59, long: true))
        state.flush(now: end.addingTimeInterval(900), at: start.advanced(by: .seconds(900)))
        #expect(state.active == nil && state.scanNumber == 1 && state.deadline == nil)
    }

    @Test func directionUsesEqualHalvesAndDoesNotInventABaseline() {
        func label(_ a: Double, _ b: Double, _ direction: QuotaPaceComparison.Direction?,
                   quota: Bool = false, missing: Int = 0) -> String? {
            QuotaPaceComparison(observed: end, period: 30, bars: [a, b], direction: direction,
                                recentRateIsReliable: false, unit: quota ? .quota : .tokens,
                                unobservedBins: missing).rateChangeLabel
        }
        #expect(label(100, 136, .faster) == "+36%")
        #expect(label(100, 64, .slower) == "−36%")
        #expect(label(100, 100, .steady) == "0%")
        #expect(label(0, 10, .faster) == nil)
        #expect(label(1, 3, .steady, quota: true) == nil)
        #expect(label(100, 60, nil) == nil)
        #expect(label(100, 60, .slower, missing: 1) == nil)
    }

    @MainActor @Test func flipSweepsTheActualOutgoingColumnsWithoutASeparateFade() {
        let old = QuotaPaceBars.Cue(sample(0, long: false), scale: 2)
        let changed = QuotaPaceComparison(observed: end, period: 450,
                bars: [100] + Array(repeating: 4, count: 11), direction: .slower,
                recentRateIsReliable: false, unit: .tokens)
        let next = QuotaPaceBars.Cue(changed, scale: 2)
        let sweep = QuotaPaceBars.Sweep(from: old, to: next)
        #expect(!sweep.compatible)
        for index in 1..<12 {
            let lead = (Double(index) * QuotaPaceBars.Sweep.stride - 0.01) / sweep.duration
            #expect(sweep.column(at: index, progress: lead).height == old.heights[index])
            #expect(sweep.blend(at: index, progress: lead) == 0)
            let atCrest = (Double(index) * QuotaPaceBars.Sweep.stride + QuotaPaceBars.Sweep.crest) / sweep.duration
            #expect(sweep.column(at: index, progress: atCrest).scan > 0.99)
            #expect(sweep.blend(at: index, progress: atCrest) > 0.99)
            #expect(sweep.column(at: index, progress: 1).height == next.heights[index])
        }
    }
}

extension PaceRotationTests {
    @MainActor @Test func rateBadgeFitsWithRemainingTimeInBothAppearances() throws {
        let rows: [QuotaPaceComparison] = [(.faster, 34.0), (.steady, 20.0), (.slower, 13.0)].map {
            (direction: QuotaPaceComparison.Direction, value: Double) in
            .init(observed: end, period: 90,
                  bars: [16, 24, 20, 23, 20, 17, value - 4, value, value + 1, value + 4, value + 2, value - 3],
                  direction: direction, recentRateIsReliable: false, unit: .tokens)
        }
        for dark in [false, true] {
            let examples = VStack(alignment: .leading, spacing: 12) {
                ForEach(rows.indices, id: \.self) { i in
                    QuotaPaceLine(comparison: rows[i], scenario: .until(end.addingTimeInterval(5500)),
                                  now: end, basis: "").frame(width: 340, alignment: .leading)
                }
                ForEach([154, 192, 248], id: \.self) { width in
                    QuotaPaceLine(comparison: rows[2], scenario: .until(end.addingTimeInterval(5500)),
                                  now: end, basis: "").frame(width: CGFloat(width), alignment: .leading)
                        .background(Color.secondary.opacity(0.09))
                }
            }.padding(10).background(dark ? Color(white: 0.17) : Color(white: 0.96))
                .environment(\.colorScheme, dark ? .dark : .light)
                .environment(\.motionDisabled, true)
            let renderer = ImageRenderer(content: examples)
            renderer.scale = 2
            let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            #expect(bitmap.pixelsHigh == 376)
            if let path = ProcessInfo.processInfo.environment["LENS_HUD_QA"] {
                let file = path + (dark ? ".dark.png" : ".light.png")
                try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
            }
        }
    }
}
