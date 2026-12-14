import Foundation
import Testing
@testable import TokenLens

struct CodexCurrentQuotaTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func point(_ minute: Int, _ used: Double, direct: Bool = false) -> CodexQuotaForecast.Point {
        .init(date: start.addingTimeInterval(Double(60 * minute)), used: used, direct: direct)
    }
    func row(_ minute: Int, _ tokens: Int = 100, model: String = "gpt-test") -> CodexQuotaWork {
        .init(id: "r-" + String(minute), date: start.addingTimeInterval(Double(60 * minute)), tokens: tokens, model: model)
    }

    var calibration: [CodexQuotaForecast.Point] { [point(0, 30), point(10, 32), point(20, 34)] }
    var training: [CodexQuotaWork] { [row(2), row(5), row(8), row(10), row(12), row(15), row(18), row(20)] }

    func fit(_ history: [CodexQuotaForecast.Point], work: [CodexQuotaWork], at minute: Int) -> CodexQuotaEstimate? {
        .fit(points: history, work: work, reset: start.addingTimeInterval(86_400),
             now: start.addingTimeInterval(Double(60 * minute)))
    }

    @Test func heldOutWorkIsEstimatedAndEachOfficialCorrectionImmediatelyReanchors() throws {
        // Only the first two disjoint calibration intervals are known at minute 20.
        let future = [row(21, 60), row(22, 120), row(23, 220)]
        let ledger = training + future
        let estimates = try [21, 22, 23].map { minute in
            try #require(fit(calibration, work: ledger, at: minute)).remaining
        }
        for (result, target) in zip(estimates, [65.7, 65.1, 64.0]) {
            #expect(abs(result - target) < 0.00001)
        }
        // Freeze the fit at minute 20. The held-out scenario consumes 20% more points per
        // token than the training period, so an error is expected and can be quantified.
        let heldOut = [65.64, 64.92, 63.60]
        let errors = zip(estimates, heldOut).map { abs($0 - $1) }
        let frozenErrors = heldOut.map { abs(66 - $0) }
        #expect(abs(errors.reduce(0, +) / 3 - 0.2133333333) < 0.00001)
        #expect(abs(frozenErrors.reduce(0, +) / 3 - 1.28) < 0.00001)
        #expect(fit(calibration, work: ledger, at: 25)?.remaining == estimates.last)
        let corrected = calibration + [point(24, 37, direct: true)]
        #expect(fit(corrected, work: ledger, at: 24) == nil)
        #expect(fit(calibration + [point(24, 34, direct: true)], work: ledger, at: 25) == nil)
        #expect(fit(calibration + [point(24, 35)], work: ledger, at: 25) == nil)
        #expect(fit(calibration, work: training, at: 35) == nil)
        #expect(fit(calibration, work: ledger, at: 500) == nil)
    }

    @Test func correctionsReanchorImmediatelyAndRecoveriesNeverBecomeExtraTraining() throws {
        let readings = calibration + [point(21, 33), point(22, 34)]
        let activity = training + [row(21, 900), row(22, 800), row(23, 40)]
        #expect(fit(readings, work: activity, at: 22) == nil)
        let restored = try #require(fit(readings, work: activity, at: 23))
        #expect(restored.intervals == 2 && abs(restored.remaining - 65.8) < 0.00001)
        let correction = calibration + [point(21, 32, direct: true)]
        #expect(fit(correction, work: activity, at: 21) == nil)
    }

    @Test func shortConcurrentLogDipPreservesTheEstimateAfterRecovery() throws {
        let last = point(20, 34).date
        let work = training + [row(21, 60)]
        let previous = try #require(fit(calibration, work: work, at: 22))
        let lower = CodexQuotaForecast.Point(date: last.addingTimeInterval(63), used: 33)
        let repeated = CodexQuotaForecast.Point(date: last.addingTimeInterval(64), used: 33)
        let recovered = CodexQuotaForecast.Point(date: last.addingTimeInterval(66), used: 34)
        let withDips = calibration + [lower, repeated]
        let restored = try #require(fit(withDips + [recovered], work: work, at: 22))
        #expect(abs(restored.remaining - previous.remaining) < 0.00001)
        #expect(restored.anchor == previous.anchor && restored.intervals == previous.intervals)
        #expect(fit(withDips + [.init(date: recovered.date, used: 34, direct: true)], work: work, at: 22) == nil)
        #expect(fit(withDips + [.init(date: last.addingTimeInterval(70), used: 34)], work: work, at: 22) == nil)
    }

    @Test func weeklyDelayedWriterAndMatchingAccountReadKeepTheFractionAndItsTraining() throws {
        // Same shape as a local writer replaying 91% after other sessions reached 90%.
        let baseline = [point(0, 8), point(10, 9), point(20, 10)]
        let activity = [row(2), row(5), row(9), row(12), row(15), row(19), row(21, 30)]
        let lastFlat = point(21, 10)
        func observation(_ seconds: Double, _ used: Double, direct: Bool = false) -> CodexQuotaForecast.Point {
            .init(date: lastFlat.date.addingTimeInterval(seconds), used: used, direct: direct)
        }
        func replay(_ readings: [CodexQuotaForecast.Point], _ work: [CodexQuotaWork]) -> CodexQuotaEstimate.Fit {
            CodexQuotaEstimate.evaluate(points: baseline + [lastFlat] + readings, work: work,
                                         reset: start.addingTimeInterval(604_800), now: readings.last!.date, weekly: true)
        }
        let stale = observation(113, 9)
        let repeatStale = observation(123, 9)
        for direct in [false, true] {
            let recovery = observation(134, 10, direct: direct)
            let reference = try #require(replay([recovery], activity).estimate)
            #expect(reference.remaining == 89.9)
            #expect(replay([stale, repeatStale, recovery], activity).estimate == reference)
            let nextRequest = CodexQuotaWork(id: "next", date: observation(143, 10).date, tokens: 30, model: "gpt-test")
            #expect(replay([stale, repeatStale, recovery, observation(143, 10)], activity + [nextRequest]).estimate?.remaining == 89.8)
            // The following real step must learn from the entire preceding interval.
            let laterWork = activity + [row(25, 170), row(29), row(31, 30)]
            let next = [point(30, 11), point(31, 11)]
            #expect(replay([stale, repeatStale, recovery] + next, laterWork) ==
                    replay([recovery] + next, laterWork))
        }
        let lowerAccount = observation(123, 9, direct: true)
        #expect(replay([stale, lowerAccount], activity) == .waiting(.insufficientSteps))
        #expect(replay([stale, lowerAccount, observation(134, 10)], activity).estimate == nil)
        #expect(replay([stale, observation(204, 10)], activity).estimate == nil)
        #expect(replay([observation(7_201, 9), observation(7_215, 10)], activity).estimate == nil)
    }

    @Test func cacheOutputChangesAndUnconfirmedTrainingDoNotCreateSpuriousPrecision() {
        func mix(_ original: CodexQuotaWork, _ cached: Int, _ output: Int, provisional: Bool = false) -> CodexQuotaWork {
            var item = original
            item.cachedInput = cached
            item.output = output
            item.provisional = provisional
            return item
        }
        let historical = training.map { mix($0, 80, 2) }
        #expect(fit(calibration, work: historical + [mix(row(21), 85, 4)], at: 22) != nil)
        #expect(fit(calibration, work: historical + [mix(row(21), 10, 2)], at: 22) == nil)
        #expect(fit(calibration, work: historical + [mix(row(21), 75, 22)], at: 22) == nil)
        #expect(fit(calibration, work: training.map { mix($0, 80, 2, provisional: true) } + [mix(row(21), 85, 4)], at: 22) == nil)
        let provisional = historical + [mix(row(21), 80, 2, provisional: true)]
        #expect(fit(calibration, work: provisional, at: 22) != nil)
        #expect(fit(calibration, work: provisional, at: 40) == nil)
    }

    @Test func weeklyTenthsStartFromOneMeasuredPointAndStrengthenAfterTwo() throws {
        let cycle = start.addingTimeInterval(604_800)
        let first = [point(0, 30), point(10, 31)]
        let work = [row(2), row(5), row(9)]
        func fraction(_ points: [CodexQuotaForecast.Point], _ work: [CodexQuotaWork], _ minute: Int) throws -> CodexQuotaEstimate {
            let cutoff = point(minute, 0).date
            let fit = try #require(CodexQuotaEstimate.fit(points: points, work: work, reset: cycle, now: cutoff, weekly: true))
            return try #require(fit.displayable(against: 100 - points.last!.used, at: cutoff))
        }
        let later = [row(11, 60), row(12, 60), row(13, 120)]
        let displayed = try (11...13).map { minute in
            let result = try fraction(first, work + later, minute)
            #expect(result.intervals == 1 && result.weeklyCalibrationPoints == 1 && result.validationIntervals == 0)
            return QuotaNumberPlaces(measured: 69, estimate: result, locale: Locale(identifier: "en_US")).label
        }
        #expect(displayed == ["≈68.9%", "≈68.8%", "≈68.6%"])
        let two = first + [point(20, 32)]
        let secondBlock = [row(12), row(15), row(19)]
        let stronger = try fraction(two, work + secondBlock + [row(21, 60)], 21)
        #expect(stronger.weeklyCalibrationPoints == 2)
        #expect(abs(68 - stronger.remaining - 0.2) < 0.00001)

        let repeated = first + [point(14, 31)]
        let constrained = try fraction(repeated, work + later, 14)
        #expect(abs(69 - constrained.remaining - 0.4) < 0.00001)
        #expect(try fraction(repeated, work + later, 15).remaining == constrained.remaining)
        #expect(try fraction(first + [point(14, 31, direct: true)], work + later, 14).remaining == constrained.remaining)
        var inFlight = row(15, 500)
        inFlight.provisional = true
        #expect(try fraction(repeated, work + later + [inFlight], 15).remaining == constrained.remaining)
        #expect(CodexQuotaEstimate.fit(points: first + [point(14, 31.25, direct: true)], work: work + later,
                                       reset: cycle, now: point(14, 31).date, weekly: true) == nil)
    }

    @Test func earlyWeeklyTenthsRequireComparableLocalWorkAcrossTheCalibration() {
        let reset = start.addingTimeInterval(604_800)
        let points = [point(0, 30), point(10, 31)]
        func early(_ work: [CodexQuotaWork], _ at: Int = 11, _ observations: [CodexQuotaForecast.Point]? = nil) -> CodexQuotaEstimate? {
            .fit(points: observations ?? points, work: work, reset: reset, now: point(at, 0).date, weekly: true)
        }
        #expect(early([row(2), row(9), row(11)]) == nil)
        #expect(early([row(7), row(8), row(9), row(11)]) == nil)
        let calibrated = [row(2), row(5), row(9)]
        #expect(early(calibrated + [row(11, 50, model: "unseen")]) == nil)
        var provisional = row(11)
        provisional.provisional = true
        #expect(early(calibrated + [provisional]) == nil)
        #expect(early(calibrated + [row(11, 1000)], 11, points + [point(11, 31)]) == nil)
        #expect(early(calibrated + [row(12)], 12, points + [point(11, 27, direct: true)]) == nil)
        #expect(early(calibrated + [row(420)], 420, points + [point(419, 31)]) == nil)
    }

    @Test func directCorroborationOfALowerLogStartsTheSameWeeklyCalibrationAsADirectCorrection() {
        let reset = start.addingTimeInterval(604_800)
        let history = [point(0, 30), point(10, 31), point(20, 32)]
        let training = [row(2), row(5), row(9), row(12), row(15), row(19)]
        let correction = point(23, 31, direct: true)
        for before in [history, history + [point(21, 31)]] {
            let corrected = before + [correction]
            #expect(CodexQuotaEstimate.evaluate(points: corrected, work: training + [row(21), row(24)],
                                                  reset: reset, now: point(25, 0).date, weekly: true) == .waiting(.insufficientSteps))
        }
        #expect(CodexQuotaEstimate.evaluate(points: history, work: training, reset: reset,
                                            now: point(20, 0).date, weekly: true) == .atMeasurement)
        let burst = training + [row(21, 450)]
        let at = point(22, 0).date
        let predicted = CodexQuotaEstimate.fit(points: history, work: burst, reset: reset, now: at, weekly: true)
        #expect(predicted?.remaining == 67.1)
        let unchanged = history + [point(22, 32, direct: true)]
        #expect(CodexQuotaEstimate.fit(points: unchanged, work: burst, reset: reset, now: at, weekly: true)?.remaining == predicted?.remaining)
    }

    @Test func boostedWeeklyHundredthsAdvanceOnComparableReceiptsAndRespectCalibrationBoundaries() throws {
        let reset = start.addingTimeInterval(604_800)
        let history = [point(0, 8), point(10, 9), point(20, 10)]
        let training = [row(2, 300), row(5, 400), row(9, 300), row(12, 300), row(15, 400), row(19, 300)]
        func fit(_ points: [CodexQuotaForecast.Point], _ pending: [CodexQuotaWork], cutoff: Int = 25,
                 boosted: Bool = true) -> CodexQuotaEstimate? {
            CodexQuotaEstimate.fit(points: points, work: training + pending, reset: reset,
                                    now: point(cutoff, 0).date, weekly: true, boosted: boosted)
        }
        let tiny = row(21, 10)
        let once = try #require(fit(history, [tiny]))
        #expect(abs(once.remaining - 89.99) < 1e-8)
        #expect(fit(history, [tiny], cutoff: 30)?.remaining == once.remaining)
        let repeated = history + [point(22, 10, direct: true), point(23, 10)]
        #expect(fit(repeated, [tiny])?.remaining == once.remaining)
        #expect(fit(repeated, [tiny, row(24, 10)])?.remaining == 89.98)
        let nearBoundary = [row(21, 970)]
        #expect(fit(repeated, nearBoundary)?.remaining == 89.03)
        #expect(fit(repeated, nearBoundary, boosted: false)?.remaining == 89.1)
        var unconfirmed = row(24, 1_000)
        unconfirmed.provisional = true
        #expect(fit(history, [unconfirmed]) == nil)
        #expect(fit(history, [tiny, unconfirmed])?.remaining == once.remaining)
        #expect(fit(history, [row(24, 10, model: "another")]) == nil)
        #expect(fit([history.last!], [tiny]) == nil)
        #expect(fit(history + [point(24, 0, direct: true)], [tiny]) == nil)
    }

    @Test func validatedBoostFractionsAcceptANewerAccountCorrectionInEitherDirection() throws {
        let reset = start.addingTimeInterval(604_800)
        let history = (0...6).map { point(4 * $0, 10 + Double(4 * $0)) }
        let training = (1...24).map { minute in
            CodexQuotaWork(id: "training-\(minute)", date: point(minute, 0).date.addingTimeInterval(-1),
                           tokens: 200, model: "gpt-test")
        }
        func fit(_ observed: [CodexQuotaForecast.Point], _ pending: [CodexQuotaWork], boosted: Bool = true) -> CodexQuotaEstimate? {
            CodexQuotaEstimate.fit(points: observed, work: training + pending, reset: reset,
                                    now: point(30, 0).date, weekly: true, boosted: boosted)
        }
        let tiny = row(25, 2)
        let small = try #require(fit(history, [tiny]))
        #expect(small.validationIntervals >= 3 && abs(small.remaining - 65.99) < 1e-8)
        #expect(fit(history, [tiny], boosted: false) == nil)
        // A validated fit may extrapolate past an integer after the last observation.
        // A later unchanged account read constrains work it covers to that integer band.
        let newWork = [row(25, 240)]
        let forecast = try #require(fit(history, newWork))
        #expect(abs(forecast.remaining - 64.8) < 1e-8)
        let confirmed = history + [point(26, 34, direct: true)]
        let revised = try #require(fit(confirmed, newWork))
        #expect(revised.remaining > forecast.remaining && revised.remaining == 65.01)
        #expect(fit(confirmed + [point(27, 34, direct: true)], newWork)?.remaining == revised.remaining)
        #expect(fit(confirmed, newWork + [row(28, 2)])?.remaining == 65.0)
    }

    @Test func repeatedIntegerLogsLeaveBoundedFractionalResolutionAndUnknownWorkIsNotCharged() throws {
        let plateaus = calibration + [point(22, 34), point(24, 34)]
        let active = training + [row(21, 60), row(23, 200), row(25, 40)]
        let equal = try #require(fit(plateaus, work: active, at: 24))
        #expect(abs(equal.remaining - 65.51) < 0.00001)
        #expect(equal.anchor == point(20, 34).date)
        let next = try #require(fit(plateaus, work: active, at: 25))
        #expect(abs(next.remaining - 65.31) < 0.00001)
        #expect(fit(calibration, work: training + [row(21, 200, model: "new-model")], at: 25) == nil)
        #expect(fit(calibration, work: training + [row(21, 0)], at: 25) == nil)
        #expect(fit(Array(calibration.prefix(2)), work: active, at: 25) == nil)
        let inconsistent = training.map { $0.date <= point(10, 32).date ? $0 :
            .init(id: $0.id, date: $0.date, tokens: $0.tokens * 8, model: $0.model) }
        #expect(fit(calibration, work: inconsistent + [row(21)], at: 25) == nil)
    }
}
