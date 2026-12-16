import Foundation

/// State for the visible allowance. The underlying log retains every observation.
struct CodexQuotaDisplay: Equatable {
    struct Reading: Equatable {
        let root: String
        let account: String?
        let pool: String
        let window: CodexQuota.Window
        let observed: Date
        let direct: Bool
        let lastDirect: Date?
        var lastDirectUsed: Double? = nil
        var isShared = false

        var isAccountWeekly: Bool {
            account != nil && CodexQuota.supportsCodexWork(pool) && window.minutes == 10_080
        }

        var point: CodexQuotaForecast.Point {
            .init(date: observed, used: window.usedPercent, direct: direct)
        }

        func sameCycle(as old: Self, anchor: Date?) -> Bool {
            root == old.root && account == old.account && pool == old.pool && isShared == old.isShared &&
            window.id == old.window.id && window.minutes == old.window.minutes &&
            CodexQuota.Window.sameReset(window.resetsAt, anchor)
        }

        /// A repeated integer log has no new fractional precision. Keep displaying the
        /// last fit while its replacement is computed, even if its timestamp changes.
        func allowsForecast(from old: Self, anchor: Date?) -> Bool {
            guard sameCycle(as: old, anchor: anchor),
                  window.usedPercent == old.window.usedPercent else { return false }
            // Both sources report whole points. A newer observation of the same weekly
            // integer cannot resolve tenths that were inferred from confirmed local work.
            if isAccountWeekly, window.usedPercent.rounded() == window.usedPercent, observed >= old.observed { return true }
            guard lastDirect == old.lastDirect else { return false }
            if observed == old.observed { return direct == old.direct }
            return observed > old.observed && !direct && window.usedPercent.rounded() == window.usedPercent
        }
    }

    struct Pending: Equatable {
        let reading: Reading
        let until: Date
    }

    let reading: Reading
    let resetAnchor: Date?
    private(set) var pending: Pending?

    init(_ reading: Reading) {
        self.reading = reading
        self.resetAnchor = reading.window.resetsAt
    }

    private init(accepting next: Reading, anchor: Date?) {
        reading = next
        resetAnchor = anchor
    }

    func receiving(_ next: Reading, at now: Date) -> Self {
        let sameCycle = next.sameCycle(as: reading, anchor: resetAnchor)
        // The full ledger can briefly lag the live tail it replaces. An older
        // observation in this same verified cycle cannot revise a newer measurement.
        if sameCycle, next.isAccountWeekly, !reading.window.expired(at: now),
           (next.observed < reading.observed || (next.observed == reading.observed && reading.direct && !next.direct)) {
            return self
        }
        if !next.direct, next.isAccountWeekly, reading.isAccountWeekly,
           next.root == reading.root, next.account == reading.account, next.pool == reading.pool,
           next.isShared == reading.isShared, next.window.id == reading.window.id,
           CodexQuota.Window.isOlderWeek(next.window.resetsAt, than: resetAnchor, at: next.observed),
           !(next.lastDirect.map { $0 > reading.observed && next.lastDirectUsed != nil } ?? false) {
            return self
        }
        let accepted = Self(accepting: next, anchor: sameCycle ? resetAnchor : next.window.resetsAt)
        // The account response and a newer session envelope can arrive in the same refresh.
        // Honor an agreeing account measurement made after the last displayed reading.
        if sameCycle, next.isAccountWeekly, let confirmation = next.lastDirect, confirmation > reading.observed,
           confirmation <= next.observed, next.lastDirectUsed == next.window.usedPercent { return accepted }
        if sameCycle, next.isAccountWeekly, next.point.isRapidWeeklyDip(after: reading.point),
           !reading.window.expired(at: now), !next.window.expired(at: now) {
            // Wait at most one brief callback interval. A second lower reading,
            // changed cycle or account response must pass through immediately.
            let until = next.observed.addingTimeInterval(CodexQuotaForecast.Point.briefDip)
            guard now < until, pending == nil || pending?.reading == next else { return accepted }
            var holding = self
            holding.pending = Pending(reading: next, until: until)
            return holding
        }
        guard sameCycle, next.account != nil, next.isAccountWeekly || next.lastDirect == reading.lastDirect,
              !reading.window.expired(at: now), !next.window.expired(at: now),
              next.point.isIntegerLogDip(after: reading.point, weekly: next.isAccountWeekly) else { return accepted }

        // Concurrent writers occasionally report the preceding integer before catching up.
        // Start one grace period at the first dip. Repetitions cannot postpone its deadline.
        let grace = next.isAccountWeekly ? CodexQuotaForecast.Point.weeklyDipGrace : CodexQuotaForecast.Point.briefDip
        let until = pending?.until ?? min(next.observed, now).addingTimeInterval(grace)
        // A timer cannot corroborate one weekly writer. Require a subsequent log observation
        // spanning the grace period, or accept a direct account response immediately.
        if next.isAccountWeekly {
            if pending != nil, next.observed >= until { return accepted }
        } else if now >= until { return accepted }
        var holding = self
        holding.pending = Pending(reading: next, until: until)
        return holding
    }
}
