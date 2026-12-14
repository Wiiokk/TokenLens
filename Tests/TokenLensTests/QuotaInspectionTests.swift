import Foundation
import Testing
@testable import TokenLens

struct QuotaInspectionTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func reading(_ offset: Int, used: Double, reset: Int = 12_000) -> QuotaReading {
        QuotaReading(source: "/fixture", account: "a", window: "primary", minutes: 300,
                     date: start.addingTimeInterval(Double(offset)), used: used, reset: start.addingTimeInterval(Double(reset)))
    }

    @Test func inspectorPreservesResetsAndGapsAndNavigatesFullResolution() {
        let interval = DateInterval(start: start, duration: 30_000)
        let rows = [reading(0, used: 22), reading(10, used: 24), reading(20, used: 24),
                    reading(30, used: 2, reset: 18_000), reading(4_200, used: 5, reset: 18_000),
                    reading(4_210, used: 3, reset: 18_000)]
        let series = QuotaSeries(rows.reversed(), interval: interval)
        #expect(series.trace.map(\.run) == [0, 0, 0, 1, 2, 3])
        #expect(series.nearest(to: nil) == rows.last)
        #expect(series.nearest(to: start.addingTimeInterval(15)) == rows[1])
        #expect(series.adjacent(to: start, forward: false) == rows.first)
        #expect(series.adjacent(to: nil, forward: false) == rows[4])
        #expect(series.adjacent(to: rows.last?.date, forward: true) == rows.last)
        let empty = QuotaSeries([], interval: interval)
        #expect(empty.adjacent(to: start, forward: true) == nil)
        let many = (0..<8000).map { reading($0, used: $0 == 4_010 ? 99 : 12) }
        let dense = QuotaSeries(many, interval: interval)
        #expect(dense.trace.count <= 1600 && dense.trace.contains { $0.reading.used == 99 })
        #expect(dense.adjacent(to: many[4000].date, forward: true) == many[4001])
    }

    @Test func activityUsesHourBucketsInTheDayViewAndExcludesTheEndBoundary() throws {
        let hour = try #require(Calendar.current.dateInterval(of: .hour, for: start)?.start)
        let interval = DateInterval(start: hour.addingTimeInterval(60), duration: 3_630)
        let offsets: [Double] = [0, 60, 3599, 3600, 3690]
        let rows = offsets.map { UsageTests().event(at: hour.addingTimeInterval($0)) }
        let hourly = QuotaHistoryData.build(readings: [], events: rows, interval: interval, vendor: .openai, hourly: true)
        #expect(hourly.activity.map(\.date) == [hour, hour.addingTimeInterval(3600)])
        #expect(hourly.activity.map(\.requests) == [2, 1])
        let daily = QuotaHistoryData.build(readings: [], events: rows, interval: interval, vendor: .openai)
        #expect(daily.activity.reduce(0) { $0 + $1.requests } == 3)
        #expect(daily.activity.allSatisfy { $0.date == Calendar.current.startOfDay(for: $0.date) })
    }

    @Test func concurrentResetSecondsShareOneMarkerWithoutDriftingTogether() {
        let rows = [12_000, 12_001, 12_002, 12_004].enumerated().map { index, reset in
            var sample = reading(index, used: Double(index), reset: reset)
            sample.poolID = "codex"
            return sample
        }
        let series = QuotaSeries(rows, interval: DateInterval(start: start, duration: 20_000))
        #expect(series.trace.map(\.run) == [0, 0, 0, 1])
        #expect(series.resets == [start.addingTimeInterval(12_000), start.addingTimeInterval(12_004)])
    }

    @Test func windowHistoryKeepsEvidenceBeforeTheRangeOutOfTheGraphAndCounts() throws {
        let interval = DateInterval(start: start, duration: 120)
        func sample(_ offset: Int, _ used: Double, reset: Int, account: String = "a", window: String = "primary") -> QuotaReading {
            QuotaReading(source: "/fixture", account: account, window: window, minutes: 300,
                         date: start.addingTimeInterval(Double(offset)), used: used,
                         reset: start.addingTimeInterval(Double(reset)), poolID: "codex", direct: true)
        }
        let old = sample(-10, 70, reset: 20)
        let rows = [old, sample(30, 5, reset: 170), sample(40, 10, reset: 170),
                    sample(50, 3, reset: 170), sample(55, 4, reset: 170), sample(120, 100, reset: 170),
                    sample(-5, 98, reset: 24, account: "old-account"), sample(-5, 95, reset: 15, window: "old-window")]
        let data = QuotaHistoryData.build(readings: rows, events: [], interval: interval, vendor: .openai)
        #expect(data.readings.map(\.used) == [5, 10, 3, 4])
        #expect(Array(data.series.keys) == [old.scope])
        #expect(data.series[old.scope]?.count == 1)
        let series = try #require(data.series[old.scope]?[old.windowKey])
        #expect(series.points == data.readings)
        #expect(series.trace.map(\.run) == [0, 0, 1, 1])
        let changes = try #require(series.replenishment)
        #expect(changes.hasCoverage)
        #expect(changes.events.map(\.kind) == [.cycleReset, .inCycleRecovery])
        #expect(changes.events.map(\.date) == [start.addingTimeInterval(20), start.addingTimeInterval(50)])
        #expect(changes.events.first?.previousDate == old.date)
        #expect(series.replenishmentObservations == Set([start.addingTimeInterval(30), start.addingTimeInterval(50)]))
        let conflict = QuotaSeries([sample(0, 30, reset: 110), sample(10, 31, reset: 110),
                                    sample(10, 90, reset: 110), sample(20, 33, reset: 110)], interval: interval)
        #expect(conflict.trace.map(\.run) == [0, 1, 2, 3])
    }

    @Test func timelineUpgradesAnInferredCardMarkWithoutDuplicatingItOrLabelingOtherPools() throws {
        func at(_ offset: Int) -> Date { start.addingTimeInterval(Double(offset)) }
        let interval = DateInterval(start: start, end: at(2400))
        func sample(_ time: Int, used: Int, status: String?) throws -> CodexAccountLimits {
            let card = status.map {
                [["id": "card", "status": $0, "resetType": "codexRateLimits",
                  "grantedAt": at(-100).timeIntervalSince1970, "expiresAt": NSNull()] as [String: Any]]
            } ?? []
            let window: [String: Any] = ["usedPercent": used, "windowDurationMins": 10080, "resetsAt": at(604800).timeIntervalSince1970]
            return try CodexAccountLimits.decode(["accountId": "a", "rateLimitsByLimitId": ["codex": ["primary": window]],
                "rateLimitResetCredits": ["availableCount": status == "available" ? 1 : 0, "credits": card] as [String: Any]],
                root: "/test", at: at(time))
        }
        let prior = try sample(10, used: 94, status: "available")
        let after = try sample(110, used: 0, status: nil)
        let later = try sample(2000, used: 1, status: "redeemed")
        let readings = [prior, after].flatMap { entry in
            ["codex", "chatgpt"].flatMap { pool in
                QuotaReading.points(entry.buckets[0].snapshot, root: entry.root, pool: pool, direct: true)
            }
        }
        let scope = readings[0].scope
        var data = QuotaHistoryData.build(readings: readings, events: [], interval: interval, vendor: .openai)
        for (accounts, expected) in [([prior, after], QuotaRecoveryCause.inferred), ([prior, after, later], .official)] {
            data.resetCards = (scope, CodexResetCardHistory(snapshots: accounts, root: prior.root, account: LedgerIndex.key("a"), interval: interval))
            let marks = try #require(WindowRecoveryMarks.index(data)[scope])
            let codex = try #require(marks[readings[0].windowKey])
            #expect(codex.legend == [expected] && codex.cardPoints.count == 1)
            #expect(codex.byObservation[after.observedAt] == expected)
            #expect(marks[readings[1].windowKey]?.legend == [.other])
        }
    }

    @Test func noticesIgnoreOldEpisodesAndRetractedWaitsCanStartAgain() {
        let id = "F01607CD-9388-4095-9F9B-AEFB7907D037"
        var state = ConsentNoticeState(startedAt: start)
        func signal(_ offset: Int) -> AgentSignal {
            let t = start.addingTimeInterval(Double(offset))
            return AgentSignal(client: .codex, session: id, project: "", phase: .waiting, agents: 0, observed: t, since: t)
        }
        #expect(state.update([signal(-35)], enabled: true).new.isEmpty)
        _ = state.update([], enabled: true)
        let wait = signal(1)
        #expect(state.update([wait], enabled: true).new.count == 1)
        #expect(state.update([wait], enabled: true).new.isEmpty)
        #expect(state.update([], enabled: true).removed == [ConsentNoticeState.identifier(wait)])
        #expect(state.update([signal(5)], enabled: true).new.count == 1)
        #expect(state.update([signal(5)], enabled: false).removed.count == 1)
        #expect(wait.destination.codexURL?.absoluteString == "codex://threads/" + id.lowercased())
        #expect(ConsentSession(client: .codex, session: "../" + id).codexURL == nil)
        #expect(ConsentSession(client: .claudeCode, session: id).codexURL == nil)
    }
}
