import Foundation
import Testing
@testable import TokenLens

struct HUDReadTimingTests {
    @Test func wallTimeDoesNotTrainOrPromoteAShortReadAfterSleep() {
        let initial = SuspendingClock.now
        let clock = LensWorkClock(start: initial)
        var gate = LensReadGate()
        let elapsed = clock.elapsed(at: initial.advanced(by: .seconds(3)))
        #expect(elapsed == 3)
        #expect(gate.observe(elapsed: elapsed, remaining: nil) == false)
        #expect(clock.elapsed(at: initial.advanced(by: .seconds(-1))) == 0)
        #expect(gate.observe(elapsed: clock.elapsed(at: initial.advanced(by: .seconds(60))), remaining: nil) == true)
    }

    @Test func timingUsesOnlyTheCurrentPassAndNeverReportsAnETAForACompletedPhase() {
        let read = HUDReadProgress()
        read.discovering(.codex)
        #expect(read.snapshot().client == "Codex")
        read.beginFiles(count: 3, bytes: 100, oldestLog: nil, cached: true)
        read.checked(bytes: 20, modified: .now, client: .codex, project: nil)
        let snapshot = read.snapshot()
        #expect(snapshot.remaining(at: snapshot.phaseStarted) == nil)
        #expect(snapshot.remaining(at: snapshot.phaseStarted.addingTimeInterval(2)) == 8)
        read.merging(count: 3)
        #expect(read.snapshot().fraction == 0)
        read.applying()
        #expect(read.snapshot().fraction == nil)
    }

    @Test func resumedIndexDoesNotTreatPreviouslyProcessedDataAsCurrentThroughput() {
        let read = HUDReadProgress()
        func update(_ done: Int, total: Int = 100) {
            read.indexing(.init(index: ["bytesDone": done, "bytesTotal": total]))
        }
        update(50)
        let later = read.snapshot().phaseStarted.addingTimeInterval(4)
        #expect(read.snapshot().remaining(at: later) == nil)
        update(75)
        #expect(read.snapshot().remaining(at: later) == 4)
        update(100)
        #expect(read.snapshot().remaining(at: later) == nil)
        update(100, total: 200)
        #expect(read.snapshot().remaining(at: later) == nil)
    }
}
