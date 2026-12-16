import Foundation
import Testing
@testable import TokenLens

struct SharedQuotaForecastTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func date(_ seconds: Int) -> Date { start.addingTimeInterval(Double(seconds)) }

    private func snapshot(_ used: Double, at seconds: Int, account: String = "a",
                          pool: String = "shared", minutes: Int = 10_080) throws -> CodexQuota {
        let fields: [String: Any] = [
            "limit_id": pool, "account_id": account,
            "primary": ["used_percent": used, "window_minutes": minutes, "resets_at": date(12_000).timeIntervalSince1970] as [String: Any]
        ]
        return try #require(CodexQuota.parseReported(fields, at: date(seconds)))
    }

    /// One point of clean local usage per four receipts in a two-minute interval.
    private func replay(_ levels: [Double], local: [Int], boosted: Bool = false, minutes: Int = 10_080,
                        pool: String = "shared", sharedOverride: Bool? = nil, extra: [QuotaReading] = []) throws -> CodexQuotaForecast {
        let samples = try levels.enumerated().map { index, used in
            try snapshot(used, at: index * 120, pool: pool, minutes: minutes)
        }
        let history = samples.flatMap { QuotaReading.points($0, root: "/test", pool: $0.poolID) }
        let latest = try #require(samples.last)
        let window = try #require(latest.windows.first)
        let report = ReportedQuota(id: latest.poolID, label: "Codex", snapshot: latest, direct: true, sharedOverride: sharedOverride)
        var work: [CodexQuotaWork] = []
        for (index, requests) in local.enumerated() {
            for j in 0..<requests {
                let time = index * 120 + j * 30 + 10
                work.append(CodexQuotaWork(id: String(time), date: date(time), tokens: 100, model: "test"))
            }
        }
        return CodexQuotaForecast.build(report: report, window: window, root: "/test",
                                        readings: (history + extra).sorted { $0.date < $1.date }, work: work,
                                        at: latest.observedAt.addingTimeInterval(30), boosted: boosted)
    }

    @Test func unexplainedSpendingWithoutLocalReceiptsIsNeverATrainingStep() throws {
        for minutes in [300, 10_080] {
            let empty = try replay([10, 13], local: [], minutes: minutes)
            #expect(empty.unattributedUsage == 3)
            #expect(empty.estimate == nil)
            #expect(empty.atMeasurement)

            let pending = try replay([10, 11, 12, 16, 16], local: [4, 4, 0, 0, 1], minutes: minutes)
            #expect(pending.unattributedUsage == 4)
            #expect(pending.estimate == nil)
            #expect(pending.pointsPerSecond == nil)
            let window = try #require(try snapshot(16, at: 480, minutes: minutes).windows.first)
            let projection = pending.projection(window: window, observed: date(480), now: date(510))
            #expect(!projection.hasContent)
        }
    }

    @Test func unexplainedStepIsExcludedFromLearningAndHoldoutsThenPaceRecovers() throws {
        for boosted in [false, true] {
            let pending = try replay([10, 11, 12, 18], local: [4, 4, 4, 1], boosted: boosted)
            #expect(pending.unattributedUsage == 5)
            #expect(pending.estimate == nil)
            #expect(pending.trace.first?.used == 18)
            let recovered = try replay([10, 11, 12, 18, 19], local: [4, 4, 4, 4, 1], boosted: boosted)
            #expect(recovered.unattributedUsage == nil)
            let estimate = try #require(recovered.estimate)
            #expect(estimate.intervals == 3)
            #expect(estimate.weeklyCalibrationPoints == 3)
            #expect(estimate.validationIntervals == 0)
            #expect(estimate.remaining == 80.75)
            #expect(recovered.trace.first?.used == 18)
        }
    }

    @Test func anotherAccountOrPoolCannotContaminateSharedHistory() throws {
        let foreign = try [snapshot(70, at: 180, account: "b"), snapshot(97, at: 210, pool: "codex")]
            .flatMap { QuotaReading.points($0, root: "/test", pool: $0.poolID) }
        let clean = try replay([10, 11, 12], local: [4, 4, 1])
        #expect(clean.estimate != nil)
        #expect(clean.unattributedUsage == nil)
        #expect(try replay([10, 11, 12], local: [4, 4, 1], extra: foreign) == clean)
    }

    @Test func preferenceProtectsTheOriginalCodexStreamWithoutRewritingHistory() throws {
        let levels: [Double] = [10, 11, 12, 18]
        let separated = try replay(levels, local: [4, 4, 4, 1], pool: "codex")
        let shared = try replay(levels, local: [4, 4, 4, 1], pool: "codex", sharedOverride: true)
        #expect(separated.unattributedUsage == nil)
        #expect(separated.trace.first?.used == 10)
        #expect(shared.unattributedUsage == 5)
        #expect(shared.estimate == nil)
    }

    @Test func directCorrectionRetiresAnUnexplainedStep() throws {
        let corrected = try replay([10, 11, 10], local: [])
        #expect(corrected.unattributedUsage == nil)
        #expect(corrected.trace.map(\.used) == [10])
    }

    @Test func newAttributionGapEndsAnExistingWeeklyFractionBridge() throws {
        let window = try #require(try snapshot(12, at: 240).windows.first)
        let input = CodexQuotaDisplay.Reading(root: "/test", account: "a", pool: "shared", window: window,
                                              observed: date(240), direct: true, lastDirect: date(240), isShared: true)
        var state = CodexOutlookPreparation()
        let fit = try replay([10, 11, 12], local: [4, 4, 1])
        state.receive(fit, for: input, resetAnchor: window.resetsAt, revision: 1)
        #expect(state.readout(for: input, at: date(270)).estimate != nil)
        let gap = try replay([10, 11, 12], local: [4, 0, 1])
        state.receive(gap, for: input, resetAnchor: window.resetsAt, revision: 2)
        #expect(gap.unattributedUsage == 1)
        #expect(state.readout(for: input, at: date(270)).estimate == nil)
        #expect(state.bridgeDeadline == nil)
    }

    @Test func displayNeverBridgesBetweenSeparateAndSharedReadings() throws {
        let window = try #require(try snapshot(10, at: 0).windows.first)
        let old = CodexQuotaDisplay.Reading(root: "/test", account: "a", pool: "codex", window: window,
                                            observed: start, direct: true, lastDirect: start)
        let next = CodexQuotaDisplay.Reading(root: "/test", account: "a", pool: "codex", window: window,
                                             observed: date(10), direct: true, lastDirect: date(10), isShared: true)
        #expect(!next.allowsForecast(from: old, anchor: window.resetsAt))
        let shared = CodexQuotaDisplay.Reading(root: "/test", account: "a", pool: "shared", window: window,
                                               observed: date(10), direct: true, lastDirect: date(10), isShared: true)
        #expect(shared.isAccountWeekly)
        #expect(!shared.allowsForecast(from: next, anchor: window.resetsAt))
    }
}
