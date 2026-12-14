import Foundation
import Testing
@testable import TokenLens

struct ArchiveAndSearchTests {
    @Test(.enabled(if: Zstd.binary != nil))
    func scansBothFoldersAndRetainsLastGoodParseAfterDecoderFailure() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = root.appending(path: "sessions")
        let archived = root.appending(path: "archived_sessions")
        for dir in [sessions, archived] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }

        let ts = "2026-11-18T08:29:10Z"
        func record(_ id: String) -> String {
            #"{"type":"token_usage_record","timestamp":"\#(ts)","payload":{"session_id":"session","response_id":"\#(id)","usage":{"input_tokens":10,"output_tokens":5}}}"# + "\n"
        }
        let plain = sessions.appending(path: "original.jsonl")
        try Data(record("shared").utf8).write(to: plain)
        let compressed = sessions.appending(path: "history.jsonl.zst")
        let archivedFile = archived.appending(path: "history.jsonl.zstd")
        let input = root.appending(path: "input")
        func pack(_ data: String, to output: URL) throws {
            try Data(data.utf8).write(to: input)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: try #require(Zstd.binary))
            process.arguments = ["-q", "-f", input.path, "-o", output.path]
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
        }
        // Force a complete JSONL line to span multiple decompression chunks.
        let meta = #"{"type":"session_meta","payload":{"id":"session","padding":""#
            + String(repeating: "x", count: 700_000) + "\"}}\n"
        try pack(meta + record("shared") + record("packed"), to: compressed)
        try pack(String(record("archive").dropLast()), to: archivedFile)
        var config = LoadConfig(claudeEnabled: false, claudePath: "", codexEnabled: true, codexPath: root.path,
                                codexArchived: true, harnessEnabled: false, harnessPath: "", chatEnabled: false)
        func scan(_ previous: [String: FileParse] = [:]) -> LoadResult {
            UsageLoader.load(config: config, cache: previous, codexRoots: [root.path])
        }
        let full = scan()
        #expect(full.events.map(\.recordID).sorted() == ["cx|archive", "cx|packed", "cx|shared"])
        let source = try #require(full.sources.first { $0.client == .codex })
        #expect(source.files == 3 && source.failed == 0)
        #expect(source.locations.reduce(0) { $0 + $1.duplicates } == 1)
        #expect(scan(full.cache).signature == full.signature)

        // A partial decompression cannot leak any newly parsed record into the ledger.
        try pack(record("corrupt-new") + meta, to: compressed)
        let truncated = try Data(contentsOf: compressed).dropLast(3)
        try truncated.write(to: compressed)
        let damaged = scan(full.cache)
        #expect(damaged.events.map(\.recordID) == full.events.map(\.recordID))
        #expect(damaged.sources.first { $0.client == .codex }?.failed == 1)
        try pack(record("recovered"), to: compressed)
        #expect(scan(damaged.cache).events.contains { $0.recordID == "cx|recovered" })

        config.codexArchived = false
        let plainOnly = scan(full.cache)
        #expect(plainOnly.events.map(\.recordID) == ["cx|shared"])
        let skipped = plainOnly.sources.first { $0.client == .codex }?.locations.reduce(0) { $0 + $1.skipped }
        #expect(skipped == 2)
    }

    @Test func queryFiltersAllRecordsAndExportsSameRowsBeyondVisiblePage() {
        let fixture = UsageTests()
        let records: [AnalysisRecord] = (0..<3205).map { index in
            var e = fixture.event(at: fixture.now.addingTimeInterval(Double(index)))
            e.recordID = "r-\(index)"
            e.model = index >= 3101 ? "another-model" : "gpt-test"
            return AnalysisRecord(id: e.recordID, event: e, charge: LedgerCharge(index == 0 ? nil : 0), parts: [],
                                  title: "sample session")
        }
        let book = PriceBook(rules: [], usdToCny: 1, display: .usd)
        let query = RequestLogQuery(search: "gpt-test", client: .codex)
        let result = RequestLogResult.build(records: records, book: book, query: query, generation: 2)
        #expect(result.matches(query, generation: 2))
        #expect(!result.matches(query, generation: 3))
        #expect(!result.matches(.init(search: "sample", client: .codex), generation: 2))
        #expect(!result.matches(.init(search: "gpt-test", client: .harness), generation: 2))
        var reordered = query
        reordered.sort = [KeyPathComparator(\FeedItem.date, order: .forward)]
        #expect(!result.matches(reordered, generation: 2))
        #expect(result.rows.count == 3101 && result.amount.unpriced == 1 && result.amount.pricedRecords == 3100)
        #expect(result.page(0).count == 100 && result.page(31).map(\.id) == ["r-0"])
        let csv = UsageStore.requestCSV(rows: result.rows, currency: .usd)
        #expect(csv.split(separator: "\n").count == 3102)
        #expect(!csv.contains("another-model"))
        #expect(csv.split(separator: "\n").last?.last == ",")
        let other = RequestLogResult.build(records: records, book: book, query: .init(search: "sample", client: .harness), generation: 2)
        #expect(other.rows.isEmpty)
    }

    @Test func sessionAndDailyCSVReportKnownZeroMixedAndMissingPrices() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var allUnknown = Totals()
        allUnknown.amount.add(nil)
        var mixed = allUnknown
        mixed.amount.add(0)
        var free = Totals()
        free.amount.add(0)
        let totals = [allUnknown, mixed, free]
        let sessions = totals.enumerated().map { index, item in
            SessionRow(id: String(index), title: "Example", project: "Test", branch: nil, client: .codex, vendor: .openai,
                       start: now, end: now, totals: item, models: [], file: nil)
        }
        let buckets = totals.map { Bucket(date: now, totals: $0) }
        let exports = [UsageStore.csvSessions(sessions, currency: .usd), UsageStore.csvDaily(buckets, unit: .day, currency: .usd)]
        for csv in exports {
            let rows = csv.split(separator: "\n")
            #expect(rows[0].hasSuffix("完整计价记录数,待核或缺价记录数"))
            #expect(rows[1].hasSuffix(",,0,1"))
            #expect(rows[2].hasSuffix(",0.0000,1,1"))
            #expect(rows[3].hasSuffix(",0.0000,1,0"))
        }
    }
}
