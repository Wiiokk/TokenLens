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
                let refresh = boost ? 5 : 60
                #expect(state.active.displayed?.observed == end.addingTimeInterval(Double(second / refresh * refresh)))
            }
        }
    }

    @Test func halfMinuteScanAndMinuteFlipStayIndependentOfBoostAndReceipts() {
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
                    #expect(state.scanAfterFlip == second.isMultiple(of: 60))
                    if !boost && !second.isMultiple(of: 60) { #expect(state.scanOrigin == nil) }
                }
            }
        }
    }

    @Test func noLightTimerWhenMotionIsOffOrWaitingForSamples() {
        var state = QuotaPaceRotation()
        var input = pair(0)
        input.motion = false
        state.receive(input, now: end, at: start)
        #expect(state.scanAt == nil && state.deadline == start.advanced(by: .seconds(60)))
        state.flush(now: end.addingTimeInterval(60), at: start.advanced(by: .seconds(60)))
        #expect(state.showingLong && state.scanNumber == 0)
        state.receive(.init(fallback: nil, horizons: nil, boosted: true), now: end, at: start)
        #expect(state.deadline == nil)
    }

    @Test func rotatesWithoutNewReceiptsAndStopsWhenStale() {
        var state = QuotaPaceRotation()
        state.receive(pair(0), now: end, at: start)
        #expect(state.deadline == start.advanced(by: .seconds(30)))
        for second in [59, 60, 119] {
            state.flush(now: end.addingTimeInterval(Double(second)), at: start.advanced(by: .seconds(second)))
            #expect(state.showingLong == (second >= 60))
            #expect(state.active.displayed?.direction == (second >= 60 ? .faster : .steady))
        }
        state.flush(now: end.addingTimeInterval(120), at: start.advanced(by: .seconds(120)))
        #expect(state.deadline == nil && state.active.displayed == nil)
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

    @Test func denseAccountReadingsKeepTheMinuteCadenceOnlyWhileSupported() {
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
            #expect(!state.showingLong && state.active.snapshot(at: date)?.observed == end)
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
            #expect(state.active.displayed != nil && state.switchAt == nil)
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
            #expect(state.active.displayed == sample(0, long: window == week))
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
