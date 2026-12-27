import Foundation
import Testing
@testable import TokenLens

struct AppDiagnosticsTests {
    @Test func weeklyReasonDoesNotDependOnTranslatedOrRotatingText() {
        var value = CodexQuotaForecast.empty
        func reason(syncing: Bool = false, computing: Bool = false) -> AppDiagnostics.WeeklyState {
            .reason(value, at: .now, computing: computing, syncing: syncing)
        }
        #expect(reason(computing: true) == .calculating)
        value.waitingReason = .awaitingConfirmedWork
        #expect(reason() == .unconfirmed)
        value.waitingReason = .unmatchedWork
        #expect(reason() == .unmatched)
        value.atMeasurement = true
        #expect(reason() == .measured)
        #expect(reason(syncing: true) == .syncing)
        value.unattributedUsage = 1.2
        #expect(reason() == .unaccounted)
        #expect(AppDiagnostics.WeeklyState(rawValue: "sensitive info") == nil)
    }

    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "tokenlens-diagnostic-tests-\(UUID())")
    }

    @Test func recordsChangedTenthsAndSourcesWithoutWritingPrivateFields() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = AppDiagnostics(directory: dir)
        let time = Date.now, reset = time.addingTimeInterval(3600)
        let sample = CodexQuota(observedAt: time, planType: "private-plan", windows: [
            .init(id: "primary", usedPercent: 10, minutes: 10080, resetsAt: reset)
        ], accountKey: "private-account")
        log.sample(sample, direct: false)
        log.sample(sample, direct: true)
        for d in 0..<40 {
            log.weekly(measured: 90, estimate: 89.91, state: "estimated", direct: false,
                       observed: time.addingTimeInterval(Double(d)), reset: reset)
        }
        log.weekly(measured: 90, estimate: 89.8, state: "estimated", direct: false, observed: time, reset: reset)
        log.weekly(measured: 90, estimate: nil, state: "private-prompt", direct: false, observed: time, reset: reset, surface: "private-path")
        log.accountRead(automatic: true, error: NSError(domain: "private-error", code: 5))
        let file = try await log.fileForViewing()
        let contents = try String(contentsOf: file, encoding: .utf8)
        #expect(contents.split(separator: "\n").count == 6)
        #expect(contents.contains("estimate=89.9 state=estimated"))
        #expect(contents.contains("estimate=89.8 state=estimated"))
        #expect(contents.contains("state=unknown") && contents.contains("result=unavailable"))
        #expect(contents.contains("source=account") && contents.contains("source=session"))
        #expect(!contents.contains("private-"))
        #expect((try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    @Test func boostLogsHundredthsInBothDirectionsAndStopsAtDisplayedPrecision() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = AppDiagnostics(directory: dir)
        for amount in [89.92, 89.91, 89.911, 89.93] {
            log.weekly(measured: 90, estimate: amount, state: "estimated", direct: true,
                       observed: .now, reset: nil, boost: true)
        }
        log.weekly(measured: 90, estimate: 89.93, state: "last_estimate", direct: true, observed: .now, reset: nil,
                   boost: true, estimateDigits: 1)
        log.weekly(measured: 90, estimate: 89.93, state: "estimated", direct: true, observed: .now, reset: nil)
        let url = try await log.fileForViewing()
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 5)
        let amounts = lines.compactMap { $0.split(separator: " ").first { $0.hasPrefix("estimate=") } }
        #expect(amounts == ["estimate=89.92", "estimate=89.91", "estimate=89.93", "estimate=89.9", "estimate=89.9"])
        #expect(lines.first?.contains("mode=boost measured=90.0") == true)
        #expect(lines.dropLast().last?.contains("mode=boost measured=90.0 estimate=89.9 state=last_estimate") == true)
        #expect(lines.last?.contains("mode=standard") == true)
    }

    @Test func concurrentWritersRotateWithinTheSameBudget() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = AppDiagnostics(directory: dir, byteLimit: 500)
        let b = AppDiagnostics(directory: dir, byteLimit: 500)
        for i in 0..<150 { (i.isMultiple(of: 2) ? a : b).accountRead(automatic: false, buckets: i) }
        _ = try await a.fileForViewing()
        _ = try await b.fileForViewing()
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "log" }
        #expect(Set(files.map(\.lastPathComponent)) == ["TokenLens.log", "TokenLens.1.log", "TokenLens.2.log"])
        for file in files {
            let bytes = try Data(contentsOf: file)
            #expect(bytes.count <= 500 && bytes.last == 10)
            for line in String(decoding: bytes, as: UTF8.self).split(separator: "\n") {
                #expect(line.contains(" account.read trigger=manual result=ok buckets="))
            }
        }
    }
}
