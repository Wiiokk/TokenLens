import Foundation
import Testing
@testable import TokenLens

struct WeeklyResetContinuityTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let old = 554_000.0
    private let new = 604_800.0

    private func sample(_ seconds: Double, _ used: Double, _ deadline: Double, key: String = "private-account") -> CodexQuota {
        .init(observedAt: start.addingTimeInterval(seconds), planType: nil, windows: [
            .init(id: "primary", usedPercent: used, minutes: 10_080, resetsAt: start.addingTimeInterval(deadline))
        ], accountKey: key)
    }

    private func direct(_ quota: CodexQuota) -> CodexAccountLimits {
        .init(root: "private-path", observedAt: quota.observedAt, accountKey: quota.accountKey,
              buckets: [.init(id: "codex", label: "Codex", snapshot: quota, direct: true)])
    }

    @Test func lateWritersCannotRollBackTheWeekOrEraseItsFirstSamples() throws {
        let before = sample(-50, 66, old), fresh = sample(0.338, 0, new - 4)
        let account = direct(sample(2, 0, new))
        let current = sample(10, 0, new + 1), late = sample(24, 66, old)
        let interval = DateInterval(start: start.addingTimeInterval(-120), end: start.addingTimeInterval(300))
        for samples in [[before, fresh, current, late], [late, current, fresh, before]] {
            var log = CodexQuotaLog(root: account.root)
            for quota in samples { log.add(quota) }
            #expect(log.reports(direct: nil).first?.snapshot == current)
            #expect(log.reports(direct: account).first?.snapshot == current)
            let rows = log.history(direct: [account])
            #expect(rows.count == 5)
            let series = QuotaSeries(rows, interval: interval)
            #expect(series.points.count == 4 && series.points.last?.used == 0)
            let changes = try #require(series.replenishment)
            #expect(changes.consumed == 0 && changes.restored == 66)
            #expect(changes.events.map(\.kind) == [.earlyReset])
            #expect(changes.events.first?.evidence == .direct)
            #expect(changes.events.first?.date == fresh.observedAt)
            #expect(changes.events.first?.observedAt == account.observedAt)
            let latest = sample(80, 1, new)
            let forecast = CodexQuotaForecast.build(report: .init(id: "codex", label: "Codex", snapshot: latest),
                window: latest.windows[0], root: account.root, readings: rows,
                at: latest.observedAt, accountSnapshot: account.buckets.first?.snapshot)
            #expect(forecast.trace.map(\.used) == [0, 0, 1])
        }
        var log = CodexQuotaLog(root: account.root)
        log.add(late)
        #expect(log.reports(direct: account).first?.direct == true)
        let corrected = direct(sample(25, 65, old))
        #expect(log.reports(direct: corrected).first?.snapshot == corrected.buckets[0].snapshot)
        #expect(!late.isOlderWeek(than: sample(2, 0, new, key: "another")))
    }

    @Test func confirmedEarlyResetIsLoggedOnceWithoutPrivateFieldsOrAssumingACard() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let diagnostics = AppDiagnostics(directory: directory)
        let account = direct(sample(2, 0, new))
        var log = CodexQuotaLog(root: account.root)
        log.add(sample(-50, 66, old))
        log.add(sample(0.338, 0, new - 4))
        log.add(sample(24, 66, old))
        let rows = log.history(direct: [account])
        for _ in 0..<5 { diagnostics.confirmedWeeklyReset(in: rows, account: account) }
        let url = try await diagnostics.fileForViewing()
        let relaunched = AppDiagnostics(directory: directory)
        relaunched.confirmedWeeklyReset(in: rows, account: account)
        _ = try await relaunched.fileForViewing()
        let output = try String(contentsOf: url, encoding: .utf8)
        #expect(output.split(separator: "\n").count == 1)
        #expect(output.contains("weekly.reset kind=early evidence=account before=34.0 after=100.0 restored_points=66.0"))
        #expect(!output.contains("private-") && !output.contains("card"))
    }
}
