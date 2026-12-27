import Foundation
import Testing
@testable import TokenLens

struct QuotaPaceBenchmarkTests {
    typealias Benchmark = QuotaPaceBenchmark
    private let today = Date(timeIntervalSince1970: 1_800_057_600)
    private var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(secondsFromGMT: 0)!
        return result
    }

    private func sample(_ date: Date, _ reset: Date?, used: Double = 40, source: String = "root",
                        account: String? = "A", pool: String? = "shared", minutes: Int? = 300) -> QuotaReading {
        QuotaReading(source: source, account: account, window: "primary", minutes: minutes,
                     date: date, used: used, reset: reset, poolID: pool)
    }

    private func previousDays(_ count: Int) -> [QuotaReading] {
        (1...count).flatMap { day -> [QuotaReading] in
            let start = today.addingTimeInterval(Double(-day * 86_400 + 10 * 3600))
            let reset = start.addingTimeInterval(3 * 3600)
            return [sample(start, reset), sample(start.addingTimeInterval(300), reset, used: 44)]
        }
    }

    @Test func verifiedWindowsProvideALinearReferenceWithoutAnIdentity() throws {
        let reset = today.addingTimeInterval(4 * 86_400)
        let row = sample(today, reset, source: "Antigravity CLI", account: nil, pool: nil, minutes: 10_080)
        let target = try #require(Benchmark.target(for: row, now: today))
        #expect(target.days == 0)
        #expect(abs(target.remaining - 4.0 / 7) < 1e-9)
        #expect(Benchmark.target(for: sample(today, nil), now: today) == nil)
        #expect(Benchmark.target(for: sample(today, today), now: today) == nil)
        #expect(Benchmark.target(for: sample(today, reset), now: today) == nil)
        #expect(Benchmark.target(for: sample(today, reset, minutes: nil), now: today) == nil)
        #expect(Benchmark.target(for: row, now: today.addingTimeInterval(-1)) == nil)
        #expect(Benchmark.target(for: row, now: today.addingTimeInterval(3600)) == nil)
    }

    @Test func learnsOnlyFromCompletedDaysAndGraduallyIncreasesWeight() throws {
        let reset = today.addingTimeInterval(13 * 3600)
        let morning = today.addingTimeInterval(9 * 3600)
        let evening = today.addingTimeInterval(12 * 3600)
        let current = sample(morning, reset)
        let key = try #require(Benchmark.Series(current))
        let sparse = Benchmark.Profile.fit(previousDays(3), before: today, calendar: calendar)
        #expect(sparse.isEmpty)
        var prior = 0.8
        for count in [4, 9, 16] {
            let history = previousDays(count) + [current, sample(morning.addingTimeInterval(30), reset, used: 45)]
            let profile = try #require(Benchmark.Profile.fit(history, before: today, calendar: calendar)[key])
            let plan = Benchmark.Schedule(profile: profile, end: reset, calendar: calendar)
            let start = try #require(Benchmark.target(for: current, now: morning, schedule: plan))
            #expect(start.days == count)
            #expect(start.remaining > prior)
            prior = start.remaining
            let finish = try #require(Benchmark.target(for: sample(evening, reset), now: evening, schedule: plan))
            #expect(finish.remaining < 0.2)
        }
    }

    @Test func neverBorrowsAnotherAccountPoolWindowOrReset() throws {
        let reset = today.addingTimeInterval(2 * 3600)
        let history = previousDays(6)
        let key = try #require(Benchmark.Series(history[0]))
        let profile = try #require(Benchmark.Profile.fit(history, before: today, calendar: calendar)[key])
        let plan = Benchmark.Schedule(profile: profile, end: reset, calendar: calendar)
        for row in [sample(today, reset, source: "other"), sample(today, reset, account: nil),
                    sample(today, reset, account: "B"), sample(today, reset, pool: "codex"),
                    sample(today, reset, minutes: 10_080), sample(today, reset.addingTimeInterval(900))] {
            let target = try #require(Benchmark.target(for: row, now: today, schedule: plan))
            #expect(target.days == 0)
        }
    }

    @Test func rejectsCardsSameWindowReboundsConflictsAndObservationGaps() {
        for mode in 0...5 {
            var rows = [QuotaReading]()
            for day in 1...10 {
                let start = today.addingTimeInterval(Double(-day * 86_400))
                let reset = start.addingTimeInterval(7200)
                let next = start.addingTimeInterval(60)
                rows.append(sample(start, reset))
                switch mode {
                case 0: rows.append(sample(next, reset.addingTimeInterval(3600), used: 46))
                case 1:
                    rows.append(sample(next, reset, used: 35))
                    rows.append(sample(next.addingTimeInterval(1), reset))
                case 2:
                    rows.append(sample(next, reset, used: 45))
                    rows.append(sample(next, reset, used: 46))
                case 3: rows.append(sample(start.addingTimeInterval(3600), reset, used: 46))
                case 4: rows.append(sample(next, reset, used: 46, account: "B"))
                default:
                    rows.append(sample(next, reset.addingTimeInterval(3600), used: 1))
                    rows.append(sample(next.addingTimeInterval(60), reset))
                    rows.append(sample(next.addingTimeInterval(90), reset, used: 46))
                }
            }
            #expect(Benchmark.Profile.fit(rows, before: today, calendar: calendar).isEmpty)
        }
    }

    @Test func referenceStaysMonotonicAcrossDaylightSavingAndPartialHours() throws {
        var local = calendar
        local.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let end = try #require(local.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 4, minute: 17)))
        let key = try #require(Benchmark.Series(sample(end, end)))
        let profile = Benchmark.Profile(series: key, days: 12, weekday: Array(repeating: 1, count: 24),
                                        weekend: (0..<24).map { $0 == 1 ? 3 : 1 })
        let plan = Benchmark.Schedule(profile: profile, end: end, calendar: local)
        var previous = 1.01
        for minutes in stride(from: 300, through: 1, by: -1) {
            let date = end.addingTimeInterval(Double(-minutes * 60))
            let target = try #require(Benchmark.target(for: sample(date, end), now: date, schedule: plan))
            #expect(target.days == 12 && target.remaining >= 0 && target.remaining < previous)
            previous = target.remaining
        }
    }
}
