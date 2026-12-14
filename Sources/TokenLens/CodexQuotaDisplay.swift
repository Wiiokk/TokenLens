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

        var point: CodexQuotaForecast.Point {
            .init(date: observed, used: window.usedPercent, direct: direct)
        }

        func sameCycle(as old: Self, anchor: Date?) -> Bool {
            root == old.root && account == old.account && pool == old.pool &&
            window.id == old.window.id && window.minutes == old.window.minutes &&
            CodexQuota.Window.sameReset(window.resetsAt, anchor)
        }

        /// A repeated integer log has no new fractional precision. Keep displaying the
        /// last fit while its replacement is computed, even if its timestamp changes.
        func allowsForecast(from old: Self, anchor: Date?) -> Bool {
            guard sameCycle(as: old, anchor: anchor), lastDirect == old.lastDirect,
                  window.usedPercent == old.window.usedPercent else { return false }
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
        let accepted = Self(accepting: next, anchor: sameCycle ? resetAnchor : next.window.resetsAt)
        guard sameCycle, next.account != nil, next.lastDirect == reading.lastDirect,
              !reading.window.expired(at: now), !next.window.expired(at: now),
              next.point.isIntegerLogDip(after: reading.point) else { return accepted }

        // Concurrent writers occasionally report the preceding integer before catching up.
        // Start one grace period at the first dip. Repetitions cannot postpone its deadline.
        let until = pending?.until ?? min(next.observed, now).addingTimeInterval(CodexQuotaForecast.Point.briefDip)
        guard now < until else { return accepted }
        var holding = self
        holding.pending = Pending(reading: next, until: until)
        return holding
    }
}
