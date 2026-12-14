import Foundation
import Testing
@testable import TokenLens

struct ClaudeIntegrationTests {
    @Test func interleavedAndReplayedBlocksReconcileAcrossReads() throws {
        let request = #"{"sessionId":"s","type":"api-request","timestamp":"2026-01-01T00:00:00Z"}"#
        let first = #"{"type":"assistant","uuid":"a1","sessionId":"s","timestamp":"2026-01-01T00:00:01Z","requestId":"r1","message":{"id":"a","model":"claude-test","usage":{"input_tokens":30,"output_tokens":4,"cache_creation_input_tokens":40},"content":[{"type":"thinking","thinking":"abc"}]}}"#
        let other = #"{"type":"assistant","uuid":"b1","sessionId":"s","timestamp":"2026-01-01T00:00:03Z","requestId":"r2","message":{"id":"b","model":"claude-test","usage":{"output_tokens":10},"content":[]}}"#
        let final = #"{"type":"assistant","uuid":"a2","sessionId":"s","timestamp":"2026-01-01T00:00:05Z","requestId":"r1","message":{"id":"a","model":"claude-test","stop_reason":"end_turn","usage":{"output_tokens":11,"output_tokens_details":{"thinking_tokens":3},"cache_creation":{"ephemeral_1h_input_tokens":12,"ephemeral_5m_input_tokens":28},"server_tool_use":{"web_search_requests":2,"web_fetch_requests":1}},"content":[{"type":"tool_use","name":"test-tool"}]}}"#
        let cost = #"{"type":"cost-state","sessionId":"s","startTime":1767225600000,"modelUsage":{"claude-test":{"inputTokens":30,"outputTokens":21,"cacheCreationInputTokens":40}}}"#
        func data(_ rows: [String]) -> Data { Data((rows.joined(separator: "\n") + "\n").utf8) }
        let head = data([request, first])
        let tail = data([request.replacingOccurrences(of: "00:00:00", with: "00:00:02"), other, final, first, cost])
        var incremental = FileParse(modified: .now, size: head.count)
        ClaudeParser.parse(head, into: &incremental)
        incremental.offset = head.count
        ClaudeParser.parse(tail, into: &incremental)
        var full = FileParse(modified: .now, size: head.count + tail.count)
        ClaudeParser.parse(head + tail, into: &full)

        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "session.jsonl")
        try (head + tail).write(to: file)
        let index = LedgerIndex(directory: directory.appending(path: "index"))
        let identity = try #require(LedgerFileIdentity(file))
        index.write(full, path: file.path, kind: .claudeCode, identity: identity)
        let restored = try #require(index.read(path: file.path, kind: .claudeCode, identity: identity))
        for slice in [full, incremental, restored] {
            #expect(slice.events.map(\.key) == ["cc|a|r1", "cc|b|r2"])
            let event = try #require(slice.events.first?.event)
            #expect(event.input == 30 && event.output == 11 && event.write5m == 28 && event.write1h == 12)
            #expect(event.thinking == 3 && event.searches == 2 && event.webCalls == 3)
            #expect(event.latencyMs == 5000 && slice.events.last?.event.latencyMs == 1000)
            #expect(event.detail?.stopReason == "end_turn" && event.detail?.reasoningChars == 3)
            #expect(slice.costStates.first?.at == OfficialUsage.date("2026-01-01T00:00:05Z"))
            let (_, reconciliation) = HiddenUsage.reconstruct(files: [file.path: slice])
            #expect(reconciliation.reportedTokens == 91 && reconciliation.loggedTokens == 91)
        }
        var selected = try #require(restored.events.first?.event)
        selected.recordID = "cc|a|r1"
        #expect(UsageLoader.originalDetail(for: selected)?.tools == ["test-tool"])
    }

    @Test func compactionCostsConserveTokensAndReplaceReplayedEstimates() {
        let t = Date(timeIntervalSince1970: 1000)
        var closed = FileParse(modified: t, size: 0)
        func compact(_ session: String, _ pre: Int, _ dt: Double) -> Compaction {
            Compaction(date: t.addingTimeInterval(dt), sessionId: session, trigger: "auto",
                       preTokens: pre, postTokens: 0, durationMs: 0)
        }
        for pre in [0, 400] {
            let first = compact("a", pre, 1), second = compact("a", pre, 2), other = compact("b", pre, 1)
            closed.compactions = [first, second, other]
            closed.costStates = [CostState(sessionId: "a", at: t.addingTimeInterval(3), startTime: t,
                                           totalUSD: 0, usage: ["claude-test": [97, 101, 3, 0]])]
            var replay = FileParse(modified: t, size: 0)
            replay.compactions = [first]
            let (rows, stats) = HiddenUsage.reconstruct(files: ["a.jsonl": closed, "b.jsonl": replay])
            let known = rows.filter { $0.event.kind == .compaction }.map(\.event)
            #expect(known.count == 2 && known.allSatisfy { $0.sessionId == "a" })
            #expect(known.map(\.input).reduce(0, +) == 97 && known.map(\.output).reduce(0, +) == 101)
            #expect(known.map(\.cacheRead).reduce(0, +) == 3 && stats.hiddenTokens == 201)
            let estimates = rows.filter { $0.event.kind == .compactionEstimate }.map(\.event)
            #expect(estimates.count == 1 && stats.estimated == 1)
            #expect(estimates.first?.sessionId == "b" && estimates.first?.model == "claude-unknown")
        }
    }

    @Test func snapshotsOnlyReconcileCompactionsAlreadyInTheTranscript() {
        let timestamp = "2026-01-01T00:00:"
        let assistant = #"{"type":"assistant","sessionId":"s","timestamp":"\#(timestamp)01Z","message":{"id":"a","model":"claude-test","usage":{"input_tokens":1}}}"#
        let compact = #"{"type":"system","subtype":"compact_boundary","sessionId":"s","timestamp":"\#(timestamp)02Z","compactMetadata":{"preTokens":1234}}"#
        func snapshot(_ input: Int) -> String {
            #"{"type":"cost-state","sessionId":"s","startTime":1767225600000,"modelUsage":{"claude-test":{"inputTokens":\#(input)}}}"#
        }
        var file = FileParse(modified: .now, size: 0)
        ClaudeParser.parse(Data([assistant, snapshot(251), compact, snapshot(951)].joined(separator: "\n").utf8), into: &file)
        let (rows, _) = HiddenUsage.reconstruct(files: ["a.jsonl": file])
        #expect(rows.filter { $0.event.kind == .background }.map { $0.event.input } == [250])
        #expect(rows.filter { $0.event.kind == .compaction }.map { $0.event.input } == [700])
    }

    @Test func missingAggregateStillAccountsForBothCacheDurations() throws {
        let row = #"{"type":"assistant","sessionId":"s","timestamp":"2026-01-01T00:00:00Z","message":{"model":"claude-test","usage":{"cache_creation":{"ephemeral_1h_input_tokens":14,"ephemeral_5m_input_tokens":6}}}}"#
        var result = FileParse(modified: .now, size: 0)
        ClaudeParser.parse(Data(row.utf8), into: &result)
        let event = try #require(result.events.first?.event)
        #expect(event.write1h == 14 && event.write5m == 6 && event.total == 20)
    }

    @Test func quotaMissingOrInvalidDiffersFromOfficialZero() {
        func parse(_ json: String) -> OfficialUsage? { OfficialUsage.parse(Data(json.utf8), at: .now) }
        #expect(parse(#"{"five_hour":null,"seven_day":{}}"#) == nil)
        #expect(parse(#"{"five_hour":{"utilization":true},"seven_day":{"utilization":101}}"#) == nil)
        #expect(parse(#"{"five_hour":{"utilization":-1},"seven_day":{"utilization":0}}"#)?.sevenDay?.percent == 0)
        #expect(parse(#"{"seven_day_sonnet":{"utilization":31.5}}"#)?.sevenDaySonnet?.percent == 31.5)
        let now = Date()
        let before = PlanSample(date: now.addingTimeInterval(-60), fiveHour: nil, sevenDay: 3, accountKey: "a")
        let after = PlanSample(date: now, fiveHour: nil, sevenDay: 93, accountKey: "b")
        #expect(UsageStore.untrackedQuota(samples: [before, after], events: [], costs: [], costPerPoint: nil, now: now).isEmpty)
    }

    @Test func chatReplyEstimatesStayInspectableOutsideMeasuredTimeline() {
        let start = Date(timeIntervalSince1970: 1_000)
        let book = PriceBook(rules: [], usdToCny: 7, display: .usd)
        func event(_ index: Int, _ client: Client, _ kind: EventKind = .request) -> UsageEvent {
            var e = UsageEvent(date: start.addingTimeInterval(Double(index)), sessionId: "s", project: "p",
                               model: "claude-test", vendor: .anthropic, client: client, input: 3, output: 7,
                               write5m: 0, write1h: 0, cacheRead: 0, fast: false)
            e.recordID = String(index); e.kind = kind
            return e
        }
        let events = [event(0, .chat), event(1, .claudeCode), event(2, .chat), event(3, .claudeCode, .compactionEstimate)]
        let filtered = SessionTimeline.build(events: events, costs: [.unknown, .complete(1), .unknown, .unknown], metas: [:], compactions: [],
                   sessionID: "s", interval: DateInterval(start: start.addingTimeInterval(1), duration: 3), vendor: .anthropic, book: book)
        let plot = TimelinePlotRows(filtered)
        #expect(plot.rows.map(\.id) == ["1"] && plot.overview.map(\.id) == ["1"])
        #expect(plot.estimated.map(\.id) == ["2"] && plot.estimated.first?.feed.client == .chat)
        #expect(filtered.estimatedReplies == 1 && filtered.estimatedReplyTokens == 10 && filtered.measuredRequests == 1)
        #expect(filtered.totals.total == 30 && filtered.totals.hiddenTokens == 10 && filtered.totals.unpriced == 2)
        let full = SessionTimeline.build(events: events, costs: [.unknown, .complete(1), .unknown, .unknown], metas: [:], compactions: [],
                                         sessionID: "s", interval: nil, vendor: .anthropic, book: book)
        #expect(TimelinePlotRows(full).estimated.map(\.id) == ["0", "2"])
        #expect(full.measuredRequests == 1 && full.estimatedReplies == 2 && full.totals.total == 40)
    }

    @Test func chatUsesReplyModelAndCountsEachBranchOnce() {
        let prompt = ["uuid": "h", "sender": "human", "text": "a"]
        let reply = ["uuid": "b", "sender": "assistant", "parent_message_uuid": "h", "created_at": "2026-01-01T00:00:00Z", "model": "claude-one", "text": "b"]
        let retry = ["uuid": "c", "sender": "assistant", "parent_message_uuid": "h", "created_at": "2026-01-01T00:00:00Z", "text": "c"]
        let turns = ChatLedger.turns(in: ["model": "claude-two", "chat_messages": [prompt, reply, retry, reply]])
        #expect(turns.map(\.id) == ["b", "c"])
        #expect(turns.map(\.model) == ["claude-one", "claude-two"])
        #expect(turns.map(\.input) == [1, 1] && turns.map(\.cacheRead) == [0, 0])
    }
}
