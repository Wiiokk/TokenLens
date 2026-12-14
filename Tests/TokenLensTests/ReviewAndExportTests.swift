import Foundation
import Testing
@testable import TokenLens

struct ReviewAndExportTests {
    let book = PriceBook(rules: Pricing.defaults, usdToCny: 7, display: .usd)
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func receipt(_ seconds: Double, name: String = "s", project: String = "p") -> UsageEvent {
        UsageEvent(recordID: "\(seconds)", turnID: "t", date: now.addingTimeInterval(seconds),
                   sessionId: name, project: project, model: "gpt-6.3-astra", vendor: .openai,
                   client: .codex, input: 1_000_000, output: 0, write5m: 0, write1h: 0,
                   cacheRead: 0, fast: false)
    }

    @Test func servedTierControlsChargeAndUnknownStaysUnknown() {
        var event = receipt(-5)
        event.mode.requestedSpeed = "priority"
        #expect(book.cost(event) == 16)
        event.mode.speed = "default"
        #expect(book.cost(event) == 16)
        event.mode.speed = "priority"
        #expect(book.cost(event) == 32)
        event.mode.speed = "ultrafast"
        #expect(book.charge(event) == .unknown)
        event.model = "gpt-6.2-sol"
        #expect(book.cost(event) == 12)
    }

    @Test func scopePeriodsPriceCoverageAndFirstResponseAreIndependent() throws {
        var events = [receipt(-120), receipt(-70), receipt(-40), receipt(-10), receipt(0)]
        events[1].mode = RequestMode(effort: "ultra", speed: "fast")
        events[2].mode = RequestMode(effort: "ultra", speed: "fast")
        var ledger = ExecutionLedger()
        ledger.turns["t"] = ExecutionTurnRecord(id: "t", threadID: "s", observedAt: now, firstTokenMs: 500)
        let history = [ObservedPrices(date: now.addingTimeInterval(-45), local: Pricing.defaults, online: [])]
        let interval = DateInterval(start: now.addingTimeInterval(-100), end: now.addingTimeInterval(300))
        let review = UsageInsights.build(events: events, charges: events.map(book.charge), ledger: ledger,
                                          scope: .all, book: book, period: interval, now: now, history: history)
        #expect(review.current.totals.requests == 3 && review.previous.totals.requests == 1)
        #expect(review.comparable == 2 && review.revalued == 48 && review.historical == 48)
        #expect(review.canCompare && review.current.accelerated.value == 64)
        let fast = try #require(review.modes[ModeGroup(events[1])])
        #expect(fast.turns == 1 && fast.firstTokenMs == 500 && fast.meanCost == 32)
        let partial = UsageInsights.build(events: events, charges: Array(repeating: .partial(1), count: events.count),
                                           ledger: ledger, scope: .all, book: book, period: interval, now: now)
        #expect(!partial.canCompare && partial.comparable == 0)
        #expect(partial.modes.values.allSatisfy { $0.meanCost == nil })
        let other = UsageInsights.build(events: events, charges: events.map(book.charge), ledger: ledger,
                                         scope: .antigravity, book: book, period: interval, now: now)
        #expect(other.current.totals.requests == 0 && other.year.activeDays == 0)
    }

    @Test func replayRestrictsMixedSessionAndOmitsUnownedActions() {
        let events = [receipt(-10), receipt(-5, project: "other")]
        var ledger = ExecutionLedger()
        ledger.activities["a"] = ExecutionActivity(id: "a", threadID: "s", turnID: "t", kind: .model,
                                                   startedAt: now.addingTimeInterval(-7), endedAt: now)
        let result = DayReplay.build(day: now, events: events, ledger: ledger, compactions: [], vendor: nil, projectID: "p")
        #expect(result.requests == 1 && result.marks.count == 1 && result.marks.first?.project == "p")
    }

    @Test func sessionExportProtectsPromptsAndEscapesSpreadsheetFormulas() throws {
        let row = SessionRow(id: "secret", title: " \t=SECRET\r\n\"test\"", project: "/tmp/private", branch: "@run",
                             client: .codex, vendor: .openai, start: now, end: now, totals: Totals(), models: [], file: nil)
        let anonymous = UsageStore.csvSessions([row], currency: .usd)
        #expect(!anonymous.contains("SECRET") && !anonymous.contains("private") && !anonymous.contains("@run"))
        #expect(anonymous.contains("会话 1,项目 1,分支 1"))
        #expect(CSVWriter.cell("test\r\nfield") == "\"test\r\nfield\"")
        #expect(CSVWriter.cell(" \t=1") == "' \t=1")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try LedgerExport.sessions([row], SessionLogFilter()).save(to: url, currency: .usd, includeNames: true)
        let original = try String(contentsOf: url, encoding: .utf8)
        #expect(original.contains("' \t=SECRET\r\n\"\"test\"\"") && original.contains("'@run"))
    }

    @Test func paginatedExportMatchesOnePassAndCancelledReplacementKeepsOriginal() async throws {
        let events = (1...202).map { receipt(Double($0 - 300), name: "private-\($0 % 3)") }
        let charges = events.map(book.charge)
        let records = events.enumerated().map {
            ExplorationSnapshot.record($0.element, index: $0.offset, cost: charges[$0.offset], metas: [:], book: book)
        }
        let interval = DateInterval(start: now.addingTimeInterval(-300), end: now)
        let result = RequestLogResult.newestFirst(records: records, tokens: 0, amount: .init(), book: book,
                                                   scope: .init(interval: interval, vendor: nil))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try LedgerExport.filtered(result).save(to: url, currency: .usd, includeNames: false)
        let expected = UsageStore.requestCSV(events: events, costs: charges, interval: interval, vendor: nil, currency: .usd)
        #expect(try Data(contentsOf: url) == Data(("\u{FEFF}" + expected).utf8))
        #expect(!expected.contains("private-"))
        #expect(LedgerExport.filtered(result).columns(currency: .usd) == expected.split(separator: "\n").first.map(String.init))
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try LedgerExport.filtered(result).save(to: url, currency: .cny, includeNames: true)
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(try Data(contentsOf: url) == Data(("\u{FEFF}" + expected).utf8))
    }
}
