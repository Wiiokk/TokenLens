import Foundation
import Testing
@testable import TokenLens

struct WeeklyPaceAdaptationTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func date(_ seconds: Int) -> Date { start.addingTimeInterval(Double(seconds)) }
    private typealias Point = CodexQuotaForecast.Point
    private func meter(_ durations: [Int]) -> [Point] {
        var total = 0
        let boundaries = durations.map { total += $0; return total }
        return stride(from: 0, through: total, by: 5).map { second in
            Point(date: date(second), used: Double(boundaries.prefix { $0 <= second }.count))
        }
    }

    @Test func twoCoveredDeductionsGiveAnEarlyETAWithoutBillingLocalTokens() throws {
        #expect(WeeklyDepletionPace.fit(meter([120])) == nil)
        let fit = try #require(WeeklyDepletionPace.fit(meter([120, 120])))
        #expect(abs(1 / fit.rate - 120) < 0.01)
        #expect(WeeklyDepletionPace.fit(meter([5, 120])) == nil)
        #expect(WeeklyDepletionPace.fit(meter([120, 120]) + [.init(date: date(245), used: 0)]) == nil)
        #expect(WeeklyDepletionPace.fit(meter([120, 120]) + [.init(date: date(245), used: 4)]) == nil)
        #expect(WeeklyDepletionPace.fit(meter([120, 120]) + [.init(date: date(1200), used: 3)]) == nil)
        let window = CodexQuota.Window(id: "weekly", usedPercent: 2, minutes: 10_080, resetsAt: date(604800))
        var forecast = CodexQuotaForecast(sampleCount: 49, duration: 240, pointsPerSecond: nil, trace: [])
        forecast.weeklyPace = fit
        #expect(forecast.projection(window: window, observed: date(240), now: date(240)).outcome == nil)
        forecast.lastActivity = date(240)
        for mode in [QuotaPaceWindow.automatic, .long, .short] {
            let value = forecast.projection(window: window, observed: date(240), now: date(240), paceWindow: mode)
            #expect(value.rate == fit.rate)
            #expect(value.outcome == .beforeReset(date(240 + 98 * 120)))
        }
        forecast.lastActivity = date(2400)
        #expect(forecast.projection(window: window, observed: date(240), now: date(2400)).outcome == nil)
    }

    @Test func paceFollowsSustainedChangesEitherWayAndIgnoresPollingDensity() throws {
        for (first, second) in [(240, 90), (90, 240)] {
            let prefix = Array(repeating: first, count: 6)
            let initial = try #require(WeeklyDepletionPace.fit(meter(prefix)))
            let future = meter(prefix + Array(repeating: second, count: 4))
            let adapted = try #require(WeeklyDepletionPace.fit(future))
            let expected = Double(second)
            #expect(abs(1 / adapted.rate - expected) < 0.4 * abs(1 / initial.rate - expected))
            var denser = future
            for row in future.dropLast() where row.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 30) == 0 {
                denser.append(Point(date: row.date.addingTimeInterval(1), used: row.used))
            }
            #expect(WeeklyDepletionPace.fit(denser.sorted { $0.date < $1.date }) == adapted)
        }
    }

    @Test func aSingleSpikeCannotSwitchTheRateButThreeValidatedStepsCan() throws {
        let model = CodexQuotaLearningTests()
        let samples = (1...12).map { CodexQuotaLearningTests.Sample(used: 10 + Double($0), tokens: $0 <= 8 ? 800 : 2400) }
        let spike = try #require(try model.replay(samples, through: 9, pending: 25))
        #expect(spike.intervals >= 7)
        let shift = try #require(try model.replay(samples, through: 11, pending: 55))
        #expect(shift.intervals == 3)
        #expect(abs(shift.remaining - 78.5) < 0.01)
    }

    @Test func denseConfirmedWorkCanCalibrateFasterButAnUnresolvedReversalCannotSpend() throws {
        let points = [Point(date: date(0), used: 10), Point(date: date(40), used: 11)]
        let work = [2, 7, 12, 17, 22, 27, 32, 37, 44].map {
            CodexQuotaWork(id: String($0), date: date($0), tokens: 90, model: "test", confirmedAt: date($0 + 1))
        }
        func estimate(_ readings: [Point], _ activity: [CodexQuotaWork]) -> CodexQuotaEstimate? {
            .fit(points: readings, work: activity, reset: date(604800), now: date(200), weekly: true)
        }
        #expect(estimate(points, work)?.showsFractionalRemaining == true)
        #expect(estimate(points, Array(work.suffix(5))) == nil)
        let correction = points + [Point(date: date(60), used: 10), Point(date: date(152), used: 10)]
        let later = CodexQuotaWork(id: "new", date: date(168), tokens: 100, model: "test")
        #expect(estimate(correction, work + [later]) == nil)
    }
}
