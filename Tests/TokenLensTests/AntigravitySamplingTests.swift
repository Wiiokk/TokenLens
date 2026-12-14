import Foundation
import Testing
@testable import TokenLens

struct AntigravitySamplingTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func sample(_ seconds: TimeInterval, _ fraction: Double?, account: String? = "a",
                        tier: String = "pro", reset: TimeInterval? = 3600,
                        disabled: Bool = false) -> AntigravityQuota {
        let bucket = AntigravityQuota.Bucket(id: "gemini-weekly", fraction: fraction, amount: nil,
                                             reset: reset.map { start.addingTimeInterval($0) }, disabled: disabled)
        return AntigravityQuota(observed: start.addingTimeInterval(seconds), buckets: [bucket],
                                source: .statusLine, accountKey: account, tier: tier)
    }

    @Test func pairedBucketsRequireTheSameActiveModelPool() {
        let week = sample(0, 0.8).buckets[0]
        func pair(_ id: String, disabled: Bool = false) -> AntigravityQuota {
            let peer = AntigravityQuota.Bucket(id: id, fraction: 0.6, amount: nil,
                                              reset: start.addingTimeInterval(90), disabled: disabled)
            return AntigravityQuota(observed: start, buckets: [week, peer], accountKey: "a")
        }
        let both = pair("gemini-5h")
        #expect(both.pacePair(for: week)?.placement == .longOnly)
        #expect(both.pacePair(for: both.buckets[1])?.placement == .shortOnly)
        #expect(both.pacePair(for: week)?.until == start.addingTimeInterval(90))
        #expect(pair("3p-5h").pacePair(for: week) == nil)
        #expect(pair("gemini-5h", disabled: true).pacePair(for: week) == nil)
    }

    @Test func pendingOnlyAfterAnObservedDropAndUntilExpiry() throws {
        let first = sample(0, 0.96), unchanged = sample(30, 0.96), drop = sample(60, 0.95)
        #expect(AntigravityPace.assess([first], bucket: first.buckets[0]) == nil)
        #expect(AntigravityPace.assess([first, unchanged], bucket: unchanged.buckets[0]) == nil)
        let progress = try #require(AntigravityPace.assess([first, unchanged, drop], bucket: drop.buckets[0]))
        #expect(progress.fit == nil)
        #expect(!progress.isSampling(at: unchanged.observed))
        #expect(progress.isSampling(at: drop.observed))
        #expect(!progress.isSampling(at: unchanged.observed.addingTimeInterval(StatusDot.liveWindow)))

        let initial = sample(0, 0.90, reset: 70), recent = sample(60, 0.89, reset: 70)
        let nearReset = try #require(AntigravityPace.assess([initial, recent], bucket: recent.buckets[0]))
        #expect(nearReset.isSampling(at: recent.observed))
        #expect(!nearReset.isSampling(at: nearReset.reset))
    }

    @Test func ambiguousOrInterruptedMeasurementsNeverStartHints() {
        let baseline = [sample(0, 0.95), sample(30, 0.94)]
        for next in [sample(60, 0.93, account: nil), sample(60, 0.93, account: "b"),
                     sample(60, 0.93, tier: "ultra"), sample(60, 0.93, reset: nil),
                     sample(60, 0.93, reset: 7200), sample(60, 0.93, disabled: true),
                     sample(60, nil), sample(60, 0), sample(60, 1), sample(960, 0.93)] {
            #expect(AntigravityPace.assess(baseline + [next], bucket: next.buckets[0]) == nil)
        }
    }

    @Test func shortMeterDoesNotBypassTheForecastBacktest() throws {
        let rows = (0...18).map { sample(Double($0 * 5), 0.96 - Double($0) / 1000) }
        let current = try #require(rows.last)
        let result = try #require(AntigravityPace.assess(rows, bucket: current.buckets[0]))
        let chart = try #require(result.displayedComparison(at: current.observed, mode: .short))
        #expect(chart.period <= 45 && chart.previous > 0 && chart.recent > 0)
        #expect(result.fit == nil)
        #expect(result.displayedComparison(at: current.observed, mode: .long) == nil)
        #expect(result.displayedComparison(at: chart.validUntil, mode: .short) == nil)
        let inactive = result.lastConsumption.addingTimeInterval(StatusDot.liveWindow)
        #expect(result.displayedComparison(at: inactive, mode: .short) == nil)
        for fresh in [sample(95, 0.93, account: "b"), sample(95, 0.93, reset: 7200), sample(95, 0.99)] {
            #expect(AntigravityPace.assess(rows + [fresh], bucket: fresh.buckets[0]) == nil)
        }
    }

    @Test func shortAndLongChartsShareOneAssessment() throws {
        let rows = (0...60).map { sample(Double($0 * 10), 0.96 - Double($0) / 1000) }
        let current = try #require(rows.last)
        let result = try #require(AntigravityPace.assess(rows, bucket: current.buckets[0]))
        let long = try #require(result.displayedComparison(at: current.observed, mode: .long))
        let short = try #require(result.displayedComparison(at: current.observed, mode: .short))
        #expect(short.period < long.period)
        #expect(result.horizons.short?.unit == .quota && result.horizons.long?.unit == .quota)
        #expect(result.displayedComparison(at: current.observed, mode: .automatic) == short)
        #expect(result.displayedComparison(at: short.validUntil, mode: .short) == long)
        #expect(result.fit?.projection(at: current.observed) != nil)
    }

    @Test func automaticMeterUsesOnlyCurrentPoolObservations() throws {
        let rows = (0...6).map { sample(Double($0 * 40), 0.96 - Double($0) / 100) }
        let current = try #require(rows.last)
        let result = try #require(AntigravityPace.assess(rows, bucket: current.buckets[0]))
        let chart = try #require(result.displayedComparison(at: current.observed, mode: .automatic))
        #expect(chart == result.horizons.short)
        #expect(result.displayedComparison(at: current.observed, mode: .short) == nil)
        #expect(result.displayedComparison(at: current.observed, mode: .long) == nil)
        let expired = result.lastConsumption.addingTimeInterval(StatusDot.liveWindow)
        #expect(result.displayedComparison(at: expired, mode: .automatic) == nil)
        var interrupted = rows
        interrupted[4] = sample(160, 0.92, account: "b")
        let fresh = try #require(AntigravityPace.assess(interrupted, bucket: current.buckets[0]))
        #expect(fresh.horizons.short == nil && fresh.horizons.long == nil)
    }

    @MainActor @Test func predictionReplacesHintsWithoutChangingFit() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AntigravityPaceStore()
        let rows = [sample(0, 0.96), sample(45, 0.95), sample(90, 0.94), sample(135, 0.93)]
        let last = rows[3], bucket = last.buckets[0]
        for row in rows.prefix(3) { await store.update(row, root: root.path) }
        #expect(store.assessment(for: rows[2], bucket: rows[2].buckets[0])?.isSampling(at: rows[2].observed) == true)
        // The new snapshot can be rendered once before the asynchronous store update.
        #expect(store.assessment(for: last, bucket: bucket)?.isSampling(at: last.observed) == true)
        for invalid in [sample(150, 0.93, account: "b"), sample(150, 1), sample(150, 0.93, reset: 7000)] {
            #expect(store.assessment(for: invalid, bucket: invalid.buckets[0]) == nil)
        }
        #expect(store.values.isEmpty)
        await store.update(last, root: root.path)
        let fit = try #require(AntigravityPace.fit(rows, bucket: bucket))
        #expect(store.values[bucket.id] == fit)
        #expect(store.assessment(for: last, bucket: bucket)?.isSampling(at: last.observed) == false)
        #expect(fit.projection(at: last.observed) != nil)
        let future = sample(200, 0.92)
        #expect(store.assessment(for: future, bucket: future.buckets[0]) == nil)
        store.clear()
        #expect(store.assessment(for: last, bucket: bucket) == nil)
    }
}
