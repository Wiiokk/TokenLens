import SwiftUI
import Testing
@testable import TokenLens

struct QuotaPaceComparisonTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    typealias Point = CodexQuotaForecast.Point

    private func points(_ amounts: [Double], step: Double = 75) -> [Point] {
        amounts.enumerated().map { index, used in
            Point(date: now.addingTimeInterval(Double(index + 1 - amounts.count) * step), used: used)
        }
    }

    @Test func comparesConsumptionRatherThanCumulativeUsage() throws {
        let fast = try #require(QuotaPaceComparison.compare(points([10, 10, 11, 11, 12, 13, 15, 18, 20])))
        #expect(fast.direction == .faster && fast.bars == [0, 1, 0, 1, 1, 2, 3, 2])
        #expect(fast.previous == 2 && fast.recent == 8 && fast.recentRateIsReliable)
        let slow = try #require(QuotaPaceComparison.compare(points([0, 2, 5, 6, 8, 8, 9, 9, 10])))
        #expect(slow.direction == .slower && slow.recent == 2)
        let even = try #require(QuotaPaceComparison.compare(points([5, 6, 7, 8, 9, 10, 12, 13, 14])))
        #expect(even.direction == .steady)
        #expect(QuotaPaceComparison.compare(points([5, 5, 5, 5, 5, 5, 5, 5, 10])) == nil)
        #expect(QuotaPaceComparison.compare(points([5, 5, 5, 5, 6, 6, 6, 6, 7])) == nil)
    }

    @Test func toleratesUnevenSamplingButNotMissingHistoryOrResets() throws {
        let values = points([0, 1, 2, 3, 4, 7, 10, 13, 16])
        var dense = values
        dense.insert(Point(date: values[2].date.addingTimeInterval(1), used: 2), at: 3)
        #expect(QuotaPaceComparison.compare(dense) == QuotaPaceComparison.compare(values))
        #expect(QuotaPaceComparison.compare(dense.filter { $0 != values[5] }) == nil)
        #expect(QuotaPaceComparison.compare(points([10, 14, 16, 18, 20, 1, 3, 5, 7])) == nil)
        let longer = try #require(QuotaPaceComparison.compare(points([2, 3, 4, 5, 6, 6, 6, 7, 7], step: 225)))
        #expect(longer.direction == .slower && longer.period == 900 && !longer.recentRateIsReliable)
        let fractional = try #require(QuotaPaceComparison.compare(points([2, 2.02, 2.03, 2.04, 2.05, 2.08, 2.13, 2.18, 2.20])))
        #expect(fractional.direction == .faster)
    }

    @Test func weeklyStepsHaveAFixedHorizonAndGradualInfluenceOnTheETA() throws {
        let line = points((0...30).map { Double($0) }, step: 60)
        let fit = try #require(QuotaPaceComparison.compare(line, weekly: true))
        #expect(fit.period == 900 && fit.previous == 15 && fit.recent == 15)
        let constantRate = try #require(fit.smoothedRate)
        #expect(abs(constantRate * 60 - 1) < 1e-9)
        #expect(QuotaPaceComparison.compare(Array(line.suffix(20)), weekly: true) == nil)
        var stepped = line
        stepped.insert(Point(date: now.addingTimeInterval(-1), used: 29), at: stepped.count - 1)
        let next = try #require(QuotaPaceComparison.compare(stepped, weekly: true))
        #expect(next.period == fit.period && next.direction == fit.direction)
        #expect(next.recent == fit.recent && next.previous == fit.previous)
        let rate = try #require(next.smoothedRate)
        #expect(rate * 3600 > 58 && rate * 3600 < 60)
        #expect(!next.current(at: now.addingTimeInterval(901)))
    }

    @Test func readingAdviceUsesTheAvailableEvidence() {
        func tip(_ balance: Double, _ seconds: Double, _ reason: String = "") -> QuotaReadingTip {
            .init(window: .init(id: "primary", usedPercent: 100 - balance, minutes: 10_080,
                                resetsAt: now.addingTimeInterval(seconds)), now: now, estimate: nil, calibration: reason)
        }
        #expect(tip(40, 48 * 3600).detail == "每天可用约 20 个百分点。")
        #expect(tip(40, 4 * 3600).detail == "每小时可用约 10 个百分点。")
        #expect(tip(40, 1500).title == "即将重置")
        #expect(tip(40, 1000, "回测偏差较大").title == "近期消耗有波动")
        #expect(tip(40, 1000, "缺少相似请求样本").title == "正在适应新的用法")
        #expect(tip(0, 1000, "等待新读数").title == "本轮额度已用尽")
        #expect(tip(0, -1).title == "等待新周期")
    }

    @Test func usesRecentRateForTheVisibleBalanceAndHonorsIdleAndReset() throws {
        let cycle = now.addingTimeInterval(3_600)
        let window = CodexQuota.Window(id: "primary", usedPercent: 20, minutes: 300, resetsAt: cycle)
        let snapshot = CodexQuota(observedAt: now, planType: "pro", windows: [window], accountKey: "a")
        let history = points([10, 10, 11, 11, 12, 13, 15, 18, 20]).dropLast().map {
            QuotaReading(source: "local", account: "a", window: "primary", minutes: 300, date: $0.date,
                         used: $0.used, reset: cycle, poolID: "codex")
        }
        let forecast = CodexQuotaForecast.build(report: ReportedQuota(id: "codex", label: "Codex", snapshot: snapshot),
            window: window, root: "local", readings: history,
            work: [.init(id: "job", date: now, tokens: 100, model: "test")], at: now)
        let projection = forecast.projection(window: window, observed: now, now: now, remainingEstimate: 79.2)
        #expect(projection.comparison?.direction == .faster && projection.rateDuration == 300)
        #expect(projection.outcome == .beforeReset(now.addingTimeInterval(2_970)))
        let idle = forecast.projection(window: window, observed: now, now: now.addingTimeInterval(120))
        #expect(idle.outcome == nil && idle.comparison == nil)
        #expect(forecast.projection(window: window, observed: now, now: cycle).outcome == nil)
        let shorter = CodexQuota.Window(id: "primary", usedPercent: 20, minutes: 300, resetsAt: now.addingTimeInterval(300))
        #expect(forecast.projection(window: shorter, observed: now, now: now).outcome == .atReset(72))
    }

    @Test func antigravityComparesOnlyTheCurrentAccount() throws {
        let rows = (0...10).map { minute -> AntigravityQuota in
            let bucket = AntigravityQuota.Bucket(id: "gemini-weekly", fraction: Double(95 - minute) / 100,
                amount: nil, reset: now.addingTimeInterval(86400), disabled: false)
            return AntigravityQuota(observed: now.addingTimeInterval(Double(minute - 10) * 60),
                                    buckets: [bucket], source: .statusLine, accountKey: "a")
        }
        let bucket = rows[10].buckets[0]
        let fit = try #require(AntigravityPace.fit(rows, bucket: bucket))
        #expect(fit.comparison?.direction == .steady)
        var interrupted = rows
        interrupted[5] = AntigravityQuota(observed: rows[5].observed, buckets: rows[5].buckets,
                                          source: .statusLine, accountKey: "b")
        let short = try #require(AntigravityPace.fit(interrupted, bucket: bucket))
        #expect(short.comparison == nil)
    }

    @Test @MainActor func theGaugeKeepsItsLayoutDuringSyncAndBoost() throws {
        let window = CodexQuota.Window(id: "secondary", usedPercent: 60, minutes: 10_080, resetsAt: now.addingTimeInterval(1800))
        let fit = CodexQuotaEstimate(remaining: 39.7, anchor: now, lastWork: now, intervals: 6, requests: 12,
                                     validUntil: now.addingTimeInterval(300), weeklyCalibrationPoints: 2)
        for width: CGFloat in [154, 173, 192] {
            func snapshot(_ label: String, boost: Bool = false) throws -> Data {
                let view = CodexQuotaGauge(window: window, now: now, measuredAt: now, estimate: fit,
                                           showsCalibration: true, boostEnabled: boost, showsHundredths: boost,
                                           calibrationLabel: label, compact: true)
                    .frame(width: width, alignment: .leading)
                    .background(Color.white)
                    .environment(\.motionDisabled, true)
                    .environment(\.colorScheme, .light)
                    .environment(\.locale, Locale(identifier: "zh_CN"))
                let renderer = ImageRenderer(content: view)
                let image = try #require(renderer.cgImage)
                #expect(image.height < 36 && image.width == Int(width))
                // Compare visible pixels, excluding encoder metadata and row padding.
                let bytes = try #require(image.dataProvider?.data)
                let pixels = try #require(CFDataGetBytePtr(bytes))
                var visible = Data()
                for row in 0..<image.height {
                    visible.append(pixels.advanced(by: image.bytesPerRow * row), count: image.width * image.bitsPerPixel / 8)
                }
                return visible
            }
            let base = try snapshot("已与实测同步")
            let refreshing = try snapshot("正在同步请求记录")
            let boosted = try snapshot("已与实测同步", boost: true)
            #expect(base == refreshing)
            #expect(boosted != base)
        }
    }

    @Test @MainActor func tightMenuAndWideDashboardRetainTheEstimate() throws {
        let comparison = try #require(QuotaPaceComparison.compare(points([10, 10, 11, 11, 12, 13, 15, 18, 20])))
        let scenario = QuotaPaceLine.Scenario.until(now.addingTimeInterval(6120))
        #expect(scenario.label(at: now) == "约 1 小时 42 分钟后用尽")
        #expect(QuotaPaceLine.Scenario.until(now.addingTimeInterval(10)).label(at: now) == "预计不足 1 分钟")
        for width: CGFloat in [154, 173, 192, 330] {
            for outcome in [scenario, .throughReset(98.72), .throughReset(0.02), .until(now.addingTimeInterval(30))] {
                let view = QuotaPaceLine(comparison: comparison, scenario: outcome, now: now, basis: "测试")
                let renderer = ImageRenderer(content: view.frame(width: width, alignment: .leading))
                let image = try #require(renderer.cgImage)
                #expect(image.height <= 21, "Width \(width) for \(outcome), height \(image.height)")
            }
        }
    }
}
