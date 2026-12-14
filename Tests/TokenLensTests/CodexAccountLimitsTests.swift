import Foundation
import Testing
@testable import TokenLens

struct CodexAccountLimitsTests {
    private let date = Date(timeIntervalSince1970: 1_801_000_000)
    private func bucket(_ id: String, name: String? = nil) -> [String: Any] {
        var fields: [String: Any] = ["limitId": id, "primary": ["usedPercent": 28, "windowDurationMins": 10080],
                                      "secondary": NSNull(), "planType": "pro"]
        fields["limitName"] = name
        return fields
    }

    @Test func prefersMapPreservesUnknownPoolsAndNeverInfersShared() throws {
        let r = try CodexAccountLimits.decode([
            "rateLimits": bucket("codex"), "accountId": "fixture",
            "rateLimitsByLimitId": ["codex": bucket("codex"), "codex_other": bucket("codex_other", name: "长上下文"),
                                    "chatgpt": bucket("chatgpt")]
        ], root: "/demo", at: date)
        #expect(r.buckets.map(\.label) == ["Codex", "ChatGPT 聊天", "长上下文"])
        #expect(r.accountKey == LedgerIndex.key("fixture"))
        #expect(r.buckets[0].snapshot.windows.first?.remainingPercent == 72)
        #expect(r.buckets[0].snapshot.observedAt == date)
    }

    @Test func keepsEmptyDistinctFromZeroAndHonorsServerName() throws {
        let r = try CodexAccountLimits.decode(["rateLimits": ["limitId": "allowance", "limitName": "共享额度",
                "primary": NSNull(), "secondary": NSNull()]], root: "/test", at: date)
        #expect(r.buckets.first?.label == "共享额度")
        #expect(r.buckets.first?.snapshot.windows.isEmpty == true)
        #expect(try CodexAccountLimits.decode(["rateLimitsByLimitId": [:] as [String: Any]], root: "", at: date).buckets.isEmpty)
        #expect(throws: LimitReadError.self) { try CodexAccountLimits.decode(["bad": true], root: "", at: date) }
    }

    @Test func resetInventoryIsSeparateFromBucketSpendingCredits() throws {
        let grant = 1_800_000_000
        let card: [String: Any] = ["id": "private-example-card", "status": "redeemed",
                                   "resetType": "codexRateLimits", "grantedAt": grant,
                                   "expiresAt": NSNull(), "description": "unused secret label"]
        var pool = bucket("codex")
        pool["credits"] = ["hasCredits": true, "unlimited": false, "balance": "12.3405"] as [String: Any]
        let sample = try CodexAccountLimits.decode([
            "accountId": "example-account", "rateLimits": pool, "ordinaryUsageAllowed": false,
            "rateLimitResetCredits": ["availableCount": 3, "credits": [card]] as [String: Any]
        ], root: "/fixture", at: date)
        #expect(sample.ordinaryUsageAllowed == false)
        #expect(sample.resetCredits?.availableCount == 3)
        #expect(sample.resetCredits?.credits == [
            .init(id: LedgerIndex.key("private-example-card"), grantedAt: Date(timeIntervalSince1970: Double(grant)),
                  expiresAt: nil, status: "redeemed", resetType: "codexRateLimits", neverExpires: true)
        ])
        let spending = try #require(sample.buckets.first?.snapshot.credits)
        #expect(spending == CodexCreditBalance(hasCredits: true, unlimited: false, balance: Decimal(string: "12.3405")))
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = CodexQuotaJournal(directory: directory)
        _ = try journal.append(sample)
        let restored = try #require(journal.read(sample.root).first)
        #expect(restored.resetCredits == sample.resetCredits)
        #expect(restored.buckets.first?.snapshot.credits == spending)
        #expect(restored.ordinaryUsageAllowed == false)
        let json = String(decoding: try JSONEncoder().encode(restored), as: UTF8.self)
        #expect(!json.contains("private-example-card"))
        #expect(!json.contains("unused secret label"))
        #expect(!json.contains("example-account"))

        // Simulate a journal emitted before inventory and credits were persisted.
        let old = try CodexAccountLimits.decode(["rateLimits": bucket("codex")], root: sample.root, at: date)
        let legacy = try JSONDecoder().decode(CodexAccountLimits.self, from: JSONEncoder().encode(old))
        #expect(legacy.resetCredits == nil && legacy.ordinaryUsageAllowed == nil && legacy.buckets[0].snapshot.credits == nil)
    }

    @Test func preservesUnreportedEmptyAndMalformedEvidence() throws {
        #expect(CodexResetCredits.parse(nil) == nil)
        #expect(CodexResetCredits.parse(["availableCount": 0, "credits": []])?.credits == [])
        #expect(CodexResetCredits.parse(["availableCount": 2, "credits": NSNull()]) == .init(availableCount: 2, credits: nil))
        let corrupt = CodexResetCredits.parse(["availableCount": 4, "credits": [["id": "only-an-id"]]])
        #expect(corrupt?.availableCount == 4 && corrupt?.credits == nil)
        for count: Any in [-2, true, 1.5, "1"] as [Any] {
            #expect(CodexResetCredits.parse(["availableCount": count]) == nil)
        }
        #expect(CodexCreditBalance.parse(["hasCredits": 1, "unlimited": false]) == nil)
        let fields: [String: Any] = ["has_credits": true, "unlimited": false]
        for value in ["", "20oops", "1,200", "NaN", String(repeating: "9", count: 40)] {
            #expect(CodexCreditBalance.parse(fields.merging(["balance": value]) { $1 })?.balance == nil)
        }
        let local = CodexQuota.parseReported(["primary": NSNull(), "credits": fields.merging(["balance": "0.00"]) { $1 }], at: date)
        #expect(local?.credits?.balance == 0)
        let bare = try #require(CodexQuota.parseReported(["primary": NSNull()], at: date))
        var log = CodexQuotaLog(root: "/demo")
        log.add(try #require(local))
        log.add(bare)
        #expect(log.latestSamples.first?.credits?.balance == 0)
    }

    @Test func usesOnlyHandshakeAndReadHonorsTimeoutAndError() throws {
        // Tiny local fixtures exercise framing, notifications, RPC errors and the watchdog without a real login.
        let sh = URL(fileURLWithPath: "/bin/sh")
        let fixture = #"""
        read -r first
        case "$first" in *initialize*) ;; *) exit 1 ;; esac
        echo '{"id":0,"result":{}}'
        read -r second
        read -r third
        echo '{"method":"unrelated","params":{}}'
        case "$third" in *rateLimits*) echo '{"id":1,"result":{"rateLimits":{"limitId":"codex","primary":null}}}' ;; *) exit 2 ;; esac
        """#
        let response = try CodexAccountLimits.request(binary: sh, arguments: ["-c", fixture], root: "/tmp")
        #expect(try CodexAccountLimits.decode(response, root: "/tmp", at: date).buckets.map(\.id) == ["codex"])
        #expect(throws: LimitReadError.timeout) {
            try CodexAccountLimits.request(binary: sh, arguments: ["-c", "exec /bin/sleep 3"], root: "/tmp", timeout: 0.1)
        }
        #expect(throws: LimitReadError.server) {
            try CodexAccountLimits.request(binary: sh, arguments: ["-c", #"read -r line; echo '{"id":0,"error":{"code":1}}'"#], root: "/tmp")
        }
    }
}
