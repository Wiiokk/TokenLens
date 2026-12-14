import Foundation
import Testing
@testable import TokenLens

struct BillingEvidenceTests {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func record(_ usage: [String: Any], model: String = "gpt-6.1-terra") throws -> UsageEvent {
        let helper = UsageTests()
        var file = FileParse(modified: date, size: 0)
        let meta = try helper.line("session_meta", ["id": "s", "model_provider": "openai"])
        let context = try helper.line("turn_context", ["model": model])
        let response = try helper.line("token_usage_record", ["session_id": "s", "response_id": "r", "usage": usage])
        CodexParser.parse(meta + context + response, into: &file)
        return try #require(file.events.first?.event)
    }

    @Test func astra63PricesTheWholeRequestAbove272KIncludingCache() throws {
        let book = PriceBook(rules: Pricing.defaults, usdToCny: 7, display: .usd)
        let model = "gpt-6.3-astra"
        #expect(Pricing.displayName(model) == "GPT-6.3 Astra")
        #expect(book.rule(for: "GPT-6.3-ASTRA-2026-12-12")?.key == model)
        #expect(book.rule(for: "gpt-6.3-astra-healthcare") == nil)
        for (prompt, expected) in [(272_000, 2.232), (272_001, 4.444016)] {
            let event = try record(["input_tokens": prompt, "output_tokens": 1_000, "cached_input_tokens": 5_000,
                                    "cache_write_input_tokens": 7_000,
                                    "cache_write_tokens_details": ["ttl_30m_tokens": 3_000, "ttl_12h_tokens": 4_000]],
                                   model: model)
            #expect(event.promptSize == prompt)
            let amount = try #require(book.cost(event))
            #expect(abs(amount - expected) < 1e-12)
            let parts = try #require(book.components(event))
            #expect(abs(parts.reduce(0) { $0 + $1.amount } - expected) < 1e-12)
        }
        let unknown = try record(["input_tokens": 1_000, "cache_write_input_tokens": 1_000], model: model)
        #expect(book.cost(unknown) == nil)
        #expect(book.costRange(unknown) == 0.01...0.02)
        let fast = UsageEvent(date: date, sessionId: "s", project: "p", model: model, vendor: .openai,
                              client: .codex, input: 100_000, output: 10_000, write5m: 0, write1h: 0,
                              cacheRead: 0, fast: true)
        #expect(book.cost(fast) == 2.4)
    }

    @Test func officialBreakdownConservesTokensAndPricesActualRetention() throws {
        let event = try record(["input_tokens": 12_000, "output_tokens": 10, "output_tokens_details": ["reasoning_tokens": 8],
                                "input_tokens_details": ["cached_tokens": 4_000, "cache_write_tokens": 7_000,
                                                         "cache_write_tokens_details": ["ttl_30m_tokens": 3_000, "ttl_12h_tokens": 4_000]]])
        let book = PriceBook(officialRules: [Pricing.terra61], usdToCny: 7, display: .usd)
        #expect(event.input == 1_000 && event.total == 12_010 && event.cacheWrite == 7_000 && event.thinking == 8)
        let amount = try #require(book.cost(event))
        #expect(abs(amount - (1000 + 50 + 200 + 3750 + 10000) / 1_000_000.0) < 1e-12)
        #expect(abs(try #require(book.components(event)).reduce(0) { $0 + $1.amount } - amount) < 1e-12)
    }

    @Test func inconsistentAndLegacyBreakdownsRemainUncertain() throws {
        let book = PriceBook(officialRules: [Pricing.terra61], usdToCny: 7, display: .cny)
        let usage: [String: Any] = ["input_tokens": 300_000, "cached_input_tokens": 50_000, "cache_write_input_tokens": 200_000]
        var inconsistent = usage
        inconsistent["cache_write_tokens_details"] = ["ttl_30m_tokens": 2, "ttl_12h_tokens": 3]
        for data in [usage, inconsistent] {
            let e = try record(data)
            let range = try #require(book.costRange(e))
            #expect(e.input == 50_000 && e.total == 300_000 && e.openAIWrites?.unknown == 200_000)
            #expect(abs(range.lowerBound - 4.235) < 1e-12 && abs(range.upperBound - 7.735) < 1e-12)
            #expect(book.cost(e) == nil && book.components(e) == nil)
            var missing = Pricing.terra61
            missing.longCacheWrite12h = nil
            #expect(PriceBook(officialRules: [missing], usdToCny: 7, display: .usd).costRange(e) == nil)
        }
    }

    @Test func deepSeekServerCountsAndIndependentProofHaveDifferentCharges() throws {
        let book = PriceBook(rules: Pricing.defaults, usdToCny: 7, display: .cny)
        var event = try record(["input_tokens": 100, "output_tokens": 10, "input_tokens_details": ["cached_tokens": 80],
                                "server_tool_use": ["tool_search": 2, "tool_fetch": 3]], model: "deepseek-flash")
        #expect(event.total == 110 && event.webCalls == 5 && event.deepSeekWeb?.modelSearches == 2)
        let tokens = try #require(book.cost(event))
        event.deepSeekWeb?.directSearches = 200
        #expect(abs(try #require(book.cost(event)) - tokens - 1) < 1e-12)
        #expect(book.components(event)?.first(where: { $0.category == .search })?.amount == 1)
        event.deepSeekWeb?.unverified = 1
        #expect(book.cost(event) == nil && book.conditions(event).contains("搜索费用待确认"))
        let normalized = try #require(HarnessUsage(["input_tokens": 100, "input_tokens_details": ["cached_tokens": 80],
                                                   "output_tokens": 10, "output_tokens_details": ["reasoning_tokens": 4]]))
        #expect(normalized.input == 20 && normalized.read == 80 && normalized.thinking == 4)
    }

    private func entry(_ path: String, _ body: String, status: Int = 200, host: String = "api.deepseek.com") -> [String: Any] {
        ["startedDateTime": "2026-12-09T00:00:00.123Z",
         "request": ["method": "POST", "url": "https://" + host + "/v1/tools/" + path,
                     "headers": [["name": "Authorization", "value": "private-header"]],
                     "postData": ["text": "private-query"]],
         "response": ["status": status, "content": ["text": body]]]
    }

    @Test func harRequiresOfficialSuccessfulEvidenceAndPersistsOnlyOneSelectedReceipt() throws {
        let search = entry("search", #"{"results":[{"url":"https://example.com/private-result"}]}"#)
        var base64 = entry("fetch", "")
        base64["response"] = ["status": 200, "content": ["encoding": "base64", "text": Data(#"{"content":"private-page"}"#.utf8).base64EncodedString()]]
        let entries = [search, search, base64, entry("search", #"{"results":[]}"#),
                       entry("fetch", #"{"content":"   "}"#), entry("fetch", #"{"content":"private"}"#, status: 429),
                       entry("search", #"{"results":[{}]}"#, host: "proxy.example")]
        let options = try SearchReceipt.candidates(in: JSONSerialization.data(withJSONObject: ["log": ["entries": entries]]))
        #expect(options.map(\.operation) == [.search, .fetch])
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SearchReceiptStore(file: folder.appending(path: "links"))
        try store.link(options[0], to: "cx|record")
        try store.link(options[0], to: "cx|record")
        #expect(try store.links().count == 1)
        #expect(throws: ReceiptError.self) { try store.link(options[0], to: "cx|another") }
        let persisted = try String(contentsOf: store.file, encoding: .utf8)
        #expect(!persisted.contains("private") && !persisted.contains("http"))
        try store.unlink(options[0], from: "unrelated")
        #expect(try store.links().count == 1)
        try store.unlink(options[0], from: "cx|record")
        #expect(try store.links().isEmpty)
    }
    @Test func linkedReceiptSurvivesReloadAndFlowsIntoWeeklyReportOnce() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let helper = UsageTests()
        let fixture = try helper.line("session_meta", ["id": "s", "model_provider": "openai"]) +
            helper.line("turn_context", ["model": "gpt-6.1-terra"]) +
            helper.line("token_usage_record", ["session_id": "s", "response_id": "r", "usage": ["input_tokens": 10]])
        try fixture.write(to: folder.appending(path: "rollout.jsonl"))
        let config = LoadConfig(claudeEnabled: false, claudePath: "", codexEnabled: true, codexPath: root.path,
                                codexArchived: false, harnessEnabled: false, harnessPath: "", chatEnabled: false)
        let store = SearchReceiptStore(file: root.appending(path: "links"))
        let before = UsageLoader.load(config: config, cache: [:], codexRoots: [root.path], receiptStore: store)
        let receipt = SearchReceipt(id: "r1", operation: .search, date: date)
        try store.link(receipt, to: "cx|r")
        try store.link(receipt, to: "cx|r")
        let after = UsageLoader.load(config: config, cache: before.cache, codexRoots: [root.path], receiptStore: store)
        let event = try #require(after.events.first)
        #expect(event.deepSeekWeb?.directCalls == 1 && event.webCalls == 1)
        #expect(before.signature != after.signature && event.total == 10)
        let book = PriceBook(officialRules: [Pricing.terra61], usdToCny: 7, display: .cny)
        let cost = try #require(book.cost(event))
        #expect(abs(cost - (0.005 + 0.00007)) < 1e-12)
        let report = WeeklyReport.build(events: after.events, costs: [LedgerCharge(cost)], metas: [:], vendor: .openai,
                                        book: book, now: date.addingTimeInterval(60))
        #expect(report.directWebCalls == 1 && report.totals.cost == cost)
        try store.unlink(receipt, from: "cx|r")
        let cleared = UsageLoader.load(config: config, cache: after.cache, codexRoots: [root.path], receiptStore: store)
        #expect(cleared.events.first?.deepSeekWeb == nil && cleared.signature != after.signature)
    }

}
