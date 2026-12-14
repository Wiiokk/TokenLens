import Foundation

/// Only identifiers, timing, and classified outcomes survive in the index.
struct HarnessActivityState: Codable, Sendable {
    var contextLimit: Int?
    var contextModel: String?
    var firstAttemptTurn: String?
    var pendingTools: [String: ExecutionActivity] = [:]
    var approvalRequests: [String: AgentSignal] = [:]
    var approvalSpans: [ConsentSpan] = []

    static let eventTypes: Set<String> = ["turn/start", "turn/end", "request/context", "tool/call", "tool/result",
                                          "approval/asked", "approval/decided", "compaction/end", "compaction/summary",
                                          "assistant/message", "assistant/attempt"]

    mutating func consume(_ type: String, data: [String: Any], date: Date, thread: String, session: String,
                          cwd: String?, model: String, into ledger: inout ExecutionLedger) {
        let turnID = (data["turn"] as? Int).map { "\(thread)#\($0)" }
        if type == "request/context" {
            contextLimit = (data["contextWindow"] as? Int).flatMap { $0 > 0 ? $0 : nil }
            contextModel = data["model"] as? String
        }
        if type == "turn/start" || type == "turn/end", let turnID {
            var turn = ledger.turns[turnID] ?? ExecutionTurnRecord(id: turnID, threadID: thread, ownerIsExplicit: true, observedAt: date)
            turn.observedAt = max(date, turn.observedAt)
            turn.model = model
            if type == "turn/start" {
                turn.startedAt = date
                firstAttemptTurn = turnID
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
        } else if type == "tool/result", let turnID, let message = data["message"] as? [String: Any],
                  let call = message["toolCallId"] as? String,
                  var activity = pendingTools.removeValue(forKey: turnID + "|tool|" + call), let start = activity.startedAt, date >= start {
            activity.endedAt = date
            activity.durationMs = date.timeIntervalSince(start) * 1000
            activity.status = message["isError"] as? Bool == true ? "failed" : "completed"
            ledger.activities[activity.id] = activity
        } else if type == "compaction/end", data["error"] == nil, let id = data["compactionId"] as? String {
            let key = thread + "|compact|" + id
            ledger.compactions[key] = ExecutionCompaction(id: key, threadID: thread, turnID: turnID, date: date)
        } else if type == "approval/asked", let id = data["id"] as? String, !id.isEmpty, approvalRequests[id] == nil {
            approvalRequests[id] = AgentSignal(client: .harness, session: session, project: UsageLoader.projectName(cwd: cwd),
                                               phase: .waiting, agents: 0, observed: date, since: date)
        } else if type == "approval/decided", let id = data["id"] as? String, data["outcome"] is String,
                  let asked = approvalRequests[id], date >= asked.observed {
            approvalRequests[id] = nil
            approvalSpans.append(ConsentSpan(signal: asked, end: date, episodeID: LedgerIndex.key(thread + "|" + id)))
            if approvalSpans.count > 512 { approvalSpans.removeFirst(approvalSpans.count - 512) }
        }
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
        case "web_search", "web_fetch", "grep", "glob": .search
        case "subagent": .agent
        case let name? where name.hasPrefix("mcp__"): .connector
        default: .other
        }
    }
}
