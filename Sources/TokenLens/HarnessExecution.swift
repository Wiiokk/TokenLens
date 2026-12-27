import Foundation

/// Only identifiers, timing, and classified outcomes survive in the index.
struct HarnessActivityState: Codable, Sendable {
    var contextLimit: Int?
    var contextModel: String?
    var firstAttemptTurn: String?
    var pendingTools: [String: ExecutionActivity] = [:]
    var approvalRequests: [String: AgentSignal] = [:]
    var approvalSpans: [ConsentSpan] = []
    private var currentTurn: String?
    private var waitTurns: [String: String] = [:]
    private var approvalCalls: [String: String] = [:]
    private var continuedQuestions = Set<String>()
    private var retries: [String: Date] = [:]

    static let eventTypes: Set<String> = ["turn/start", "turn/end", "request/context", "tool/call", "tool/result",
                                          "approval/asked", "approval/decided", "compaction/end", "compaction/summary",
                                          "assistant/message", "assistant/attempt", "user/message", "llm/retry", "llm/retry-started",
                                          "session/title-llm-request", "web/deepseek-search-llm-request"]

    mutating func consume(_ type: String, data: [String: Any], date: Date, thread: String, session: String,
                          cwd: String?, model: String, sequence: Int? = nil, into ledger: inout ExecutionLedger) {
        let turnID = (data["turn"] as? Int).map { "\(thread)#\($0)" }
        if type == "user/message", let id = Self.replyID(data) {
            let key = "question|" + id
            if let owner = waitTurns[key], let signal = approvalRequests[key], date >= signal.observed {
                let activityID = owner + "|tool|" + id
                if ledger.activities[activityID]?.status == "pending" { ledger.activities[activityID]?.status = "answered" }
                finishWait(key, at: date, thread: thread)
            }
        }
        if let turn = turnID ?? currentTurn {
            if var record = ledger.turns[turn], record.endedAt == nil, date > record.observedAt {
                record.observedAt = date
                ledger.turns[turn] = record
            }
            if type == "session/title-llm-request" || type == "web/deepseek-search-llm-request" {
                let id = turn + "|" + type + "|" + (sequence.map(String.init) ?? String(date.timeIntervalSince1970))
                ledger.activities[id] = ExecutionActivity(id: id, threadID: thread, turnID: turn, kind: .auxiliary,
                    endedAt: date, status: type == "session/title-llm-request" ? "titleSent" : "searchSent")
            }
            if let retry = data["retryId"] as? String {
                let id = turn + "|retry|" + retry
                if type == "llm/retry" { retries[id] = date }
                if type == "llm/retry-started", let start = retries.removeValue(forKey: id), date >= start {
                    ledger.activities[id] = ExecutionActivity(id: id, threadID: thread, turnID: turn, kind: .retry,
                        startedAt: start, endedAt: date, durationMs: date.timeIntervalSince(start) * 1000, status: "retried")
                }
            }
        }
        if type == "request/context" {
            contextLimit = (data["contextWindow"] as? Int).flatMap { $0 > 0 ? $0 : nil }
            contextModel = data["model"] as? String
        }
        if type == "turn/start" || type == "turn/end", let turnID {
            var turn = ledger.turns[turnID] ?? ExecutionTurnRecord(id: turnID, threadID: thread, ownerIsExplicit: true, observedAt: date)
            turn.observedAt = max(date, turn.observedAt)
            turn.model = model
            if type == "turn/start" {
                if let end = turn.endedAt {
                    guard date > end, turn.status == "failed" || turn.status == "interrupted" else { return }
                    turn.endedAt = nil
                    turn.durationMs = nil
                    turn.status = "inProgress"
                }
                turn.startedAt = date
                firstAttemptTurn = turnID
                currentTurn = turnID
            } else {
                if firstAttemptTurn == turnID { firstAttemptTurn = nil }
                turn.endedAt = date
                if let start = turn.startedAt, date >= start { turn.durationMs = date.timeIntervalSince(start) * 1000 }
                let reason = (data["reason"] as? [String: Any])?["kind"] as? String
                switch reason {
                case "stop", "completed", "complete", "end-turn": turn.status = "completed"
                case "error", "failed": turn.status = "failed"
                case "abort", "aborted", "interrupted": turn.status = "interrupted"
                default: turn.status = "recorded"
                }
                pendingTools = pendingTools.filter { $0.value.turnID != turnID }
                // Timed questions may be answered in a later turn. A turn ending is not approval.
                for (key, owner) in waitTurns where owner == turnID && !continuedQuestions.contains(key) {
                    clearWait(key)
                }
                retries = retries.filter { !$0.key.hasPrefix(turnID + "|retry|") }
                if currentTurn == turnID { currentTurn = nil }
            }
            ledger.turns[turnID] = turn
        }
        if type == "assistant/message" || type == "assistant/attempt", let turnID, firstAttemptTurn == turnID {
            firstAttemptTurn = nil
            if type == "assistant/message", let start = ledger.turns[turnID]?.startedAt,
               let first = Self.firstOutput(in: data), first >= start, first <= date {
                ledger.turns[turnID]?.firstTokenMs = first.timeIntervalSince(start) * 1000
            }
        }
        if type == "tool/call", let turnID, let call = data["callId"] as? String, !call.isEmpty {
            let id = turnID + "|tool|" + call
            pendingTools[id] = ExecutionActivity(id: id, threadID: thread, turnID: turnID,
                                                 kind: Self.kind(data["name"] as? String), startedAt: date, endedAt: date)
            if data["name"] as? String == "ask_user_question" {
                let key = "question|" + call
                waitTurns[key] = turnID
                approvalRequests[key] = AgentSignal(client: .harness, session: session, project: UsageLoader.projectName(cwd: cwd),
                                                     phase: .waiting, agents: 0, observed: date, since: date)
            }
        } else if type == "tool/result", let turnID, let message = data["message"] as? [String: Any],
                  let call = message["toolCallId"] as? String,
                  var activity = pendingTools.removeValue(forKey: turnID + "|tool|" + call), let start = activity.startedAt, date >= start {
            activity.endedAt = date
            activity.durationMs = date.timeIntervalSince(start) * 1000
            activity.status = message["isError"] as? Bool == true ? "failed" : "completed"
            if activity.kind == .search, (data["error"] as? [String: Any])?["code"] as? String == "WEB_BLOCKED_URL" {
                activity.status = "blocked"
            }
            if activity.kind == .question {
                let key = "question|" + call
                if activity.status != "failed", Self.questionResult(message)?["pending"] as? Bool == true {
                    continuedQuestions.insert(key)
                    activity.status = "pending"
                } else {
                    finishWait(key, at: date, thread: thread)
                }
            }
            for (key, value) in approvalCalls where value == call && waitTurns[key] == turnID {
                clearWait(key)
            }
            ledger.activities[activity.id] = activity
        } else if type == "compaction/end", data["error"] == nil, let id = data["compactionId"] as? String {
            let key = thread + "|compact|" + id
            ledger.compactions[key] = ExecutionCompaction(id: key, threadID: thread, turnID: turnID, date: date)
        } else if type == "approval/asked", let id = data["id"] as? String, !id.isEmpty,
                  !id.hasPrefix("question|"), approvalRequests[id] == nil {
            waitTurns[id] = turnID ?? currentTurn
            approvalCalls[id] = data["callId"] as? String
            approvalRequests[id] = AgentSignal(client: .harness, session: session, project: UsageLoader.projectName(cwd: cwd),
                                               phase: .waiting, agents: 0, observed: date, since: date)
        } else if type == "approval/decided", let id = data["id"] as? String, data["outcome"] is String,
                  !id.hasPrefix("question|") {
            finishWait(id, at: date, thread: thread)
        }
    }

    private mutating func clearWait(_ id: String) {
        approvalRequests[id] = nil
        waitTurns[id] = nil
        approvalCalls[id] = nil
        continuedQuestions.remove(id)
    }

    private mutating func finishWait(_ id: String, at date: Date, thread: String) {
        guard let asked = approvalRequests[id], date >= asked.observed else { return }
        clearWait(id)
        approvalSpans.append(ConsentSpan(signal: asked, end: date, episodeID: LedgerIndex.key(thread + "|" + id)))
        if approvalSpans.count > 512 { approvalSpans.removeFirst(approvalSpans.count - 512) }
    }

    /// Parse only the structured tool result. Neither questions nor answers enter the index.
    private static func questionResult(_ message: [String: Any]) -> [String: Any]? {
        guard let content = message["content"] as? [[String: Any]],
              let text = content.first?["text"] as? String, text.utf8.count <= 128 * 1024 else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    }

    private static func replyID(_ data: [String: Any]) -> String? {
        let message = data["message"] as? [String: Any] ?? data
        let source = message["source"] as? [String: Any]
        if source?["kind"] as? String == "user-question-reply", let id = source?["callId"] as? String { return id }
        guard let answer = questionResult(message), answer["kind"] as? String == "answer_to_pending_question",
              answer["tool"] as? String == "ask_user_question" else { return nil }
        return answer["callId"] as? String
    }

    /// The compact stream timestamps the first delta with time0, followed by millisecond gaps in dt.
    /// Block headers, empty deltas, retries, and a later step cannot establish time to first output.
    private static func firstOutput(in data: [String: Any]) -> Date? {
        guard let stream = data["stream"] as? [[String: Any]] else { return nil }
        for run in stream {
            guard let type = run["type"] as? String,
                  ["text-chunks", "reasoning-chunks", "tool-call-chunks"].contains(type),
                  var time = run["time0"] as? Double, time.isFinite,
                  let deltas = (run["texts"] ?? run["args"]) as? [String],
                  let gaps = run["dt"] as? [Double], gaps.count == deltas.count - 1 else { continue }
            for (index, text) in deltas.enumerated() {
                if index > 0 {
                    let gap = gaps[index - 1]
                    guard gap.isFinite, gap >= 0 else { return nil }
                    time += gap
                }
                if !text.isEmpty || (index == 0 && type == "tool-call-chunks" && (run["name"] as? String)?.isEmpty == false) {
                    return Date(timeIntervalSince1970: time / 1000)
                }
            }
        }
        return nil
    }

    private static func kind(_ name: String?) -> ExecutionActivityKind {
        switch name {
        case "bash", "shell", "exec": .command
        case "edit", "write", "apply_patch": .edit
        case "web_search", "web_fetch", "grep", "glob", "read": .search
        case "subagent", "send_message", "list_agents", "interrupt_agent": .agent
        case "read_image", "generate_image": .image
        case "ask_user_question": .question
        case "todo_write": .plan
        case let name? where name.hasPrefix("mcp__"): .connector
        default: .other
        }
    }
}
