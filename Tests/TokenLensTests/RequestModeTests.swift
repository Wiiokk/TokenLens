import Foundation
import Testing
@testable import TokenLens

struct RequestModeTests {
    private func append(_ lines: String, to file: inout FileParse, kind: Client = .harness) {
        UsageLoader.consume(Data((lines + "\n").utf8), into: &file, kind: kind)
    }

    @Test func codexTurnEvidenceSurvivesInterleavingAndPriorityFallback() throws {
        var file = FileParse(modified: .now, size: 0)
        append(#"""
        {"type":"session_meta","timestamp":"2026-12-01T01:00:00Z","payload":{"id":"s"}}
        {"type":"turn_context","timestamp":"2026-12-01T01:00:01Z","payload":{"turn_id":"a","model":"gpt-6.3-astra","effort":"ultra","service_tier":"fast","collaboration_mode":{"mode":"plan"}}}
        {"type":"turn_context","timestamp":"2026-12-01T01:00:02Z","payload":{"turn_id":"b","model":"gpt-6.3-astra","collaboration_mode":{"settings":{"reasoning_effort":"max"}}}}
        {"type":"token_usage_record","timestamp":"2026-12-01T01:00:03Z","payload":{"turn_id":"a","response_id":"first","service_tier":"default","usage":{"input_tokens":4}}}
        {"type":"token_usage_record","timestamp":"2026-12-01T01:00:04Z","payload":{"turn_id":"b","response_id":"second","usage":{"input_tokens":6,"service_tier":"priority"}}}
        {"type":"token_usage_record","timestamp":"2026-12-01T01:00:05Z","payload":{"turn_id":"c","response_id":"third","usage":{"input_tokens":8}}}
        """#, to: &file, kind: .codex)
        let rows = file.events.map(\.event.mode)
        try #require(rows.count == 3)
        #expect(rows[0].effort == "ultra" && rows[0].requestedSpeed == "fast" && rows[0].speed == "default")
        #expect(rows[0].collaboration == "plan" && rows[0].effortDate != nil)
        #expect(rows[1].effort == "max" && rows[1].requestedSpeed == nil && rows[1].speed == "priority")
        #expect(rows[2] == .unknown)
    }

    @Test func claudeRepeatedDiagnosticsAreNotExtraTokensOrExtraThinkingTime() throws {
        var file = FileParse(modified: .now, size: 0)
        append(#"""
        {"type":"assistant","timestamp":"2026-12-01T01:00:00Z","sessionId":"c","uuid":"u","effort":"max","thinkingDurationMs":1234,"message":{"id":"a","model":"claude-opus-5-5","usage":{"speed":"fast","input_tokens":100,"output_tokens":20},"diagnostics":{"cache_miss_reason":{"type":"messages_changed","cache_missed_input_tokens":64}}}}
        {"type":"assistant","timestamp":"2026-12-01T01:00:01Z","sessionId":"c","uuid":"v","thinkingDurationMs":1234,"message":{"id":"a","model":"claude-opus-5-5","usage":{"service_tier":"standard","output_tokens":30}}}
        """#, to: &file, kind: .claudeCode)
        let event = try #require(file.events.first?.event)
        #expect(file.events.count == 1 && event.total == 130 && event.fast)
        #expect(event.mode.speed == "fast" && event.mode.effort == "max" && event.mode.thinkingMs == 1234)
        #expect(event.mode.cacheIssue == "messages_changed" && event.mode.cacheMissedTokens == 64)
    }

    @Test func deepSeekEffortMappingRequiresExplicitCompatibleAPIField() throws {
        var file = FileParse(modified: .now, size: 0)
        append(#"""
        {"type":"session","id":"s"}
        {"type":"request/header","time":1001,"data":{"header":{"config":{"model":"deepseek-flash","reasoningEffort":"xhigh"}}}}
        {"type":"assistant/message","time":1100,"data":{"turn":1,"step":0,"message":{"id":"a"},"usage":{"inputTokens":4}}}
        {"type":"assistant/message","time":1200,"data":{"turn":1,"step":1,"message":{"id":"b"},"usage":{"prompt_tokens":5,"reasoning_effort":"xhigh"}}}
        {"type":"assistant/message","time":1300,"data":{"turn":1,"step":2,"message":{"id":"c"},"usage":{"prompt_tokens":6,"reasoning_effort":"minimal"}}}
        {"type":"assistant/message","time":1400,"data":{"turn":1,"step":3,"message":{"id":"d","source":{"model":"deepseek-v4-pro","reasoning":{"effort":"ultra"}}},"usage":{"input_tokens":7,"input_tokens_details":{}}}}
        {"type":"assistant/message","time":1500,"data":{"turn":1,"step":4,"message":{"id":"e","source":{"model":"deepseek-v4-pro","reasoning":{"effort":"none"}}},"usage":{"input_tokens":7,"input_tokens_details":{}}}}
        """#, to: &file)
        #expect(file.events.map(\.event.mode.effort) == ["xhigh", "high", "low", "max", "none"])
        #expect(file.events.last?.event.mode.thinking == "disabled")
        #expect(file.events.allSatisfy { $0.event.mode.speed == nil })
    }

    @Test func unknownDiagnosticsStayPrivateAndUnassignedTokensAreNotBilled() throws {
        var mode = RequestMode()
        mode.absorbClaude([:], message: ["diagnostics": ["cache_miss_reason": ["type": "PRIVATE"]]], usage: [:], at: .now)
        #expect(mode.cacheIssue == "unknown")
        #expect(!String(decoding: try JSONEncoder().encode(mode), as: UTF8.self).contains("PRIVATE"))
        var file = FileParse(modified: .now, size: 0)
        append(#"""
        {"type":"session","id":"s"}
        {"type":"assistant/message","time":1500,"data":{"turn":1,"step":0,"message":{"id":"a","source":{"model":"deepseek-flash"}},"usage":{"inputTokens":10,"cacheReadTokens":7,"outputTokens":4,"reasoningTokens":2,"totalTokens":24}}}
        """#, to: &file)
        let event = try #require(file.events.first?.event)
        #expect(event.total == 21 && event.mode.unattributedTokens == 3)
    }

    @Test func antigravityStepCarriesEffortIntoExecutionWithoutGuessingSpeed() throws {
        var file = FileParse(modified: .now, size: 0)
        file.antigravitySession = "sample"
        append(#"""
        {"type":"USER_INPUT","step_index":0,"status":"DONE","created_at":"2026-12-01T01:00:00Z"}
        {"type":"PLANNER_RESPONSE","step_index":1,"status":"DONE","created_at":"2026-12-01T01:00:01Z","model":"gemini-4-hydrogen-high","input_tokens":1,"output_tokens":3}
        {"type":"PLANNER_RESPONSE","step_index":2,"status":"DONE","created_at":"2026-12-01T01:00:02Z","model":"Gemini 4 Hydrogen (Extra)","input_tokens":1,"output_tokens":3}
        {"type":"PLANNER_RESPONSE","step_index":3,"status":"DONE","created_at":"2026-12-01T01:00:03Z","model":"gemini-3.8-flash","input_tokens":3,"output_tokens":4}
        """#, to: &file, kind: .antigravity)
        #expect(file.events.map(\.event.mode.effort) == ["high", "xhigh", nil])
        #expect(file.events.allSatisfy { $0.event.mode.speed == nil })
        let snap = ExecutionSnapshot.build(ledger: file.execution, events: file.events.map(\.event), costs: [],
            interval: DateInterval(start: .distantPast, end: .distantFuture), vendor: .google)
        #expect(snap.matrix.first?.effort == "mixed")
    }

    @Test func harnessCacheRoundTripPreservesModeWithoutLeakingQuestions() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = folder.appending(path: "session.jsonl")
        let lines = #"""
        {"type":"session","id":"s"}
        {"type":"turn/start","time":1000,"data":{"turn":1}}
        {"type":"request/header","time":1001,"data":{"header":{"config":{"model":"deepseek-flash","reasoningEffort":"high","speed":"fast","private":"PRIVATE"}}}}
        {"type":"assistant/message","time":1100,"data":{"turn":1,"step":1,"message":{"id":"one","source":{"model":"deepseek-flash"}},"usage":{"inputTokens":2}}}
        {"type":"tool/call","time":1200,"data":{"name":"ask_user_question","callId":"ask","turn":1,"step":1,"arguments":"PRIVATE"}}
        """#
        try Data(lines.utf8).write(to: source)
        var file = FileParse(modified: .now, size: 0)
        append(lines, to: &file)
        let index = LedgerIndex(directory: folder.appending(path: "cache"))
        let identity = try #require(LedgerFileIdentity(source))
        index.write(file, path: source.path, kind: .harness, identity: identity)
        file = try #require(index.read(path: source.path, kind: .harness, identity: identity))
        #expect(file.harness?.activity.approvalRequests.count == 1)
        #expect(!String(decoding: try JSONEncoder().encode(file.harness), as: UTF8.self).contains("PRIVATE"))
        append(#"""
        {"type":"model/selection","time":1300,"data":{"model":"deepseek-flash","reasoningEffort":"max"}}
        {"type":"assistant/message","time":1400,"data":{"turn":1,"step":2,"message":{"id":"two"},"usage":{"inputTokens":3}}}
        {"type":"tool/result","time":1500,"data":{"turn":1,"message":{"toolCallId":"other","isError":true}}}
        """#, to: &file)
        #expect(file.harness?.activity.approvalRequests.count == 1)
        #expect(file.events.map(\.event.mode.effort) == ["high", "max"])
        #expect(file.events.first?.event.mode.requestedSpeed == "fast")
        #expect(file.events.allSatisfy { $0.event.mode.speed == nil })
        append(#"{"type":"tool/result","time":1550,"data":{"turn":1,"message":{"toolCallId":"ask","isError":false}}}"#, to: &file)
        #expect(file.harness?.activity.approvalRequests.isEmpty == true && file.harness?.activity.approvalSpans.count == 1)
    }

    @Test func timedQuestionStaysPendingUntilItsOwnReply() {
        var file = FileParse(modified: .now, size: 0)
        append(#"""
        {"type":"session","id":"s"}
        {"type":"turn/start","time":1000,"data":{"turn":1}}
        {"type":"tool/call","time":1100,"data":{"name":"ask_user_question","callId":"a","turn":1}}
        {"type":"tool/result","time":1200,"data":{"turn":1,"message":{"toolCallId":"a","content":[{"type":"text","text":"{\"pending\":true,\"callId\":\"a\"}"}]}}}
        {"type":"turn/end","time":1250,"data":{"turn":1}}
        {"type":"user/message","time":1300,"data":{"source":{"kind":"user-question-reply","callId":"b"}}}
        """#, to: &file)
        #expect(file.harness?.activity.approvalRequests.count == 1)
        append(#"{"type":"user/message","time":1350,"data":{"source":{"kind":"user-question-reply","callId":"a"}}}"#, to: &file)
        #expect(file.harness?.activity.approvalRequests.isEmpty == true)
        #expect(file.execution.activities.values.first?.status == "answered")
    }

    @Test func harnessLocalBlocksAndRetryDelaysAreNeitherReceiptsNorExtraModelUsage() throws {
        var file = FileParse(modified: .now, size: 0)
        append(#"""
        {"type":"session","id":"s"}
        {"type":"turn/start","time":1000,"data":{"turn":1}}
        {"type":"session/title-llm-request","time":1110,"data":{"reasoningEffort":"off"}}
        {"type":"llm/retry","time":1200,"data":{"turn":1,"step":0,"retryId":"r"}}
        {"type":"llm/retry-started","time":1400,"data":{"turn":1,"step":0,"retryId":"r"}}
        {"type":"assistant/message","time":1500,"data":{"turn":1,"step":0,"message":{"id":"a","source":{"model":"deepseek-flash"},"content":[{"type":"tool-call","id":"a","name":"web_fetch"},{"type":"tool-call","id":"b","name":"web_fetch"}]},"usage":{"inputTokens":10}}}
        {"type":"tool/call","time":1600,"data":{"turn":1,"step":0,"name":"web_fetch","callId":"a"}}
        {"type":"tool/call","time":1601,"data":{"turn":1,"step":0,"name":"web_fetch","callId":"b"}}
        {"type":"tool/result","time":1700,"data":{"turn":1,"step":0,"message":{"toolCallId":"a","isError":true},"error":{"code":"WEB_BLOCKED_URL"}}}
        {"type":"tool/result","time":1701,"data":{"turn":1,"step":0,"message":{"toolCallId":"a","isError":true},"error":{"code":"WEB_BLOCKED_URL"}}}
        {"type":"tool/result","time":1702,"data":{"turn":1,"step":0,"message":{"toolCallId":"b","isError":true},"error":{"code":"WEB_PROVIDER_ERROR"}}}
        {"type":"tool/call","time":1750,"data":{"turn":1,"step":0,"name":"read_image","callId":"c"}}
        {"type":"tool/result","time":1800,"data":{"turn":1,"step":0,"message":{"toolCallId":"c"}}}
        """#, to: &file)
        let event = try #require(file.events.first?.event)
        #expect(file.events.count == 1 && event.total == 10 && event.mode.purpose == "重试后响应")
        #expect(event.deepSeekWeb?.blocked == 1 && event.deepSeekWeb?.unverified == 1 && event.webCalls == 1)
        #expect(file.execution.activities.values.contains { $0.kind == .retry && abs(($0.durationMs ?? 0) - 200) < 0.1 })
        #expect(file.execution.activities.values.contains { $0.kind == .image })
        #expect(file.execution.activities.values.contains { $0.kind == .auxiliary })
    }
}
