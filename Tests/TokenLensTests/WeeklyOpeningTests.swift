import Foundation
import Testing
@testable import TokenLens

struct WeeklyOpeningTests {
    private func date(_ seconds: Int) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + Double(seconds)) }
    private func row(_ t: Int, _ model: String = "test") -> CodexQuotaWork {
        .init(id: String(t), date: date(t), tokens: 100, model: model, confirmedAt: date(t + 1))
    }

    @Test func firstPointAfterIdleUsesAnIndependentNearbyReadingAndOnlyLaterWork() throws {
        typealias Point = CodexQuotaForecast.Point
        let baseline = [Point(date: date(-26000), used: 7), Point(date: date(-22000), used: 8)]
        let step = Point(date: date(140), used: 9)
        let flat = Point(date: date(-13), used: 8)
        let receipts = [0, 10, 20, 30, 50, 75, 92, 155, 160].map { row($0) }
        func run(_ points: [Point], _ work: [CodexQuotaWork], boost: Bool = false) -> CodexQuotaEstimate? {
            .fit(points: points, work: work, reset: date(604800), now: date(170), weekly: true, boosted: boost)
        }
        let measured = baseline + [flat, step]
        let cold = try #require(run(measured, receipts))
        #expect(cold.intervals == 1 && cold.requests == 2 && cold.showsFractionalRemaining)
        #expect(cold.anchor == step.date && cold.remaining < 90.9)
        #expect(run(baseline + [step], receipts) == nil)
        #expect(run(measured, Array(receipts.prefix(7))) == nil)
        #expect(run(measured, Array(receipts.prefix(7)) + [row(155, "other")]) == nil)
        let brief = [row(0), row(92), row(155)]
        #expect(run(measured, brief) == nil)
        #expect(run(measured, brief, boost: true)?.requests == 1)
        var disputed = receipts
        disputed[2].provisional = true
        #expect(run(measured, disputed, boost: true) == nil)
    }

    @Test func boostCanPriceTheFirstConfirmedRequestAfterResetWithoutTransferringUsage() throws {
        func past(_ t: Int, _ used: Int, account: String = "a", pool: String = "shared") -> QuotaReading {
            .init(source: "here", account: account, window: "weekly", minutes: 10_080,
                  date: date(t), used: Double(used), reset: date(0), poolID: pool)
        }
        let old = [-480, -360, -240, -120].enumerated().map { past($0.element, 82 + $0.offset) }
        let confirmed = [-350, -310, -245, -230, -195, -125].map { row($0) }
        let window = CodexQuota.Window(id: "weekly", usedPercent: 0, minutes: 10_080, resetsAt: date(604800))
        let snapshot = CodexQuota(observedAt: date(3), planType: nil, windows: [window], accountKey: "a")
        let report = ReportedQuota(id: "shared", label: "test", snapshot: snapshot, direct: true)
        func run(_ history: [QuotaReading], _ work: [CodexQuotaWork], boosted: Bool = true) -> CodexQuotaForecast {
            .build(report: report, window: window, root: "here", readings: history, work: work, at: date(12), boosted: boosted)
        }
        let active = confirmed + [row(-10), row(6), row(12)]
        let result = run(old, active)
        let estimate = try #require(result.estimate)
        #expect(estimate.usesHistoricalRate && estimate.showsFractionalRemaining)
        #expect(estimate.requests == 1 && estimate.intervals == 2 && estimate.anchor == date(3))
        #expect(estimate.weeklyCalibrationPoints == 0 && estimate.validationIntervals == 0)
        #expect(estimate.remaining > 99 && estimate.remaining < 100)
        #expect(result.weeklyPace == nil && result.pointsPerSecond == nil)
        #expect(run(old, active, boosted: false).estimate == nil)
        #expect(run(old, confirmed).estimate == nil)
        #expect(run(old, confirmed + [row(6, "other")]).estimate == nil)
        #expect(run(old.map { past(Int($0.date.timeIntervalSince(date(0))), Int($0.used), account: "b") }, active).estimate == nil)
        #expect(run(old.map { past(Int($0.date.timeIntervalSince(date(0))), Int($0.used), pool: "codex") }, active).estimate == nil)
        var late = confirmed
        late[1].confirmedAt = date(-10)
        #expect(run(old, late + [row(6)]).estimate == nil)
        var provisional = row(6)
        provisional.provisional = true
        #expect(run(old, confirmed + [provisional]).estimate == nil)
    }

    @Test func historicalRateCannotHideARecentSharedChargeOrFollowAnOldRequest() throws {
        func reading(_ t: Int, _ used: Int) -> QuotaReading {
            QuotaReading(source: "here", account: "a", window: "weekly", minutes: 10_080,
                         date: date(t), used: Double(used), reset: date(t < 0 ? 0 : 604800), poolID: "shared")
        }
        let prior = [reading(-480, 80), reading(-360, 81), reading(-240, 82), reading(-120, 83)]
        let oldWork = [-350, -310, -245, -230, -195, -125].map { row($0) }
        func replay(_ latest: Int, _ current: [QuotaReading], _ work: [CodexQuotaWork]) -> CodexQuotaForecast {
            let window = CodexQuota.Window(id: "weekly", usedPercent: Double(latest), minutes: 10_080, resetsAt: date(604800))
            let snapshot = CodexQuota(observedAt: date(620), planType: nil, windows: [window], accountKey: "a")
            let report = ReportedQuota(id: "shared", label: "test", snapshot: snapshot, direct: true)
            return .build(report: report, window: window, root: "here", readings: prior + current,
                          work: oldWork + work, at: date(625), boosted: true)
        }
        let plateau = [reading(2, 0), reading(40, 1), reading(599, 1)]
        let result = replay(1, plateau, [row(610)])
        #expect(result.unattributedUsage == 1)
        #expect(result.estimate?.usesHistoricalRate == true)
        #expect(result.estimate?.anchor == date(599))
        #expect(result.weeklyPace == nil)
        #expect(replay(1, [reading(2, 0), reading(500, 1), reading(599, 1)], [row(610)]).estimate == nil)
        #expect(replay(1, plateau, [row(20), row(610)]).estimate == nil)
        #expect(replay(2, plateau, [row(610)]).estimate == nil)
        #expect(replay(0, plateau, [row(610)]).estimate == nil)
    }
}
