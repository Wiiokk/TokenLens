import Foundation
import Testing
@testable import TokenLens

struct ClaudeCodeQuotaTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let payload = Data(#"{"session_id":"private-session","cwd":"/private/project","rate_limits":{"five_hour":{"used_percentage":0,"resets_at":1800001800},"seven_day":{"used_percentage":62.5,"resets_at":1800259200},"spend_limit":{"used_usd":12345}}}"#.utf8)

    @Test func statusLineKeepsOnlyOfficialActiveWindowsAndScopesTheSnapshot() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "quota.json")
        let observation = try #require(ClaudeCodeQuota.parse(payload, at: now, account: "account-A"))
        #expect(observation.fiveHour?.used == 0 && observation.sevenDay?.used == 62.5)
        #expect(try observation.save(to: file))
        #expect(try !observation.save(to: file))
        #expect(ClaudeCodeQuota.load(file, account: "account-B") == nil)
        #expect(ClaudeCodeQuota.load(file, account: "account-A") == observation)
        let saved = try String(contentsOf: file, encoding: .utf8)
        for secret in ["private-session", "/private/project", "12345"] { #expect(!saved.contains(secret)) }

        let afterReset = try #require(observation.official(at: now.addingTimeInterval(1800)))
        #expect(afterReset.fiveHour == nil && afterReset.sevenDay?.percent == 62.5)
        #expect(observation.official(at: now.addingTimeInterval(3600)) == nil)
        #expect(observation.official(at: now.addingTimeInterval(-1)) == nil)
        let partial = Data(#"{"rate_limits":{"seven_day":{"used_percentage":2}}}"#.utf8)
        let partialUsage = try #require(ClaudeCodeQuota.parse(partial, at: now, account: nil)?.official(at: now))
        #expect(partialUsage.sevenDay?.percent == 2 && partialUsage.sevenDay?.resetsAt == nil && partialUsage.fiveHour == nil)
        for json in [#"{}"#, #"{"rate_limits":{"spend_limit":{"used_percentage":73}}}"#,
                     #"{"rate_limits":{"five_hour":{"used_percentage":false,"resets_at":1800001800}}}"#,
                     #"{"rate_limits":{"seven_day":{"used_percentage":10,"resets_at":1800001800000}}}"#] {
            #expect(ClaudeCodeQuota.parse(Data(json.utf8), at: now, account: nil) == nil)
        }
    }

    @Test func profileIsolationRejectsLateCallbacksFromAnotherAccount() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "quota.json")
        let later = try #require(ClaudeCodeQuota.parse(payload, at: now.addingTimeInterval(1), account: "new"))
        let earlier = try #require(ClaudeCodeQuota.parse(payload, at: now, account: "old"))
        #expect(try later.save(to: file))
        #expect(try !earlier.save(to: file))
        #expect(ClaudeCodeQuota.load(file, account: "new") == later)
        #expect(ClaudeCodeQuota.file(for: root) != ClaudeCodeQuota.file(for: root.appending(path: "separate")))
    }

    @MainActor @Test func missingWindowsNeverMergeWithDesktopAndManualApiModeIsRespected() throws {
        let snapshot = try #require(ClaudeCodeQuota.parse(payload, at: now, account: nil))
        let later = now.addingTimeInterval(2000)
        let cli = try #require(snapshot.official(at: later))
        let desktop = PlanSample(date: now.addingTimeInterval(-120), fiveHour: 99, sevenDay: nil)
        let official = try #require(UsageStore.officialUsage(nil, samples: [desktop], now: later, cli: cli))
        #expect(official.fromCLI && official.fiveHour == nil && official.sevenDay?.percent == 62.5)
        let web = OfficialUsage(fiveHour: .init(percent: 11, resetsAt: nil), fetchedAt: later)
        #expect(UsageStore.officialUsage(web, samples: [], now: later, cli: cli) == web)
        let book = PriceBook(rules: Pricing.defaults, usdToCny: 7, display: .usd)
        let detected = UsageStore.planStatus(events: [], costs: [], hits: [], plan: .api, detected: true, priceUSD: 0,
                                              official: official, book: book, now: later)
        #expect(detected.active && detected.officialFromCLI && detected.session == nil)
        #expect(detected.week?.share == 0.625 && detected.week?.end == snapshot.sevenDay?.reset)
        let manual = UsageStore.planStatus(events: [], costs: [], hits: [], plan: .api, detected: false, priceUSD: 0,
                                            official: official, book: book, now: later)
        #expect(!manual.active)
    }
}
