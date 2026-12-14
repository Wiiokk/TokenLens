import Foundation
import Testing
@testable import TokenLens

struct CLIQuotaHistoryTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var interval: DateInterval { DateInterval(start: now, duration: 3600) }

    @Test func antigravityHistoryKeepsUnitsSourcesAndAccountUncertainty() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let bucket = AntigravityQuota.Bucket(id: "gemini-weekly", fraction: 0.8, amount: nil, reset: nil, disabled: false)
        let amount = AntigravityQuota.Bucket(id: "calls", fraction: nil, amount: 450.5, reset: nil, disabled: false)
        let stale = AntigravityQuota.Bucket(id: "old", fraction: 0.8, amount: nil, reset: now, disabled: false)
        let first = AntigravityQuota(observed: now, buckets: [bucket, amount, stale], source: .usageCommand)
        let next = AntigravityQuota(observed: now.addingTimeInterval(1), buckets: [bucket], source: .statusLine)
        for sample in [first, first, next] { try AntigravityQuota.save(sample, root: root.path) }
        let rows = CLIQuotaJournal.read(AntigravityQuota.self, beside: AntigravityQuota.file(root: root.path), in: interval)
        #expect(rows.count == 2)
        let observations = rows.flatMap { $0.historyReadings().percentages }
        #expect(observations.count == 2 && observations.allSatisfy { $0.account == nil && abs($0.used - 20) < 1e-9 })
        let counts = rows.flatMap { $0.historyReadings().counts }
        #expect(counts.count == 1 && counts[0].remaining == 450.5)
        let events = [Client.antigravity, .claudeCode].map { client in
            UsageEvent(date: now, sessionId: "s", project: "p", model: "opus", vendor: .anthropic, client: client,
                       input: 5, output: 2, write5m: 0, write1h: 0, cacheRead: 0, fast: false)
        }
        let result = QuotaHistoryData.build(readings: observations, events: events, interval: interval, vendor: .google, client: .antigravity)
        #expect(result.activity.first?.requests == 1)
        let series = try #require(result.series.values.first?.values.first)
        #expect(series.replenishment == nil && series.trace.map(\.run) == [0, 1] && series.label == "Gemini · 每周")
    }

    @Test func claudeCLIHistorySeparatesProfilesAndAccountsAndLimitsAnonymousHistory() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "profileA.json"), other = root.appending(path: "profileB.json")
        func save(_ minute: Int, _ account: String?, _ file: URL) throws {
            let reading = ClaudeCodeQuota(observed: now.addingTimeInterval(Double(minute * 60)),
                                          fiveHour: .init(used: Double(minute), reset: nil), sevenDay: nil, account: account)
            _ = try reading.save(to: file)
        }
        try save(1, "a", file); try save(2, "b", file); try save(3, "a", other); try save(4, nil, file); try save(5, nil, file)
        #expect(ClaudeCodeQuota.history(beside: file, account: "a", in: interval).map(\.used) == [1])
        #expect(ClaudeCodeQuota.history(beside: other, account: "a", in: interval).map(\.used) == [3])
        #expect(ClaudeCodeQuota.history(beside: file, account: nil, in: interval).map(\.used) == [5])
        let before = DateInterval(start: now.addingTimeInterval(-3600), end: now)
        #expect(ClaudeCodeQuota.history(beside: file, account: "a", in: before).isEmpty)
    }
}
