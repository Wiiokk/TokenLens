import Foundation

/// Only the current, explicitly linked turn contributes. A session-wide or parent total
/// would double-count subagents and show old charges before a new turn's first receipt.
struct LiveTaskRow: Identifiable, Sendable {
    var signal: AgentSignal
    let thread: String
    var parentID: String?
    var turn: ExecutionTurnRecord?
    var totals = Totals()
    var model = ""
    var mode = RequestMode()
    var files = 0
    var failures = 0
    var retries = 0
    var lastTool: ExecutionActivityKind?
    var id: String { signal.id }
    func belongs(to update: AgentSignal) -> Bool {
        signal.id == update.id && signal.since == update.since
            && signal.project == update.project && signal.phase == update.phase
    }
    var nested = false
    var project: String
}

struct LiveTaskProject: Identifiable, Sendable {
    let id: String
    let rows: [LiveTaskRow]
    var waiting: Int { rows.filter { $0.signal.phase == .waiting }.count }
}

enum LiveTaskProjection {
    /// A heartbeat can change labels, expiry and child count without changing what we
    /// need from the ledger. Do not cancel an in-flight read for these, or for sorting.
    struct Revision: Equatable {
        private struct TaskKey: Equatable {
            let id: String
            let since: Date
            let phase: AgentSignal.Phase
            let project: String
        }
        private let tasks: [TaskKey]
        init(_ signals: [AgentSignal]) {
            tasks = signals.map {
                TaskKey(id: $0.id, since: $0.since, phase: $0.phase, project: $0.project)
            }.sorted { $0.id < $1.id }
        }
    }

    /// Publish the current signals immediately. Reuse details for matching turns only,
    /// with no historical scan or loading placeholder on the presentation thread.
    static func current(signals: [AgentSignal], reusing projects: [LiveTaskProject], now: Date) -> [LiveTaskProject] {
        guard !signals.isEmpty else { return [] }
        let previous = Dictionary(projects.flatMap(\.rows).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var rows: [String: LiveTaskRow] = [:]
        var owner: [String: String] = [:]
        for signal in signals where signal.phase != .idle && signal.observed <= now && signal.validThrough > now {
            let thread = signal.destination.ledgerID
            if var row = previous[signal.id], row.belongs(to: signal) {
                row.signal = signal
                rows[signal.id] = row
            } else {
                rows[signal.id] = LiveTaskRow(signal: signal, thread: thread, project: signal.project)
            }
            owner[thread] = signal.id
        }
        return grouped(rows, owner: owner)
    }

    static func build(signals: [AgentSignal], ledger: ExecutionLedger, events: [UsageEvent],
                      costs: [LedgerCharge], now: Date) -> [LiveTaskProject] {
        var rows: [String: LiveTaskRow] = [:]
        var owner: [String: String] = [:]
        for signal in signals where signal.phase != .idle && signal.observed <= now && signal.validThrough > now {
            let sid = signal.destination.ledgerID
            var row = LiveTaskRow(signal: signal, thread: sid, project: signal.project)
            if (ledger.threads[sid]?.client ?? .codex) == signal.client {
                owner[sid] = signal.id
                if let parent = ledger.threads[sid]?.parentID, parent != sid { row.parentID = parent }
            }
            rows[signal.id] = row
        }
        guard !rows.isEmpty else { return [] }
        guard !owner.isEmpty else { return grouped(rows, owner: owner) }
        var latest: [String: ExecutionTurnRecord] = [:]
        // Compare starts first. A delayed completion from an earlier turn must not
        // suppress the new one. Conversely, a completed latest turn closes all stale ones.
        for (offset, turn) in ledger.turns.values.enumerated() {
            if offset.isMultiple(of: 256), Task.isCancelled { return [] }
            guard let key = owner[turn.threadID] else { continue }
            if let old = latest[key], (turn.startedAt ?? turn.observedAt, turn.observedAt, turn.id)
                <= (old.startedAt ?? old.observedAt, old.observedAt, old.id) { continue }
            latest[key] = turn
        }
        var byTurn: [String: String] = [:]
        for (key, turn) in latest {
            guard var row = rows[key], turn.endedAt == nil,
                  turn.status == "inProgress" || turn.status == "recorded",
                  turn.observedAt >= row.signal.since.addingTimeInterval(-ConsentLedger.freshness)
            else { continue }
            row.turn = turn
            row.model = turn.model
            rows[key] = row
            byTurn[turn.id] = key
        }
        if !byTurn.isEmpty {
            // Use the ledger's aligned charge vector, including partial pricing. Never
            // retain request details in the result sent back to the UI.
            var lastRequest: [String: Date] = [:]
            for index in events.indices.reversed() {
                if index.isMultiple(of: 256), Task.isCancelled { return [] }
                guard let tid = events[index].turnID, let key = byTurn[tid],
                      var row = rows[key], let turn = row.turn else { continue }
                let event = events[index]
                guard event.client == row.signal.client, event.kind == .request,
                      turn.ownerIsExplicit || event.sessionId == row.thread else { continue }
                row.totals.add(event, cost: costs.indices.contains(index) ? costs[index] : .unknown)
                if event.date > (lastRequest[key] ?? .distantPast) {
                    lastRequest[key] = event.date
                    if !event.model.isEmpty { row.model = event.model }
                    // The catalog resolves same-name folders and the user's project merges.
                    if !event.project.isEmpty, event.sourceProjectID != nil || row.project.isEmpty {
                        row.project = event.project
                    }
                    row.mode = event.mode
                    if event.fast, row.mode.speed == nil { row.mode.speed = "fast" }
                }
                rows[key] = row
            }
            var lastTool: [String: (Date, String)] = [:]
            for (offset, activity) in ledger.activities.values.enumerated() {
                if offset.isMultiple(of: 256), Task.isCancelled { return [] }
                guard let key = byTurn[activity.turnID], var row = rows[key],
                      activity.threadID == row.thread else { continue }
                if activity.kind == .retry { row.retries += 1 }
                let failed = ["failed", "error", "blocked", "declined"].contains(activity.status.lowercased())
                    || (activity.exitCode ?? 0) != 0
                if failed { row.failures += 1 }
                if activity.kind == .edit, !failed { row.files += activity.fileChanges }
                if activity.kind.countsAsTool, (activity.endedAt, activity.id) > (lastTool[key] ?? (.distantPast, "")) {
                    lastTool[key] = (activity.endedAt, activity.id)
                    row.lastTool = activity.kind
                }
                rows[key] = row
            }
            for (key, turn) in latest where byTurn[turn.id] != nil {
                if turn.effort != "unknown", rows[key]?.mode.effort == nil { rows[key]?.mode.effort = turn.effort }
                if rows[key]?.mode.requestedSpeed == nil { rows[key]?.mode.requestedSpeed = turn.requestedSpeed }
            }
        }

        return grouped(rows, owner: owner)
    }

    private static func grouped(_ rows: [String: LiveTaskRow], owner: [String: String]) -> [LiveTaskProject] {
        // Show an explicit child directly after its parent. A fork is an independent
        // session. Cyclic or external links still yield exactly one row per live signal.
        let groups = Dictionary(grouping: rows.values, by: \.project)
        return groups.map { project, members in
            let sorted = members.sorted {
                let a = $0.signal, b = $1.signal
                return (a.phase == .waiting ? 0 : 1, a.since, a.id) < (b.phase == .waiting ? 0 : 1, b.since, b.id)
            }
            var children: [String: [LiveTaskRow]] = [:]
            var roots: [LiveTaskRow] = []
            for row in sorted {
                if let sid = row.parentID, let pid = owner[sid], let parent = rows[pid],
                   parent.project == project, parent.signal.client == row.signal.client {
                    children[pid, default: []].append(row)
                } else { roots.append(row) }
            }
            var ordered: [LiveTaskRow] = [], seen: Set<String> = []
            for root in roots + sorted where !seen.contains(root.id) {
                var stack = [root]
                while var next = stack.popLast() {
                    guard seen.insert(next.id).inserted else { continue }
                    next.nested = next.id != root.id
                    ordered.append(next)
                    if let linked = children[next.id] { stack.append(contentsOf: linked.reversed()) }
                }
            }
            return LiveTaskProject(id: project, rows: ordered)
        }.sorted {
            if $0.waiting != $1.waiting { return $0.waiting > $1.waiting }
            return $0.id < $1.id
        }
    }
}
