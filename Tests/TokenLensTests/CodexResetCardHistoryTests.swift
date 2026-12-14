import Foundation
import Testing
@testable import TokenLens

struct CodexResetCardHistoryTests {
    let epoch = Date(timeIntervalSince1970: 1_800_000_000)

    func at(_ seconds: Double) -> Date { epoch.addingTimeInterval(seconds) }
    func sample(_ seconds: Double, count: Int, status: String?, account: String = "a",
                root: String = "/test", grant: Double = 0, balance: String? = nil) throws -> CodexAccountLimits {
        let rows: [[String: Any]] = status.map { [["id": "card", "status": $0, "resetType": "codexRateLimits",
                                                   "grantedAt": at(grant).timeIntervalSince1970]] } ?? []
        var bucket: [String: Any] = ["primary": ["usedPercent": 10, "windowDurationMins": 10_080,
                                                  "resetsAt": at(604800).timeIntervalSince1970]]
        if let balance { bucket["credits"] = ["hasCredits": true, "unlimited": false, "balance": balance] as [String: Any] }
        return try CodexAccountLimits.decode(["accountId": account, "rateLimitsByLimitId": ["codex": bucket],
            "rateLimitResetCredits": ["availableCount": count, "credits": rows] as [String: Any]], root: root, at: at(seconds))
    }

    func history(_ samples: [CodexAccountLimits], start: Double, end: Double) -> CodexResetCardHistory {
        .init(snapshots: samples, root: "/test", account: LedgerIndex.key("a"),
              interval: .init(start: at(start), end: at(end)))
    }

    @Test func oneCardAcrossReadsAndPoolsCountsOnceAndCarriesEvidence() throws {
        let initial = try sample(1, count: 1, status: "available", balance: "2.55")
        let pending = try sample(9, count: 1, status: "redeeming", balance: "2.55")
        let used = try sample(10, count: 0, status: "redeemed", balance: "5.55")
        let noise = try sample(12, count: 4, status: "available", account: "b")
        let result = history([used, noise, initial, pending, used], start: 5, end: 13)
        #expect(result.available == 0 && result.redeemed == 1 && result.events.count == 2)
        #expect(result.events.first { $0.kind == .redeemed }?.previousObservation == at(9))
        #expect(result.sawRedemption(between: at(3), and: at(11)))
        #expect(!result.sawRedemption(between: at(11), and: at(12)))
        #expect(!result.sawRedemption(between: at(-1800), and: at(11)))
        #expect(result.events.contains { $0.kind == .balanceIncrease(pool: "Codex", amount: 3) })
        #expect(history([initial, used], start: 0, end: 10).events.map(\.kind) == [.granted])
    }

    @Test func missingCardOrCountChangeDoesNotInventRedemption() throws {
        let before = try sample(2, count: 1, status: "available")
        let omitted = try sample(7, count: 0, status: nil)
        let historic = try sample(3, count: 0, status: "redeemed", grant: -500)
        let result = history([before, omitted], start: 1, end: 20)
        #expect(result.events.map(\.kind) == [.inventoryChange(from: 1, to: 0)])
        #expect(result.redeemed == 0)
        let unknown = history([historic], start: 1, end: 20)
        #expect(unknown.redeemedWithoutDate == 1 && unknown.events.isEmpty)
        #expect(history([try sample(4, count: 1, status: "available", root: "/different")], start: 1, end: 20).hasEvidence == false)
    }

    @Test func conflictingAccountReadsCannotManufactureAUseOrBalanceIncrease() throws {
        let first = try sample(0, count: 1, status: "available", balance: "2")
        let a = try sample(5, count: 0, status: "redeemed", balance: "5")
        let b = try sample(5, count: 1, status: "available", balance: "2")
        let end = try sample(10, count: 1, status: "available", balance: "5")
        for samples in [[first, a, b, end], [end, b, a, first]] {
            let result = history(samples, start: 1, end: 12)
            #expect(result.available == 1 && result.events.isEmpty)
        }
    }

    private func window(_ minutes: Int, used: Int, resets: Double?) -> [String: Any] {
        ["usedPercent": used, "windowDurationMins": minutes, "resetsAt": resets.map { at($0).timeIntervalSince1970 as Any } ?? NSNull()]
    }

    private func inventoryRead(_ time: Double, used: Int, count: Int, details: [[String: Any]]?,
                               account: String = "a", reset: Double? = 604_800) throws -> CodexAccountLimits {
        let windows = ["primary": window(10_080, used: used, resets: reset),
                       "secondary": window(300, used: used, resets: reset)]
        var inventory: [String: Any] = ["availableCount": count]
        inventory["credits"] = details
        return try CodexAccountLimits.decode(["accountId": account, "rateLimitsByLimitId": ["codex": windows],
            "rateLimitResetCredits": inventory], root: "/test", at: at(time))
    }

    private func card(_ id: String, status: String = "available", expires: Any? = NSNull(),
                      type: String = "codexRateLimits") -> [String: Any] {
        var row: [String: Any] = ["id": id, "status": status, "resetType": type, "grantedAt": at(-100).timeIntervalSince1970]
        row["expiresAt"] = expires
        return row
    }

    @Test func missingUnexpiredCardAndTwoEarlyWindowResetsInferAtMostOneRedemption() throws {
        for expiry: Any in [NSNull(), at(60_000).timeIntervalSince1970] as [Any] {
            let a = card("a", expires: expiry), b = card("b")
            let before = try inventoryRead(10, used: 100, count: 2, details: [a, b])
            let after = try inventoryRead(320, used: 0, count: 1, details: [b], reset: 605_100)
            let unchanged = try inventoryRead(365, used: 0, count: 1, details: [b], reset: 605_100)
            let first = history([after, unchanged, before, after], start: 1, end: 400)
            #expect(first.redeemed == 0 && first.inferredRedemptions == 1 && first.events.count == 1)
            #expect(!first.sawRedemption(between: at(15), and: at(330)))
            #expect(first.sawInferredRedemption(between: at(15), and: at(330)))
            #expect(first.events.first?.previousObservation == at(10) && first.events.first?.date == at(320))
            let confirmed = try inventoryRead(380, used: 1, count: 1, details: [card("a", status: "redeemed"), b])
            let upgraded = history([before, after, unchanged, confirmed], start: 1, end: 400)
            #expect(upgraded.redeemed == 1 && upgraded.inferredRedemptions == 0)
            #expect(upgraded.events.count == 1 && upgraded.events.first?.id == first.events.first?.id)
            #expect(upgraded.events.first?.date == at(320) && upgraded.events.first?.confirmedAt == at(380))
            #expect(upgraded.sawRedemption(between: at(10), and: at(320)))
            let reappeared = try inventoryRead(380, used: 1, count: 2, details: [a, b])
            #expect(history([before, after, reappeared], start: 1, end: 400).inferredRedemptions == 0)
        }
    }

    @Test func newlyResetWindowCanAwaitItsFirstRequestBeforeItHasADeadline() throws {
        let available = card("a", expires: at(700_000).timeIntervalSince1970)
        let before = try inventoryRead(100, used: 100, count: 1, details: [available])
        let empty = try inventoryRead(200, used: 0, count: 0, details: [], reset: nil)
        let restarted = try inventoryRead(210, used: 1, count: 0, details: [], reset: 605_000)
        #expect(history([before, empty, restarted], start: 0, end: 250).inferredRedemptions == 1)
        let partial = try inventoryRead(200, used: 1, count: 0, details: [], reset: nil)
        let unbounded = try inventoryRead(100, used: 100, count: 1, details: [available], reset: nil)
        let expired = try inventoryRead(100, used: 100, count: 1, details: [available], reset: 199)
        let staleNewDeadline = try inventoryRead(200, used: 0, count: 0, details: [], reset: 198)
        for reads in [[before, partial], [unbounded, empty], [expired, empty], [before, staleNewDeadline]] {
            #expect(history(reads, start: 0, end: 250).inferredRedemptions == 0)
        }
    }

    @Test func laterReceiptConfirmsTheOriginalDayAndReappearanceRetractsTheInference() throws {
        let before = try inventoryRead(86_000, used: 100, count: 1, details: [card("a")])
        let after = try inventoryRead(86_300, used: 0, count: 0, details: [], reset: 700_000)
        let receipt = try inventoryRead(95_000, used: 4, count: 0, details: [card("a", status: "redeemed")])
        let inputs = [before, after, receipt]
        let firstDay = history(inputs, start: 0, end: 86400)
        let later = history(inputs, start: 86400, end: 172800)
        #expect(firstDay.redeemed == 1 && firstDay.inferredRedemptions == 0 && later.redeemed == 0)
        #expect(firstDay.sawRedemption(between: at(86000), and: at(86300)))
        #expect(firstDay.events.first?.date == at(86300) && firstDay.events.first?.confirmedAt == at(95000))
        #expect(!firstDay.sawRedemption(between: at(94800), and: at(95000)))
        let reappeared = try inventoryRead(95_000, used: 4, count: 1, details: [card("a")])
        let corrected = history([before, after, reappeared], start: 0, end: 86400)
        #expect(corrected.inferredRedemptions == 0 && corrected.redeemed == 0 && corrected.available == 0)
        #expect(corrected.events.map(\.kind) == [.inventoryChange(from: 1, to: 0)])
    }

    @Test func ambiguousOrOrdinaryInventoryChangesNeverInferACardWasUsed() throws {
        let after = try inventoryRead(400, used: 0, count: 0, details: [])
        let valid = card("a")
        for oldCard in [card("a", expires: nil), card("a", expires: at(400).timeIntervalSince1970),
                        card("a", type: "unknown"), card("a", status: "unknown")] {
            let before = try inventoryRead(80, used: 100, count: 1, details: [oldCard])
            #expect(history([before, after], start: 1, end: 600).inferredRedemptions == 0)
        }
        let before = try inventoryRead(80, used: 100, count: 1, details: [valid])
        let otherAccount = try inventoryRead(240, used: 100, count: 1, details: [valid], account: "b")
        let inconclusive = try inventoryRead(260, used: 100, count: 1, details: nil)
        let conflict = try inventoryRead(400, used: 65, count: 0, details: [])
        let scheduled = try inventoryRead(80, used: 100, count: 1, details: [valid], reset: 399)
        let indistinct = try inventoryRead(390, used: 99, count: 0, details: [])
        let distant = try inventoryRead(981, used: 0, count: 0, details: [])
        let capped = try inventoryRead(80, used: 100, count: 2, details: [valid])
        let otherCard = try inventoryRead(400, used: 0, count: 1, details: [card("b")])
        for group in [[before, otherAccount, after], [before, inconclusive, after], [before, after, conflict],
                      [scheduled, after], [before, indistinct], [before, distant], [capped, otherCard]] {
            #expect(history(group, start: 0, end: 1200).inferredRedemptions == 0)
        }
    }

    @Test func officialInventoryIsRecheckedOnExistingTriggers() throws {
        let before = try sample(1, count: 1, status: "available")
        #expect(!CodexQuotaRefreshPolicy.needsAccountEvidence(before, reports: before.buckets, at: at(300)))
        #expect(CodexQuotaRefreshPolicy.needsAccountEvidence(before, reports: before.buckets, at: at(301)))
        var changed = before.buckets[0].snapshot
        let lower = CodexQuota.Window(id: "primary", usedPercent: 1, minutes: 10_080, resetsAt: at(604800))
        changed = CodexQuota(observedAt: at(30), planType: nil, windows: [lower], accountKey: changed.accountKey)
        #expect(CodexQuotaRefreshPolicy.needsAccountEvidence(before, reports: [.init(id: "codex", label: "Codex", snapshot: changed)], at: at(31)))
    }
}
