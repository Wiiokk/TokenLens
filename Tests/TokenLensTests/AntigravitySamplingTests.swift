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
