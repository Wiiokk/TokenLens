import Foundation
import Testing
@testable import TokenLens

struct UpdateProgressTests {
    private let start = ContinuousClock.now

    @Test func waitingForTheArchiveDoesNotInventARateOrETA() {
        var meter = UpdateProgress.Meter(total: 1_000, at: start)
        for seconds in [0, 1, 5] {
            let p = meter.sample(bytes: 0, at: start.advanced(by: .seconds(seconds)))
            #expect(p.received == 0 && p.total == 1_000 && p.fraction == 0)
            #expect(p.bytesPerSecond == nil && p.remainingSeconds == nil)
        }
    }

    @Test func steadyDownloadUsesElapsedTimeAndRoundsRemainingSecondsUp() {
        var meter = UpdateProgress.Meter(total: 1_050, at: start)
        for tick in 1..<8 {
            _ = meter.sample(bytes: Int64(tick * 100), at: start.advanced(by: .milliseconds(500 * tick)))
        }
        let p = meter.sample(bytes: 800, at: start.advanced(by: .seconds(4)))
        #expect(p.bytesPerSecond == 200)
        #expect(p.remainingSeconds == 2)
    }

    @Test func stalledTransferStopsPredictingThenRecovers() {
        var meter = UpdateProgress.Meter(total: 2_000, at: start)
        func read(_ bytes: Int64, _ seconds: Int) -> UpdateProgress {
            meter.sample(bytes: bytes, at: start.advanced(by: .seconds(seconds)))
        }
        _ = read(200, 1)
        _ = read(400, 2)
        let stalled = read(400, 7)
        #expect(stalled.bytesPerSecond == 0 && stalled.remainingSeconds == nil)
        #expect(stalled.fraction == 0.2)
        _ = read(500, 8)
        let resumed = read(600, 9)
        #expect((resumed.bytesPerSecond ?? 0) > 0 && resumed.remainingSeconds != nil)
        #expect(resumed.fraction == 0.3)
    }

    @Test func staleReadingsCannotRewindOrOverrunTheArchive() {
        var meter = UpdateProgress.Meter(total: 1_000, at: start)
        for (tick, bytes) in [Int64(500), 0, -1, 420].enumerated() {
            let p = meter.sample(bytes: bytes, at: start.advanced(by: .seconds(tick + 1)))
            #expect(p.received == 500 && p.fraction == 0.5)
        }
        let complete = meter.sample(bytes: .max, at: start.advanced(by: .seconds(5)))
        #expect(complete.received == complete.total && complete.fraction == 1)
        #expect(complete.remainingSeconds == nil)
    }

    @Test func unknownSizeAndCoincidentReadingsAvoidDivisionByZero() {
        var empty = UpdateProgress.Meter(total: 0, at: start)
        let unknown = empty.sample(bytes: 1, at: start)
        #expect(unknown.fraction == 0 && unknown.remainingSeconds == nil)
        var meter = UpdateProgress.Meter(total: 500, at: start)
        let early = meter.sample(bytes: 100, at: start)
        #expect(early.received == 100 && early.bytesPerSecond == nil && early.remainingSeconds == nil)
    }

    @Test func percentagesStayExactAndPartialFilesDoNotInflateSpeed() {
        var meter = UpdateProgress.Meter(total: 10_000, at: start)
        #expect(meter.sample(bytes: 2_900, at: start).percent == 29)
        let reading = meter.sample(bytes: 3_100, at: start.advanced(by: .seconds(2)))
        #expect(reading.bytesPerSecond == 100 && reading.remainingSeconds == 69)
        #expect(UpdateProgress(received: .max - 1, total: .max, bytesPerSecond: nil).percent == 99)
    }

    @Test func speedRespondsBeforeTheEstimateAndSkipsInitialConnectionTime() {
        var meter = UpdateProgress.Meter(total: 10_000, at: start)
        _ = meter.sample(bytes: 0, at: start.advanced(by: .seconds(30)))
        for second in 1...9 {
            _ = meter.sample(bytes: Int64(second * 100), at: start.advanced(by: .seconds(30 + second)))
        }
        let p = meter.sample(bytes: 1_800, at: start.advanced(by: .seconds(42)))
        #expect(p.bytesPerSecond == 300)
        #expect(p.remainingSeconds == 55)
    }

    @MainActor @Test func samplesActualArchiveBytesWithoutCountingTheSignature() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = dir.appendingPathComponent("test.zip")
        var values: [UpdateProgress] = []
        try await UpdateClient.download("/bin/sh",
            ["-c", "printf sig >test.zip.sig; printf ab >test.zip; sleep 1.2; printf cd >>test.zip"],
            archive: archive, size: 4) { event in
                if case let .downloading(sample) = event { values.append(sample) }
            }
        #expect(values.first?.fraction == 0.5)
        #expect(values.last?.received == 4)
        #expect(values.allSatisfy { $0.received <= 4 })
    }
}
