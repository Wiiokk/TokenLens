import Foundation
import Testing
@testable import TokenLens

struct CodexQuotaForecastTests {
    let end = Date(timeIntervalSince1970: 1_800_000_000)
    var reset: Date { end.addingTimeInterval(7_200) }

    func reading(_ minutesAgo: Int, _ used: Double, account: String? = "a", root: String = "/test",
                 pool: String = "codex", slot: String = "primary", resetAt: Date? = nil,
                 direct: Bool = false) -> QuotaReading {
        QuotaReading(source: root, account: account, window: slot, minutes: 300,
                     date: end.addingTimeInterval(Double(-minutesAgo * 60)), used: used, reset: resetAt ?? reset,
                     poolID: pool, direct: direct)
    }

    func result(_ used: Double, history: [QuotaReading], account: String? = "a", work: [CodexQuotaWork]? = nil) -> (CodexQuotaForecast, CodexQuota.Window) {
        let window = CodexQuota.Window(id: "primary", usedPercent: used, minutes: 300, resetsAt: reset)
        let snapshot = CodexQuota(observedAt: end, planType: "pro", windows: [window], accountKey: account)
        let report = ReportedQuota(id: "codex", label: "Codex", snapshot: snapshot)
        let sorted = history.sorted { $0.date < $1.date }
        let receipts = work ?? [CodexQuotaWork(id: "active", date: end, tokens: 100, model: "test")]
        return (.build(report: report, window: window, root: "/test", readings: sorted, work: receipts, at: end), window)
    }

    @Test func paceScenarioUsesThePrimaryRemainingReading() throws {
        let (trend, window) = result(40, history: [reading(60, 4), reading(30, 22)])
        let rate = try #require(trend.pointsPerSecond)
        #expect(abs(rate - 0.01) < 0.00001)
        let now = end.addingTimeInterval(60)
        #expect(trend.projection(window: window, observed: end, now: now).outcome == .beforeReset(now.addingTimeInterval(6_000)))
        #expect(trend.projection(window: window, observed: end, now: now, remainingEstimate: 57).outcome == .beforeReset(now.addingTimeInterval(5_700)))
    }

    @Test func idleOrUnattributedWorkCannotProduceADepletionTime() {
        let history = [reading(60, 4), reading(30, 22)]
        let (active, window) = result(40, history: history)
        #expect(active.projection(window: window, observed: end, now: end.addingTimeInterval(119)).outcome != nil)
        #expect(active.projection(window: window, observed: end, now: end.addingTimeInterval(120)).outcome == nil)
        let unknown = CodexQuotaWork(id: "unassigned", date: end, tokens: 500, model: "test", provisional: true)
        let idle = result(40, history: history, work: [unknown]).0
        #expect(idle.pointsPerSecond != nil && idle.lastActivity == nil)
        #expect(idle.projection(window: window, observed: end, now: end, remainingEstimate: 0).outcome == nil)
    }

    @Test func withholdingAnExistingFitHasItsOwnVisibleReason() {
        var forecast = CodexQuotaForecast.empty
        forecast.estimate = CodexQuotaEstimate(remaining: 2.83, anchor: end, lastWork: end, intervals: 10,
                                              requests: 53, validUntil: end.addingTimeInterval(3600),
                                              validationIntervals: 4, workWeight: 0.3, weeklyCalibrationPoints: 9)
        #expect(forecast.estimate?.displayable(against: 3, at: end) == nil)
        #expect(forecast.calibrationLabel(at: end, computing: false) == "回测偏差较大")
        forecast.estimate = nil
        forecast.waitingReason = .awaitingConfirmedWork
        #expect(forecast.calibrationLabel(at: end, computing: false) == "暂无已记账的新请求")
        #expect(forecast.calibrationLabel(at: end, computing: false, syncing: true) == "正在同步请求记录")
        #expect(CodexQuotaForecast.empty.calibrationLabel(at: end, computing: true) == "正在计算估余")
    }

    @Test func recordedWorkTooSmallForRoundingIsNotLabeledAsMissing() {
        let points = [0.0, 1.0, 2.0].enumerated().map { i, used in
            CodexQuotaForecast.Point(date: end.addingTimeInterval(Double(i) * 120), used: used)
        }
        let work = [1, 100, 121, 220, 241].map { offset in
            CodexQuotaWork(id: String(offset), date: end.addingTimeInterval(Double(offset)),
                           tokens: offset == 241 ? 1 : 10_000, model: "fixture")
        }
        let result = CodexQuotaEstimate.evaluate(points: points, work: work, reset: reset, now: end.addingTimeInterval(300))
        #expect(result == .waiting(.smallChange))
    }

    @Test func recoveryKeepsEarlierConsumptionOutOfTheNewPaceAndClock() {
        let rows = [reading(120, 70), reading(75, 95), reading(60, 2, direct: true), reading(30, 4)]
        let beforeReset = CodexQuotaWork(id: "before-reset", date: end.addingTimeInterval(-4_000), tokens: 99, model: "test")
        let (forecast, window) = result(6, history: rows, work: [beforeReset])
        #expect(forecast.trace.map(\.used) == [2, 4, 6])
        #expect(forecast.lastActivity == nil && forecast.projection(window: window, observed: end, now: end).outcome == nil)
    }

    @Test func evidenceIsScopedAndCorrectionsRestartTheFit() {
        let noise = [reading(50, 2, account: "b"), reading(45, 3, root: "/other"), reading(40, 4, pool: "chatgpt"),
                     reading(35, 5, slot: "secondary"), reading(0, 92), reading(-20, 99)]
        let (trend, _) = result(50, history: [reading(60, 30), reading(30, 40)] + noise)
        #expect(trend.sampleCount == 3 && trend.trace.first?.used == 30 && trend.trace.last?.used == 50)
        #expect(result(50, history: noise, account: nil).0 == .empty)
        let sameCycle = [reading(45, 36, resetAt: reset.addingTimeInterval(-1)), reading(20, 43, resetAt: reset.addingTimeInterval(1))]
        #expect(result(50, history: sameCycle).0.sampleCount == 3)
        let resetEvidence = [reading(60, 10), reading(40, 15), reading(30, 0, resetAt: reset.addingTimeInterval(-300)), reading(10, 42)]
        #expect(result(50, history: resetEvidence).0.pointsPerSecond == nil)
        #expect(result(50, history: [reading(60, 10), reading(40, 20), reading(10, 18)]).0.sampleCount == 2)
        #expect(result(50, history: [reading(60, 10), reading(40, 20), reading(40, 32), reading(10, 40)]).0.sampleCount == 2)
        let (direct, _) = result(50, history: [reading(60, 10), reading(40, 20), reading(40, 22, direct: true)])
        #expect(direct.trace.map(\.used) == [10, 22, 50])
    }

    @Test func weeklyCountdownJitterKeepsCalibrationOnlyWithMatchingAccountEvidence() throws {
        func date(_ minute: Int) -> Date { end.addingTimeInterval(Double(minute) * 60) }
        func snapshot(_ minute: Int, _ used: Double, resetOffset: Double, account: String = "a") -> CodexQuota {
            let w = CodexQuota.Window(id: "primary", usedPercent: used, minutes: 10_080,
                                      resetsAt: reset.addingTimeInterval(resetOffset))
            return CodexQuota(observedAt: date(minute), planType: nil, windows: [w], accountKey: account)
        }
        let measured = snapshot(-20, 32, resetOffset: 0)
        let local = snapshot(0, 32, resetOffset: 26)
        let raw = local.windows[0]
        let anchored = local.anchoredWeeklyWindow(raw, accountSnapshot: measured)
        #expect(anchored.resetsAt == reset && anchored.usedPercent == raw.usedPercent)
        #expect(local.anchoredWeeklyWindow(raw, accountSnapshot: snapshot(-20, 32, resetOffset: 0, account: "b")) == raw)
        #expect(local.anchoredWeeklyWindow(raw, accountSnapshot: snapshot(-20, 32, resetOffset: -604_800)) == raw)
        #expect(local.anchoredWeeklyWindow(raw, accountSnapshot: nil) == raw)
        let base = [snapshot(-40, 30, resetOffset: 0), snapshot(-30, 31, resetOffset: 0), measured]
        let work = [-38, -35, -31, -28, -25, -21, -6].map {
            CodexQuotaWork(id: String($0), date: date($0), tokens: 100, model: "test")
        }
        let jitter = snapshot(-10, 32, resetOffset: 26)
        func fit(_ extra: CodexQuota?, direct: Bool = false) -> CodexQuotaEstimate? {
            var rows = base.flatMap { QuotaReading.points($0, root: "/test", pool: "codex") }
            if let extra { rows += QuotaReading.points(extra, root: "/test", pool: "codex", direct: direct) }
            let report = ReportedQuota(id: "codex", label: "Codex", snapshot: local)
            return CodexQuotaForecast.build(report: report, window: anchored, root: "/test", readings: rows,
                                            work: work, at: end, accountSnapshot: measured).estimate
        }
        let uninterrupted = try #require(fit(nil))
        #expect(fit(jitter) == uninterrupted)
        #expect(fit(jitter, direct: true) == nil)
        #expect(fit(snapshot(-10, 32, resetOffset: -604_800)) == nil)
    }

    @Test func denseObservationsPreserveTheRateAndBoundTheSparkline() throws {
        let count = 50_000
        let history = (0..<count).map { i in
            QuotaReading(source: "/test", account: "a", window: "primary", minutes: 300,
                         date: end.addingTimeInterval(-3_600 + Double(i) / Double(count) * 3_600),
                         used: 10 + Double(i / 2_000), reset: reset, poolID: "codex")
        }
        let (fit, _) = result(35, history: history)
        #expect(fit.sampleCount == count + 1)
        #expect(fit.trace.count <= 16)
        #expect(fit.trace.first?.used == 10 && fit.trace.last?.used == 35)
        #expect(abs(try #require(fit.pointsPerSecond) * 3_600 - 25) < 0.00001)
    }

    @Test func weeklyPaceBridgesOnlyConfirmedBriefIntegerDips() throws {
        func row(_ secondsAgo: Double, _ used: Double, direct: Bool = false) -> QuotaReading {
            QuotaReading(source: "/test", account: "a", window: "weekly", minutes: 10_080,
                         date: end.addingTimeInterval(-secondsAgo), used: used, reset: reset,
                         poolID: "codex", direct: direct)
        }
        func weekly(_ used: Double, _ rows: [QuotaReading], direct: Bool = false) -> CodexQuotaForecast {
            let window = CodexQuota.Window(id: "weekly", usedPercent: used, minutes: 10_080, resetsAt: reset)
            let snapshot = CodexQuota(observedAt: end, planType: nil, windows: [window], accountKey: "a")
            let report = ReportedQuota(id: "codex", label: "Codex", snapshot: snapshot, direct: direct)
            return .build(report: report, window: window, root: "/test", readings: rows, at: end)
        }
        let history = [row(2_400, 30), row(1_200, 33), row(95, 35), row(70, 34), row(60, 34), row(45, 35)]
        let initial = [row(2_400, 30), row(1_200, 33), row(2, 36)]
        let replayed = weekly(36, initial + [row(1.791, 34), row(1.056, 36)])
        #expect(replayed.trace.map(\.used) == [30, 33, 36, 36, 36])
        #expect(replayed.pointsPerSecond != nil)
        #expect(weekly(36, initial + [row(1.791, 34, direct: true)]).pointsPerSecond == nil)
        #expect(weekly(36, initial + [row(1.791, 34), row(1, 34)]).pointsPerSecond == nil)
        #expect(weekly(37, initial + [row(1.791, 34)]).pointsPerSecond == nil)
        let delayed = [row(2_400, 30), row(1_200, 33), row(155, 35), row(42, 34), row(21, 35, direct: true)]
        #expect(weekly(36, delayed).trace.map(\.used) == [30, 33, 35, 35, 36])
        let trend = weekly(36, history)
        #expect(trend.trace.map(\.used) == [30, 33, 35, 35, 36])
        #expect(abs(try #require(trend.pointsPerSecond) * 2_400 - 6) < 0.000001)
        // Until recovery, keep the latest reading. A direct downward correction is a hard boundary.
        #expect(weekly(34, history).pointsPerSecond == nil)
        #expect(weekly(34, history, direct: true).trace.map(\.used) == [34])
        let corrected = weekly(36, history + [row(30, 34), row(20, 34, direct: true), row(10, 35)])
        #expect(corrected.trace.map(\.used) == [34, 35, 36] && corrected.pointsPerSecond == nil)
        let expired = [row(2_400, 30), row(300, 36), row(280, 35), row(100, 35)]
        #expect(weekly(36, expired).trace.map(\.used) == [35, 35, 36])
        #expect(weekly(36, expired).pointsPerSecond == nil)
        #expect(weekly(36, history + [row(30, 33)]).trace.map(\.used) == [33, 36])
        #expect(weekly(36, history + [row(30, 34.5)]).trace.map(\.used) == [34.5, 36])
    }

    @Test func sparseStaleFlatAndExpiredObservationsStayDistinct() {
        let (sparse, window) = result(40, history: [reading(2, 30), reading(1, 35)])
        let insufficient = sparse.projection(window: window, observed: end, now: end)
        #expect(insufficient.budget == 30 && insufficient.outcome == nil)
        let (flat, _) = result(40, history: [reading(50, 40), reading(30, 40)])
        #expect(flat.projection(window: window, observed: end, now: end).outcome == .steady)
        let (rounded, _) = result(40, history: [reading(40, 39), reading(30, 39)])
        #expect(rounded.pointsPerSecond == nil)
        let (slow, _) = result(40, history: [reading(60, 34), reading(30, 37)])
        #expect(slow.projection(window: window, observed: end, now: end).outcome == .atReset(48))
        #expect(slow.projection(window: window, observed: end, now: end.addingTimeInterval(3_600)).outcome == nil)
        let expired = slow.projection(window: window, observed: end, now: reset)
        #expect(expired.outcome == nil && expired.budget == nil)
        let (spent, empty) = result(100, history: [])
        #expect(spent.projection(window: empty, observed: end, now: end).outcome == .exhausted)
    }
}
