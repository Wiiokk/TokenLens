import Foundation

/// Only IDs, phase and timestamps survive parsing. Async tool acknowledgements are delivery receipts.
struct CodexWaitState: Codable, Sendable {
    static let unansweredLifetime: TimeInterval = 24 * 3600

    struct Pending: Codable, Sendable {
        let since: Date
        let turn: String?
        /// Nil for blocking tools or approval requests; async replies identify question indices.
        var unanswered: Set<Int>?
    }
    private(set) var pending: [String: Pending] = [:]
    private(set) var observed: Date?
    private(set) var spans: [ConsentSpan] = []
    var ownerStart: Date?
    private var episodeStart: Date?

    static let markers = ["request_user_input", "exec_approval_request", "apply_patch_approval_request",
                          "request_permissions", "request_user_input_response"].map { Data($0.utf8) }
    private static let output = Data(#""function_call_output""#.utf8)
    private static let reply = Data("<send_user_message_question_reply>".utf8)
    private static let resolution = Data(#"_response""#.utf8)
    private static let contextMarkers = ["\"session_meta\"", "\"turn_context\"", "\"task_started\""].map { Data($0.utf8) }
    private static let endMarkers = ["\"task_complete\"", "\"turn_aborted\""].map { Data($0.utf8) }

    /// The live reader needs only thread/turn ownership and explicit question events.
    /// Scanning a burst never constructs usage, tool details or an execution ledger.
    static func scan(_ data: Data, state: inout CodexState) {
        let (fractional, plain) = UsageLoader.makeISO()
        var waits = state.waits ?? Self()
        for line in data.jsonLines() {
            let pending = !waits.pending.isEmpty
            guard contextMarkers.contains(where: line.has) || (pending && endMarkers.contains(where: line.has)) ||
                  needsParsing(line, pending: pending),
                  let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let type = row["type"] as? String, let p = row["payload"] as? [String: Any],
                  let stamp = row["timestamp"] as? String, let date = fractional.date(from: stamp) ?? plain.date(from: stamp)
            else { continue }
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
        if pending && (line.has(output) || line.has(reply) || line.has(resolution)) { return true }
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
            || (pending && (kind.hasSuffix("_response") || kind == "task_complete" || kind == "turn_aborted"))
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
            if name == "request_user_input_async" {
                guard let args = payload["arguments"] as? String,
                      let fields = (try? JSONSerialization.jsonObject(with: Data(args.utf8))) as? [String: Any],
                      let questions = fields["questions"] as? [Any], !questions.isEmpty, questions.count <= 128 else { return }
                indices = Set(questions.indices)
            }
            pending[id] = Pending(since: date, turn: turn, unanswered: indices)
            changed = true
        } else if type == "response_item", kind == "function_call_output", let id, let call = pending[id], date >= call.since {
            let text = payload["output"] as? String ?? ""
            let fields = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
            // An async failure may be plain text (including an unavailable tool). Only
            // the explicit delivery receipt establishes that a prompt is still open.
            if call.unanswered == nil || fields?["accepted"] as? Bool != true {
                pending.removeValue(forKey: id)
                changed = true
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
            if !pending.isEmpty, episodeStart == nil { episodeStart = date }
            if pending.isEmpty, let previous, date >= previous.since {
                episodeStart = nil
                spans.append(ConsentSpan(signal: previous, end: date))
                spans = Array(spans.suffix(64))
            }
        }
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

    func signal(session: String, project: String, at date: Date) -> AgentSignal? {
        let fresh = pending.values.filter { date >= $0.since && date.timeIntervalSince($0.since) < Self.unansweredLifetime }
        guard let first = fresh.map(\.since).min(), let latest = fresh.map(\.since).max() else { return nil }
        return AgentSignal(client: .codex, session: session, project: project, phase: .waiting, agents: 0,
                           observed: latest, since: episodeStart ?? first, expires: latest.addingTimeInterval(Self.unansweredLifetime))
    }
}
