import Foundation

/// One horizontal slot per reported user turn. Requests without a turn ID
/// stay individually inspectable as R1, R2, … and never inflate the turn count.
struct HUDTurnPoint: Identifiable, Sendable {
    let id: String
    let label: String
    let date: Date
    var rows = [Int]()
    var totals = Totals()
    var child = Totals()
    var context = 0
    var peak = 0
    var limit: Int?
    var missed = 0
    var resent = 0
    var compressed = false
    var breakBefore = false

    var added: Int { totals.total - totals.cacheRead }
    var childAdded: Int { child.total - child.cacheRead }

    mutating func add(_ row: AnalysisRecord, at index: Int, child isChild: Bool, limit: Int?) {
        let e = row.event
        rows.append(index)
        totals.add(e, cost: row.charge)
        missed += max(0, e.mode.cacheMissedTokens ?? 0)
        if isChild {
            child.add(e, cost: row.charge)
        } else {
            // The context belongs to the primary thread, never the last
            // subagent to finish, and is not a sum over repeated prompts.
            context = e.promptSize
            peak = max(peak, context)
            self.limit = e.contextWindow.flatMap { $0 > 0 ? $0 : nil } ?? limit.flatMap { $0 > 0 ? $0 : nil } ?? self.limit
        }
    }
}

struct HUDTurnSeries: Sendable {
    var points = [HUDTurnPoint]()
    var index = [String: Int]()
    var turnCount = 0
    var totals = Totals()
    var hasChildren = false
    var hasMisses = false
    var hasResends = false
    var hasCompactions = false

    /// Fold in child receipts only with a matching root ID, never by time,
    /// model or project name. The global ledger and its totals are untouched.
    static func includeChildren(in rows: inout [AnalysisRecord], events: [UsageEvent],
                                costs: [LedgerCharge], ledger: ExecutionLedger) {
        guard let first = rows.first?.event, first.client == .codex, events.count == costs.count else { return }
        let ids = Set(rows.compactMap { $0.event.turnID }.filter { !$0.isEmpty })
        guard !ids.isEmpty else { return }
        let count = rows.count
        for (i, event) in events.enumerated() {
            if i.isMultiple(of: 512), Task.isCancelled { return }
            guard event.client == first.client, event.sessionId != first.sessionId, !event.kind.isHidden,
                  let turn = event.turnID,
                  let root = event.rootTurnID ?? ledger.turns[turn]?.rootTurnID,
                  root != turn, ids.contains(root) else { continue }
            rows.append(AnalysisRecord(id: event.ledgerID(at: i), event: event, charge: costs[i], parts: [], title: ""))
        }
        if rows.count > count { rows.sort { $0.event.date < $1.event.date } }
    }

    static func build(_ rows: [AnalysisRecord], session: String, ledger: ExecutionLedger,
                      compactions: [Compaction] = []) -> Self {
        var result = Self()
        guard let client = rows.first?.event.client else { return result }
        let sameClient = (ledger.threads[session]?.client ?? .codex) == client
        var marks = compactions.filter { $0.sessionId == session }.map(\.date)
        if sameClient {
            for mark in ledger.compactions.values where mark.threadID == session { marks.append(mark.date) }
        }
        marks.sort()
        var mark = 0
        var lastPrimary: Int?
        var previous: (prompt: Int, cached: Int)?
        var ungrouped = 0
        let roots = Set(rows.compactMap { $0.event.sessionId == session ? $0.event.turnID : nil })
        for (i, row) in rows.enumerated() {
            if i.isMultiple(of: 256), Task.isCancelled { return Self() }
            let e = row.event
            let turn = e.turnID.flatMap { $0.isEmpty ? nil : $0 }
            let evidence = turn.flatMap { ledger.turns[$0] }
            let owned = evidence?.threadID == session && sameClient
            let root = e.rootTurnID ?? evidence?.rootTurnID
            let child = root.map { !$0.isEmpty && $0 != turn && roots.contains($0) } ?? false
            guard e.sessionId == session || child else { continue }
            let id = (child ? root : turn).map { "t:" + $0 } ?? "r:" + row.id
            let offset = result.index[id] ?? result.points.count
            if offset == result.points.count {
                let label: String
                if turn != nil || child {
                    result.turnCount += 1
                    label = "T\(result.turnCount)"
                } else {
                    ungrouped += 1
                    label = "R\(ungrouped)"
                }
                result.index[id] = offset
                result.points.append(.init(id: id, label: label, date: e.date))
            }
            result.points[offset].add(row, at: i, child: child, limit: owned ? evidence?.contextLimit : nil)
            result.totals.add(e, cost: row.charge)
            result.hasChildren = result.hasChildren || child
            result.hasMisses = result.hasMisses || result.points[offset].missed > 0
            guard !child else { continue }
            // A compaction *inside* a turn belongs before its final context.
            // A compaction *between* turns separates their adjacent samples.
            while mark < marks.count && marks[mark] <= e.date {
                if let lastPrimary {
                    previous = nil
                    result.hasCompactions = true
                    result.points[lastPrimary].compressed = true
                    result.points[offset].breakBefore = true
                }
                mark += 1
            }
            // A sharp loss of a previously cached prefix followed by a
            // substantial fresh upload is evidence of a possible resend,
            // not proof of expiry. Exclude explicit compactions and never
            // infer more repeated tokens than the previous prompt held.
            let sent = e.input + e.cacheWrite
            if let previous, e.cacheRead < previous.cached - e.cacheRead,
               e.cacheRead < previous.prompt - e.cacheRead, sent >= previous.prompt - sent,
               (e.mode.cacheMissedTokens ?? 0) == 0 {
                result.points[offset].resent += min(sent, previous.prompt - e.cacheRead)
                result.hasResends = true
            }
            previous = (e.promptSize, e.cacheRead + e.cacheWrite)
            lastPrimary = offset
        }
        if mark < marks.count, let lastPrimary {
            result.hasCompactions = true
            result.points[lastPrimary].compressed = true
        }
        return result
    }
}
