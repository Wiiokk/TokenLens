import Foundation
import Testing
@testable import TokenLens

struct CodexAccountCatalogTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func sample(_ account: String?, _ used: Double, at seconds: Double = 0, root: String = "demo",
                        pools: [String] = ["codex"], label: String? = nil) throws -> CodexAccountLimits {
        var row: [String: Any] = ["primary": ["usedPercent": used, "windowDurationMins": 10_080,
                                            "resetsAt": now.timeIntervalSince1970 + 30_000], "planType": "pro"]
        row["limitName"] = label
        var fields: [String: Any] = ["rateLimitsByLimitId": Dictionary(uniqueKeysWithValues: pools.map { ($0, row) })]
        fields["accountId"] = account
        return try .decode(fields, root: root, at: now.addingTimeInterval(seconds))
    }

    private func withCatalog(_ body: (inout CodexAccountCatalog, UserDefaults) throws -> Void) rethrows {
        let key = "TokenLens-accounts-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: key)!
        defer { defaults.removePersistentDomain(forName: key) }
        var catalog = CodexAccountCatalog(defaults: defaults)
        try body(&catalog, defaults)
    }

    @Test func switchingFollowsDirectIdentityNotNoisyNeighbour() throws {
        let a = try sample("alpha", 40), b = try sample("beta", 72, at: 5)
        let other = try sample("alpha", 99, at: 7, root: "scratch")
        var log = CodexQuotaLog(root: "demo")
        log.add(try sample("alpha", 45, at: 6).buckets[0].snapshot)
        log.add(try sample("beta", 74, at: 8).buckets[0].snapshot)
        withCatalog { catalog, _ in
            let list = catalog.cards(log: log, samples: [a, b, other], verified: true)
            #expect(list.map(\.id) == [b.accountKey!, a.accountKey!])
            #expect(list.map(\.isCurrent) == [true, false])
            #expect(list.map { $0.reports[0].snapshot.windows[0].remainingPercent } == [26, 55])
            #expect(list[1].observedAt == now.addingTimeInterval(6))
            let unverified = catalog.cards(log: log, samples: [a, b], verified: false)
            #expect(unverified.map(\.isCurrent) == [false, false])
            let switched = catalog.cards(log: log, samples: [b, a], verified: true)
            #expect(switched.first?.id == a.accountKey)
        }
    }

    @Test func sharedPreferenceIsLocalAndIsolatedFromOtherAccountsAndPools() throws {
        let a = try sample("alpha", 32), b = try sample("beta", 32)
        let log = CodexQuotaLog(root: "demo")
        try withCatalog { catalog, defaults in
            let card = try #require(catalog.cards(log: log, samples: [a], verified: true).first)
            #expect(!card.isShared && card.canCustomizeSharing)
            catalog.save(.init(nickname: "  Desk\n", colorIndex: 4, shared: true), for: card, defaults: defaults)
            let reloaded = CodexAccountCatalog(defaults: defaults)
            let cards = reloaded.cards(log: log, samples: [a, b], verified: true)
            #expect(!cards[0].isShared && cards[0].profile.nickname.isEmpty)
            #expect(cards[1].isShared && cards[1].profile.colorIndex == 4 && cards[1].name == "Desk")
            #expect(cards[1].reports[0].id == "codex")
            #expect(cards[1].reports[0].snapshot == a.buckets[0].snapshot)
            #expect(a.buckets[0].sharedOverride == nil)
            let split = try sample("alpha", 32, pools: ["chatgpt", "codex"])
            let separate = reloaded.cards(log: log, samples: [split], verified: true)[0]
            #expect(!separate.canCustomizeSharing && !separate.isShared && separate.reports.count == 2)
            let other = try sample("alpha", 32, root: "different")
            let clean = reloaded.cards(log: .init(root: other.root), samples: [other], verified: true)[0]
            #expect(!clean.isShared && clean.profile.nickname.isEmpty)
            #expect(CodexAccountProfile(nickname: String(repeating: "长", count: 50), colorIndex: -1, shared: true).normalized.nickname.count == 20)
        }
    }

    @Test func onlyExplicitSharedSignalsAndNeverDoubleCountLegacyProjection() throws {
        let legacy: [String: Any] = ["limitId": "codex", "primary": ["usedPercent": 30]]
        let result = try CodexAccountLimits.decode(["accountId": "alpha", "rateLimits": legacy,
            "rateLimitsByLimitId": ["shared": ["primary": ["usedPercent": 32]]]], root: "demo", at: now)
        var log = CodexQuotaLog(root: "demo")
        log.add(try sample("alpha", 33, at: 10).buckets[0].snapshot)
        let reports = log.reports(direct: result)
        #expect(reports.count == 1 && reports[0].isShared)
        #expect(reports[0].snapshot.windows.first?.usedPercent == 32)
        let named = try sample("alpha", 30, label: "ChatGPT & Codex")
        #expect(log.reports(direct: named).first?.isShared == true)
        let explicit = try sample("alpha", 30, pools: ["codex", "shared"])
        #expect(log.reports(direct: explicit).count == 2)
        let ordinary = try sample("alpha", 30, label: "Codex")
        #expect(!ordinary.buckets[0].isShared)
    }

    @Test func anonymousDirectReadNeverAdoptsLastKnownProfile() throws {
        let known = try sample("alpha", 17), anonymous = try sample(nil, 24, at: 1)
        var log = CodexQuotaLog(root: "demo")
        log.add(known.buckets[0].snapshot)
        withCatalog { catalog, _ in
            let cards = catalog.cards(log: log, samples: [known, anonymous], verified: true)
            #expect(cards.count == 1 && !cards[0].isCurrent)
            #expect(catalog.card(root: "demo", direct: anonymous, reports: known.buckets, current: true) == nil)
            #expect(catalog.card(root: "demo", direct: known, reports: anonymous.buckets, current: true) == nil)
        }
    }
}
