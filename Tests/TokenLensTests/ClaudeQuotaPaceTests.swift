import Foundation
import Testing
@testable import TokenLens

struct ClaudeQuotaPaceTests {
    private let origin = Date(timeIntervalSince1970: 1_800_000_000)

    private func reading(_ seconds: Int, _ used: Double, cli: Bool = true,
                         account: String? = "a", weekly: Bool = true,
                         reset: Double? = 3600) -> QuotaReading {
        QuotaReading(source: cli ? "Claude Code CLI" : "claude.ai", account: account,
                     window: weekly ? "seven_day" : "five_hour", minutes: weekly ? 10_080 : 300,
                     date: origin.addingTimeInterval(Double(seconds)), used: used,
                     reset: reset.map { origin.addingTimeInterval($0) })
    }

    @Test func needsRecentRiseAndEnoughCoverage() throws {
        let seed = reading(0, 30)
        #expect(ClaudeQuotaPace.fit(current: seed, history: []) == nil)
        let rising = reading(60, 31)
        let early = try #require(ClaudeQuotaPace.fit(current: rising, history: [seed]))
        #expect(early.comparison == nil)
        #expect(early.scenario(at: rising.date) == nil)
        #expect(ClaudeQuotaPace.fit(current: reading(120, 31), history: [seed, rising]) == nil)
        #expect(ClaudeQuotaPace.fit(current: reading(120, 32), history: [seed]) == nil)
    }

    @Test func accountSourceWindowAndResetStaySeparate() {
        let current = reading(60, 20)
        let others = [reading(0, 19, cli: false), reading(0, 19, account: "b"),
                      reading(0, 19, weekly: false), reading(0, 19, reset: 4_000),
                      reading(0, 19, reset: nil)]
        for other in others {
            #expect(ClaudeQuotaPace.fit(current: current, history: [other]) == nil)
        }
        #expect(ClaudeQuotaPace.fit(current: reading(60, 20, account: nil), history: [reading(0, 19, account: nil)]) == nil)
        #expect(ClaudeQuotaPace.fit(current: reading(60, 20, reset: nil), history: [reading(0, 19, reset: nil)]) == nil)
    }

    @Test func promptBecomesMeasuredComparisonAndExpiresWithoutMorePolls() throws {
        let rows = (0...20).map { reading($0 * 30, 40 + Double($0), weekly: false) }
        let current = try #require(rows.last)
        let pace = try #require(ClaudeQuotaPace.fit(current: current, history: Array(rows.dropLast())))
        let comparison = try #require(pace.comparison)
        #expect(comparison.previous == 10)
        #expect(comparison.recent == 10)
        #expect(pace.scenario(at: current.date) == .until(current.date.addingTimeInterval(1200)))
        #expect(pace.scenario(at: pace.expires) == nil)
        #expect(ClaudeQuotaPace.fit(current: reading(630, 12, weekly: false), history: rows) == nil)
        #expect(ClaudeQuotaPace.fit(current: reading(630, 61, weekly: false, reset: 7200), history: rows) == nil)
    }

    @Test func websitePollingCanCompareButCannotKeepIdleForecastAlive() throws {
        let rows = (0...10).map { reading($0 * 180, 40 + Double($0), cli: false) }
        let current = try #require(rows.last)
        let pace = try #require(ClaudeQuotaPace.fit(current: current, history: Array(rows.dropLast())))
        #expect(pace.scenario(at: current.date) == .throughReset(40))
        #expect(pace.scenario(at: current.date.addingTimeInterval(241)) == .throughReset(40))
        #expect(pace.scenario(at: current.date.addingTimeInterval(300)) == nil)
        let manual = try #require(ClaudeQuotaPace.fit(current: reading(1830, 50, cli: false), history: rows))
        #expect(manual.expires == pace.expires)
        #expect(ClaudeQuotaPace.fit(current: reading(1980, 50, cli: false), history: rows) == nil)
        #expect(ClaudeQuotaPace.fit(current: reading(2101, 51, cli: false), history: rows) == nil)
    }

    @Test func modelWeeksUseTheirOwnBalancesCyclesAndActivity() throws {
        let opusReset = origin.addingTimeInterval(3600)
        let sonnetReset = origin.addingTimeInterval(7200)
        func snapshot(_ step: Int) -> [QuotaReading] {
            let usage = OfficialUsage(
                sevenDay: .init(percent: 85, resetsAt: opusReset),
                sevenDayOpus: .init(percent: 40 + Double(step), resetsAt: opusReset),
                sevenDaySonnet: .init(percent: 20 + Double(step * 2), resetsAt: sonnetReset),
                fetchedAt: origin.addingTimeInterval(Double(step * 180)))
            return WebQuotaHistory.readings(usage, account: "a")
        }
        let history = (0..<10).flatMap(snapshot)
        let current = snapshot(10)
        let opus = try #require(current.first { $0.window == "seven_day_opus" })
        let sonnet = try #require(current.first { $0.window == "seven_day_sonnet" })
        let account = try #require(current.first { $0.window == "seven_day" })
        #expect(ClaudeQuotaPace.fit(current: account, history: history) == nil)
        #expect(ClaudeQuotaPace.fit(current: opus, history: history)?.comparison?.recent == 5)
        #expect(ClaudeQuotaPace.fit(current: sonnet, history: history)?.comparison?.recent == 10)
        #expect(ClaudeQuotaPace.fit(current: opus, history: history.filter { $0.window != opus.window }) == nil)
        let unverified = OfficialUsage(sevenDayOpus: .init(percent: 52, resetsAt: nil), fetchedAt: opus.date)
        let unverifiedRow = try #require(WebQuotaHistory.readings(unverified, account: "a").first)
        #expect(ClaudeQuotaPace.fit(current: unverifiedRow, history: history) == nil)
    }
}
