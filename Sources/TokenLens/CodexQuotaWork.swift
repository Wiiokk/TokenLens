import Foundation

/// A measured response. Cached input is already inside input, reasoning is already inside output.
struct CodexQuotaWork: Codable, Hashable, Sendable {
    let id: String
    let date: Date
    let tokens: Int
    let model: String
    var provisional = false
    var cachedInput: Int? = nil
    var output: Int? = nil
    // Set while rebuilding the in-memory history from existing dated receipts.
    var confirmedAt: Date? = nil

    func isConfirmed(since: Date, at now: Date) -> Bool {
        !provisional && tokens > 0 && date >= since && date <= now && (confirmedAt ?? date) <= now
    }
}

/// A receipt can arrive just after its usage record. A later, explicitly different
/// pool must also retract an in-flight estimate, including across the fast/normal scan boundary.
struct CodexWorkReceipt: Codable, Hashable, Sendable {
    enum Status: Int, Codable, Sendable { case provisional, confirmed, excluded, uncovered }
    let account: String
    let work: CodexQuotaWork
    let status: Status
    let observed: Date
}

extension Array where Element == CodexWorkReceipt {
    /// Normal transcripts report usage then its pool in the very next event. The
    /// final receipt alone carries all the evidence the ledger needs to persist.
    mutating func record(_ changes: [Element]) {
        for receipt in changes {
            if let previous = last, previous.status == .provisional, receipt.status != .provisional,
               receipt.account == previous.account, receipt.work.id == previous.work.id {
                self[count - 1] = receipt
            } else {
                append(receipt)
            }
        }
    }
}

struct CodexWorkLedger: Sendable {
    private var rows: [String: [String: CodexWorkReceipt]] = [:]
    private(set) var digest = 0

    // A completed scan is shared by the dashboard and live tail. Only sort
    // accounts that are actually viewed, once for this immutable snapshot.
    // A write detaches the cache before mutating the value-type dictionary.
    private final class Order: @unchecked Sendable {
        private let lock = NSLock()
        private var sorted: [String: [CodexWorkReceipt]] = [:]

        func values(for account: String, rows: [String: CodexWorkReceipt]) -> [CodexWorkReceipt] {
            lock.withLock {
                if let existing = sorted[account] { return existing }
                let values = rows.values.sorted(by: CodexWorkLedger.earlier)
                sorted[account] = values
                return values
            }
        }
    }
    private var order: Order?
    mutating func prepareForLiveUpdates() {
        if !rows.isEmpty && order == nil { order = Order() }
    }

    private static func earlier(_ a: CodexWorkReceipt, _ b: CodexWorkReceipt) -> Bool {
        if a.work.date != b.work.date { return a.work.date < b.work.date }
        return a.work.id < b.work.id
    }

    private static func replaces(_ old: CodexWorkReceipt?, with new: CodexWorkReceipt) -> Bool {
        guard let old else { return true }
        if new.status == .provisional { return old.status == .provisional && old.observed < new.observed }
        return old.status == .provisional ||
            (old.observed, old.status.rawValue) < (new.observed, new.status.rawValue)
    }

    mutating func add(_ receipt: CodexWorkReceipt) {
        let account = receipt.account, id = receipt.work.id
        let old = rows[account]?[id]
        guard Self.replaces(old, with: receipt) else { return }
        order = nil
        if let old { digest ^= old.hashValue }
        rows[account, default: [:]][id] = receipt
        digest ^= receipt.hashValue
    }

    func history(account: String, adding extra: [CodexWorkReceipt], allowProvisional: Bool, now: Date) -> [CodexQuotaWork] {
        evidence(account: account, adding: extra, allowProvisional: allowProvisional, now: now) ?? []
    }

    /// nil means the verified stream has an outstanding attribution gap. An empty
    /// array is a complete ledger with no applicable work for this account.
    func evidence(account: String, adding extra: [CodexWorkReceipt], allowProvisional: Bool, now: Date) -> [CodexQuotaWork]? {
        let base = rows[account] ?? [:]
        var updates: [String: CodexWorkReceipt] = [:]
        for row in extra where row.account == account {
            let id = row.work.id
            if Self.replaces(updates[id] ?? base[id], with: row) { updates[id] = row }
        }
        let ordered = order?.values(for: account, rows: base) ?? base.values.sorted(by: Self.earlier)
        let tail = updates.values.sorted(by: Self.earlier)
        let lower = now.addingTimeInterval(-48 * 3600)
        var result: [CodexQuotaWork] = []
        result.reserveCapacity(ordered.count + tail.count)
        var i = 0, j = 0
        while i < ordered.count || j < tail.count {
            let row: CodexWorkReceipt
            if j < tail.count && (i == ordered.count || Self.earlier(tail[j], ordered[i])) {
                row = tail[j]
                j += 1
            } else {
                row = ordered[i]
                i += 1
                if !updates.isEmpty && updates[row.work.id] != nil { continue }
            }
            // Time and policy are evaluated on every read, including cache hits.
            guard row.observed <= now, row.work.date >= lower else { continue }
            let age = now.timeIntervalSince(row.work.date)
            if row.status == .uncovered && age < 900 { return nil }
            guard age >= 0, row.status == .confirmed ||
                    (allowProvisional && row.status == .provisional && age <= 900) else { continue }
            var work = row.work
            work.provisional = row.status == .provisional
            work.confirmedAt = row.status == .confirmed ? row.observed : nil
            result.append(work)
        }
        return result
    }
}
