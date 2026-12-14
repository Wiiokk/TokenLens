import Foundation
import Testing
@testable import TokenLens

struct DeepSeekIntegrationTests {
    private func parse(_ lines: String) -> FileParse {
        var result = FileParse(modified: Date(), size: lines.utf8.count)
        HarnessParser.parse(Data((lines + "\n").utf8), into: &result)
        return result
    }

    @Test func normalizedAndCompatibleResponsesCountCacheAndReasoningOnce() throws {
        let native = try #require(HarnessUsage(["inputTokens": 24, "outputTokens": 16, "cacheReadTokens": 60, "totalTokens": 100]))
        let raw = try #require(HarnessUsage(["prompt_tokens": 84, "completion_tokens": 16, "prompt_cache_hit_tokens": 60,
                                           "prompt_cache_miss_tokens": 24, "completion_tokens_details": ["reasoning_tokens": 8]]))
        #expect(native.input == raw.input && native.read == raw.read && native.output == raw.output)
        #expect(raw.thinking == 8 && raw.input + raw.output + raw.read + raw.write == 100)
        #expect(HarnessUsage(["prompt_tokens": 84, "prompt_cache_miss_tokens": 24])?.read == 60)
        #expect(HarnessUsage(["input_tokens": 24, "cache_read_input_tokens": 60, "output_tokens": 16])?.input == 24)
        #expect(HarnessUsage(["prompt_tokens": 10, "prompt_cache_hit_tokens": 12]) == nil)
        #expect(HarnessUsage(["inputTokens": -2, "outputTokens": 5]) == nil)
        #expect(HarnessUsage(["totalTokens": 100]) == nil)
    }

    @Test func forkPrefixesAndSearchRequestsRemainInTheirOwnSession() throws {
        let parsed = parse(#"""
        { "type": "session", "id":"side", "parentSession":"root", "origin":"side", "isSeeded":true}
        {"type":"assistant/message","seq":0,"time":1800000000000,"data":{"usage":{"inputTokens":1},"message":{"id":"inherited"}}}
        {"type":"session/end-seed","seq":1,"data":{"inherited":true}}
        {"type":"step/start","seq":2,"time":1800000002000}
        {"type":"assistant/message","seq":3,"time":1800000002500,"data":{"turn":1,"stream":[{"type":"chunk","chunk":{"type":"finish","reason":{"kind":"length"}}}],"usage":{"inputTokens":2},"message":{"id":"one","source":{"provider":"deepseek-account","model":"deepseek-flash"}}}}
        {"type":"tool/result","data":{"nested":{"type":"web/deepseek-search-llm-request"}}}
        {"type":"web/deepseek-search-llm-request"}
        {"type":"session","id":"child","parentSession":"root","origin":"subagent"}
        {"type":"web/deepseek-search-llm-request"}
        {"type":"assistant/message","seq":0,"time":1800000003000,"data":{"usage":{"inputTokens":3},"message":{"id":"two","source":{"model":"claude-sonnet-5"}}}}
        """#)
        #expect(parsed.events.map(\.key) == ["dsh|one", "dsh|two"])
        #expect(parsed.events.map(\.event.sessionId) == ["side", "root"])
        #expect(parsed.events.map(\.event.vendor) == [.deepseek, .anthropic])
        #expect(parsed.events.map(\.event.searches) == [1, 0])
        #expect(parsed.events.first?.event.detail?.stopReason == "max_tokens")
        #expect(parsed.events.first?.event.latencyMs == 500 && parsed.events.first?.event.turnID == "side#1")
    }

    @Test func archivedGenerationsAndLegacySeedLength() {
        let result = parse(#"""
        {"type":"session","id":"s","version":1,"seedLength":2}
        {"type":"assistant/message","seq":1,"time":1000,"data":{"usage":{"inputTokens":99},"message":{"id":"copied"}}}
        {"type":"assistant/message","seq":2,"time":2000,"data":{"usage":{"inputTokens":7},"message":{"id":"own"}}}
        """#)
        #expect(result.events.map(\.key) == ["dsh|own"])
        let names = ["a/session.v2.jsonl.zstd", "a/session.v10.jsonl", "a/session.v10.jsonl.zstd", "b/session.jsonl", "b/run.jsonl"]
        let files = names.enumerated().map { (URL(fileURLWithPath: "/sample/" + $0.element), Date(timeIntervalSince1970: Double($0.offset)), 1) }
        #expect(HarnessParser.currentFiles(files).map(\.0) == [files[2].0, files[3].0, files[4].0])
    }

    @Test func searchFeesUseRecordedSourceAndEffectiveDate() throws {
        let book = PriceBook(rules: Pricing.defaults, usdToCny: 7, display: .cny)
        let cutoff = try #require(ISO8601DateFormatter().date(from: "2026-11-18T04:00:00Z"))
        func event(_ when: Date, _ client: Client) -> UsageEvent {
            var event = UsageEvent(date: when, sessionId: "a", project: "p", model: "deepseek-flash", vendor: .deepseek,
                                   client: client, input: 0, output: 0, write5m: 0, write1h: 0, cacheRead: 0, fast: false)
            event.searches = 2; event.webCalls = 2
            var web = DeepSeekWebUsage()
            if client == .harness { web.modelAttempts = 2 } else { web.modelSearches = 2 }
            event.deepSeekWeb = web
            return event
        }
        for (record,expected) in [(event(cutoff.addingTimeInterval(-1), .claudeCode), 0.01),
                                  (event(cutoff, .claudeCode), 0), (event(cutoff, .harness), 0)] {
            #expect(book.cost(record) == expected)
            #expect(book.components(record)?.reduce(0, { $0 + $1.amount }) == expected)
        }
        #expect(book.cost(event(cutoff.addingTimeInterval(-1), .harness)) == nil)
        #expect(book.rule(for: "deepseek-v4-flash-vision-exp")?.input == 2)
        #expect(book.rule(for: "deepseek-v4-pro-0813")?.input == 9)
        #expect(book.rule(for: "deepseek-flash-new-unreleased") == nil)
        #expect(book.rule(for: "deepseek-unknown") == nil)
    }

    @Test func migrationPreservesCustomRatesAndRemovedAliases() {
        let old = PriceRule(pattern: "deepseek", match: .contains, vendor: .deepseek, currency: .cny, input: 2, output: 8,
                            cacheRead: 0.04, cacheWrite: 2, offPeakFactor: 0.5, note: "未列出的 DeepSeek 模型，按 Flash 估算")
        var edited = old
        edited.id = UUID()
        edited.note = "团队单价"
        let saved = Pricing.migrateProviders([old, edited])
        #expect(saved.first?.id == edited.id)
        #expect(!saved.contains { $0.id == old.id || $0.key == "deepseek-v4-flash" })
        #expect(Pricing.migrateProviders(saved) == saved)
    }

    @Test func balanceResponsesKeepDisplayCurrencyAvailabilityAndErrorsSeparate() throws {
        let body = Data(#"{"is_available":false,"balance_infos":[{"currency":"CNY","total_balance":"12.30","granted_balance":"3","topped_up_balance":"9.30"},{"currency":"USD","total_balance":"-0.12","granted_balance":"0","topped_up_balance":"-0.12"}]}"#.utf8)
        let balances = try DeepSeekBalance.parse(body, status: 200)
        #expect(!balances.is_available && balances.balance_infos.map(\.currencySymbol) == ["¥", "$"])
        #expect(balances.balance_infos[1].total_balance == "-0.12")
        #expect(throws: DeepSeekBalance.BalanceError.self) { try DeepSeekBalance.parse(body, status: 401) }
        #expect(throws: DeepSeekBalance.BalanceError.self) { try DeepSeekBalance.parse(body, status: 429) }
        #expect(throws: DeepSeekBalance.BalanceError.self) { try DeepSeekBalance.parse(Data("{}".utf8), status: 200) }
    }
}
