import Foundation
import Testing
@testable import TokenLens

struct ChatTextParserTests {
    private typealias Object = [String: Any]

    private func codex(_ payload: Object, kind: String = "response_item", tools: Bool = false) -> [ArchiveMessage] {
        ChatTextParser.parse(["type": kind, "timestamp": "2026-01-01T00:00:00.250Z", "payload": payload],
                             client: .codex, tools: tools)
    }

    @Test func humanTextIsCompleteAndAttachmentsHaveNoRepresentation() throws {
        let text = "# A real heading\n" + String(repeating: "完整内容 한글 日本語\n", count: 250)
        let row = try #require(codex(["type": "message", "role": "user", "content": [
            ["type": "input_text", "text": "<environment_context>IGNORE</environment_context>"],
            ["type": "input_text", "text": text],
            ["type": "input_image", "image_url": "data:image/jpeg;base64,IGNORE"],
            ["type": "local_image", "path": "/IGNORE"]
        ]]).first)
        #expect(row.role == .user)
        #expect(row.text == text)
        #expect(row.date == Date(timeIntervalSince1970: 1_767_225_600.25))
    }

    @Test func progressAndFinalRepliesAreKeptWithoutThinkingOrContext() {
        for phase in ["commentary", "final_answer"] {
            let rows = codex(["type": "message", "role": "assistant", "phase": phase, "content": [
                ["type": "reasoning", "text": "IGNORE"],
                ["type": "output_text", "text": "Progress"],
                ["type": "output_text", "text": "Next"]
            ]])
            #expect(rows.first?.role == .assistant)
            #expect(rows.first?.text == "Progress\nNext")
        }
        for role in ["system", "developer", "tool"] {
            #expect(codex(["type": "message", "role": role, "content": "IGNORE"], tools: true).isEmpty)
        }
        #expect(codex(["type": "reasoning", "encrypted_content": "IGNORE", "summary": "IGNORE"], tools: true).isEmpty)
        #expect(codex(["type": "message", "role": "assistant", "channel": "analysis", "content": "IGNORE"]).isEmpty)
        #expect(codex(["type": "message", "role": "user", "content": "# AGENTS.md instructions for /IGNORE"]).isEmpty)
    }

    @Test func mirrorsAreMarkedForStreamingReconciliation() {
        for type in ["user_message", "agent_message"] {
            let rows = codex(["type": type, "message": "hello"], kind: "event_msg")
            #expect(rows.first?.sourceID?.hasPrefix("fallback:") == true)
            #expect(rows.first?.text == "hello")
        }
        let rows = codex(["type": "item_completed", "item": ["type": "AgentMessage", "content": [
            ["type": "text", "text": "hello"]
        ]]], kind: "event_msg")
        #expect(rows.first?.sourceID?.hasPrefix("fallback:") == true)
        #expect(rows.first?.role == .assistant)
        #expect(codex(["type": "item_completed", "item": ["type": "Reasoning", "text": "IGNORE"]],
                      kind: "event_msg", tools: true).isEmpty)
        #expect(codex(["type": "user_message", "message": "IGNORE", "is_synthetic": true], kind: "event_msg").isEmpty)
    }

    @Test func codexQuestionsAndStructuredRepliesSurviveWithoutToolTranscripts() throws {
        let question = try #require(codex(["type": "function_call", "name": "request_user_input_async",
            "arguments": #"{"questions":[{"question":"Pick one","options":[{"label":"A","description":"First"},"B"]},{"title":"Anything else?"}]}"#
        ]).first)
        #expect(question.role == .assistant)
        #expect(question.text == "Pick one\n• A — First\n• B\nAnything else?")
        let reply = #"<send_user_message_question_reply>[{"questionItemId":"internal","answer":"A"},{"answer":"No"}]</send_user_message_question_reply>"#
        let rows = codex(["type": "message", "role": "user", "content": [["type": "input_text", "text": reply]]])
        #expect(rows.first?.text == "A\nNo")
        #expect(rows.first?.role == .user)
        let sync = codex(["type": "function_call_output", "output": #"{"answers":{"id":{"answers":["first","second"]}}}"#])
        #expect(sync.first?.role == .user)
        #expect(sync.first?.text == "first\nsecond")
        #expect(codex(["type": "function_call_output", "output": #"{"accepted":true}"#]).isEmpty)
        #expect(codex(["type": "function_call_output", "output": #"{"answers":"not a user response"}"#]).isEmpty)
    }

    @Test func codexToolOutputIsOptInAndOnlyKnownTextFieldsAreExported() throws {
        let command: Object = ["type": "function_call", "name": "exec_command", "call_id": "a",
                               "arguments": #"{"cmd":"echo hello","encrypted_content":"IGNORE","env":{"SECRET":"IGNORE"}}"#]
        let output: Object = ["type": "function_call_output", "call_id": "a",
                              "output": #"{"output":"hello","encrypted_content":"IGNORE"}"#]
        #expect(codex(command).isEmpty)
        #expect(codex(output).isEmpty)
        let first = try #require(codex(command, tools: true).first)
        let next = try #require(codex(output, tools: true).first)
        #expect(first.role == .tool)
        #expect(first.text == "exec_command\ncmd = echo hello")
        #expect(next.role == .tool)
        #expect(next.text == "hello")
        #expect(first.sourceID != next.sourceID)
        #expect(codex(["type": "custom_tool_call_output", "output": [
            ["type": "image", "data": "IGNORE"], ["type": "text", "text": "output"]
        ]], tools: true).first?.text == "output")
    }

    @Test func claudePreservesInterleavedContentInOrderWithoutSidechains() {
        let message: Object = ["role": "assistant", "content": [
            ["type": "text", "text": "Step one"],
            ["type": "thinking", "thinking": "IGNORE", "signature": "IGNORE"],
            ["type": "tool_use", "name": "Bash", "input": ["command": "echo 42"]],
            ["type": "redacted_thinking", "data": "IGNORE"],
            ["type": "text", "text": "Step two"]
        ] as [Object]]
        var obj: Object = ["uuid": "row", "timestamp": "2026-01-01T00:00:00Z", "type": "assistant", "message": message]
        let text = ChatTextParser.parse(obj, client: .claudeCode, tools: false)
        #expect(text.map(\.text) == ["Step one", "Step two"])
        #expect(text.first?.date == Date(timeIntervalSince1970: 1_767_225_600))
        let tools = ChatTextParser.parse(obj, client: .claudeCode, tools: true)
        #expect(tools.map(\.text) == ["Step one", "Bash\ncommand = echo 42", "Step two"])
        #expect(Set(tools.compactMap(\.sourceID)).count == 3)
        obj["isSidechain"] = true
        #expect(ChatTextParser.parse(obj, client: .claudeCode, tools: true).isEmpty)
    }

    @Test func claudeUserAnswersAndToolResultsAreDifferentRoles() {
        let question: Object = ["type": "assistant", "message": ["content": [
            ["type": "tool_use", "name": "AskUserQuestion", "input": ["questions": [["question": "Which?"]]]]
        ]]]
        let ask = ChatTextParser.parse(question, client: .claudeCode, tools: false)
        #expect(ask.first?.role == .assistant)
        #expect(ask.first?.text == "Which?")
        var reply: Object = ["type": "user", "message": ["content": [
            ["type": "tool_result", "content": "tool output"], ["type": "text", "text": "Continue"],
            ["type": "image", "source": ["data": "IGNORE"]]
        ] as [Object]]]
        let text = ChatTextParser.parse(reply, client: .claudeCode, tools: false)
        #expect(text.map(\.text) == ["Continue"])
        let tools = ChatTextParser.parse(reply, client: .claudeCode, tools: true)
        #expect(tools.first?.role == .tool)
        #expect(tools.map(\.text) == ["tool output", "Continue"])
        reply["toolUseResult"] = ["questions": [["question": "Which?"]], "answers": ["Which?": "B"]] as Object
        let answered = ChatTextParser.parse(reply, client: .claudeCode, tools: false)
        #expect(answered.first?.role == .user)
        #expect(answered.map(\.text) == ["B", "Continue"])
        reply["isCompactSummary"] = true
        #expect(ChatTextParser.parse(reply, client: .claudeCode, tools: true).isEmpty)
    }

    @Test func unknownRecordsAndMalformedNotificationsAreIgnored() {
        let record: Object = ["type": "user", "message": ["content": "hello"], "timestamp": "unknown"]
        #expect(ChatTextParser.parse(record, client: .harness, tools: true).isEmpty)
        #expect(ChatTextParser.parse(record, client: .claudeCode, tools: false).first?.date == nil)
        #expect(codex(["type": "message", "role": "user", "content": "<send_user_message_question_reply>bad"]).isEmpty)
        #expect(codex(["type": "function_call", "name": "request_user_input", "arguments": "bad"]).isEmpty)
    }
}
