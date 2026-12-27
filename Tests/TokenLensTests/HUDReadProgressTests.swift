import Foundation
import SwiftUI
import Testing
@testable import TokenLens

struct HUDReadProgressTests {
    @Test func countsParallelChecksByBytesAndResetsBetweenPasses() {
        let scan = HUDReadProgress()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(scan.snapshot().fraction == nil)
        scan.beginFiles(count: 101, bytes: 1_000, oldestLog: date, cached: true)
        DispatchQueue.concurrentPerform(iterations: 100) { _ in
            scan.checked(bytes: 5, modified: date, client: .codex, project: "Orbit")
        }
        let firstPass = scan.snapshot()
        #expect(firstPass.phase == .cached)
        #expect(firstPass.pending == 1)
        #expect(firstPass.fraction == 0.5)
        #expect(firstPass.source(hideNames: false) == "Codex · Orbit")
        #expect(firstPass.source(hideNames: true) == "Codex")
        scan.checked(bytes: 500, modified: date, client: .codex, project: "/private/example")
        scan.merging()
        #expect(scan.snapshot().phase == .merging)
        #expect(scan.snapshot().fraction == 1)
        #expect(scan.snapshot().source(hideNames: false) == "Codex")

        scan.beginFiles(count: 2, bytes: 0, oldestLog: nil, cached: false)
        #expect(scan.snapshot().project == nil)
        #expect(scan.snapshot().recentLog == nil)
        scan.checked(bytes: 0, modified: date, client: .codex, project: nil)
        #expect(scan.snapshot().phase == .checking)
        #expect(scan.snapshot().fraction == 0.5)
    }

    @Test func sessionProgressUsesReportedDatesWithoutExposingTitles() {
        let scan = HUDReadProgress()
        let update = SessionCore.Progress(index: [
            "pending": 88, "bytesDone": 250, "bytesTotal": 1_000, "complete": false,
            "recentRead": ["agent": "Codex", "title": "private prompt"],
            "oldestLogAt": "2025-01-01T00:00:00Z", "readBackTo": "2025-01-02T00:00:00.000Z"
        ])
        scan.indexing(update)
        let state = scan.snapshot()
        #expect(state.phase == .indexing)
        #expect(state.fraction == 0.25)
        #expect(state.pending == 88)
        #expect(state.source(hideNames: false) == "Codex")
        #expect(state.oldestLog == Date(timeIntervalSince1970: 1_735_689_600))
        #expect(state.recentLog == Date(timeIntervalSince1970: 1_735_776_000))
        scan.indexing(.init(index: ["pending": 2]))
        #expect(scan.snapshot().fraction == nil)
        #expect(scan.snapshot().recentLog == nil)
    }
}

extension HUDReadProgressTests {
    @Test func displayedSpeedAndETAHaveTheSamePassBoundary() throws {
        let read = HUDReadProgress()
        read.indexing(.init(index: ["bytesDone": 6_000_000_000, "bytesTotal": 12_000_000_000]))
        let date = read.snapshot().phaseStarted.addingTimeInterval(4)
        #expect(read.snapshot().bytesPerSecond(at: date) == nil)
        read.indexing(.init(index: ["bytesDone": 6_100_000_000, "bytesTotal": 12_000_000_000]))
        let pass = read.snapshot()
        #expect(pass.bytesLeft == 5_900_000_000)
        #expect(pass.bytesPerSecond(at: date) == 25_000_000)
        #expect(pass.remaining(at: date) == 236)
        #expect(HUDReadProgress.Snapshot.rateLabel(25_000_000) == "25.0 MB/s")
        read.indexing(.init(index: ["bytesDone": 12_000_000_000, "bytesTotal": 12_000_000_000]))
        #expect(read.snapshot().bytesLeft == nil && read.snapshot().bytesPerSecond(at: date) == nil)
        read.indexing(.init(index: ["bytesDone": 200, "bytesTotal": 300]))
        #expect(read.snapshot().bytesPerSecond(at: date) == nil)
        read.organizing()
        #expect(read.snapshot().bytesLeft == nil)
    }

    @MainActor @Test func captureImportCard() throws {
        guard let path = ProcessInfo.processInfo.environment["LENS_IMPORT_CAPTURE"] else { return }
        let now = Date()
        var snapshot = HUDReadProgress.Snapshot(phase: .checking, files: 1452, pending: 880,
                     bytesDone: 3_401_123_000, bytesTotal: 18_700_456_700, client: "Codex",
                     project: "北境工作室 · 延伸屏幕 · Atlas Dashboard", recentLog: now)
        snapshot.phaseStarted = now.addingTimeInterval(-31)
        for width in [156, 176, 220] {
            for dark in [true, false] {
                let view = HUDImportSummary(scan: snapshot, now: now, start: snapshot.phaseStarted, hideNames: false)
                    .frame(width: CGFloat(width)).padding(10)
                let data = try #require(MenuBarDiagnostics.capture(view, scheme: dark ? .dark : .light))
                try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("import-\(width)-\(dark).png"))
            }
        }
    }
}
