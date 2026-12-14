import Foundation
import Testing
@testable import TokenLens

struct LiveClockTests {
    @Test func unchangedLedgerAgesBothWindowsAndPreservesTheLatestRealRequest() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func event(_ offset: Double, _ id: String, _ kind: EventKind = .request, _ vendor: Vendor = .openai) -> UsageEvent {
            var row = UsageEvent(date: start.addingTimeInterval(offset), sessionId: "fixture", project: "",
                                 model: "fixture", vendor: vendor, client: .codex, input: 150, output: 0,
                                 write5m: 0, write1h: 0, cacheRead: 0, fast: false)
            row.recordID = id
            row.kind = kind
            return row
        }
        let rows = [event(-3700, "old"), event(-899, "last"), event(-1, "hidden", .background),
                    event(1, "other", .request, .anthropic), event(7200, "future")]
        let costs: [LedgerCharge] = Array(repeating: .complete(1), count: rows.count)
        let savings = Array(repeating: 0.0, count: rows.count)
        func read(_ offset: Double, after previous: Double? = nil, last: FeedItem? = nil) -> Pulse {
            UsageStore.pulse(events: rows, costs: costs, savings: savings, vendor: .openai,
                             now: start.addingTimeInterval(offset),
                             since: previous.map { start.addingTimeInterval($0) } ?? .distantPast, lastKnown: last)
        }
        let initial = read(0)
        #expect(initial.ratePerMinute == 20 && initial.requestsLastHour == 1)
        let minuteLater = read(60, after: 0, last: initial.last)
        #expect(minuteLater.ratePerMinute == 10 && minuteLater.requestsLastHour == 1)
        #expect(minuteLater.perMinute[58] == 150)
        let hiddenOnly = read(2800, after: 60, last: minuteLater.last)
        #expect(hiddenOnly.requestsLastHour == 0 && hiddenOnly.perMinute.reduce(0, +) == 150)
        let expired = read(3700, after: 2800, last: hiddenOnly.last)
        #expect(expired.last?.id == "last" && expired.perMinute.allSatisfy { $0 == 0 })
        let resumed = read(14400, after: 3700, last: expired.last)
        #expect(resumed.last?.id == "future" && resumed.requestsLastHour == 0)
    }

    @MainActor @Test func manualScanModeAdvancesTheHourAndRebuildsOnlyAtTheDayBoundary() async throws {
        let domain = "local.tokenlens.tests.live-clock." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let settings = AppSettings(defaults: defaults)
        settings.refreshSeconds = 0
        let store = UsageStore(settings: settings, demo: true)
        // The demo init and range change each launch a background build. Advance the test clock
        // only after the UI has actually applied each result.
        func waitUntilApplied(_ ready: () -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while !ready() {
                try #require(ContinuousClock.now < deadline)
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        try await waitUntilApplied { store.analysisGeneration > 0 }
        store.select(.today)
        try await waitUntilApplied { store.appliedRevision == store.revision && store.snapshot.range == .today }
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let priorDay = try #require(cal.date(byAdding: .day, value: -1, to: today))
        let morning = try #require(cal.date(bySettingHour: 8, minute: 11, second: 0, of: priorDay))
        await store.advanceClock(to: morning)
        let firstGeneration = store.analysisGeneration
        let hours = store.snapshot.buckets.count
        #expect(store.snapshot.range == .today && hours > 0 && store.today.total > 0)
        await store.advanceClock(to: morning.addingTimeInterval(60))
        await store.advanceClock(to: morning.addingTimeInterval(7200))
        #expect(store.analysisGeneration == firstGeneration)
        #expect(store.snapshot.buckets.count == hours + 2)
        let tomorrow = try #require(cal.date(byAdding: .day, value: 1, to: today))
        await store.advanceClock(to: tomorrow.addingTimeInterval(1))
        #expect(store.analysisGeneration == firstGeneration + 1)
        #expect(store.today.total == 0 && store.scopedToday.total == 0)
        #expect(store.snapshot.interval.start == tomorrow && store.lastWeek.last?.date == tomorrow)
        await store.advanceClock(to: tomorrow.addingTimeInterval(90))
        #expect(store.analysisGeneration == firstGeneration + 1)
    }
}
