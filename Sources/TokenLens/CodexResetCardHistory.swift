import Foundation

/// Account-level reset cards and credits are separate from percentage-based allowances.
/// The service timestamps grants, but reports redemption only as a state on a later read.
struct CodexResetCardHistory: Sendable {
    struct Event: Identifiable, Sendable {
        enum Kind: Equatable, Sendable {
            case granted
            case redeemed
            case inventoryChange(from: Int, to: Int)
            case balanceIncrease(pool: String, amount: Decimal)
        }

        let id: String
        let kind: Kind
        let date: Date
        var previousObservation: Date? = nil
    }

    private(set) var available: Int?
    private(set) var inventoryDate: Date?
    private(set) var redeemedWithoutDate = 0
    private(set) var events: [Event] = []
    var hasEvidence: Bool { available != nil || !events.isEmpty }
    var redeemed: Int { events.count { $0.kind == .redeemed } }

    /// Two short overlapping observation intervals establish coincidence, not causation.
    func sawRedemption(between before: Date, and after: Date) -> Bool {
        let limit: TimeInterval = 15 * 60
        guard after >= before, after.timeIntervalSince(before) <= limit else { return false }
        return events.contains { event in
            guard event.kind == .redeemed, let start = event.previousObservation,
                  event.date.timeIntervalSince(start) <= limit else { return false }
            return before < event.date && start < after
        }
    }

    init(snapshots: [CodexAccountLimits], root: String, account: String, interval: DateInterval) {
        var grants = Set<String>()
        var redeemedIDs = Set<String>()
        var lastUnredeemed: [String: Date] = [:]
        var balances: [String: (amount: Decimal, date: Date)] = [:]
        let samples = snapshots.filter {
            $0.root == root && $0.accountKey == account && $0.observedAt < interval.end
        }.sorted { $0.observedAt < $1.observedAt }
        var cursor = 0
        while cursor < samples.count {
            let date = samples[cursor].observedAt
            let firstIndex = cursor
            repeat { cursor += 1 } while cursor < samples.count && samples[cursor].observedAt == date
            let group = samples[firstIndex..<cursor]
            let inventories = group.compactMap(\.resetCredits)
            if let inventory = inventories.first, inventories.allSatisfy({ $0 == inventory }) {
                let oldCount = available
                let lastDate = inventoryDate
                var newGrants = 0
                var confirmedUses = 0
                available = inventory.availableCount
                inventoryDate = date
                for card in inventory.credits ?? [] where card.grantedAt <= date {
                    if grants.insert(card.id).inserted {
                        if let lastDate, card.grantedAt > lastDate { newGrants += 1 }
                        if card.grantedAt >= interval.start {
                            events.append(Event(id: "grant-" + card.id, kind: .granted, date: card.grantedAt))
                        }
                    }
                    switch card.status {
                    case "available", "redeeming":
                        lastUnredeemed[card.id] = date
                    case "redeemed":
                        let previous = lastUnredeemed[card.id]
                        // A card already redeemed before monitoring started has no
                        // known redemption date. A grant inside the range bounds it.
                        guard redeemedIDs.insert(card.id).inserted else { continue }
                        if previous != nil || (lastDate.map { card.grantedAt > $0 } ?? false) { confirmedUses += 1 }
                        if previous == nil && card.grantedAt < interval.start { redeemedWithoutDate += 1 }
                        if date >= interval.start, previous != nil || card.grantedAt >= interval.start {
                            events.append(Event(id: "redeem-" + card.id, kind: .redeemed, date: date,
                                                previousObservation: previous ?? card.grantedAt))
                        }
                    default: break
                    }
                }
                if let oldCount, let lastDate, date >= interval.start, oldCount != inventory.availableCount,
                   inventory.availableCount - oldCount != newGrants - confirmedUses {
                    events.append(Event(id: "inventory-" + String(date.timeIntervalSinceReferenceDate),
                                        kind: .inventoryChange(from: oldCount, to: inventory.availableCount),
                                        date: date, previousObservation: lastDate))
                }
            }
            // Equal-time responses occasionally disagree. Count a credit movement only
            // between distinct, unambiguous observations of the same bucket.
            for (id, buckets) in Dictionary(grouping: group.flatMap(\.buckets), by: \.id) {
                let readings = buckets.compactMap { $0.snapshot.credits }
                guard let credits = readings.first, readings.allSatisfy({ $0 == credits }),
                      !credits.unlimited, let amount = credits.balance, let label = buckets.first?.label else {
                    balances[id] = nil
                    continue
                }
                if let prior = balances[id], prior.date < date, amount > prior.amount, date >= interval.start {
                    events.append(Event(id: "balance-\(id)-\(date.timeIntervalSinceReferenceDate)",
                                        kind: .balanceIncrease(pool: label, amount: amount - prior.amount),
                                        date: date, previousObservation: prior.date))
                }
                balances[id] = (amount, date)
            }
        }
        events.sort { ($0.date, $0.id) > ($1.date, $1.id) }
    }
}
