import SwiftUI
import Testing
@testable import TokenLens

struct WeeklyReadingLayoutTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var window: CodexQuota.Window {
        .init(id: "primary", usedPercent: 4, minutes: 10_080, resetsAt: now.addingTimeInterval(360_000))
    }
    private var estimate: CodexQuotaEstimate {
        .init(remaining: 95.8, anchor: now, lastWork: now, intervals: 6, requests: 18,
              validUntil: now.addingTimeInterval(300), weeklyCalibrationPoints: 2)
    }

    @Test func firstMetricUsesTheSamePixelOnBothCards() {
        for width: CGFloat in [740, 897, 898, 1160] {
            let columns = DashboardColumns(cardWidth: width)
            for pixel: CGFloat in [0.5, 1] {
                let rate = DashboardColumns.liveInset + columns.statusWidth + 2 * DashboardColumns.gap + pixel
                #expect(DashboardColumns.allowanceInset + columns.allowanceLead(pixel: pixel) == rate)
                #expect(rate / pixel == (rate / pixel).rounded())
            }
        }
    }

    @Test func backgroundSyncDoesNotReplaceTheEvidence() {
        func status(_ label: String, _ fit: CodexQuotaEstimate? = nil) -> WeeklyReadingSummary {
            WeeklyReadingSummary(window: window, now: now, estimate: fit, calibration: label)
        }
        #expect(status("正在同步请求记录") == status("已与实测同步"))
        #expect(status("已与实测同步").detail == "日均可用 " + Fmt.percent(0.2304))
        #expect(status("正在积累额度样本").title == "实测")
        #expect(status("正在积累额度样本").detail == "正在积累样本")
        #expect(status("回测偏差较大").detail == "近期消耗有波动")
        #expect(status("正在计算估余", estimate) == status("", estimate))
        #expect(status("", estimate).detail.contains("96%"))
        #expect(status("", estimate).detail.contains("6 段校准"))
    }

    @Test @MainActor func longETAStaysBesideTheMeterAtTheWidthBoundary() throws {
        let columns = DashboardColumns(cardWidth: 740)
        let comparison = QuotaPaceComparison(observed: now, period: 900, bars: [1, 1, 1, 1, 2, 2, 3, 1],
                                             direction: .faster, recentRateIsReliable: true)
        let summary = WeeklyReadingSummary(window: window, now: now, estimate: estimate, calibration: "")
        let strip = AllowanceLayout {
            Text("Codex 额度").frame(height: 30)
        } rows: {
            QuotaWindowLayout(inline: columns.inlineContext, compact: true) {
                CodexQuotaGauge(window: window, now: now, estimate: estimate, compact: true)
            } context: {
                WeeklyReadingContext(summary: summary, reset: now, inline: true, boosted: false, hasOutlook: true) {
                    QuotaPaceLine(comparison: comparison, scenario: .until(now.addingTimeInterval(6_120)), now: now, basis: "测试")
                }
            }
        } controls: {
            Color.clear.frame(width: 94, height: 15)
        }
        .padding(DashboardColumns.allowanceInset)
        .frame(width: 740)
        .environment(\.dashboardColumns, columns)
        .environment(\.motionDisabled, true)
        .environment(\.locale, Locale(identifier: "zh_CN"))
        let image = try #require(ImageRenderer(content: strip).cgImage)
        #expect(image.height <= 60)
    }

    @Test @MainActor func contextDoesNotMoveTheGaugeAsEvidenceArrives() throws {
        let comparison = QuotaPaceComparison(observed: now, period: 900, bars: [1, 1, 1, 1, 2, 2, 3, 1],
                                             direction: .faster, recentRateIsReliable: true)
        for width: CGFloat in [154, 173, 192, 400, 530] {
            let inline = width >= 400
            var heights: Set<Int> = []
            for stage in 0..<4 {
                let fit = stage > 0 ? estimate : nil
                let boosted = stage == 3
                let summary = WeeklyReadingSummary(window: window, now: now, estimate: fit, calibration: "正在积累额度样本")
                let view = QuotaWindowLayout(inline: inline, compact: true) {
                    CodexQuotaGauge(window: window, now: now, estimate: fit, boostEnabled: boosted,
                                    showsHundredths: boosted, compact: true)
                } context: {
                    WeeklyReadingContext(summary: summary, reset: now.addingTimeInterval(360_000), inline: inline,
                                         boosted: boosted, hasOutlook: stage >= 2) {
                        QuotaPaceLine(comparison: comparison, scenario: .until(now.addingTimeInterval(6_120)), now: now, basis: "测试")
                    }
                }
                .frame(width: width, alignment: .leading)
                .environment(\.motionDisabled, true)
                .environment(\.locale, Locale(identifier: "zh_CN"))
                let image = try #require(ImageRenderer(content: view).cgImage)
                #expect(image.width == Int(width))
                #expect(image.height <= (inline ? 40 : 61))
                heights.insert(image.height)
            }
            #expect(heights.count == 1, "Width \(width), heights \(heights)")
        }
    }
}
