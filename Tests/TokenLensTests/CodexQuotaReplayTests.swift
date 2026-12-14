import Foundation
import Testing
@testable import TokenLens

struct CodexQuotaReplayTests {
    private let start = Date(timeIntervalSince1970: floor(Date.now.timeIntervalSince1970) - 600)

    private func reading(after seconds: Int, used: Int, total: Int?, reset: Int = 604_800) throws -> Data {
        let reset = start.timeIntervalSince1970 + Double(reset)
        let limits: [String: Any] = ["limit_id": "codex", "primary": ["used_percent": used, "window_minutes": 10_080,
                                                                      "resets_at": reset]]
        var payload: [String: Any] = ["type": "token_count", "rate_limits": limits]
        if let total {
            payload["info"] = ["total_token_usage": ["total_tokens": total],
                               "last_token_usage": ["input_tokens": 100, "output_tokens": 10]]
        }
        return try UsageTests().line("event_msg", payload, at: start.addingTimeInterval(Double(seconds)))
    }

    @Test func idleWriterCannotRepublishAnOlderPercentageFromItsLastResponse() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "writer.jsonl")
        let initial = try reading(after: 0, used: 9, total: 1_000)
        let repeated = try reading(after: 235, used: 9, total: 1_000)
        let newer = try reading(after: 120, used: 10, total: 300)
        var first = FileParse(modified: start, size: 0)
        var second = FileParse(modified: start, size: 0)
        CodexParser.parse(initial, into: &first)
        CodexParser.parse(newer, into: &second)
        CodexParser.parse(repeated, into: &first)
        var log = CodexQuotaLog(root: root.path)
        for sample in first.quotaHistory + second.quotaHistory { log.add(sample) }
        #expect(first.quotaHistory.count == 1)
        #expect(first.codex?.quota?.observedAt == start)
        #expect(log.reports(direct: nil).first?.snapshot.windows.first?.remainingPercent == 90)

        let reader = CodexQuotaTail()
        try initial.write(to: file)
        let firstRead = await reader.read([file.path], root: root.path)
        #expect(firstRead.first?.samples == first.quotaHistory)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: repeated)
        let update = try #require(await reader.read([file.path], root: root.path).first)
        #expect(update.replayedSamples == 1 && update.samples.isEmpty && update.work.isEmpty && !update.recentActivity)
    }

    @Test func realCounterChangesQuotaOnlyCorrectionsAndNewWindowsRemainVisible() throws {
        var file = FileParse(modified: start, size: 0)
        let initial = try reading(after: 0, used: 9, total: 1_000)
        let repeated = try reading(after: 1, used: 9, total: 1_000)
        let increased = try reading(after: 2, used: 9, total: 1_100)
        let corrected = try reading(after: 3, used: 8, total: 1_100)
        let reset = try reading(after: 4, used: 8, total: 1_100, reset: 700_000)
        let noCounter = try reading(after: 5, used: 8, total: nil, reset: 700_000)
        let authorized = try reading(after: 6, used: 8, total: 1_100, reset: 700_000)
        let response = try UsageTests().line("token_usage_record",
            ["thread_id": "writer", "response_id": "new", "model": "gpt-5",
             "usage": ["input_tokens": 100, "output_tokens": 10]], at: start.addingTimeInterval(7))
        let paired = try reading(after: 7, used: 8, total: 1_100, reset: 700_000)
        let header = try UsageTests().line("session_meta", ["id": "writer", "model_provider": "openai",
                                                            "account_scoped": true, "creator_account_id": "test"], at: start)
        for line in [header, initial, repeated, increased, corrected, reset, noCounter, authorized, response, paired] {
            CodexParser.parse(line, into: &file)
        }
        #expect(file.quotaHistory.map { Int($0.observedAt.timeIntervalSince(start)) } == [0, 2, 3, 4, 5, 6, 7])
        #expect(file.quotaWork.contains { $0.work.id == "new" && $0.status == .confirmed })
    }
}
