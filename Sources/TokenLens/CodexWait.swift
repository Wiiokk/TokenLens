import Foundation

/// Only IDs, phase and timestamps survive parsing. Async tool acknowledgements are delivery receipts.
struct CodexWaitState: Codable, Sendable {
    static let unansweredLifetime: TimeInterval = 24 * 3600

    enum ReplyMode: String, Codable, Sendable {
        case structured, awaitingDelivery, delivered
    }

    struct Pending: Codable, Sendable {
        let since: Date
        let turn: String?
        /// Nil for blocking tools or approval requests; async replies identify question indices.
        var unanswered: Set<Int>?
        var replyMode: ReplyMode?
    }
    private(set) var pending: [String: Pending] = [:]
    private(set) var observed: Date?
    /// Identification survives a later tool receipt, so a resumed copy cannot revive the same prompt.
    private(set) var dismissals: [String: Date]?
    private(set) var spans: [ConsentSpan] = []
    var ownerStart: Date?
    var runningTurn: CodexRunningTurn?
    private var episodeStart: Date?

    /// An older checkpoint knows only the remaining indices, not the original question or its receipt.
    var needsQuestionReplay: Bool {
        pending.values.contains { $0.unanswered != nil && $0.replyMode == nil &&
            Date.now.timeIntervalSince($0.since) < Self.unansweredLifetime }
    }

    static let markers = ["request_user_input", "exec_approval_request", "apply_patch_approval_request",
                          "request_permissions", "request_user_input_response"].map { Data($0.utf8) }
    private static let userMessage = Data(#""UserMessage""#.utf8)
    private static let output = Data(#""function_call_output""#.utf8)
    private static let reply = Data("<send_user_message_question_reply>".utf8)
    private static let resolution = Data(#"_response""#.utf8)
    private static let contextMarkers = ["\"session_meta\"", "\"turn_context\"", "\"task_started\""].map { Data($0.utf8) }
    private static let endMarkers = ["\"task_complete\"", "\"turn_aborted\""].map { Data($0.utf8) }

    private static let activityMarkers = [#""token_usage_record""#, #""item_completed""#].map { Data($0.utf8) }

    /// The live reader observes turn boundaries and prompts without building usage or tool records.
    /// Scanning a burst never constructs usage, tool details or an execution ledger.
    static func scan(_ data: Data, state: inout CodexState) {
        let (fractional, plain) = UsageLoader.makeISO()
        var waits = state.waits ?? Self()
        for line in data.jsonLines() {
            let pending = !waits.pending.isEmpty
            guard contextMarkers.contains(where: line.has) || endMarkers.contains(where: line.has) ||
                  (waits.runningTurn?.started != nil && waits.runningTurn?.ended == nil && activityMarkers.contains(where: line.has)) ||
                  needsParsing(line, pending: pending),
                  let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let type = row["type"] as? String, let p = row["payload"] as? [String: Any],
                  let stamp = row["timestamp"] as? String, let date = fractional.date(from: stamp) ?? plain.date(from: stamp)
            else { continue }
            guard state.owns(row, type: type, payload: p, at: date) else { continue }
            if let id = state.sessionId {
                CodexRunningTurn.consume(type, payload: p, at: date, session: id, ownerStart: waits.ownerStart,
                                          current: &waits.runningTurn)
            }
            if type == "session_meta", state.sessionId == nil {
                state.sessionId = p["id"] as? String ?? p["session_id"] as? String
                state.cwd = p["cwd"] as? String
                waits.ownerStart = date
            } else if type == "turn_context" || (type == "event_msg" && p["type"] as? String == "task_started") {
                state.currentTurnID = p["turn_id"] as? String ?? state.currentTurnID
                if type == "turn_context", let cwd = p["cwd"] as? String { state.cwd = cwd }
            } else if let id = state.sessionId, isRelevant(type: type, payload: p, pending: pending) {
                waits.consume(type: type, payload: p, date: date, turn: state.currentTurnID,
                              session: id, project: UsageLoader.projectName(cwd: state.cwd))
            }
        }
        state.waits = waits
    }

    static func needsParsing(_ line: Data.SubSequence, pending: Bool) -> Bool {
        if pending && (line.has(output) || line.has(reply) || line.has(resolution) || line.has(userMessage)) { return true }
        return markers.contains { line.has($0) }
    }

    static func isRelevant(type: String, payload: [String: Any], pending: Bool) -> Bool {
        let kind = payload["type"] as? String
        if type == "response_item" {
            if kind == "function_call" {
                let name = payload["name"] as? String
                return name == "request_user_input" || name == "request_user_input_async"
            }
            return pending && (kind == "function_call_output" || (kind == "message" && payload["role"] as? String == "user"))
        }
        guard type == "event_msg", let kind else { return false }
        return ["exec_approval_request", "apply_patch_approval_request", "request_permissions", "request_user_input"].contains(kind)
            || (pending && (kind.hasSuffix("_response") || kind == "task_complete" || kind == "turn_aborted" ||
                            (kind == "item_completed" && (payload["item"] as? [String: Any])?["type"] as? String == "UserMessage")))
    }

    mutating func consume(type: String, payload: [String: Any], date: Date, turn: String?,
                          session: String, project: String) {
        // A fork can replay its parent's older history after the child's session_meta.
        guard ownerStart.map({ date >= $0 }) ?? true, observed.map({ date >= $0 }) ?? true else { return }
        if !pending.isEmpty { pending = pending.filter { date.timeIntervalSince($0.value.since) < Self.unansweredLifetime } }
        if pending.isEmpty { episodeStart = nil }
        let kind = payload["type"] as? String ?? ""
        let id = payload["call_id"] as? String ?? payload["id"] as? String
        let previous = signal(session: session, project: project, at: date)
        var changed = false
        if type == "response_item", kind == "function_call", let id, let name = payload["name"] as? String,
           ["request_user_input", "request_user_input_async"].contains(name), pending[id] == nil {
            var indices: Set<Int>?
            var mode: ReplyMode?
            if name == "request_user_input_async" {
                guard let args = payload["arguments"] as? String,
                      let fields = (try? JSONSerialization.jsonObject(with: Data(args.utf8))) as? [String: Any],
                      let questions = fields["questions"] as? [Any], !questions.isEmpty, questions.count <= 128 else { return }
                indices = Set(questions.indices)
                mode = .structured
                if questions.count == 1, let question = questions[0] as? [String: Any],
                   question["options"] == nil || question["options"] is NSNull || (question["options"] as? [Any])?.isEmpty == true {
                    mode = .awaitingDelivery
                }
            }
            pending[id] = Pending(since: date, turn: turn, unanswered: indices, replyMode: mode)
            changed = true
        } else if type == "response_item", kind == "function_call_output", let id, let call = pending[id], date >= call.since {
            let text = payload["output"] as? String ?? ""
            let fields = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
            // An async failure may be plain text (including an unavailable tool). Only
            // the explicit delivery receipt establishes that a prompt is still open.
            if call.unanswered == nil || fields?["accepted"] as? Bool != true {
                pending.removeValue(forKey: id)
                changed = true
            } else if call.replyMode == .awaitingDelivery {
                pending[id]?.replyMode = .delivered
                observed = date
            }
        } else if type == "response_item", kind == "message", payload["role"] as? String == "user" {
            for part in payload["content"] as? [[String: Any]] ?? [] {
                guard let text = part["text"] as? String else { continue }
                for (id, number) in Self.answers(text) {
                    guard var call = pending[id], date >= call.since,
                          call.unanswered?.remove(number) != nil else { continue }
                    pending[id] = call.unanswered?.isEmpty == true ? nil : call
                    changed = true
                }
            }
        } else if type == "event_msg" {
            let turnID = payload["turn_id"] as? String ?? turn
            switch kind {
            case "item_completed":
                guard payload["thread_id"] as? String == session, let turnID = payload["turn_id"] as? String,
                      !turnID.isEmpty, Self.isUserInput(payload) else { return }
                // Free input has no call ID. It can remove a unique delivered free-form prompt
                // from the display, but it cannot acknowledge a permission or complete a timed span.
                let candidates = pending.filter { $0.value.turn == turnID && dismissals?[$0.key] != $0.value.since }
                guard candidates.count == 1, let call = candidates.first, call.value.replyMode == .delivered else { return }
                var recent = dismissals?.filter { date.timeIntervalSince($0.value) < Self.unansweredLifetime } ?? [:]
                recent[call.key] = call.value.since
                dismissals = recent
                episodeStart = pending.compactMap { recent[$0.key] == $0.value.since ? nil : $0.value.since }.min()
                observed = date
                return
            case "exec_approval_request", "apply_patch_approval_request", "request_permissions", "request_user_input":
                guard let id, pending[id] == nil else { return }
                pending[id] = Pending(since: date, turn: turnID, unanswered: nil)
                changed = true
            case "exec_approval_response", "apply_patch_approval_response", "request_permissions_response", "request_user_input_response":
                if let id, let call = pending[id], date >= call.since { pending[id] = nil; changed = true }
            case "turn_aborted", "task_complete":
                // Detached questions survive a normal turn end and accept a late structured reply.
                let before = pending.count
                pending = pending.filter { _, call in
                    // A bounded cold tail can start inside the active turn, after
                    // its ID was logged. Its next terminal event closes that turn.
                    let matches = call.turn == turnID || (call.turn == nil && turn == nil)
                    return !matches || date < call.since ||
                        (kind == "task_complete" && call.unanswered != nil)
                }
                changed = before != pending.count
            default: break
            }
        }
        if changed {
            observed = max(observed ?? date, date)
            let visible = pending.contains { dismissals?[$0.key] != $0.value.since }
            if visible, episodeStart == nil { episodeStart = date }
            if !visible, let previous, date >= previous.since {
                episodeStart = nil
                spans.append(ConsentSpan(signal: previous, end: date))
                spans = Array(spans.suffix(64))
            }
        }
    }

    private static func isUserInput(_ payload: [String: Any]) -> Bool {
        guard let item = payload["item"] as? [String: Any], item["type"] as? String == "UserMessage",
              payload["is_synthetic"] as? Bool != true, item["is_synthetic"] as? Bool != true,
              let content = item["content"] as? [[String: Any]] else { return false }
        // Codex also wraps environment and tool notifications as user turns.
        let reserved = ["<environment_context", "<turn_aborted", "<subagent_notification", "<user_instructions",
                        "<send_user_message", "<system-reminder", "<permissions instructions", "<synthetic",
                        "# AGENTS.md instructions", "[Request interrupted"]
        var input = false
        for part in content {
            switch part["type"] as? String {
            case "text":
                let text = (part["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if reserved.contains(where: text.hasPrefix) { return false }
                if !text.isEmpty { input = true }
            case "local_image":
                if let path = part["path"] as? String, !path.isEmpty { input = true }
            case "image":
                if let url = part["url"] as? String, !url.isEmpty { input = true }
            default: break
            }
        }
        return input
    }

    private static func answers(_ text: String) -> [(String, Int)] {
        let open = "<send_user_message_question_reply>", close = "</send_user_message_question_reply>"
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix(open), text.hasSuffix(close) else { return [] }
        let json = text.dropFirst(open.count).dropLast(close.count)
        guard let items = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let key = item["questionItemId"] as? String,
                  let parts = (try? JSONSerialization.jsonObject(with: Data(key.utf8))) as? [Any], parts.count == 3,
                  parts[0] as? String == "request_user_input_async", let id = parts[1] as? String,
                  let index = parts[2] as? Int else { return nil }
            return (id, index)
        }
    }

    func signal(session: String, project: String, at date: Date, superseded: [String: Date] = [:]) -> AgentSignal? {
        let fresh = pending.compactMap { id, call -> Pending? in
            guard dismissals?[id] != call.since, superseded[id] != call.since, date >= call.since,
                  date.timeIntervalSince(call.since) < Self.unansweredLifetime else { return nil }
            return call
        }
        guard let first = fresh.map(\.since).min(), let latest = fresh.map(\.since).max() else { return nil }
        return AgentSignal(client: .codex, session: session, project: project, phase: .waiting, agents: 0,
                           observed: latest, since: episodeStart ?? first, expires: latest.addingTimeInterval(Self.unansweredLifetime))
    }
}
