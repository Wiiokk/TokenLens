import Foundation
import Testing
@testable import TokenLens

struct QuotaReplenishmentTests {
    let base = Date(timeIntervalSince1970: 1_800_000_000)

    func point(_ offset: Double, _ used: Double, _ reset: Double? = 300, direct: Bool = false,
               root: String = "fixture", account: String? = "account", pool: String? = "codex",
               window: String = "primary", minutes: Int = 300) -> QuotaReading {
        QuotaReading(source: root, account: account, window: window, minutes: minutes,
                     date: base.addingTimeInterval(offset), used: used,
                     reset: reset.map { base.addingTimeInterval($0) }, poolID: pool, direct: direct)
    }

    func ledger(_ points: [QuotaReading], from: Double = 0, to: Double = 40_000) -> QuotaReplenishment {
        QuotaReplenishment(history: points, interval: DateInterval(start: base.addingTimeInterval(from), end: base.addingTimeInterval(to)))
    }

    @Test func countsUsageAcrossMultipleRecoveriesWithoutAssumingCardRedemptions() {
        let report = ledger([point(0, 5), point(20, 90), point(21, 10, direct: true),
                             point(40, 60), point(45, 0), point(52, 0), point(80, 30)])
        #expect(report.consumed == 165 && report.restored == 140 && report.hasCoverage)
        #expect(report.events.map(\.kind) == [.inCycleRecovery, .inCycleRecovery])
        #expect(report.events.map(\.evidence) == [.direct, .corroborated])
        #expect(report.events[1].date == base.addingTimeInterval(45))
        #expect(report.events[1].observedAt == base.addingTimeInterval(52))
    }

    @Test func ignoresOnePointJitterSingleLowAndReplayedPreRecoveryHigh() {
        let points = [point(0, 60), point(2, 59), point(7, 59), point(9, 60),
                      point(10, 45), point(11, 60), point(15, 10, direct: true),
                      point(17, 60), point(19, 10), point(29, 12)]
        let report = ledger(points)
        #expect(report.events.count == 1 && report.restored == 50 && report.consumed == 2)
        #expect(ledger(points + points.reversed()).events == report.events)
    }

    @Test func differentiatesPassedDeadlineFromEarlyReplacementAndNoResetEvidence() {
        let report = ledger([point(0, 50), point(50, 15, 600, direct: true), point(65, 55),
                             point(75, 25, 600), point(610, 4, 18_600)])
        #expect(report.events.map(\.kind) == [.earlyReset, .cycleReset])
        #expect(report.events.map(\.points) == [35, 21])
        #expect(report.events[1].date == base.addingTimeInterval(600))
        #expect(report.consumed == 14 && report.restored == 56)
        #expect(ledger([point(0, 52), point(40, 52, 500)]).events.isEmpty)
        #expect(ledger([point(0, 52, nil), point(40, 3, nil, direct: true)]).events.isEmpty)
        #expect(ledger([point(0, 52), point(19_000, 3, 37_000, direct: true)]).events.isEmpty)
    }

    @Test func attributesFirstUseAfterVerifiedResetOnlyInsideItsKnownCycle() {
        let rows = [point(290, 90, 300, direct: true), point(310, 6, 18_300, direct: true)]
        let report = ledger(rows, from: 300)
        #expect(report.events.map(\.kind) == [.cycleReset])
        #expect(report.consumed == 6 && report.restored == 84)
        let partial = ledger(rows, from: 301)
        #expect(partial.events.isEmpty && partial.consumed == 0 && !partial.hasCoverage)

        let uncertain = ledger([point(290, 90, 300), point(310, 6, 18_100)])
        #expect(uncertain.events.map(\.kind) == [.cycleReset])
        #expect(uncertain.consumed == 0 && uncertain.restored == 84)
        let delayedStart = ledger([point(290, 90, 300), point(310, 6, 18_305)], from: 305)
        #expect(delayedStart.events.isEmpty && delayedStart.consumed == 6 && delayedStart.hasCoverage)
    }

    @Test func weeklyDeadlineJitterStaysAnchoredToDirectMeasurementAfterConsecutiveLogUpdates() {
        let report = ledger([point(0, 10, 20_000, direct: true, minutes: 10_080),
                             point(10, 20, 20_020, minutes: 10_080),
                             point(20, 25, 19_980, minutes: 10_080),
                             point(30, 15, 20_032, minutes: 10_080),
                             point(40, 15, 19_968, minutes: 10_080)])
        #expect(report.consumed == 15 && report.restored == 10)
        #expect(report.events.map(\.kind) == [.inCycleRecovery])
        #expect(report.events.map(\.evidence) == [.corroborated])
    }

    @Test func repeatedEarlyRechargesRetireEverySupersededDeadline() {
        let old = point(0, 80, 300, direct: true), first = point(10, 30, 600, direct: true)
        let next = point(20, 50, 600), second = point(30, 10, 800, direct: true)
        let echoes = [point(40, 80, 300), point(42, 50, 600)]
        let result = ledger([old, first, next, second] + echoes + [point(50, 14, 800)])
        #expect(result.events.map(\.kind) == [.earlyReset, .earlyReset])
        #expect(result.consumed == 24 && result.restored == 90)
    }

    @Test func directRecoveryWithoutDeadlinePrecedesFirstRequestOfTheNextWindow() {
        let before = point(0, 97, 300, direct: true)
        let empty = point(10, 0, nil, direct: true)
        let restarted = point(22, 1, 18_020)
        let rows = [before, point(8, 0, nil), empty, point(15, 0, nil, direct: true),
                    point(16, 90, nil), point(17, 97, 300), restarted, point(40, 2, 18_020)]
        let result = ledger(rows)
        #expect(result.events.map(\.kind) == [.observedRecovery])
        #expect(result.events.first?.evidence == .direct)
        #expect(result.restored == 97 && result.consumed == 2)
        #expect(ledger([before, empty]).events.first?.kind == .observedRecovery)
        let partialRange = ledger(rows, from: 20)
        #expect(partialRange.events.isEmpty && partialRange.consumed == 2)
        #expect(ledger(rows, from: 21).consumed == 1)
    }

    @Test func partiallyRecoveredDirectBalanceCountsOnlyTheObservedChange() {
        let result = ledger([point(0, 97, 300), point(10, 80, nil, direct: true), point(30, 83, 18_025)])
        #expect(result.events.map(\.kind) == [.observedRecovery])
        #expect(result.restored == 17 && result.consumed == 3)
        #expect(ledger([point(0, 97, nil, direct: true), point(10, 0, nil, direct: true)]).events.isEmpty)
        #expect(ledger([point(0, 97), point(10, 0, nil), point(20, 0, nil)]).events.isEmpty)
        #expect(ledger([point(0, 97, 5, direct: true), point(10, 0, nil, direct: true)]).events.isEmpty)
    }

    @Test func directConflictSurvivesJournalReplayAndSuppressesCoincidentLog() throws {
        let root = "/scope"
        func sample(_ offset: Double, _ used: Double) throws -> CodexAccountLimits {
            try CodexAccountLimits.decode(["accountId": "test", "rateLimits": [
                "limitId": "codex", "primary": ["usedPercent": used, "windowDurationMins": 300,
                    "resetsAt": base.addingTimeInterval(300).timeIntervalSince1970]]],
                root: root, at: base.addingTimeInterval(offset))
        }
        let old = try sample(0, 15), a = try sample(10, 70), b = try sample(10, 5), later = try sample(20, 18)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        for (index, sequence) in [[old, a, b, a, later], [b, later, a, old, b]].enumerated() {
            let journal = CodexQuotaJournal(directory: directory.appending(path: String(index)))
            for item in sequence { _ = try journal.append(item) }
            let restored = try journal.read(root)
            #expect(restored.count == 4)
            var log = CodexQuotaLog(root: root)
            log.add(try #require(try sample(10, 99).buckets.first?.snapshot))
            let rows = log.history(direct: restored)
            #expect(rows.map(\.used) == [15, 5, 70, 18])
            let data = QuotaHistoryData.build(readings: rows, events: [UsageEvent](),
                interval: DateInterval(start: base, duration: 100), vendor: .openai)
            let changes = try #require(data.series[rows[0].scope]?[rows[0].windowKey]?.replenishment)
            #expect(changes.breaks.contains(a.observedAt))
            #expect(changes.events.isEmpty && !changes.hasCoverage && changes.consumed == 0)
        }
    }

    @Test func scopesGapsAndConflictingReadingsCannotGenerateSpendOrCards() {
        let p = point(0, 60)
        #expect(!ledger([p]).hasCoverage)
        for other in [point(10, 81, account: nil), point(10, 81, root: "other"),
                      point(10, 81, account: "other"), point(10, 81, pool: "review"),
                      point(10, 81, window: "secondary"), point(10, 81, minutes: 10_080)] {
            #expect(!ledger([p, other]).hasCoverage)
        }
        #expect(!ledger([point(0, 40, account: nil), point(20, 70, account: nil)]).hasCoverage)
        let conflict = [p, point(10, 70), point(10, 15), point(20, 71)]
        #expect(!ledger(conflict).hasCoverage && ledger(conflict).events.isEmpty)
        #expect(ledger(conflict + [point(10, 70, direct: true)]).consumed == 11)
        #expect(ledger([point(0, 12), point(25, 20), point(40, 25)], from: 12).consumed == 5)
        #expect(ledger([point(0, 80), point(25, 5, direct: true)], from: 12).events.isEmpty)
    }
}
