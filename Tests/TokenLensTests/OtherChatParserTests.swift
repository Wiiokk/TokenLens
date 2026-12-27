import Foundation
import Testing
@testable import TokenLens

struct OtherChatParserTests {
    private func parse(_ json: String, _ client: Client = .harness, tools: Bool = false) throws -> [ArchiveMessage] {
        let input = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        return OtherChatParser.parse(input, client: client, tools: tools)
    }

    @Test func harnessPreservesVisibleTextAndSkipsInjectedContext() throws {
        let prompt = try parse(#"{"type":"user/message","time":1700000000000,"data":{"message":{"source":{"kind":"user"},"content":[{"type":"text","text":"问题一"},{"type":"image","text":"secret","data":"secret"},{"type":"text","text":"问题二"}]}}}"#)
        #expect(prompt.count == 1 && prompt.first?.role == .user)
        #expect(prompt.first?.text == "问题一\n问题二")
        #expect(prompt.first?.date == Date(timeIntervalSince1970: 1_700_000_000))
        let reply = try parse(#"{"type":"assistant/message","data":{"message":{"id":"r","content":[{"type":"reasoning","text":"secret"},{"type":"text","text":"公开答案"},{"type":"text","hidden":true,"text":"secret"},{"type":"encrypted","text":"secret"}]},"stream":[{"type":"text-chunks","texts":["duplicate"]}]}}"#)
        #expect(reply.count == 1 && reply.first?.role == .assistant)
        #expect(reply.first?.text == "公开答案")
        for origin in ["agent-instructions", "goal-continuation", "compact-checkpoint", "file-change"] {
            let injected = #"{"type":"user/message","data":{"source":{"kind":"\#(origin)"},"content":"secret"}}"#
            #expect(try parse(injected, tools: true).isEmpty)
        }
        for event in ["system/message", "developer/message", "assistant/attempt", "request/context", "compaction/summary"] {
            #expect(try parse(#"{"type":"\#(event)","data":{"content":"secret"}}"#, tools: true).isEmpty)
        }
    }

    @Test func harnessSupportsDirectAndNestedMessagesAndSettledTextRunsOnly() throws {
        let line = #"{"type":"user/message","data":{"content":"  original\n  spacing"}}"#
        #expect(try parse(line).first?.text == "  original\n  spacing")
        #expect(try parse(line, .codex).isEmpty)
        let stream = #"{"type":"assistant/message","time":false,"data":{"stream":[{"type":"text-chunks","texts":["你","好"]},{"type":"reasoning-chunks","texts":["secret"]},{"type":"tool-call-chunks","args":["secret"]}]}}"#
        let reply = try parse(stream)
        #expect(reply.first?.date == nil && reply.first?.text == "你好")
        #expect(try parse(#"{"type":"assistant/message","data":{"message":{"role":"developer","content":"secret"}}}"#).isEmpty)
    }

    @Test func questionsAndSelectedOrTypedRepliesAreConversationWithoutTools() throws {
        let call = #"{"type":"tool/call","data":{"callId":"q","name":"ask_user_question","arguments":"{\"questions\":[{\"id\":\"a\",\"question\":\"Which?\",\"options\":[{\"label\":\"A\"},{\"label\":\"B\"}]}]}"}}"#
        let prompt = try parse(call)
        #expect(prompt.count == 1 && prompt.first?.role == .assistant && prompt.first?.text == "Which?\nA\nB")
        let result = #"{"type":"tool/result","data":{"name":"ask_user_question","message":{"toolCallId":"q","content":[{"type":"text","text":"{\"answers\":[{\"id\":\"a\",\"selected\":[\"B\"],\"custom\":\"and C\"}]}"}]}}}"#
        let response = try parse(result)
        #expect(response.count == 1 && response.first?.role == .user && response.first?.text == "B\nand C")
        let late = #"{"type":"user/message","data":{"source":{"kind":"user-question-reply","callId":"q"},"content":"{\"kind\":\"answer_to_pending_question\",\"tool\":\"ask_user_question\",\"callId\":\"q\",\"questions\":[{\"question\":\"old\"}],\"answers\":[{\"selected\":[\"B\"],\"custom\":\"and C\"}]}"}}"#
        let submitted = try parse(late)
        #expect(submitted.first?.text == response.first?.text && submitted.first?.sourceID == response.first?.sourceID)
        let skipped = #"{"type":"tool/result","data":{"name":"ask_user_question","message":{"content":"{\"answers\":[{\"selected\":[]}]}"}}}"#
        #expect(try parse(skipped, tools: true).isEmpty)
        let pending = #"{"type":"tool/result","data":{"name":"ask_user_question","message":{"content":"{\"pending\":true,\"message\":\"private\"}"}}}"#
        #expect(try parse(pending, tools: true).isEmpty)
        let ambiguous = result.replacingOccurrences(of: #""name":"ask_user_question","#, with: "")
        #expect(try parse(ambiguous).isEmpty)
        #expect(try parse(ambiguous, tools: true).first?.role == .tool)
    }

    @Test func harnessToolCallsAreOptInAndHaveSharedIdentity() throws {
        let reply = #"{"type":"assistant/message","data":{"message":{"content":[{"type":"text","text":"Checking"},{"type":"tool-call","id":"t","name":"bash","arguments":"{\"command\":\"pwd\",\"env\":\"secret\"}"}]}}}"#
        let call = #"{"type":"tool/call","data":{"callId":"t","name":"bash","arguments":"{\"command\":\"pwd\"}"}}"#
        let output = #"{"type":"tool/result","data":{"message":{"role":"tool","toolCallId":"t","content":[{"type":"text","text":"demo"},{"type":"image","data":"secret"}]},"meta":{"private":"secret"}}}"#
        #expect(try parse(reply).map(\.text) == ["Checking"])
        #expect(try parse(call).isEmpty)
        #expect(try parse(output).isEmpty)
        let embedded = try #require(parse(reply, tools: true).last)
        let separate = try #require(parse(call, tools: true).first)
        let result = try #require(parse(output, tools: true).first)
        #expect(embedded.role == .tool && embedded.text == "bash\npwd")
        #expect(embedded.sourceID != nil && embedded.sourceID == separate.sourceID)
        #expect(result.text == "demo" && result.sourceID != separate.sourceID)
    }

    @Test func antigravityPreservesNativeMessagesButNotMetadataOrCheckpoints() throws {
        let input = #"{"type":"USER_INPUT","step_index":0,"created_at":"2026-12-01T12:00:00.123Z","content":"How?"}"#
        let user = try parse(input, .antigravity)
        #expect(user.count == 1 && user.first?.role == .user && user.first?.text == "How?")
        #expect(user.first?.date != nil)
        let line = #"{"type":"PLANNER_RESPONSE","status":"DONE","step_index":1,"created_at":"2026-12-01T12:01:00Z","content":"Here","thinking":"secret","encrypted_content":"secret","tool_calls":[{"name":"run_command","args":{"command":"pwd","token":"secret"}}]}"#
        let answer = try parse(line, .antigravity)
        #expect(answer.count == 1 && answer.first?.role == .assistant && answer.first?.text == "Here")
        #expect(answer.first?.sourceID != user.first?.sourceID)
        #expect(try parse(line, .antigravity, tools: true).map(\.text) == ["Here", "run_command\npwd"])
        for event in ["CHECKPOINT", "TOKENLENS_TOOL", "TOKENLENS_TURN_END", "SYSTEM", "DEVELOPER"] {
            #expect(try parse(#"{"type":"\#(event)","content":"secret"}"#, .antigravity, tools: true).isEmpty)
        }
        #expect(try parse(#"{"type":"PLANNER_RESPONSE","status":"DONE","input_tokens":7,"output_tokens":5}"#, .antigravity).isEmpty)
        #expect(try parse(#"{"type":"USER_INPUT","content":"data:image/png;base64,AAAA"}"#, .antigravity).isEmpty)
    }

    @Test func antigravityUsesTerminalTextAndOptionalVisibleToolOutputs() throws {
        let delta = #"{"event":"step_update","step_update":{"step_type":"agent_response","state":"DONE","text_delta":"partial"}}"#
        #expect(try parse(delta, .antigravity).isEmpty)
        let final = #"{"event":"result","result":{"response":"final reply","thinking":"secret"}}"#
        #expect(try parse(final, .antigravity).map(\.text) == ["final reply"])
        let tool = #"{"event":"step_update","step_update":{"step_type":"tool","step_index":4,"state":"DONE","tool_info":{"name":"run_command","parameters":{"CommandLine":"echo sample","credentials":"secret"},"output":"sample"}}}"#
        #expect(try parse(tool, .antigravity).isEmpty)
        let result = try parse(tool, .antigravity, tools: true)
        #expect(result.map(\.text) == ["run_command\necho sample", "sample"])
        #expect(result.first?.sourceID != result.last?.sourceID)
    }

    @Test func syntheticSourcesPrivateChannelsAndEditorMetadataStayOut() throws {
        let injected = #"{"type":"user/message","data":{"source":{"kind":"agent-instructions"},"message":{"content":"private"}}}"#
        #expect(try parse(injected, tools: true).isEmpty)
        let nested = #"{"type":"assistant/message","data":{"message":{"content":[{"type":"text","channel":"analysis","text":"hidden"},{"type":"text","text":"answer"}]}}}"#
        #expect(try parse(nested, tools: true).map(\.text) == ["answer"])
        let thought = #"{"type":"assistant/message","data":{"content":"<think>private</think>\nvisible"}}"#
        #expect(try parse(thought).map(\.text) == ["visible"])
        let wrapped = #"{"type":"USER_INPUT","content":"<USER_REQUEST>\nvisible\n</USER_REQUEST>\n<ADDITIONAL_METADATA>private</ADDITIONAL_METADATA>"}"#
        #expect(try parse(wrapped, .antigravity).map(\.text) == ["visible"])
        let hidden = #"{"type":"PLANNER_RESPONSE","planner_response":{"phase":"analysis","content":"private"}}"#
        #expect(try parse(hidden, .antigravity, tools: true).isEmpty)
    }

    @Test func legacyHarnessToolOutputDoesNotReplayPrivateFields() throws {
        let legacy = #"{"type":"tool/result","data":{"message":{"role":"user","content":[{"type":"tool-result","toolCallId":"v3","content":[{"type":"text","text":"{\"stdout\":\"visible\",\"encrypted_content\":\"secret\",\"reasoning\":\"private\"}"}]}]}}}"#
        #expect(try parse(legacy).isEmpty)
        let result = try parse(legacy, tools: true)
        #expect(result.count == 1 && result.first?.role == .tool && result.first?.text == "visible")
    }
}
