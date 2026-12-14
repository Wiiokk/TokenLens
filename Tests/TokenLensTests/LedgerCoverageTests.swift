import Foundation
import Testing
@testable import TokenLens

struct LedgerCoverageTests {
    @Test func refreshDetectsCorrectionsToExistingRecords() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let sessions = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = sessions.appending(path: "run.jsonl")
        let config = LoadConfig(claudeEnabled: false, claudePath: "", codexEnabled: false, codexPath: "",
                                codexArchived: false, harnessEnabled: true, harnessPath: root.path, chatEnabled: false)
        let lines = [
            #"{"type":"session","id":"s","cwd":"/sample"}"#,
            #"{"type":"assistant/message","time":1800000000000,"data":{"usage":{"inputTokens":11},"message":{"id":"r"}}}"#,
        ].joined(separator: "\n") + "\n"
        try Data(lines.utf8).write(to: file)
        let first = UsageLoader.load(config: config, cache: [:])
        #expect(first.events.map(\.input) == [11])
        #expect(UsageLoader.load(config: config, cache: first.cache).signature == first.signature)

        // A full rewrite keeps the request ID, timestamp, file length and record count.
        try Data(lines.replacingOccurrences(of: "Tokens\":11", with: "Tokens\":22").utf8).write(to: file)
        let date = try #require(first.cache.values.first?.modified).addingTimeInterval(1)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let corrected = UsageLoader.load(config: config, cache: first.cache)
        #expect(corrected.events.map(\.input) == [22])
        #expect(corrected.signature != first.signature)

        func append(_ line: String) throws {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((line + "\n").utf8))
        }
        try append(#"{"type":"web/deepseek-search-llm-request"}"#)
        let withSearch = UsageLoader.load(config: config, cache: corrected.cache)
        #expect(withSearch.events.map(\.searches) == [1])
        #expect(withSearch.signature != corrected.signature)

        try append(#"{"type":"session/title","data":{"title":"Renamed"}}"#)
        let renamed = UsageLoader.load(config: config, cache: withSearch.cache)
        #expect(renamed.metas["s"]?.title == "Renamed")
        #expect(renamed.signature != withSearch.signature)
        try append(#"{"type":"unrelated"}"#)
        #expect(UsageLoader.load(config: config, cache: renamed.cache).signature == renamed.signature)
    }

    @Test func formattedAmountsRespectUnknownZeroAndBackgroundRecords() {
        let event = UsageTests().event()
        let zero = Fmt.money(0)
        var known = Totals()
        known.add(event, cost: 0)
        #expect(Fmt.coveredMoney(known) == zero)
        #expect(Fmt.unitCost(known, per: known.total, scale: 1_000_000, unit: "/M") == zero + "/M")
        var mixed = Totals()
        mixed.add(event, cost: nil)
        #expect(Fmt.coveredMoney(mixed, approximate: true) == "未定价")
        #expect(Fmt.unitCost(mixed, per: mixed.total, scale: 1_000_000, unit: "/M") == "—")
        var hidden = event
        hidden.kind = .background
        mixed.add(hidden, cost: 0)
        #expect(mixed.requests == 1 && mixed.pricedRecords == 1 && mixed.unpriced == 1)
        #expect(Fmt.coveredMoney(mixed) == "已计 " + zero)
        mixed.add(event, cost: 1.25)
        #expect(Fmt.coveredMoney(mixed) == "已计 " + Fmt.money(1.25))
        #expect(Fmt.unitCost(mixed, per: mixed.requests, unit: "/次") == "—")
    }

    @Test func budgetAndMenuBucketsKeepPricingCoverage() throws {
        let helper = UsageTests()
        let now = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 12)))
        let known = helper.event(vendor: .anthropic, at: now.addingTimeInterval(-60))
        let unknown = helper.event(at: now)
        let future = helper.event(at: now.addingTimeInterval(60))
        let partial = UsageStore.budget(events: [known, unknown, future], costs: [.complete(2), .unknown, .complete(99)], now: now)
        #expect(partial.spent == 2 && partial.amount.unpriced == 1)
        #expect(partial.points.last?.amount == partial.amount)
        #expect(partial.forecast == nil && partial.remaining(budget: 100) == nil)
        let missing = UsageStore.budget(events: [unknown], costs: [], now: now)
        #expect(missing.amount.entirelyUnpriced && missing.remaining(budget: 100) == nil)
        let free = UsageStore.budget(events: [known], costs: [.complete(0)], now: now)
        #expect(free.forecast == 0 && free.remaining(budget: 100) == 100)

        let book = PriceBook(rules: [], usdToCny: 7, display: .cny)
        let menu = UsageStore.build(events: [known, unknown], costs: [.complete(2), .unknown], savings: [0, 0],
                                    metas: [:], range: .week, vendor: nil, now: now,
                                    modelOrder: [:], book: book, light: true)
        let today = try #require(menu.buckets.last)
        #expect(today.costByVendor[.openai]?.entirelyUnpriced == true)
        #expect(today.costByVendor[.anthropic]?.value == 2)
        #expect(today.totals.amount == partial.amount)
    }
}
