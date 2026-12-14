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
