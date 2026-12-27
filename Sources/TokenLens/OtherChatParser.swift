import CoreFoundation
import Foundation

/// Extract only user-visible conversation fields. Session configuration, model
/// context, checkpoint summaries and raw transport payloads are never replayed.
enum OtherChatParser {
    private typealias Object = [String: Any]

    static func parse(_ obj: [String: Any], client: Client, tools: Bool) -> [ArchiveMessage] {
        guard visible(obj) else { return [] }
        switch client {
        case .harness: return harness(obj, tools: tools)
        case .antigravity: return antigravity(obj, tools: tools)
        default: return []
        }
    }

    private static func harness(_ row: Object, tools: Bool) -> [ArchiveMessage] {
        guard let type = row["type"] as? String, let data = row["data"] as? Object, visible(data) else { return [] }
        let message = data["message"] as? Object ?? data
        guard visible(message) else { return [] }
        let origin = message["source"] ?? data["source"]
        let source = origin as? Object
        let kind = source?["kind"] as? String ?? origin as? String
        let date = number(row["time"]).map { Date(timeIntervalSince1970: $0 / 1000) }
        let id = identifier(message["id"] ?? data["id"]) ?? identifier(row["seq"]).map { "seq:\($0)" }
        let role = message["role"] as? String
        let direct: Any? = data["message"] as? String
        let content = message["content"] ?? message["text"] ?? direct
        switch type {
        case "user/message":
            // Harness also projects project instructions, hooks and synthetic
            // context as user messages. Only a human source is conversation.
            guard role == nil || role == "user",
                  kind == nil || ["user", "human", "user-question-reply"].contains(kind) else { return [] }
            let text = plain(content).flatMap(userRequest)
            if let payload = object(text) ?? (message["answers"] != nil ? message : nil),
               kind == "user-question-reply" || isPendingReply(payload) {
                return answers(payload, id: identifier(payload["callId"] ?? source?["callId"]) ?? id, date: date)
            }
            return text.map { [.init(role: .user, text: $0, date: date, sourceID: id.map { "user:" + $0 })] } ?? []
        case "assistant/message":
            guard role == nil || role == "assistant",
                  !["system", "developer", "agent-instructions", "compact-checkpoint"].contains(kind) else { return [] }
            var result: [ArchiveMessage] = []
            // Only a settled message may use text chunks. Attempts, reasoning
            // chunks and tool argument deltas must never become assistant text.
            var response = plain(content)
            if content == nil, let stream = data["stream"] as? [Object] {
                response = string(stream.filter { visible($0) && $0["type"] as? String == "text-chunks" }
                    .compactMap { ($0["texts"] as? [String])?.joined() }.joined())
            }
            if let answer = response.flatMap(assistantText) {
                result.append(.init(role: .assistant, text: answer, date: date, sourceID: id.map { "assistant:" + $0 }))
            }
            for block in content as? [Object] ?? [] where ["tool-call", "tool_use", "tool_call"].contains(block["type"] as? String) {
                result += call(block, date: date, fallback: nil, tools: tools)
            }
            return result
        case "tool/call":
            return call(data, date: date, fallback: id, tools: tools)
        case "tool/result":
            // V3 carries one nested tool-result block, V4 has a tool-role message.
            let legacy = (content as? [Object])?.first { $0["type"] as? String == "tool-result" }
            let result = legacy ?? message
            guard visible(result) else { return [] }
            let key = identifier(result["toolCallId"] ?? data["callId"] ?? source?["callId"]) ?? id
            let name = result["name"] ?? result["toolName"] ?? data["name"] ?? source?["name"] ?? source?["toolName"]
            let raw = legacy?["content"] ?? content ?? data["output"]
            if let payload = object(plain(raw)) ?? object(raw),
               (name as? String == "ask_user_question" || (name == nil && isPendingReply(payload))),
               result["isError"] as? Bool != true {
                return answers(payload, id: key, date: date)
            }
            guard tools, let text = toolOutput(raw) else { return [] }
            return [.init(role: .tool, text: text, date: date, sourceID: key.map { "output:" + $0 })]
        default: return []
        }
    }

    private static func antigravity(_ row: Object, tools: Bool) -> [ArchiveMessage] {
        let body = row["step_update"] as? Object ?? row
        guard visible(body) else { return [] }
        let date = timestamp(body["created_at"] ?? body["createdAt"] ?? row["timestamp"])
        let id = identifier(body["step_index"] ?? body["stepIndex"]).map { "step:" + $0 } ?? identifier(body["id"])
        // In the CLI's stream-json protocol text_delta may be just the last
        // fragment. Only the terminal result contains a complete answer.
        if row["event"] as? String == "result", let result = row["result"] as? Object,
           visible(result), let text = plain(result["response"]).flatMap(assistantText) {
            return [.init(role: .assistant, text: text, date: date, sourceID: id)]
        }
        if let state = (body["status"] ?? body["state"]) as? String,
           !["DONE", "COMPLETED"].contains(state.uppercased()) { return [] }
        let type = ((body["type"] ?? body["step_type"]) as? String)?.uppercased()
        switch type {
        case "USER_INPUT":
            let input = (body["user_input"] ?? body["userInput"]) as? Object ?? body
            guard visible(input), let raw = plain(input["content"] ?? input["text"] ?? input["user_response"]),
                  let text = userRequest(raw) else { return [] }
            return [.init(role: .user, text: text, date: date, sourceID: id)]
        case "PLANNER_RESPONSE", "AGENT_RESPONSE":
            let reply = (body["planner_response"] ?? body["plannerResponse"]) as? Object ?? body
            guard visible(reply) else { return [] }
            var result: [ArchiveMessage] = []
            if let text = plain(reply["content"] ?? reply["response"] ?? reply["text"]).flatMap(assistantText) {
                result.append(.init(role: .assistant, text: text, date: date, sourceID: id))
            }
            let calls = (reply["tool_calls"] ?? reply["toolCalls"]) as? [Object] ?? []
            for (index, entry) in calls.enumerated() {
                result += call(entry, date: date, fallback: id.map { "\($0):\(index)" }, tools: tools)
            }
            return result
        case "TOOL", "TOOL_CALL", "TOOL_RESULT", "TOOL_OUTPUT":
            let info = (body["tool_info"] ?? body["toolInfo"]) as? Object ?? body
            guard visible(info) else { return [] }
            let key = identifier(info["call_id"] ?? info["callId"] ?? info["tool_call_id"]) ?? id
            var result: [ArchiveMessage] = []
            if type == "TOOL" || type == "TOOL_CALL" {
                result += call(info, date: date, fallback: key, tools: tools)
            }
            if tools, let output = toolOutput(info["output"] ?? info["content"] ?? info["result"]) {
                result.append(.init(role: .tool, text: output, date: date, sourceID: key.map { "output:" + $0 }))
            }
            return result
        default: return []
        }
    }

    private static func call(_ payload: Object, date: Date?, fallback: String?, tools: Bool) -> [ArchiveMessage] {
        guard visible(payload), let name = string(payload["name"] ?? payload["tool_name"]) else { return [] }
        // Embedded assistant calls and separate tool/call events share this ID.
        let id = identifier(payload["callId"] ?? payload["call_id"] ?? payload["id"]) ?? fallback
        let raw = payload["arguments"] ?? payload["input"] ?? payload["args"] ?? payload["parameters"]
        let arguments = object(raw)
        if name == "ask_user_question", let questions = arguments?["questions"] as? [Object] {
            let prompts = questions.compactMap { item -> String? in
                guard visible(item), let question = string(item["question"]) else { return nil }
                let choices = (item["options"] as? [Any] ?? []).compactMap { entry -> String? in
                    if let option = string(entry) { return option }
                    guard let choice = entry as? Object, visible(choice), let label = string(choice["label"]) else { return nil }
                    return label + (string(choice["description"]).map { " — " + $0 } ?? "")
                }
                let header = string(item["header"]).map { [$0] } ?? []
                return (header + [question] + choices).joined(separator: "\n")
            }
            guard !prompts.isEmpty else { return [] }
            return [.init(role: .assistant, text: prompts.joined(separator: "\n"), date: date,
                          sourceID: id.map { "question:" + $0 })]
        }
        guard tools else { return [] }
        // Avoid serializing full tool envelopes, private metadata, environment
        // variables or attachments. Only known display fields are admitted.
        let keys = ["command", "cmd", "CommandLine", "query", "Query", "pattern", "path", "file_path", "TargetFile",
                    "url", "text", "patch", "old_string", "new_string"]
        let details = keys.compactMap { string(arguments?[$0]) }
        return [.init(role: .tool, text: ([name] + details).joined(separator: "\n"), date: date,
                      sourceID: id.map { "call:" + $0 })]
    }

    private static func isPendingReply(_ payload: Object) -> Bool {
        payload["kind"] as? String == "answer_to_pending_question" && payload["tool"] as? String == "ask_user_question"
    }

    private static func answers(_ payload: Object, id: String?, date: Date?) -> [ArchiveMessage] {
        guard visible(payload), payload["pending"] as? Bool != true, let rows = payload["answers"] as? [Object] else { return [] }
        let values = answerValues(rows)
        guard !values.isEmpty else { return [] }
        return [.init(role: .user, text: values.joined(separator: "\n"), date: date,
                      sourceID: id.map { "answer:" + $0 })]
    }

    private static func answerValues(_ rows: [Object]) -> [String] {
        rows.filter(visible).flatMap { row -> [String] in
            let choices = (row["selected"] as? [String] ?? []).compactMap(string)
            return choices + [string(row["custom"])].compactMap { $0 }
        }
    }

    private static func toolOutput(_ raw: Any?) -> String? {
        let text = plain(raw)
        guard let parsed = object(text) ?? object(raw) else { return text }
        guard visible(parsed), parsed["pending"] as? Bool != true else { return nil }
        let keys = ["stdout", "stderr", "output", "text", "message", "result", "content"]
        let lines = keys.compactMap { plain(parsed[$0]) } + answerValues(parsed["answers"] as? [Object] ?? [])
        return string(lines.joined(separator: "\n"))
    }

    private static func visible(_ value: Object) -> Bool {
        if value["visible"] as? Bool == false || [
            "hidden", "internal", "thought", "encrypted", "isMeta", "isSynthetic", "is_synthetic", "isCompactSummary"
        ].contains(where: { value[$0] as? Bool == true }) { return false }
        for key in ["role", "type", "channel", "phase"] {
            if let label = value[key] as? String, [
                "system", "developer", "analysis", "reasoning", "thinking", "internal",
                "encrypted", "encrypted_content", "redacted_thinking", "image", "attachment"
            ].contains(label.lowercased()) { return false }
        }
        return true
    }

    /// Some transcripts wrap user text and editor metadata in a single field.
    /// Don't archive an unfinished wrapper or the private context following it.
    private static func userRequest(_ text: String) -> String? {
        let start = text.drop(while: { $0.isWhitespace })
        if ["<system>", "<developer>", "<system-reminder>", "# AGENTS.md instructions", "<ADDITIONAL_METADATA>"]
            .contains(where: start.hasPrefix) { return nil }
        guard start.hasPrefix("<USER_REQUEST>") else { return text }
        let body = start.dropFirst("<USER_REQUEST>".count)
        guard let end = body.range(of: "</USER_REQUEST>") else { return nil }
        return string(String(body[..<end.lowerBound]).trimmingCharacters(in: .newlines))
    }

    private static func assistantText(_ text: String) -> String? {
        let start = text.drop(while: { $0.isWhitespace })
        for tag in ["think", "thinking", "analysis"] where start.hasPrefix("<\(tag)>") {
            guard let end = start.range(of: "</\(tag)>") else { return nil }
            return string(String(start[end.upperBound...]).trimmingCharacters(in: .newlines))
        }
        return text
    }

    private static func plain(_ raw: Any?) -> String? {
        guard let raw else { return nil }
        if let text = string(raw) { return text }
        let values = raw as? [Any] ?? [raw]
        let text = values.compactMap { value -> String? in
            if let text = string(value) { return text }
            guard let block = value as? Object, visible(block) else { return nil }
            if let type = block["type"] as? String, !["text", "input_text", "output_text"].contains(type) { return nil }
            return string(block["text"])
        }
        return text.isEmpty ? nil : text.joined(separator: "\n")
    }

    private static func string(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let start = text.drop(while: { $0.isWhitespace })
        guard !start.isEmpty else { return nil }
        if text.contains(";base64,"), text.contains("data:") {
            let cleaned = text.replacing(#/data:[^\s,]*;base64,[A-Za-z0-9+\/_=-]+/#, with: "")
            guard cleaned != text, cleaned.contains(where: { !$0.isWhitespace }) else { return nil }
            return cleaned
        }
        return text
    }

    private static func object(_ raw: Any?) -> Object? {
        if let object = raw as? Object { return object }
        guard let text = raw as? String, text.utf8.count <= 512 * 1024,
              text.first(where: { !$0.isWhitespace }) == "{" else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object
    }

    private static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              n.doubleValue.isFinite, n.doubleValue >= 0 else { return nil }
        return n.doubleValue
    }

    private static func identifier(_ value: Any?) -> String? {
        if let id = string(value), id.utf8.count <= 256 { return id }
        guard let n = number(value), let index = Int(exactly: n) else { return nil }
        return String(index)
    }

    private static func timestamp(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return (try? Date(text, strategy: .iso8601.time(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }
}
