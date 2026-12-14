import SwiftUI
import Testing
@testable import TokenLens

struct QuotaTrendTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func readings(_ values: [Double], every seconds: Double) -> [CodexQuotaForecast.Point] {
        values.enumerated().map { i, value in
            .init(date: now.addingTimeInterval(Double(i + 1 - values.count) * seconds), used: value)
        }
    }

    @Test func denseBarsConserveBothPeriodsAndShowIdleIntervals() throws {
        let values: [Double] = [1, 1, 2, 2, 3, 3, 4, 5, 8, 8, 9, 11, 13]
        let line = try #require(QuotaPaceComparison.compare(readings(values, every: 150), weekly: true))
        #expect(line.bars == [0, 1, 0, 1, 0, 1, 1, 3, 0, 1, 2, 2])
        #expect(line.previous == 3 && line.recent == 9)
        #expect(line.direction == .faster && line.chartMaximum == 3)
        var reset = values
        reset[6] = 0
        #expect(QuotaPaceComparison.compare(readings(reset, every: 150), weekly: true) == nil)
    }

    @Test func callbackBurstsDoNotFakeFinerTimeResolution() throws {
        var series = readings((0...8).map(Double.init), every: 75)
        let sparse = try #require(QuotaPaceComparison.compare(series))
        #expect(sparse.bars.count == 8 && sparse.chartMaximum == 2)
        let second = series[1].date
        for index in 1...8 {
            series.insert(.init(date: second.addingTimeInterval(Double(index)), used: 1), at: 1 + index)
        }
        #expect(QuotaPaceComparison.compare(series) == sparse)
    }

    @Test func newerSamplingCadenceKeepsDirectionTotalsAndEstimate() throws {
        func compare(every seconds: Int) throws -> QuotaPaceComparison {
            let values = stride(from: 0, through: 1800, by: seconds).map { Double($0) / 75 }
            return try #require(QuotaPaceComparison.compare(readings(values, every: Double(seconds)), weekly: true))
        }
        let a = try compare(every: 225), b = try compare(every: 75)
        #expect(a.bars.count == 8 && b.bars.count == 12)
        #expect(a.recent == b.recent && a.previous == b.previous && a.direction == b.direction)
        let rateA = try #require(a.smoothedRate)
        let rateB = try #require(b.smoothedRate)
        #expect(abs(rateA - rateB) < 1e-10)
    }

    @Test func unresolvedTrendDoesNotInventADirectionOrChangeTheETA() throws {
        // Three whole points in half an hour are observable but are too
        // close to integer rounding to label either half faster or slower.
        let samples = readings([5, 5, 6, 6, 6, 6, 6, 7, 7, 7, 8, 8, 8], every: 150)
        let chart = try #require(QuotaPaceComparison.trend(samples, weekly: true))
        #expect(chart.previous == 1 && chart.recent == 2 && chart.bars.count == 12)
        #expect(chart.direction == nil && !chart.recentRateIsReliable && chart.smoothedRate == nil)
        #expect(QuotaPaceComparison.compare(samples, weekly: true) == nil)
        let window = CodexQuota.Window(id: "weekly", usedPercent: 8, minutes: 10_080, resetsAt: now.addingTimeInterval(3600))
        var forecast = CodexQuotaForecast(sampleCount: samples.count, duration: 3600, pointsPerSecond: 0.001,
                                          trace: samples, lastActivity: now)
        let baseline = forecast.projection(window: window, observed: now, now: now)
        forecast.comparison = chart
        let forecastWithChart = forecast.projection(window: window, observed: now, now: now)
        #expect(forecastWithChart.outcome == baseline.outcome && forecastWithChart.rate == baseline.rate)
        #expect(forecastWithChart.comparison?.bars == chart.bars)
        #expect(QuotaPaceComparison.trend(Array(samples.dropFirst()), weekly: true) == nil)
        #expect(QuotaPaceComparison.trend(readings([9, 9, 10, 11, 2, 2, 3, 3, 3], every: 225), weekly: true) == nil)
    }

    @MainActor @Test func waitingAndSettledPaceLinesShareTheSameHeight() throws {
        let sparse = try #require(QuotaPaceComparison.trend(readings([3, 3, 4, 4, 4, 4, 5, 5, 6], every: 75)))
        let clear = try #require(QuotaPaceComparison.compare(readings([1, 1, 2, 2, 2, 4, 6, 7, 8], every: 75)))
        for comparison in [nil, sparse, clear] {
            let line = QuotaPaceLine(comparison: comparison, scenario: .until(now.addingTimeInterval(6400)),
                                     now: now, basis: "测试")
                .frame(width: 154).environment(\.motionDisabled, true)
            let image = try #require(ImageRenderer(content: line).cgImage)
            #expect(image.height == 18 && image.width == 154)
        }
    }

    @Test func onlyStableSamplingReasonsCanRotate() {
        func sampling(_ reason: String, used: Double = 10, time: Double = 300) -> Bool {
            let window = CodexQuota.Window(id: "week", usedPercent: used, minutes: 10_080, resetsAt: now.addingTimeInterval(time))
            return WeeklyReadingSummary(window: window, now: now, estimate: nil, calibration: reason).sampling
        }
        #expect(sampling("正在积累额度样本"))
        #expect(sampling("额度样本不足"))
        #expect(!sampling("额度样本不足", used: 100))
        #expect(!sampling("额度样本不足", time: -1))
        for other in ["等待新读数", "正在同步请求记录", "已与实测同步", "回测偏差较大", "消耗率波动较大", ""] {
            #expect(!sampling(other))
        }
    }

    @MainActor @Test func allHintsFitTheMenuWithNoHeightChange() throws {
        #expect((Duration.seconds(10)...Duration.seconds(15)).contains(QuotaSamplingHint.interval))
        for kind in QuotaSamplingHint.Kind.allCases {
            let messages = kind.messages
            #expect(Set(messages).count == messages.count && messages.count >= 4)
            for message in messages {
                let text = Text(message).font(.system(size: 10, weight: .medium)).fixedSize()
                let image = try #require(ImageRenderer(content: text).cgImage)
                #expect(image.width + 21 <= 100)
            }
            let hint = QuotaSamplingHint(kind: kind, compact: true).frame(width: 100)
            let image = try #require(ImageRenderer(content: hint).cgImage)
            #expect(image.height == 18)
        }
    }
}
