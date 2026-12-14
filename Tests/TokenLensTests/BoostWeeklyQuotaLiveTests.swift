import Foundation
import Testing
@testable import TokenLens

struct BoostWeeklyQuotaLiveTests {
    @Test func confirmedAppendsMoveTheHundredthsWhileTheReportedWindowStaysFlat() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let file = sessions.appending(path: "writer.jsonl")
        let writer = "thread", account = LedgerIndex.key("fixture")
        let start = Date(timeIntervalSince1970: floor(Date.now.timeIntervalSince1970) - 23 * 60)
        let reset = start.addingTimeInterval(7 * 86_400).timeIntervalSince1970
        let fixture = UsageTests()

        func quota(_ minute: Int, used: Int, cumulative: Int, tokens: Int = 0) throws -> Data {
            let limits: [String: Any] = ["limit_id": "codex", "account_id": "fixture",
                                         "primary": ["used_percent": used, "window_minutes": 10_080, "resets_at": reset]]
            let info = ["total_token_usage": ["total_tokens": cumulative],
                        "last_token_usage": ["input_tokens": tokens * 9 / 10, "output_tokens": tokens / 10]]
            return try fixture.line("event_msg", ["type": "token_count", "info": info, "rate_limits": limits],
                                    at: start.addingTimeInterval(Double(minute * 60)))
        }

        func response(_ minute: Int, _ tokens: Int) throws -> Data {
            try fixture.line("token_usage_record", ["thread_id": writer, "response_id": "r-\(minute)", "model": "gpt-5",
                "usage": ["input_tokens": tokens * 9 / 10, "output_tokens": tokens / 10, "cached_input_tokens": 0]],
                at: start.addingTimeInterval(Double(minute * 60)))
        }

        var data = try fixture.line("session_meta", ["id": writer, "model_provider": "openai", "account_scoped": true,
                                                      "creator_account_id": "fixture"], at: start)
        data += try quota(0, used: 30, cumulative: 1)
        var cumulative = 1
        for interval in 0..<2 {
            for (minute, tokens) in [(2, 300), (5, 400), (9, 300)] {
                let when = interval * 10 + minute
                cumulative += tokens
                data += try response(when, tokens)
                data += try quota(when, used: 30 + interval, cumulative: cumulative, tokens: tokens)
            }
            data += try quota((interval + 1) * 10, used: 31 + interval, cumulative: cumulative)
        }
        try data.write(to: file)
        let reader = CodexQuotaTail()
        let baseline = try #require(await reader.read([file.path], root: root.path).first)
        var index = CodexQuotaLog(root: root.path)
        for row in baseline.samples { index.add(row) }
        for receipt in baseline.work { index.work.add(receipt) }

        let (stream, continuation) = AsyncStream<CodexQuotaTail.Update>.makeStream()
        defer { continuation.finish() }
        let watch = BoostFileWatch { paths in
            Task { for update in await reader.read(paths, root: root.path) { continuation.yield(update) } }
        }
        defer { withExtendedLifetime(watch) {} }
        watch.track([file.path])
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()

        for (minute, expected) in [(21, 67.99), (22, 67.98)] {
            cumulative += 10
            let written = try response(minute, 10) + quota(minute, used: 32, cumulative: cumulative, tokens: 10)
            try handle.write(contentsOf: written)
            let update = await withTaskGroup(of: CodexQuotaTail.Update?.self) { group in
                group.addTask { for await value in stream { return value }; return nil }
                group.addTask { try? await Task.sleep(for: .seconds(5)); return nil }
                let result = await group.next() ?? nil
                group.cancelAll()
                return result
            }
            let added = try #require(update)
            #expect(added.samples.map { $0.windows.first?.usedPercent } == [32])
            #expect(added.work.count == 1 && added.work.first?.status == .confirmed)
            for row in added.samples { index.add(row) }
            for receipt in added.work { index.work.add(receipt) }
            let now = start.addingTimeInterval(Double(minute * 60) + 1)
            // During a full scan the same receipt can still be present in the live overlay.
            let work = index.work.history(account: account, adding: added.work, allowProvisional: true, now: now)
            #expect(work.count == minute - 14)
            let report = try #require(index.reports(direct: nil).first)
            let window = try #require(report.snapshot.windows.first)
            let forecast = CodexQuotaForecast.build(report: report, window: window, root: root.path,
                                                   readings: index.history(direct: []), work: work, at: now, boosted: true)
            let estimate = try #require(forecast.estimate)
            #expect(window.remainingPercent == 68)
            #expect(abs(estimate.remaining - expected) < 0.0001)
        }
    }
}
