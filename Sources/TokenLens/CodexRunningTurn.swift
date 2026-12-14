import Foundation

/// A lifecycle marker for the thread that owns this log. A usage sample alone
/// cannot start a session; completed turns remain as watermarks across resumed copies.
struct CodexRunningTurn: Codable, Sendable {
    let id: String
    var started: Date?
    var ended: Date?
    var observed: Date
    // An unscoped lifecycle can be copied into a fork. A later, explicitly scoped
    // receipt for this turn can confirm its real owner or rule out this file.
    private(set) var ownsTurn: Bool? = nil

    static func restore(_ ledger: ExecutionLedger, session: String, ownerStart: Date?) -> Self? {
        var latest: Self?
        for row in ledger.turns.values where row.threadID == session {
            guard let boundary = row.startedAt ?? row.endedAt,
                  ownerStart.map({ boundary >= $0.addingTimeInterval(-1) }) ?? true else { continue }
            // Persisted starts have seconds precision; the enclosing JSONL timestamp has milliseconds.
            let value = Self(id: row.id, started: row.startedAt, ended: row.endedAt, observed: row.observedAt,
                             ownsTurn: row.ownerIsExplicit ? true : nil)
            merge(value, into: &latest)
        }
        return latest
    }

    private static func earlier(_ a: Self, _ b: Self) -> Bool {
        // An end without its own start closes only the matching turn. Its arrival
        // time cannot establish which of two different turns began first.
        if (a.started == nil) != (b.started == nil) { return a.started == nil }
        return (a.started ?? a.ended ?? a.observed, a.id) < (b.started ?? b.ended ?? b.observed, b.id)
    }

    static func latest(in copies: [Self]) -> Self? {
        var turns: [String: Self] = [:]
        for copy in copies { merge(copy, into: &turns[copy.id]) }
        return turns.values.filter { $0.ownsTurn != false }.max(by: earlier)
    }

    private static func merge(_ value: Self, into current: inout Self?) {
        guard var prior = current else { current = value; return }
        if value.id == prior.id {
            prior.started = [prior.started, value.started].compactMap { $0 }.min()
            prior.ended = [prior.ended, value.ended].compactMap { $0 }.max()
            prior.observed = max(prior.observed, value.observed)
            if prior.ownsTurn != true { prior.ownsTurn = value.ownsTurn ?? prior.ownsTurn }
            current = prior
        } else if earlier(prior, value) {
            current = value
        }
    }

    static func consume(_ type: String, payload: [String: Any], at date: Date, session: String,
                        ownerStart: Date?, current: inout Self?) {
        guard ownerStart.map({ date >= $0 }) ?? true,
              let turn = payload["turn_id"] as? String, !turn.isEmpty else { return }
        let thread = (payload["thread_id"] ?? payload["session_id"]) as? String
        let kind = payload["type"] as? String
        let progress = type == "token_usage_record" || (type == "event_msg" && kind == "item_completed")
        if let thread, thread != session {
            if progress, current?.id == turn, current?.ownsTurn == nil { current?.ownsTurn = false }
            return
        }
        if type == "event_msg", kind == "task_started" {
            merge(Self(id: turn, started: date, ended: nil, observed: date, ownsTurn: thread == nil ? nil : true), into: &current)
        } else if type == "event_msg", kind == "task_complete" || kind == "turn_aborted" {
            // A delayed end for an older turn must not close its active successor.
            if let current, current.id != turn, current.ended == nil { return }
            merge(Self(id: turn, started: nil, ended: date, observed: date, ownsTurn: thread == nil ? nil : true), into: &current)
        } else if progress, thread == session, var run = current,
                  run.id == turn, run.ended == nil {
            run.ownsTurn = true
            run.observed = max(run.observed, date)
            current = run
        }
    }

    func signal(session: String, project: String, at now: Date) -> AgentSignal? {
        guard ownsTurn != false, let started, ended == nil, observed <= now,
              now.timeIntervalSince(observed) < ConsentLedger.freshness else { return nil }
        return AgentSignal(client: .codex, session: session, project: project, phase: .working,
                           agents: 0, observed: observed, since: started)
    }
}
