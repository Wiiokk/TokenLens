import Foundation

/// Account-level reset cards and credits are separate from percentage-based allowances.
/// The service timestamps grants, but reports redemption only as a state on a later read.
struct CodexResetCardHistory: Sendable {
    struct Event: Identifiable, Sendable {
        enum Kind: Equatable, Sendable {
            case granted
            case redeemed, inferredRedemption
            case inventoryChange(from: Int, to: Int)
            case balanceIncrease(pool: String, amount: Decimal)
        }

        let id: String
        let kind: Kind
        let date: Date
        var previousObservation: Date? = nil
        var confirmedAt: Date? = nil
    }

    private(set) var available: Int?
    private(set) var inventoryDate: Date?
    private(set) var redeemedWithoutDate = 0
    private(set) var events: [Event] = []
    var hasEvidence: Bool { available != nil || !events.isEmpty }
    var redeemed: Int { events.count { $0.kind == .redeemed } }

    var inferredRedemptions: Int { events.count { $0.kind == .inferredRedemption } }
    private static let nearby: TimeInterval = 15 * 60

    /// Two short overlapping observation intervals establish coincidence, not causation.
    func sawRedemption(between before: Date, and after: Date) -> Bool {
        saw(.redeemed, between: before, and: after)
    }

    func sawInferredRedemption(between before: Date, and after: Date) -> Bool {
        saw(.inferredRedemption, between: before, and: after)
    }

    private func saw(_ kind: Event.Kind, between before: Date, and after: Date) -> Bool {
        guard after >= before, after.timeIntervalSince(before) <= Self.nearby else { return false }
        return events.contains { event in
            guard event.kind == kind, let start = event.previousObservation,
                  event.date.timeIntervalSince(start) <= Self.nearby else { return false }
            return before < event.date && start < after
        }
    }

    private static func availableCards(in sample: CodexAccountLimits) -> [String: CodexResetCredits.Credit]? {
        guard let inventory = sample.resetCredits, let details = inventory.credits,
              details.count == inventory.availableCount else { return nil }
        var cards: [String: CodexResetCredits.Credit] = [:]
        for card in details {
            guard card.status == "available", card.grantedAt <= sample.observedAt,
                  cards.updateValue(card, forKey: card.id) == nil else { return nil }
        }
        return cards
    }

    /// Both account reads must individually carry the inventory and the Codex windows.
    /// Comparing the two complete lists identifies the missing card even when several are banked.
    private static func missingCardAtRecovery(from prior: CodexAccountLimits, to next: CodexAccountLimits) -> String? {
        let elapsed = next.observedAt.timeIntervalSince(prior.observedAt)
        guard elapsed > 0, elapsed <= nearby,
              let oldCount = prior.resetCredits?.availableCount, let count = next.resetCredits?.availableCount,
              oldCount > 0, oldCount - 1 == count,
              let oldCards = availableCards(in: prior), let cards = availableCards(in: next),
              cards.keys.allSatisfy({ oldCards[$0] != nil }),
              let missing = oldCards.values.first(where: { cards[$0.id] == nil }),
              missing.resetType == "codexRateLimits",
              (missing.expiresAt.map { $0 > next.observedAt } ?? (missing.neverExpires == true)),
              let before = prior.buckets.first(where: { $0.direct && $0.supportsCodexWork })?.snapshot,
              let after = next.buckets.first(where: { $0.direct && $0.id == before.poolID })?.snapshot,
              before.accountKey == prior.accountKey, after.accountKey == next.accountKey,
              before.planType == after.planType else { return nil }
        let recovered = [300, 10_080].contains { duration in
            let old = before.windows.filter { $0.minutes == duration }
            let new = after.windows.filter { $0.minutes == duration }
            guard old.count == 1, new.count == 1, let a = old.first, let b = new.first,
                  let oldReset = a.resetsAt, oldReset > next.observedAt.addingTimeInterval(2) else { return false }
            // A reset can leave a rolled window at zero until the next request starts its clock.
            // A partial recovery still requires the official deadline of the active window.
            guard b.resetsAt.map({ $0 > next.observedAt }) ?? (b.usedPercent == 0) else { return false }
            // Ignore single-point rounding noise. A partial recovery has to restore
            // at least half the allowance to support a card-use inference.
            return a.usedPercent - b.usedPercent >= 50 || (a.usedPercent >= 2 && b.usedPercent == 0)
        }
        return recovered ? missing.id : nil
    }

    init(snapshots: [CodexAccountLimits], root: String, account: String, interval: DateInterval) {
        var grants = Set<String>()
        var redeemedIDs = Set<String>()
        var lastUnredeemed: [String: Date] = [:]
        var balances: [String: (amount: Decimal, date: Date)] = [:]
        var priorRead: CodexAccountLimits?
        var inferred: [String: (use: Event, inventoryChange: Event)] = [:]
        let samples = snapshots.filter {
            $0.root == root
        }.sorted { $0.observedAt < $1.observedAt }
        var cursor = 0
        while cursor < samples.count {
            let date = samples[cursor].observedAt
            let firstIndex = cursor
            repeat { cursor += 1 } while cursor < samples.count && samples[cursor].observedAt == date
            let bucket = samples[firstIndex..<cursor]
            let group = bucket.filter { $0.accountKey == account }
            // Missing inventory, conflicting simultaneous answers and account switches
            // all break adjacency. A later return to the same account starts a fresh pair.
            let read = group.first.flatMap { first in
                bucket.allSatisfy { $0 == first } ? first : nil
            }
            let missing = priorRead.flatMap { previous in read.flatMap { Self.missingCardAtRecovery(from: previous, to: $0) } }
            let inferredStart = priorRead?.observedAt
            priorRead = read
            let inventories = group.compactMap(\.resetCredits)
            let inventory = inventories.first.flatMap { first in inventories.allSatisfy { $0 == first } ? first : nil }
            // A later official state can settle an earlier inference. Keep the original
            // recovery interval for attribution, with the receipt date as separate evidence.
            for card in inventory?.credits ?? [] where card.grantedAt <= date {
                guard let prior = inferred[card.id] else { continue }
                switch card.status {
                case "redeemed":
                    inferred[card.id] = nil
                    redeemedIDs.insert(card.id)
                    if prior.use.date >= interval.start {
                        events.append(Event(id: prior.use.id, kind: .redeemed, date: prior.use.date,
                                            previousObservation: prior.use.previousObservation, confirmedAt: date))
                    }
                case "available", "redeeming":
                    inferred[card.id] = nil
                    if prior.use.date >= interval.start { events.append(prior.inventoryChange) }
                default: break
                }
            }
            // Post-range observations are used only to reconcile previously inferred cards.
            // They never contribute fresh activity or change the inventory at the range end.
            if date >= interval.end {
                if inferred.isEmpty { break }
                continue
            }
            if let inventory {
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
                if let oldCount, let lastDate, oldCount != inventory.availableCount,
                   inventory.availableCount - oldCount != newGrants - confirmedUses {
                    let change = Event(id: "inventory-" + String(date.timeIntervalSinceReferenceDate),
                                       kind: .inventoryChange(from: oldCount, to: inventory.availableCount),
                                       date: date, previousObservation: lastDate)
                    if let missing, let inferredStart, !redeemedIDs.contains(missing) {
                        let event = Event(id: "redeem-" + missing, kind: .inferredRedemption,
                                          date: date, previousObservation: inferredStart)
                        inferred[missing] = (event, change)
                    } else if date >= interval.start {
                        events.append(change)
                    }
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
        events.append(contentsOf: inferred.values.map(\.use).filter { $0.date >= interval.start })
        events.sort { ($0.date, $0.id) > ($1.date, $1.id) }
    }
}
