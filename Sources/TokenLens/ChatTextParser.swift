import Foundation

/// Stateless decoding of one transcript line. Only known visible message shapes are
/// accepted. Never concatenate an entire JSON record or traverse model context.
enum ChatTextParser {
    private typealias Object = [String: Any]

    static func parse(_ obj: [String: Any], client: Client, tools: Bool) -> [ArchiveMessage] {
        guard !hidden(obj) else { return [] }
        switch client {
        case .codex: return codex(obj, tools: tools)
        case .claudeCode: return claude(obj, tools: tools)
        default: return []
        }
    }

    private static func hidden(_ obj: Object) -> Bool {
        if ["isMeta", "isSidechain", "isCompactSummary", "is_synthetic", "isSynthetic"].contains(where: {
            obj[$0] as? Bool == true
        }) { return true }
        for key in ["phase", "channel"] {
            if let phase = obj[key] as? String, ["analysis", "reasoning", "thinking", "internal"].contains(phase) {
                return true
            }
        }
        return false
    }

    private static func timestamp(_ obj: Object) -> Date? {
        guard let value = obj["timestamp"] as? String else { return nil }
        return (try? Date(value, strategy: .iso8601.time(includingFractionalSeconds: true)))
            ?? (try? Date(value, strategy: .iso8601))
    }

    private static func json(_ value: Any?) -> Any? {
        guard let text = value as? String else { return value }
        guard text.first(where: { !$0.isWhitespace }).map({ $0 == "{" || $0 == "[" }) == true else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(text.utf8))
    }

    private static func codex(_ obj: Object, tools: Bool) -> [ArchiveMessage] {
        guard let type = obj["type"] as? String, type == "response_item" || type == "event_msg",
              let payload = obj["payload"] as? Object, !hidden(payload),
              let kind = payload["type"] as? String else { return [] }
        let id = (payload["id"] ?? payload["call_id"]) as? String
        // The archive reader reconciles mirrors with canonical response items by
        // role, body, and time. A turn ID is not a message ID.
        func result(_ body: String?, user: Bool = false, tool: Bool = false) -> [ArchiveMessage] {
            guard let body, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
            let source = type == "event_msg" ? "fallback:" + (id ?? "") : id.map { kind + ":" + $0 }
            return [ArchiveMessage(role: tool ? .tool : (user ? .user : .assistant),
                                   text: body, date: timestamp(obj), sourceID: source)]
        }
        if type == "event_msg" {
            switch kind {
            case "user_message", "agent_message":
                let user = kind == "user_message"
                return result(messageText(payload["message"], user: user), user: user)
            case "item_completed":
                guard let item = payload["item"] as? Object, !hidden(item),
                      let kind = item["type"] as? String, kind == "UserMessage" || kind == "AgentMessage"
                else { return [] }
                let user = kind == "UserMessage"
                return result(messageText(item["content"] ?? item["text"], user: user), user: user)
            case "request_user_input": return result(questions(payload))
            case "request_user_input_response":
                let response = payload["response"] as? Object ?? payload
                return result(answers(response["answers"]), user: true)
            default: return []
            }
        }
        switch kind {
        case "message":
            guard let role = payload["role"] as? String, role == "user" || role == "assistant" else { return [] }
            return result(messageText(payload["content"], user: role == "user"), user: role == "user")
        case "function_call", "custom_tool_call":
            guard let name = payload["name"] as? String else { return [] }
            let input = payload["arguments"] ?? payload["input"]
            if ["request_user_input", "request_user_input_async"].contains(name) {
                return result(questions(json(input) as? Object))
            }
            guard tools else { return [] }
            return result(toolCall(name, input: input), tool: true)
        case "function_call_output", "custom_tool_call_output":
            let output = payload["output"]
            // Synchronous Codex answers have a map of { questionID: { answers: [...] } }.
            // A generic tool result, including {"accepted":true}, is not a user reply.
            if let object = json(output) as? Object, let map = object["answers"] as? [String: Object],
               !map.isEmpty, map.values.allSatisfy({ $0["answers"] is [String] }) {
                return result(answers(map), user: true)
            }
            return tools ? result(toolText(output), tool: true) : []
        default: return []
        }
    }

    private static func claude(_ obj: Object, tools: Bool) -> [ArchiveMessage] {
        guard let type = obj["type"] as? String, type == "assistant" || type == "user",
              let message = obj["message"] as? Object, !hidden(message),
              (message["role"] as? String ?? type) == type,
              (message["model"] as? String)?.hasPrefix("<") != true else { return [] }
        let user = type == "user"
        let date = timestamp(obj)
        let id = (obj["uuid"] ?? message["id"]) as? String
        if let raw = message["content"] as? String, let text = visible(raw, user: user) {
            return [.init(role: user ? .user : .assistant, text: text, date: date, sourceID: id)]
        }
        guard let blocks = message["content"] as? [Object] else { return [] }
        var result: [ArchiveMessage] = []
        let answer = obj["toolUseResult"] as? Object
        var recordedAnswer = false
        for (index, part) in blocks.enumerated() where !hidden(part) {
            let source = id.map { $0 + ":" + String(index) }
            switch part["type"] as? String {
            case "text":
                if let text = textBlock(part, user: user) {
                    result.append(.init(role: user ? .user : .assistant, text: text, date: date, sourceID: source))
                }
            case "tool_use" where !user:
                guard let name = part["name"] as? String else { continue }
                if name == "AskUserQuestion" {
                    if let text = questions(part["input"] as? Object) {
                        result.append(.init(role: .assistant, text: text, date: date, sourceID: source))
                    }
                } else if tools {
                    result.append(.init(role: .tool, text: toolCall(name, input: part["input"]), date: date, sourceID: source))
                }
            case "tool_result" where user:
                if !recordedAnswer, let answer, answer["questions"] is [Object],
                   let text = answers(answer["answers"]) {
                    result.append(.init(role: .user, text: text, date: date, sourceID: source))
                    recordedAnswer = true
                } else if let reply = part["content"] as? String,
                          reply.hasPrefix("User has answered your questions: ") {
                    let text = reply.dropFirst("User has answered your questions: ".count)
                        .components(separatedBy: ". You can now continue")[0]
                    if !text.isEmpty { result.append(.init(role: .user, text: text, date: date, sourceID: source)) }
                } else if tools, let text = toolText(part["content"]) {
                    result.append(.init(role: .tool, text: text, date: date, sourceID: source))
                }
            default: continue
            }
        }
        return result
    }

    private static func messageText(_ content: Any?, user: Bool) -> String? {
        if let raw = content as? String { return visible(raw, user: user) }
        guard let parts = content as? [Object] else { return nil }
        return joined(parts.compactMap { textBlock($0, user: user) })
    }

    private static func textBlock(_ part: Object, user: Bool) -> String? {
        guard !hidden(part), let raw = part["text"] as? String,
              ["text", "input_text", "output_text"].contains(part["type"] as? String ?? "text")
        else { return nil }
        return visible(raw, user: user)
    }

    private static func visible(_ raw: String, user: Bool) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.contains(";base64,"), text.contains("data:") {
            let cleaned = raw.replacing(#/data:[^\s,]*;base64,[A-Za-z0-9+\/_=-]+/#, with: "")
            if cleaned != raw { return visible(cleaned, user: user) }
        }
        guard user else { return raw }
        let start = "<send_user_message_question_reply>", end = "</send_user_message_question_reply>"
        if text.hasPrefix(start) {
            guard text.hasSuffix(end),
                  let items = json(String(text.dropFirst(start.count).dropLast(end.count))) as? [Object] else { return nil }
            return joined(items.compactMap { answers($0["answer"]) })
        }
        // Context and tool notifications can be encoded as user-role messages.
        let wrappers = ["<environment_context", "<turn_aborted", "<subagent_notification", "<user_instructions",
                        "<send_user_message", "<system-reminder", "<permissions instructions", "<synthetic",
                        "<system>", "<developer>", "<developer_instructions", "<instructions>", "<app-context>",
                        "<local-command-caveat", "<local-command-stdout", "<command-name", "<task-notification",
                        "# AGENTS.md instructions", "[Request interrupted"]
        if wrappers.contains(where: text.hasPrefix) { return nil }
        if text.hasPrefix("# Files mentioned by the user:"), let marker = text.range(of: "## My request:") {
            let request = String(text[marker.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            return request.isEmpty ? nil : request
        }
        return raw
    }

    private static func questions(_ fields: Object?) -> String? {
        guard let fields, let items = fields["questions"] as? [Object] else { return nil }
        return joined(items.compactMap { item in
            guard let title = (item["question"] ?? item["title"] ?? item["prompt"]) as? String else { return nil }
            var lines = [title]
            for option in item["options"] as? [Any] ?? [] {
                if let label = option as? String { lines.append("• " + label) }
                else if let fields = option as? Object, let label = fields["label"] as? String {
                    let detail = fields["description"] as? String
                    lines.append("• " + label + (detail.map { " — " + $0 } ?? ""))
                }
            }
            return lines.joined(separator: "\n")
        })
    }

    private static func answers(_ value: Any?) -> String? {
        if let text = value as? String { return visible(text, user: false) }
        if let lines = value as? [String] { return joined(lines.compactMap { visible($0, user: false) }) }
        guard let map = value as? Object else { return nil }
        return joined(map.keys.sorted().compactMap { key in
            if let answer = map[key] as? String { return visible(answer, user: false) }
            return answers((map[key] as? Object)?["answers"] as? [String])
        })
    }

    private static func joined(_ lines: [String]) -> String? {
        let body = lines.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return body.isEmpty ? nil : body.joined(separator: "\n")
    }

    private static func toolCall(_ name: String, input: Any?) -> String {
        if let parsed = json(input) {
            guard let fields = parsed as? Object else { return name }
            let keys = ["cmd", "command", "query", "pattern", "file_path", "path", "url", "patch", "old_string", "new_string", "text"]
            let visible = keys.compactMap { key -> String? in
                guard let value = fields[key] as? String, let body = self.visible(value, user: false) else { return nil }
                return key + " = " + body
            }
            return ([name] + visible).joined(separator: "\n")
        }
        guard let text = input as? String, let body = visible(text, user: false) else { return name }
        return name + "\n" + body
    }

    private static func toolText(_ output: Any?) -> String? {
        // A tool may return mixed text, binary attachments and internal metadata.
        // Do not serialize unrecognized dictionaries, even with tools enabled.
        let parsed = json(output)
        if let fields = parsed as? Object {
            if hidden(fields) { return nil }
            if let type = fields["type"] as? String,
               ["image", "document", "thinking", "reasoning", "redacted_thinking", "audio"].contains(type) { return nil }
            return joined(["stdout", "stderr", "output", "text", "message", "result", "content"].compactMap {
                messageText(fields[$0], user: false)
            })
        }
        if let blocks = parsed as? [Object] { return messageText(blocks, user: false) }
        if parsed != nil { return nil }
        return messageText(output, user: false)
    }
}
