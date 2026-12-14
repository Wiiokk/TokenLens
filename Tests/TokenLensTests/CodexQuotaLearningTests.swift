import Foundation
import Testing
@testable import TokenLens

struct CodexQuotaLearningTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    var reset: Date { start.addingTimeInterval(86_400) }

    struct Sample {
        let used: Double
        let tokens: Int
        var model = "gpt-test"
        var provisional = false
        var confirmationDelay = 0
    }

    func date(_ second: Int) -> Date { start.addingTimeInterval(Double(second)) }

    func replay(_ samples: [Sample], through end: Int, pending: Int, boosted: Bool = false) throws -> CodexQuotaEstimate? {
        // A new forecast is reconstructed from serializable index rows at every cutoff.
        // All activity for the next interval is known one second before its receipt.
        let rows = ([10.0] + samples.map(\.used)).enumerated().map { i, used in
            QuotaReading(source: "/test", account: "a", window: "weekly", minutes: 10_080,
                         date: date(i * 120), used: used, reset: reset, poolID: "codex")
        }
        let futureRows = (0..<8).map { i in
            QuotaReading(source: "/other", account: "b", window: "primary", minutes: 300,
                         date: date(i * 120 + 1), used: 99, reset: reset, poolID: "unrelated")
        }
        var work: [CodexQuotaWork] = []
        for (i, sample) in samples.enumerated() {
            for j in 0..<4 {
                work.append(.init(id: "\(i)-\(j)", date: date(i * 120 + j * 30 + 20),
                                  tokens: sample.tokens / 4, model: sample.model, provisional: sample.provisional,
                                  confirmedAt: date(i * 120 + j * 30 + 20 + sample.confirmationDelay)))
            }
        }
        let observed = rows[end]
        let now = date(end * 120 + pending)
        let window = CodexQuota.Window(id: "weekly", usedPercent: observed.used, minutes: 10_080, resetsAt: reset)
        let snapshot = CodexQuota(observedAt: observed.date, planType: nil, windows: [window], accountKey: "a")
        let report = ReportedQuota(id: "codex", label: "Codex", snapshot: snapshot)
        let reopened = try JSONDecoder().decode([QuotaReading].self, from: JSONEncoder().encode(rows + futureRows))
        let reopenedWork = try JSONDecoder().decode([CodexQuotaWork].self, from: JSONEncoder().encode(work))
        return CodexQuotaForecast.build(report: report, window: window, root: "/test",
                                        readings: reopened.sorted { $0.date < $1.date }, work: reopenedWork, at: now, boosted: boosted).estimate
    }

    @Test func laterConfirmedChangesImproveTimeOrderedPredictionsAfterAWorkloadShift() throws {
        // Four points per 800 tokens becomes four points per 500, with the same model and mix.
        let series = (1...20).map { Sample(used: 10 + Double(4 * $0), tokens: $0 <= 10 ? 800 : 500) }
        var learnedError = 0.0, longError = 0.0, frozenError = 0.0
        var highestRecentWeight = 0.0
        for i in 12...16 {
            let fit = try #require(try replay(series, through: i, pending: 119))
            let prefix = Array(series.prefix(i)) + [Sample(used: 99, tokens: series[i].tokens)]
            #expect(try replay(prefix, through: i, pending: 119) == fit)
            let actual = 100 - series[i].used
            let previous = 100 - series[i - 1].used
            let past = series.prefix(i).suffix(12)
            let longRate = Double(4 * past.count) / Double(past.reduce(0) { $0 + $1.tokens })
            learnedError += abs(fit.remaining - actual)
            longError += abs(previous - Double(series[i].tokens) * longRate - actual)
            frozenError += abs(previous - actual)
            highestRecentWeight = max(highestRecentWeight, fit.recentWeight)
        }
        #expect(highestRecentWeight > 0.2 && highestRecentWeight <= 0.85)
        #expect(learnedError < longError * 0.9 && longError < frozenError)
        print("Quota learning synthetic MAE (5 held-out blocks), learned / long / frozen:", learnedError / 5, longError / 5, frozenError / 5)
    }

    @Test func boostedWorkAdaptsAfterHeldOutChangesInTheConsumptionRate() throws {
        // The independent synthetic meter charges 4 points per 800 tokens, then per 500.
        // Score one 125-token receipt per holdout before the official endpoint arrives.
        let samples = (1...20).map { Sample(used: 10 + Double(4 * $0), tokens: $0 <= 10 ? 800 : 500) }
        var errors: [Double] = []
        for pastCount in 10..<19 {
            let balance = 100 - samples[pastCount - 1].used
            let actual = balance - 1
            let fit = try #require(try replay(samples, through: pastCount, pending: 25, boosted: true))
            let visible = (fit.remaining * 100).rounded() / 100
            errors.append(abs(visible - actual))
            let withoutFuture = Array(samples.prefix(pastCount + 1))
            #expect(try replay(withoutFuture, through: pastCount, pending: 25, boosted: true) == fit)
        }
        let early = errors.prefix(3).reduce(0, +) / 3
        let late = errors.suffix(3).reduce(0, +) / 3
        #expect(early > 0.2 && late < early / 2)
        print("Boost weekly synthetic MAE in points, first / last 3 after rate change:", early, late)
    }

    @Test func weeklyTenthsFollowConfirmedWorkBetweenIntegerObservations() throws {
        // This synthetic meter reports only whole points. Hold back its exact balance for scoring;
        // the fit sees two one-point steps, then the same integer from alternating sources.
        let windowEnd = start.addingTimeInterval(604_800)
        var readings = [0, 600, 1200].enumerated().map { index, seconds in
            CodexQuotaForecast.Point(date: date(seconds), used: Double(30 + index))
        }
        var work = (1...20).map { n in
            CodexQuotaWork(id: String(n), date: date(n * 60 - 1), tokens: 100, model: "gpt-test")
        }
        var digits = Set<Int>()
        var error = 0.0, measuredError = 0.0
        for n in 0..<10 {
            let t = 1205 + n * 60
            work.append(.init(id: "holdout-\(n)", date: date(t - 1), tokens: n == 0 ? 1 : 100, model: "gpt-test"))
            readings.append(.init(date: date(t), used: 32, direct: n.isMultiple(of: 2)))
            let actual = 68 - Double(1 + n * 100) / 1000
            let estimate = try #require(CodexQuotaEstimate.fit(points: readings, work: work, reset: windowEnd,
                                                                now: date(t), weekly: true))
            let value = QuotaNumberPlaces(measured: 68, estimate: estimate, locale: Locale(identifier: "zh_CN"))
            digits.insert(try #require(value.digit(at: -1)?.wholeNumberValue))
            error += abs(actual - value.displayedValue)
            measuredError += abs(actual - 68)
            #expect(CodexQuotaEstimate.fit(points: readings, work: work, reset: windowEnd,
                                           now: date(t + 20), weekly: true) == estimate)
        }
        #expect(digits == Set(0...9))
        #expect(error / 10 < 0.01 && measuredError / 10 > 0.4)
    }

    @Test func frozenBaselineWinsSustainedFlatReceiptsDespiteConfirmedWork() throws {
        let training = (1...4).map { Sample(used: 10 + Double(4 * $0), tokens: 800) }
        let series = training + Array(repeating: Sample(used: 26, tokens: 800), count: 16)
        let early = try #require(try replay(series, through: 4, pending: 119))
        let mid = try #require(try replay(series, through: 7, pending: 119))
        #expect(early.workWeight == 1 && mid.workWeight < 0.7)
        #expect(mid.remaining > early.remaining)
        #expect(!mid.beatsBaseline)
        #expect(mid.displayable(against: 74, at: date(7 * 120 + 119)) == nil)
        #expect(try replay(series, through: 19, pending: 119) == nil)
    }

    @Test func weeklyFitCanRecoverWhenTheModelThatFailedHasBeenReplaced() throws {
        var samples: [Sample] = []
        var used = 10.0
        func interval(_ tokens: Int, _ step: Double) {
            used += step
            samples.append(Sample(used: used, tokens: tokens))
        }
        for _ in 0..<5 { interval(400, 1) }
        // The earlier 400-token model repeatedly overpredicts unchanged official readings.
        for _ in 0..<5 { interval(3_200, 0) }
        // New independent measurements now cluster around 4,000 tokens per point.
        for _ in 0..<14 { interval(4_000, 1) }
        let cutoff = samples.count
        interval(2_000, 0)
        let fit = try #require(try replay(samples, through: cutoff, pending: 119))
        #expect(fit.showsFractionalRemaining && fit.workWeight >= 0.6)
        #expect(abs(fit.remaining - (100 - used - 0.5)) < 0.15)
    }

    @Test func weeklyIntegerPlateausKeepOneFrozenHoldoutAcrossHoursOfDenseReceipts() throws {
        // One point every 40 minutes, a local reading every two minutes. Frequent
        // identical receipts should create just three informative two-point spans.
        let series = (1...163).map { Sample(used: 10 + Double($0 / 20), tokens: 40) }
        let result = try #require(try replay(series, through: 160, pending: 119))
        #expect(result.validationIntervals == 3)
        #expect(result.recentWeight == 0 && result.workWeight == 1)
    }

    @Test func denseWeeklyWorkAndReadingsCanReplayTogether() throws {
        let count = 50_000
        let points = (0...count).map { i in
            CodexQuotaForecast.Point(date: date(i), used: 10 + Double(i / 2_500))
        }
        var work = (1...count).map { i in
            CodexQuotaWork(id: String(i), date: date(i).addingTimeInterval(-0.25), tokens: 100, model: "gpt-test")
        }
        work.append(.init(id: "next", date: date(count + 1), tokens: 50_000, model: "gpt-test"))
        let clock = ContinuousClock()
        let began = clock.now
        let estimate = try #require(CodexQuotaEstimate.fit(points: points, work: work, reset: reset, now: date(count + 1)))
        #expect(estimate.validationIntervals == 9 && abs(estimate.remaining - 69.8) < 0.0001)
        print("Quota learning synthetic replay, 50,001 readings and 50,001 work records:", clock.now - began)
    }

    @Test func lateAttributionCannotBecomeEvidenceThatWasAvailableAtTheEarlierCutoff() throws {
        let early = (1...6).map { Sample(used: 10 + Double(4 * $0), tokens: 800) }
        let delayed = Sample(used: 38, tokens: 800, confirmationDelay: 120)
        let next = Sample(used: 42, tokens: 800)
        let old = try #require(try replay(early + [next], through: 6, pending: 119))
        let new = try #require(try replay(early + [delayed, next], through: 7, pending: 119))
        #expect(old.validationIntervals == new.validationIntervals && old.intervals == new.intervals)
        #expect(try replay(early + [delayed], through: 6, pending: 119) == nil)
    }

    @Test func resolutionNoiseAndUnconfirmedActivityCannotTrainTheAdaptiveWeights() throws {
        let base = (1...6).map { Sample(used: 10 + Double(4 * $0), tokens: 800) }
        let next = Sample(used: 34, tokens: 40)
        let baseline = try #require(try replay(base + [next], through: 6, pending: 119))
        for variant in [Sample(used: 34, tokens: 40), Sample(used: 34, tokens: 800, model: "unknown"),
                        Sample(used: 34, tokens: 800, provisional: true)] {
            // A measured increase reanchors after the noise and ensures a comparable forward read.
            let samples = base + [variant, Sample(used: 35, tokens: 0), next]
            let forward = try #require(try replay(samples, through: 8, pending: 119))
            #expect(forward.validationIntervals == baseline.validationIntervals)
            #expect(forward.recentWeight == baseline.recentWeight && forward.workWeight == baseline.workWeight)
        }
        let dipAndRecovery = base + [Sample(used: 33, tokens: 800), Sample(used: 34, tokens: 800), next]
        let recovered = try #require(try replay(dipAndRecovery, through: 8, pending: 119))
        #expect(recovered.validationIntervals == baseline.validationIntervals)
        #expect(recovered.intervals == baseline.intervals)
    }
}
