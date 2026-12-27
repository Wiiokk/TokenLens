import Foundation

/// Transcript UUID ancestry survives branches and resumed sessions. Tool arguments and results
/// never enter the execution ledger. A tool result proves completion, but not time spent executing.
struct ClaudeExecution {
    private var ancestry: [String: String] = [:]

    private var firstUserRoot: [String: String] = [:]
    private var branchedPrompts = Set<String>()

    struct Link: Decodable {
        let uuid: String
        let parentUuid: String?
    }

    mutating func inherit(_ uuid: String?, parent: String?) {
        guard let uuid, let parent, let key = ancestry[parent] else { return }
        ancestry[uuid] = key
    }

    mutating func observe(_ row: [String: Any], session: String, at date: Date,
                          ledger: inout ExecutionLedger) -> String? {
        guard let type = row["type"] as? String, type == "assistant" || type == "user",
              let message = row["message"] as? [String: Any], let uuid = row["uuid"] as? String else { return nil }
        if type == "assistant", (message["model"] as? String)?.hasPrefix("<") == true { return nil }
        let blocks = message["content"] as? [[String: Any]] ?? []
        let results = blocks.filter { $0["type"] as? String == "tool_result" }
        let agent = row["isSidechain"] as? Bool == true ? row["agentId"] as? String : nil
        let thread = agent.map { "claude:\(session):agent:\($0)" } ?? session
        var key = (row["parentUuid"] as? String).flatMap { ancestry[$0] }
        if !results.isEmpty, let source = row["sourceToolAssistantUUID"] as? String, let origin = ancestry[source] {
            key = origin
        }
        let explicitPrompt = row["promptId"] as? String
        if type == "user", row["isMeta"] as? Bool != true, row["isCompactSummary"] as? Bool != true,
           results.isEmpty, let prompt = explicitPrompt, !prompt.isEmpty {
            let promptKey = "claude:\(thread):prompt:\(prompt)"
            if let first = firstUserRoot[promptKey], first != uuid { branchedPrompts.insert(promptKey) }
            else { firstUserRoot[promptKey] = uuid }
            key = promptKey
        } else if type == "user", key == nil, let prompt = explicitPrompt {
            let existing = "claude:\(thread):prompt:\(prompt)"
            if ledger.turns[existing] != nil { key = existing }
        }
        guard let key else { return nil }
        ancestry[uuid] = key
        var turn = ledger.turns[key] ?? ExecutionTurnRecord(id: key, threadID: thread, ownerIsExplicit: true,
            startedAt: date, observedAt: date, status: "recorded")
        if ledger.threads[thread] == nil {
            ledger.threads[thread] = ExecutionThread(id: thread, parentID: agent == nil ? nil : session,
                                                       client: .claudeCode, label: agent == nil ? tr("主会话") : tr("子代理"))
        }
        let latest = date >= turn.observedAt
        turn.observedAt = max(turn.observedAt, date)
        if type == "assistant" {
            if let model = message["model"] as? String, !model.hasPrefix("<") { turn.model = model }
            if let effort = RequestMode.level(row["perTurnEffort"]) ?? RequestMode.level(row["effort"]) {
                turn.effort = effort
                turn.effortDate = date
            }
            if latest, message["stop_reason"] as? String == "end_turn", let start = turn.startedAt,
               date >= start {
                turn.endedAt = date
                turn.durationMs = date.timeIntervalSince(start) * 1000
                turn.status = "completed"
            } else if latest, let ended = turn.endedAt, date > ended {
                turn.endedAt = nil
                turn.durationMs = nil
                turn.status = "recorded"
            }
            for block in blocks where block["type"] as? String == "tool_use" {
                guard let id = block["id"] as? String else { continue }
                let activity = "claude:\(thread):tool:\(id)"
                if block["name"] as? String == "TodoWrite", let input = block["input"] as? [String: Any] {
                    turn.updatePlan(input["todos"], at: date)
                }
                if ledger.activities[activity] == nil {
                    ledger.activities[activity] = ExecutionActivity(id: activity, threadID: thread, turnID: key,
                        kind: Self.toolKind(block["name"] as? String), endedAt: date, status: "requested")
                }
            }
        }
        for result in results {
            guard let id = result["tool_use_id"] as? String else { continue }
            let activity = "claude:\(thread):tool:\(id)"
            guard var item = ledger.activities[activity], item.endedAt <= date else { continue }
            item.endedAt = date
            item.status = result["is_error"] as? Bool == true ? "failed" : "completed"
            // These tools target one file per successful invocation. Count operations, never unique paths.
            if item.kind == .edit, item.status == "completed" { item.fileChanges = 1 }
            ledger.activities[activity] = item
        }
        if branchedPrompts.contains(key) {
            turn.startedAt = nil
            turn.endedAt = nil
            turn.durationMs = nil
            turn.status = "branched"
        }
        ledger.turns[key] = turn
        return key
    }

    private static func toolKind(_ name: String?) -> ExecutionActivityKind {
        switch name {
        case "Bash", "PowerShell": .command
        case "Edit", "Write", "MultiEdit", "NotebookEdit": .edit
        case "Read", "Glob", "Grep", "WebFetch", "WebSearch": .search
        case "Agent", "Task": .agent
        case "EnterPlanMode", "ExitPlanMode", "TodoWrite": .plan
        default: name?.hasPrefix("mcp__") == true ? .connector : .other
        }
    }
}
