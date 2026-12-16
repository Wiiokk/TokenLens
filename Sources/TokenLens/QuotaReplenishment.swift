import Foundation

/// Observed percentage-point changes in one account, pool and window. Account credit
/// balances and redeemed cards are separate quantities and never enter these totals.
struct QuotaReplenishment: Sendable {
    struct Event: Identifiable, Equatable, Sendable {
        enum Kind: Equatable, Sendable { case cycleReset, earlyReset, inCycleRecovery, observedRecovery }
        enum Evidence: Equatable, Sendable { case direct, corroborated }

        let date: Date
        let previousDate: Date
        let observedAt: Date
        let kind: Kind
        let beforeUsed: Double
        let afterUsed: Double
        let evidence: Evidence

        // Events are scoped to one series before comparison. At most one observed
        // transition per timestamp survives the reconciliation below.
        var id: Date { date }
        var points: Double { max(0, beforeUsed - afterUsed) }
    }

    private(set) var events: [Event] = []
    private(set) var consumed = 0.0
    private(set) var restored = 0.0
    private(set) var hasCoverage = false
    private(set) var breaks: Set<Date> = []
    private(set) var retiredEchoes: Set<Date> = []

    init(history: [QuotaReading], interval: DateInterval) {
        guard let first = history.first, let account = first.account, !account.isEmpty,
              let pool = first.poolID, !pool.isEmpty, let minutes = first.minutes, minutes > 0,
              history.allSatisfy({ $0.source == first.source && $0.account == account &&
                  $0.window == first.window && $0.minutes == minutes && $0.poolID == pool })
        else { return }

        let duration = Double(minutes) * 60
        let rows = history.filter {
            $0.date < interval.end && $0.date >= interval.start.addingTimeInterval(-duration) &&
                $0.used.isFinite && (0...100).contains($0.used)
        }.sorted { $0.date < $1.date }

        // Prefer the direct account read at a colliding timestamp. Two equally
        // authoritative but contradictory samples cannot provide a usable baseline.
        var baseline: QuotaReading?
        var cycle: Date?
        var cycleWasDirect = false
        var pending: QuotaReading?
        // Several recharges may replace still-active deadlines in quick succession.
        // Retain all of them until expiry to reject delayed snapshots from any writer.
        var retired: [Date: Bool] = [:]
        var lastRecovery: Event?
        var rebound: QuotaReading?
        var index = 0
        while index < rows.count {
            if Task.isCancelled { return }
            let start = index
            let date = rows[index].date
            repeat { index += 1 } while index < rows.count && rows[index].date == date
            let group = rows[start..<index]
            let direct = group.contains { $0.direct == true }
            let peers = group.lazy.filter { ($0.direct == true) == direct }
            // Use the earliest equivalent deadline as a fixed anchor independent of file order.
            let next = peers.min { ($0.reset ?? .distantPast) < ($1.reset ?? .distantPast) }!
            guard peers.allSatisfy({ $0.used == next.used && Self.sameReset($0.reset, next.reset) }) else {
                breaks.insert(date)
                baseline = nil
                cycle = nil
                cycleWasDirect = false
                pending = nil
                rebound = nil
                lastRecovery = nil
                continue
            }
            if let reset = next.reset, reset <= date || reset.timeIntervalSince(date) > duration + 2 { continue }
            guard let old = baseline, date.timeIntervalSince(old.date) <= duration else {
                if baseline != nil { breaks.insert(date) }
                baseline = next
                cycle = next.reset
                cycleWasDirect = direct
                pending = nil
                rebound = nil
                lastRecovery = nil
                retired.removeAll()
                continue
            }

            func matchesAnchor(_ reset: Date?, at sampleDate: Date) -> Bool {
                Self.sameReset(reset, cycle) || (
                    CodexQuota.supportsCodexWork(pool) && minutes == 10_080 && (cycleWasDirect || direct) &&
                    CodexQuota.Window.matchesWeeklyAccountReset(reset, cycle, at: sampleDate)
                )
            }
            let matches = matchesAnchor(next.reset, at: date)
            if matches && direct && !cycleWasDirect {
                cycle = next.reset
                cycleWasDirect = true
            }
            if !matches && !direct {
                let stale = retired.contains { deadline, wasDirect in
                    deadline > date && (Self.sameReset(next.reset, deadline) ||
                        (CodexQuota.supportsCodexWork(pool) && minutes == 10_080 && wasDirect &&
                         CodexQuota.Window.matchesWeeklyAccountReset(next.reset, deadline, at: date)))
                }
                if stale {
                    retiredEchoes.insert(date)
                    continue
                }
            }

            // A deadline passing by itself is not an event. Require a fresh
            // unexpired window after the old deadline. Long gaps can span several
            // resets and are deliberately left unallocated.
            if !matches, let boundary = cycle, let deadline = next.reset,
               old.date < boundary, boundary <= date, deadline > date {
                let event = Event(date: boundary, previousDate: old.date, observedAt: date, kind: .cycleReset,
                                  beforeUsed: old.used, afterUsed: next.used,
                                  evidence: next.direct == true ? .direct : .corroborated)
                if boundary >= interval.start {
                    record(event)
                    hasCoverage = true
                }
                // When the reported length and deadline place the new cycle's
                // entire lifetime in the range, all of its used balance belongs
                // here, including activity before its first observed snapshot.
                let newStart = deadline.addingTimeInterval(-duration)
                if newStart >= interval.start && newStart >= boundary.addingTimeInterval(-2) && newStart <= date {
                    consumed += next.used
                    hasCoverage = true
                } else if old.date >= interval.start {
                    consumed += max(0, next.used - old.used)
                    hasCoverage = true
                }
                breaks.insert(date)
                baseline = next
                cycle = deadline
                cycleWasDirect = direct
                pending = nil
                rebound = nil
                lastRecovery = nil
                retired = retired.filter { $0.key > date }
                continue
            }

            let bothInside = old.date >= interval.start
            if next.reset == nil && !direct && (cycle.map { $0 > date } == true || lastRecovery?.kind == .observedRecovery) {
                // A writer can omit its deadline. Its incomplete copy cannot
                // discard the active baseline before the account confirms a change.
                continue
            }
            if next.used < old.used, let oldDeadline = cycle, oldDeadline > date,
               next.reset != nil || direct {
                breaks.insert(date)
                // A one-point drop in integer log snapshots often comes from a
                // concurrent writer. Holding the high water mark also prevents
                // the rebound from being counted as fresh consumption.
                if !direct && old.used - next.used <= 1 {
                    pending = nil
                    continue
                }
                func supportsDrop(_ lower: QuotaReading) -> Bool {
                    Self.sameReset(lower.reset, next.reset) || (matches && matchesAnchor(lower.reset, at: lower.date))
                }
                let confirmed = pending.flatMap { lower -> QuotaReading? in
                    // A matching account response can immediately confirm the
                    // first new-cycle snapshot, even when its countdown drifted.
                    if direct, !matches, CodexQuota.supportsCodexWork(pool), minutes == 10_080,
                       lower.used == next.used,
                       CodexQuota.Window.matchesWeeklyAccountReset(lower.reset, next.reset, at: lower.date) {
                        return lower
                    }
                    guard supportsDrop(lower),
                          date.timeIntervalSince(lower.date) >= CodexQuotaForecast.Point.briefDip else { return nil }
                    return lower
                }
                if next.direct != true && confirmed == nil {
                    if pending.map(supportsDrop) != true { pending = next }
                    continue
                }
                let firstLow = confirmed ?? next
                // Two log readings support only the smaller of their two drops.
                // The direct account read, when present, supplies the observed level.
                let used = next.direct == true ? next.used : max(firstLow.used, next.used)
                let kind: Event.Kind
                if next.reset == nil {
                    kind = .observedRecovery
                } else {
                    kind = matches ? .inCycleRecovery : .earlyReset
                }
                let event = Event(date: firstLow.date, previousDate: old.date, observedAt: date,
                                  kind: kind, beforeUsed: old.used, afterUsed: used,
                                  evidence: next.direct == true ? .direct : .corroborated)
                if bothInside { record(event); hasCoverage = true }
                if !matches {
                    retired = retired.filter { $0.key > date }
                    retired[oldDeadline] = cycleWasDirect
                    cycle = next.reset
                    cycleWasDirect = direct
                }
                lastRecovery = event
                rebound = nil
                if used > next.used {
                    // Keep the accepted level as the baseline; a further dip still
                    // needs its own evidence before a rebound can count as usage.
                    baseline = firstLow
                    pending = next
                } else {
                    baseline = next
                    pending = nil
                }
                continue
            }

            pending = nil
            // Restoration can be observed before the first request starts the next
            // cycle. Its subsequently reported deadline is distinct evidence; the
            // deadline alone earns no additional replenishment.
            let startsAfterRecovery = cycle == nil && next.reset != nil && lastRecovery?.kind == .observedRecovery
            if matches || startsAfterRecovery, next.used >= old.used {
                // A late echo of the old high immediately after a confirmed drop
                // cannot be counted once as spending and again as restored quota.
                if matches, let lastRecovery, next.direct != true, next.used >= lastRecovery.beforeUsed,
                   date.timeIntervalSince(lastRecovery.observedAt) <= 90 {
                    if let firstHigh = rebound, date.timeIntervalSince(firstHigh.date) >= CodexQuotaForecast.Point.briefDip {
                        rebound = nil
                    } else {
                        if rebound == nil { rebound = next }
                        continue
                    }
                } else { rebound = nil }
                let startsInRange = startsAfterRecovery && old.used == 0 && next.reset.map {
                    let start = $0.addingTimeInterval(-duration)
                    return start >= interval.start && start >= old.date && start <= date
                } == true
                if bothInside || startsInRange {
                    consumed += next.used - old.used
                    hasCoverage = true
                }
                if startsAfterRecovery {
                    breaks.insert(date)
                    lastRecovery = nil
                }
            } else {
                // A deadline revision by itself, or a drop with missing deadline
                // evidence, carries no reliable information about replenishment.
                breaks.insert(date)
                rebound = nil
                lastRecovery = nil
                if direct, let oldDeadline = cycle, oldDeadline > date, next.reset != nil {
                    retired = retired.filter { $0.key > date }
                    retired[oldDeadline] = cycleWasDirect
                }
            }
            baseline = next
            if !matches {
                cycle = next.reset
                cycleWasDirect = direct
            }
        }
    }

    private mutating func record(_ event: Event) {
        events.append(event)
        restored += event.points
    }

    private static func sameReset(_ a: Date?, _ b: Date?) -> Bool {
        a == b || CodexQuota.Window.sameReset(a, b)
    }
}
