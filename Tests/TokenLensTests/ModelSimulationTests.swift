import Foundation
import Testing
@testable import TokenLens

struct ModelSimulationTests {
    private func row(input: Int, cached: Int = 0, output: Int = 0,
                     kind: EventKind = .request, client: Client = .codex) -> AnalysisRecord {
        var event = UsageEvent(date: .now, sessionId: "s", project: "p", model: "actual", vendor: .openai,
                               client: client, input: input, output: output, write5m: 0, write1h: 0,
                               cacheRead: cached, fast: true)
        event.kind = kind
        event.searches = 3
        return AnalysisRecord(id: UUID().uuidString, event: event, charge: .unknown, parts: [], title: "")
    }

    @Test func compareUsesRequestTiersAndSharedCoverage() {
        var a = PriceRule(pattern: "a", vendor: .openai, input: 2, output: 4, cacheRead: 1)
        a.longThreshold = 100
        a.longInput = 5
        a.longOutput = 8
        a.longCacheRead = 2
        var b = PriceRule(pattern: "b", vendor: .openai, input: 3, output: 6, cacheRead: 0)
        b.cacheReadUnavailable = true
        let book = PriceBook(rules: [], usdToCny: 7, display: .cny, online: [a, b])
        let result = ModelSimulation.compare(records: [
            row(input: 100, output: 1), row(input: 101, output: 2), row(input: 7, cached: 1),
            row(input: 800, kind: .background), row(input: 500, client: .chat)
        ], first: "a", second: "b", book: book)
        #expect(result.measured == 3 && result.comparable == 2 && result.estimatedOrHidden == 2)
        #expect(result.first.longRequests == 1 && result.second.longRequests == 0)
        #expect(result.first.missing == 0 && result.second.missing == 1)
        #expect(result.tokens[.input] == 201 && result.tokens[.output] == 3)
        // Standard text quote excludes the original fast and web-search charges.
        #expect(abs(result.first.total - (204 + 521) * 7.0 / 1_000_000) < 1e-12)
        #expect(abs(result.second.total - (306 + 315) * 7.0 / 1_000_000) < 1e-12)
    }

    @Test func zeroRateRemainsComparableAndUnknownDoesNot() {
        let free = PriceRule(pattern: "free", vendor: .openai, input: 0, output: 0, cacheRead: 0)
        let paid = PriceRule(pattern: "paid", vendor: .openai, input: 1, output: 2, cacheRead: 0)
        let book = PriceBook(rules: [free, paid], usdToCny: 1, display: .usd)
        let rows = [row(input: 1)]
        let priced = ModelSimulation.compare(records: rows, first: "free", second: "paid", book: book)
        #expect(priced.comparable == 1 && priced.first.total == 0 && priced.second.total > 0)
        let unknown = ModelSimulation.compare(records: rows, first: "free", second: "unknown", book: book)
        #expect(unknown.comparable == 0 && unknown.second.missing == 1)
    }
}
