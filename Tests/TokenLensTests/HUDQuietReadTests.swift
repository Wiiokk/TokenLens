import Foundation
import Observation
import Testing
@testable import TokenLens

struct HUDQuietReadTests {
    @Test func oldCacheSizeAloneCannotPromoteAnIncrementalJob() {
        let read = HUDReadProgress(incremental: true)
        read.beginFiles(count: 40_000, bytes: 32_000_000_000, oldestLog: nil, cached: false)
        read.checked(bytes: 1_000, modified: .now, client: .codex, project: nil)
        for seconds in [9.0, 12, 43, 59.99] {
            #expect(read.forDisplay(at: read.started.addingTimeInterval(seconds)) == nil)
        }
        #expect(read.forDisplay(at: read.started.addingTimeInterval(60)) != nil)
        read.applying()
        #expect(read.forDisplay(at: read.started.addingTimeInterval(65))?.phase == .applying)
    }

    @Test func predictionMustStayLongAndLeaveTimeForReadingIt() {
        var gate = LensReadGate()
        #expect(gate.observe(elapsed: 0.3, remaining: 999) == false)
        #expect(gate.observe(elapsed: 9, remaining: 80) == false)
        #expect(gate.observe(elapsed: 11, remaining: 61) == false)
        #expect(gate.observe(elapsed: 12, remaining: 33) == false)
        #expect(gate.observe(elapsed: 13, remaining: 50) == false)
        #expect(gate.observe(elapsed: 15, remaining: 53) == false)
        #expect(gate.observe(elapsed: 16, remaining: 44) == true)
        #expect(gate.observe(elapsed: 28, remaining: 1) == true)
        #expect(gate.observe(elapsed: 29, remaining: nil, finishing: true) == true)
    }

    @Test func unknownAndNearlyCompleteReadsDoNotFlashOnTheLastFewFiles() {
        var gate = LensReadGate()
        #expect(gate.observe(elapsed: 15, remaining: .infinity) == false)
        #expect(gate.observe(elapsed: 22, remaining: .nan) == false)
        #expect(gate.observe(elapsed: 54, remaining: 13) == false)
        #expect(gate.observe(elapsed: 57, remaining: 11) == false)
        #expect(gate.observe(elapsed: 60, remaining: 7) == false)
        #expect(gate.observe(elapsed: 63, remaining: 4) == false)
        #expect(gate.observe(elapsed: 67, remaining: nil, finishing: true) == false)
        var unknown = LensReadGate()
        #expect(unknown.observe(elapsed: 59.99, remaining: nil) == false)
        #expect(unknown.observe(elapsed: 60, remaining: nil) == true)
    }

    @MainActor @Test func backToBackScansNeverCombineEvenWithAParallelHistoryImport() {
        let monitor = HUDReadMonitor()
        let library = HUDReadProgress()
        monitor.library = library
        library.indexing(.init(index: ["bytesDone": 9000, "bytesTotal": 10000]))
        library.indexing(.init(index: ["bytesDone": 9050, "bytesTotal": 10000]))
        #expect(!monitor.publishIfReady(library, ledger: false, now: library.started.addingTimeInterval(9)))
        #expect(monitor.visibleLibrary == nil)
        #expect(monitor.publishIfReady(library, ledger: false, now: library.started.addingTimeInterval(12.1)))
        #expect(monitor.visibleLibrary === library)
        for _ in 0..<300 {
            let read = HUDReadProgress(incremental: true)
            monitor.ledger = read
            #expect(!monitor.publishIfReady(read, ledger: true, now: read.started.addingTimeInterval(4)))
            monitor.ledger = nil
            // Late completions cannot resurrect the last reader.
            #expect(monitor.publishIfReady(read, ledger: true, now: read.started.addingTimeInterval(80)))
            #expect(monitor.visibleLedger == nil)
            #expect(monitor.visibleLibrary === library)
        }
        let next = HUDReadProgress()
        monitor.library = next
        #expect(monitor.visibleLibrary == nil)
        #expect(monitor.publishIfReady(library, ledger: false, now: library.started.addingTimeInterval(130)))
        #expect(monitor.visibleLibrary == nil)
        monitor.library = nil
    }

    @MainActor @Test func warmRefreshDoesNotInvalidateTheVisibleViewOrTriggerALayoutPass() {
        let monitor = HUDReadMonitor()
        let change = LensUnitCounter()
        withObservationTracking {
            _ = monitor.visibleLedger
            _ = monitor.visibleLibrary
        } onChange: { change.report(1, of: 1) }
        for _ in 0..<50 {
            monitor.ledger = HUDReadProgress(incremental: true)
            monitor.ledger = nil
        }
        #expect(change.fraction == nil)
        let slow = HUDReadProgress()
        monitor.ledger = slow
        #expect(monitor.publishIfReady(slow, ledger: true, now: slow.started.addingTimeInterval(67)))
        #expect(change.fraction == 1)
        #expect(monitor.visibleLedger === slow)
        monitor.ledger = nil
        #expect(monitor.visibleLedger == nil)
    }
}
