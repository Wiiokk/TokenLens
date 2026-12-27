import Foundation
import Testing
@testable import TokenLens

struct ExtraQuotaTests {
    private let now = Date(timeIntervalSince1970: 1_810_000_000)

    private func sample(account: String = "extra", seconds: Double = 0, used: Double = 40,
                        reset: Double? = 3600, week: Double? = nil) throws -> ExtraQuotaReading {
        let quota = ClaudeCodeQuota(observed: now.addingTimeInterval(seconds),
                                    fiveHour: .init(used: used, reset: reset.map(now.addingTimeInterval)),
                                    sevenDay: week.map { .init(used: $0, reset: now.addingTimeInterval(7 * 86400)) },
                                    account: account)
        return try #require(ExtraQuotaReading(quota))
    }

    @Test func rejectsUnknownIdentityAndExcludesChatOnlyPools() throws {
        let bucket = ["primary": ["usedPercent": 99, "windowDurationMins": 300]]
        let response = try CodexAccountLimits.decode([
            "accountId": "client-account",
            "rateLimitsByLimitId": ["chatgpt": bucket, "shared": bucket]
        ], root: "/fixture", at: now)
        let sample = try #require(ExtraQuotaReading(response))
        #expect(sample.meters.map(\.pool) == ["shared"])
        #expect(sample.account == LedgerIndex.key("client-account"))
        #expect(sample.bottleneck(at: now) == nil)
        let unknown = try CodexAccountLimits.decode(["rateLimits": bucket], root: "/fixture", at: now)
        #expect(ExtraQuotaReading(unknown) == nil)
        #expect(ExtraQuotaReading(ClaudeCodeQuota(observed: now, fiveHour: nil, sevenDay: nil, account: nil)) == nil)
    }

    @Test func suggestsOnlyDistinctFreshAccountsWithRoomInEveryWindow() throws {
        let current = try sample(account: "current", used: 91)
        #expect(try sample().betterAlternative(to: current, at: now))
        #expect(try !sample(week: 99).betterAlternative(to: current, at: now))
        #expect(try !sample(account: "current").betterAlternative(to: current, at: now))
        #expect(try !sample(reset: nil).betterAlternative(to: current, at: now))
        #expect(try !sample(reset: -1).betterAlternative(to: current, at: now))
        #expect(try !sample(seconds: -900).betterAlternative(to: current, at: now))
        #expect(try !sample(seconds: 30).betterAlternative(to: current, at: now))
        #expect(try !sample().betterAlternative(to: current, at: now.addingTimeInterval(900)))
    }

    @Test func recalibratesOnlyAcrossDistinctObservationsInOneCycle() throws {
        var history = ExtraQuotaHistory()
        let initial = try sample(seconds: -600, used: 20)
        let final = try sample(used: 24)
        let meter = try #require(final.meters.first)
        history.record(initial)
        history.record(initial)
        history.record(try sample(seconds: -300, used: 22))
        #expect(history.hourlySpend(for: meter) == nil)
        history.record(final)
        history.record(initial)
        #expect(history.samples.count == 3)
        #expect(history.hourlySpend(for: meter) == 24)
        history.record(try sample(seconds: 300, used: 10))
        #expect(history.series(for: meter).count == 1)
        history.record(try sample(seconds: 600, used: 15, reset: 4500))
        let nextCycle = try #require(history.samples.last?.meters.first)
        #expect(history.series(for: nextCycle).count == 1)
        history.record(try sample(account: "another", seconds: 800))
        #expect(history.samples.count == 1)
    }

    @Test func boundedHistoryAndNoPredictionsAcrossGaps() throws {
        var history = ExtraQuotaHistory()
        for index in 0..<150 {
            history.record(try sample(seconds: Double(index - 150) * 15, used: Double(index) / 2))
        }
        #expect(history.samples.count == 96)
        let later = try sample(seconds: 2000, used: 80)
        history.record(later)
        let meter = try #require(later.meters.first)
        #expect(history.series(for: meter).count == 1)
        #expect(history.hourlySpend(for: meter) == nil)
    }

    @MainActor @Test func registrationIsLocalAndRemovingForgetsOnlyItsHistory() throws {
        let suite = "test.extraquota." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let home = ExtraQuotaHome(id: UUID(), kind: .codex, root: "/fixture")
        let monitor = ExtraQuotaMonitor(defaults: defaults)
        #expect(monitor.add(home))
        #expect(!monitor.add(.init(id: UUID(), kind: .codex, root: home.root)))
        #expect(ExtraQuotaMonitor(defaults: defaults).homes == [home])
        defaults.set(Data([1]), forKey: home.historyKey)
        defaults.set("preserved", forKey: "current")
        monitor.remove(home)
        #expect(ExtraQuotaMonitor(defaults: defaults).homes.isEmpty)
        #expect(defaults.data(forKey: home.historyKey) == nil)
        #expect(defaults.string(forKey: "current") == "preserved")
    }

    @Test func mockClientReceivesOnlyTheSelectedHome() throws {
        // This local protocol fixture never launches a real client or reads a profile.
        let fixture = #"""
        test "$CODEX_HOME" = "/synthetic/profile name" || exit 5
        test -z "$OPENAI_API_KEY$CODEX_API_KEY" || exit 6
        read -r first
        echo '{"id":0,"result":{}}'
        read -r second
        read -r third
        echo '{"id":1,"result":{"accountId":"mock","rateLimitsByLimitId":{}}}'
        """#
        let response = try CodexAccountLimits.request(binary: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", fixture], root: "/synthetic/profile name", isolated: true)
        #expect(response["accountId"] as? String == "mock")
    }
}
