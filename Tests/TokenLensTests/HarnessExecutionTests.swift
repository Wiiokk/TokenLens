import Foundation
import Testing
@testable import TokenLens

struct HarnessExecutionTests {
    private func consume(_ lines: String, into file: inout FileParse) {
        UsageLoader.consume(Data((lines + "\n").utf8), into: &file, kind: .harness)
    }

    @Test func recordsOnlyOwnedOperationsAndSeparatesSummaryUsage() throws {
        var f = FileParse(modified: .now, size: 0)
        consume(#"""
        {"type":"session","id":"worker","origin":"subagent","parentSession":"root","seedLength":2}
        {"type":"tool/call","seq":0,"time":1000,"data":{"turn":0,"callId":"x","name":"bash"}}
        {"type":"approval/asked","seq":1,"time":1000,"data":{"id":"old"}}
        {"type":"request/context","seq":2,"time":1000,"data":{"model":"deepseek-v4","contextWindow":40000}}
        {"type":"turn/start","seq":3,"time":1000,"data":{"turn":1}}
        {"type":"tool/call","seq":4,"time":1010,"data":{"turn":1,"callId":"x","name":"edit","arguments":"private arguments"}}
        {"type":"tool/result","seq":5,"time":1040,"data":{"turn":2,"message":{"toolCallId":"x","isError":true}}}
        {"type":"tool/result","seq":6,"time":1060,"data":{"turn":1,"message":{"toolCallId":"x","isError":true,"content":"private output"}}}
        {"type":"assistant/message","seq":7,"time":1080,"data":{"turn":1,"stream":[{"type":"reasoning-chunks","time0":1010,"texts":["","hi"],"dt":[5]}],"usage":{"inputTokens":20,"cacheReadTokens":70,"outputTokens":10},"message":{"id":"reply","source":{"model":"deepseek-v4"}}}}
        {"type":"compaction/summary","seq":8,"time":1081,"data":{"compactionId":"one","provider":"deepseek","model":"deepseek-v4","usage":{"inputTokens":9},"shadowedTokenCount":500}}
        {"type":"compaction/end","seq":9,"time":1082,"data":{"compactionId":"one","turn":1}}
        {"type":"compaction/end","seq":10,"time":1083,"data":{"compactionId":"two","turn":1,"error":"failed"}}
        {"type":"turn/end","seq":11,"time":1200,"data":{"turn":1,"reason":{"kind":"completed"}}}
        """#, into: &f)
        #expect(f.events.map(\.event.total) == [100, 9])
        #expect(f.events.map(\.event.kind) == [.request, .compaction])
        #expect(f.events.first?.event.contextWindow == 40_000 && f.events.first?.event.sessionId == "root")
        #expect(f.execution.threads["worker"]?.client == .harness && f.execution.threads["worker"]?.parentID == "root")
        let turn = try #require(f.execution.turns["worker#1"])
        #expect(turn.threadID == "worker" && turn.contextLimit == 40_000 && abs((turn.durationMs ?? 0) - 200) < 0.01)
        #expect(abs((turn.firstTokenMs ?? 0) - 15) < 0.01)
        let tool = try #require(f.execution.activities.values.first)
        #expect(f.execution.activities.count == 1 && tool.kind == .edit && tool.status == "failed")
        #expect(abs((tool.durationMs ?? 0) - 50) < 0.01 && f.execution.compactions.count == 1)
        #expect(f.harness?.activity.approvalRequests.isEmpty == true)
        let encoded = try JSONEncoder().encode(f.execution)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("private"))
    }

    @Test @MainActor func approvalNeedsItsOwnDecisionAndSurvivesIndexRoundTrip() throws {
        let fm = FileManager.default, base = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let path = base.appending(path: "session.jsonl"), now = Date(timeIntervalSince1970: 100)
        let prefix = #"""
        {"type":"session","id":"a"}
        {"type":"approval/asked","time":99000,"data":{"id":"one","toolName":"bash","reason":"PRIVATE-REASON"}}
        {"type":"approval/decided","time":99100,"data":{"id":"two","outcome":"denied"}}
        """#
        try Data((prefix + "\n").utf8).write(to: path)
        var f = FileParse(modified: now, size: prefix.utf8.count + 1)
        consume(prefix, into: &f)
        let id = try #require(LedgerFileIdentity(path)), index = LedgerIndex(directory: base.appending(path: "cache"))
        index.write(f, path: path.path, kind: .harness, identity: id)
        f = try #require(index.read(path: path.path, kind: .harness, identity: id))
        let monitor = ConsentMonitor()
        monitor.replaceHarness(files: [path.path: f], at: now)
        #expect(monitor.sessions.map(\.destination.ledgerID) == ["a"] && monitor.spans.isEmpty)
        consume(#"{"type":"approval/decided","time":100100,"data":{"id":"one","outcome":"cancelled"}}"#, into: &f)
        consume(#"{"type":"approval/decided","time":100200,"data":{"id":"one","outcome":"approved"}}"#, into: &f)
        monitor.replaceHarness(files: [path.path: f], at: now.addingTimeInterval(1))
        #expect(monitor.sessions.isEmpty && monitor.spans.count == 1)
        let span = try #require(monitor.spans.first)
        #expect(span.measured && abs(span.end.timeIntervalSince(span.signal.since) - 1.1) < 0.001)
        #expect(!String(decoding: try JSONEncoder().encode(f.harness), as: UTF8.self).contains("PRIVATE-REASON"))
    }

    @Test(.enabled(if: Zstd.binary != nil)) func compressedBoostWaitsForWholeFrameAndIgnoresObsoleteGeneration() async throws {
        let binary = try #require(Zstd.binary)
        let fm = FileManager.default, folder = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        func frame(_ line: String) throws -> Data {
            let source = folder.appending(path: "frame"), process = Process(), output = Pipe()
            try Data((line + "\n").utf8).write(to: source)
            process.executableURL = URL(fileURLWithPath: binary); process.arguments = ["-cq", source.path]
            process.standardOutput = output; process.standardError = FileHandle.nullDevice
            try process.run()
            let result = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)
            return result
        }
        let url = folder.appending(path: "session.jsonl.zstd")
        try frame(#"{"type":"session","id":"live"}"#).write(to: url)
        var parsed = try #require(UsageLoader.originalFile(url.path, kind: .harness))
        parsed.indexIdentity = LedgerFileIdentity(url)
        let tail = BoostTail(), root = BoostTail.Root(path: folder.path, client: .harness)
        let book = PriceBook(rules: [], usdToCny: 7, display: .usd)
        let reply = try frame(#"{"type":"assistant/message","time":2000000,"data":{"turn":1,"usage":{"inputTokens":15,"outputTokens":5},"message":{"id":"new"}}}"#)
        let stream = try FileHandle(forWritingTo: url)
        defer { try? stream.close() }
        try stream.seekToEnd()
        try stream.write(contentsOf: reply.prefix(reply.count / 2))
        func read() async -> BoostTail.Batch {
            await tail.read(paths: [url.path], roots: [root], cache: [url.path: parsed], catalog: .init(),
                            scope: .vendor(.deepseek), since: .distantPast, book: book)
        }
        let partial = await read()
        #expect(partial.rows.isEmpty && partial.requiresScan)
        try stream.write(contentsOf: reply.dropFirst(reply.count / 2))
        let complete = await read()
        #expect(complete.rows.map(\.id) == ["dsh|new"] && complete.rows.map(\.tokens) == [20])
        #expect(await read().rows.isEmpty)
        let sessions = folder.appending(path: "sessions")
        try fm.createDirectory(at: sessions, withIntermediateDirectories: false)
        let ledgerFile = sessions.appending(path: "session.jsonl.zstd")
        try frame(#"{"type":"session","id":"live"}"#).write(to: ledgerFile)
        let config = LoadConfig(claudeEnabled: false, claudePath: "", codexEnabled: false, codexPath: "", codexArchived: false,
                                harnessEnabled: true, harnessPath: sessions.path, chatEnabled: false)
        let receipts = SearchReceiptStore(file: folder.appending(path: "no-receipts"))
        func scan(_ previous: [String: FileParse]) -> LoadResult {
            UsageLoader.load(config: config, cache: previous, receiptStore: receipts)
        }
        let before = scan([:])
        let ledgerStream = try FileHandle(forWritingTo: ledgerFile)
        try ledgerStream.seekToEnd()
        try ledgerStream.write(contentsOf: reply)
        try ledgerStream.close()
        let grown = scan(before.cache), rebuilt = scan([:])
        #expect(grown.events.map(\.recordID) == complete.rows.map(\.id))
        #expect(grown.events.map(\.total) == rebuilt.events.map(\.total) && grown.events.map(\.total) == [20])
        #expect(grown.cache.values.first?.harness?.decodedBytes == rebuilt.cache.values.first?.harness?.decodedBytes)
        try Data().write(to: folder.appending(path: "session.v2.jsonl"))
        try stream.write(contentsOf: reply)
        #expect(await read().rows.isEmpty)
    }
}
