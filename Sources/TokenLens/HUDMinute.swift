import Foundation

/// Only receipts have a timestamp precise enough for the live display. The
/// bins describe when requests were recorded, not a model's decoding speed.
struct HUDMinute: Sendable {
    struct Bin: Equatable, Sendable {
        var tokens = 0
        var requests = 0
    }

    private struct Receipt: Sendable {
        let second: Int
        let tokens: Int
    }

    private var bins: [Int: Bin] = [:]
    private var ledger: [String: Receipt] = [:]

    mutating func include(_ event: UsageEvent) {
        guard event.kind == .request else { return }
        let item = Receipt(second: Int(floor(event.date.timeIntervalSince1970)), tokens: event.total)
        if !event.recordID.isEmpty {
            guard replace(id: event.recordID, with: item) else { return }
        }
        bins[item.second, default: Bin()].tokens += item.tokens
        bins[item.second, default: Bin()].requests += 1
    }

    /// The pending projection can outlive a ledger revision. Replace matching
    /// IDs, never add a request a second time during a reconciliation.
    @discardableResult
    mutating func merge(_ pending: [String: BoostReading], for provider: HomeProvider, at now: Date,
                        since day: Date = .distantPast) -> Int {
        var added = 0
        for (key, row) in pending where row.provider == provider && row.date <= now && now.timeIntervalSince(row.date) < 60 {
            let second = Int(floor(row.date.timeIntervalSince1970))
            let old = ledger[key]
            guard replace(id: key, with: Receipt(second: second, tokens: row.tokens)) else { continue }
            if row.date >= day { added += row.tokens }
            if let old, Double(old.second) >= day.timeIntervalSince1970 { added -= old.tokens }
            bins[second, default: Bin()].tokens += row.tokens
            bins[second, default: Bin()].requests += 1
        }
        return added
    }

    /// Ignore history, metadata corrections and late replays. Only new receipt
    /// IDs can light up a daily total. Reading the minute never scans a day.
    func newReceipts(since previous: Self, after start: Int, through end: Int) -> Int {
        ledger.reduce(into: 0) { value, entry in
            let row = entry.value
            if row.second >= start, row.second <= end, previous.ledger[entry.key] == nil {
                value += row.tokens
            }
        }
    }

    private mutating func replace(id: String, with next: Receipt) -> Bool {
        if let prior = ledger[id] {
            guard prior.tokens < next.tokens else { return false }
            bins[prior.second, default: Bin()].tokens -= prior.tokens
            bins[prior.second, default: Bin()].requests -= 1
        }
        ledger[id] = next
        return true
    }

    struct Frame: Equatable, Sendable {
        let second: Int
        let samples: [Bin]
        let tokens: Int
        let requests: Int
        // A leading zero gives the first second its own line segment.
        var cumulative: [Int] {
            var result = [0]
            result.reserveCapacity(samples.count + 1)
            var amount = 0
            for bin in samples {
                amount += bin.tokens
                result.append(amount)
            }
            return result
        }
        var peak: Int { samples.map(\.tokens).max() ?? 0 }
    }

    func frame(at date: Date) -> Frame {
        let last = Int(floor(date.timeIntervalSince1970))
        let samples = ((last - 59)...last).map { bins[$0] ?? Bin() }
        return Frame(second: last, samples: samples, tokens: samples.reduce(0) { $0 + $1.tokens },
                     requests: samples.reduce(0) { $0 + $1.requests })
    }
}

/// One presentation per clock tick, regardless of how many ledger snapshots
/// arrived. UI only. The ledger remains the source of truth.
struct HUDTokenPickup {
    struct Sample {
        let provider: HomeProvider
        let day: Date
        let second: Int
        let confirmed: Int
        let pending: Int
        let tape: HUDMinute
        let boosting: Bool
        var total: Int { confirmed + pending }

        struct Key: Equatable {
            let provider: HomeProvider
            let day: Date
            let second, confirmed, pending: Int
            let boosting: Bool
        }

        var key: Key {
            Key(provider: provider, day: day, second: second, confirmed: confirmed,
                pending: pending, boosting: boosting)
        }

        func sameCounter(as other: Sample) -> Bool {
            day == other.day && provider == other.provider && boosting == other.boosting
        }
    }

    private(set) var current: Sample?
    private(set) var gain = 0
    private(set) var sequence: UInt = 0

    mutating func update(_ next: Sample?, animated: Bool) {
        guard let previous = current, let next, previous.sameCounter(as: next) else {
            current = next
            gain = 0
            return
        }
        let elapsed = next.second - previous.second
        // Boost may discard its pending projection a fraction earlier than
        // the new HUD summary is published. Don't subtract and replay it.
        if previous.pending > 0, next.total < previous.total, next.confirmed == previous.confirmed,
           (0...2).contains(elapsed) { return }
        current = next
        let increase = next.total - previous.total
        // Never cancel a flight just because a clock tick or reconciliation
        // arrived between takeoff and impact.
        if increase == 0, animated { return }
        guard animated, increase > 0, (0...6).contains(elapsed),
              next.tape.newReceipts(since: previous.tape,
                                    after: max(Int(next.day.timeIntervalSince1970), next.second - 12),
                                    through: next.second) == increase else {
            gain = 0
            return
        }
        gain = increase
        sequence &+= 1
    }
}
