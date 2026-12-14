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

    mutating func add(_ receipt: CodexWorkReceipt) {
        let account = receipt.account, id = receipt.work.id
        if let old = rows[account]?[id] {
            if old == receipt || (old.status != .provisional && receipt.status == .provisional)
                || (old.status == .provisional && receipt.status == .provisional && old.observed >= receipt.observed)
                || (old.status != .provisional && receipt.status != .provisional &&
                    (old.observed, old.status.rawValue) >= (receipt.observed, receipt.status.rawValue)) { return }
            digest ^= old.hashValue
        }
        rows[account, default: [:]][id] = receipt
        digest ^= receipt.hashValue
    }

    func history(account: String, adding extra: [CodexWorkReceipt], allowProvisional: Bool, now: Date) -> [CodexQuotaWork] {
        evidence(account: account, adding: extra, allowProvisional: allowProvisional, now: now) ?? []
    }

    /// nil means the verified stream has an outstanding attribution gap. An empty
    /// array is a complete ledger with no applicable work for this account.
    func evidence(account: String, adding extra: [CodexWorkReceipt], allowProvisional: Bool, now: Date) -> [CodexQuotaWork]? {
        var ledger = self
        for receipt in extra where receipt.account == account { ledger.add(receipt) }
        let lower = now.addingTimeInterval(-48 * 3600)
        guard let values = ledger.rows[account]?.values else { return [] }
        // An exceptional burst exhausted this stream's in-flight pool matching buffer.
        // Keep the official value until uncertain work can no longer affect a live estimate.
        guard !values.contains(where: { $0.status == .uncovered && $0.observed <= now
            && now.timeIntervalSince($0.work.date) < 900 }) else { return nil }
        return values.compactMap { row in
            guard row.work.date >= lower, row.work.date <= now, row.observed <= now,
                  row.status == .confirmed || (allowProvisional && row.status == .provisional) else { return nil }
            var work = row.work
            work.provisional = row.status == .provisional
            work.confirmedAt = row.status == .confirmed ? row.observed : nil
            if work.provisional && now.timeIntervalSince(work.date) > 900 { return nil }
            return work
        }.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
    }
}
