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
