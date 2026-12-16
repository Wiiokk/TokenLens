import Foundation
import Testing
@testable import TokenLens

struct CodexAccountSwitchTests {
    private let epoch = Date(timeIntervalSince1970: 1_790_000_000)

    private func time(_ delta: TimeInterval) -> Date { epoch.addingTimeInterval(delta) }

    private func limits(_ name: String, _ delta: TimeInterval) throws -> CodexAccountLimits {
        try CodexAccountLimits.decode(["accountId": name, "rateLimits": [
            "limitId": "codex", "primary": ["usedPercent": 25, "windowDurationMins": 10_080]
        ]], root: "/fixture", at: time(delta))
    }

    private func withRoot(_ test: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try test(root)
    }

    private func update(_ root: URL, _ name: String, _ delta: TimeInterval,
                        sample: CodexAccountLimits? = nil, recent: Bool = true) throws -> CodexQuotaTail.Update {
        let id = try #require(LedgerFileIdentity(root))
        return .init(path: "test.jsonl", identity: id, offset: 1, requiredPrefix: 0,
                     samples: sample?.buckets.map { $0.snapshot } ?? [], work: [], restarted: false,
                     account: LedgerIndex.key(name), usage: time(delta), recentActivity: recent)
    }

    private func replaceAuth(_ root: URL, modified: Date) throws {
        let url = root.appending(path: "auth.json")
        try Data().write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    }

    @Test func recentDifferentOwnerBypassesCooldownButReplaysAndParallelWritersDoNot() throws {
        try withRoot { root in
            let a = try limits("a", 0)
            var policy = CodexQuotaRefreshPolicy()
            policy.started(at: time(0))
            policy.finished(success: true, at: time(0))
            for event in [try update(root, "a", 2), try update(root, "b", -130), try update(root, "b", 0),
                          try update(root, "b", 7), try update(root, "b", 1, recent: false),
                          try update(root, "b", 1, sample: limits("a", 2))] {
                policy.noteActivity(event, current: a, at: time(5))
            }
            #expect(!policy.hasPendingSwitch)
            policy.noteActivity(try update(root, "a", 2, sample: limits("b", 3)), current: a, at: time(5))
            #expect(policy.shouldRead(reports: a.buckets, at: time(5)))
            policy.started(at: time(5))
            policy.noteActivity(try update(root, "b", 6), current: a, at: time(6))
            #expect(!policy.shouldRead(reports: [], at: time(6)))
            policy.finished(success: true, at: time(7))
            let confirmed = try limits("a", 7)
            policy.noteActivity(try update(root, "c", 8), current: confirmed, at: time(8))
            #expect(!policy.shouldRead(reports: confirmed.buckets, at: time(8)))
            policy.noteActivity(try update(root, "b", 126), current: confirmed, at: time(126))
            #expect(policy.shouldRead(reports: confirmed.buckets, at: time(126)))
        }
    }

    @Test func verifiedSwitchPermitsImmediateSwitchBackAndJournalCanRestoreLast() throws {
        try withRoot { root in
            let a = try limits("a", 0), b = try limits("b", 3)
            var policy = CodexQuotaRefreshPolicy()
            policy.observeAuth(root: root.path, current: nil, at: time(2))
            policy.noteActivity(try update(root, "b", 1), current: nil, at: time(2))
            policy.observeAuth(root: root.path, current: a, at: time(2))
            #expect(policy.shouldRead(reports: a.buckets, at: time(2)))
            policy.started(at: time(2))
            policy.finished(success: true, at: time(3))
            policy.noteActivity(try update(root, "a", 2), current: b, at: time(4))
            #expect(!policy.hasPendingSwitch)
            policy.noteActivity(try update(root, "a", 4), current: b, at: time(4))
            #expect(policy.shouldRead(reports: b.buckets, at: time(4)))
        }
    }

    @Test func manualReadThatConfirmsTheNewOwnerConsumesConcurrentActivity() throws {
        try withRoot { root in
            let a = try limits("a", 0), b = try limits("b", 3)
            var policy = CodexQuotaRefreshPolicy()
            policy.started(at: time(1))
            policy.noteActivity(try update(root, "b", 2, sample: a), current: a, at: time(2))
            #expect(policy.hasPendingSwitch)
            policy.finished(success: true, at: time(3))
            policy.observeAuth(root: root.path, current: b, at: time(3))
            #expect(!policy.shouldRead(reports: b.buckets, at: time(3)))
        }
    }

    @Test func explicitSharedPoolOnlyConfirmsWorkForItsOwnAccount() throws {
        let now = Date()
        for (pool, account, expected) in [("shared", "a", true), ("shared", "b", false), ("chatgpt", "a", false)] {
            var owner = CodexQuotaOwner()
            owner.header(["id": "thread", "account_scoped": true, "creator_account_id": "a", "model_provider": "openai"])
            let counts = ["input_tokens": 12, "output_tokens": 3]
            _ = owner.usage(["thread_id": "thread", "response_id": "response", "usage": counts], at: now)
            let snapshot = try #require(owner.identified(["limit_id": pool, "account_id": account,
                "primary": ["window_minutes": 10_080, "used_percent": 4]], at: now))
            let receipts = owner.confirm(snapshot, info: ["last_token_usage": counts])
            #expect((receipts.first?.status == .confirmed) == expected)
        }
    }

    @Test func coldStartComparesPersistedReadingAndAtomicReplacementUsesIdentity() throws {
        try withRoot { root in
            let a = try limits("a", 0)
            var policy = CodexQuotaRefreshPolicy()
            try replaceAuth(root, modified: time(1))
            policy.observeAuth(root: root.path, current: nil, at: time(2))
            #expect(policy.authRevision == 0)
            policy.observeAuth(root: root.path, current: a, at: time(2))
            #expect(policy.authRevision == 1)
            #expect(policy.shouldRead(reports: a.buckets, at: time(2)))
            policy.started(at: time(2))
            policy.finished(success: true, at: time(3))
            policy.observeAuth(root: root.path, current: a, at: time(3))
            #expect(!policy.hasPendingSwitch)
            try replaceAuth(root, modified: time(1))
            policy.observeAuth(root: root.path, current: a, at: time(3.1))
            #expect(policy.authRevision == 1)
            policy.observeAuth(root: root.path, current: a, at: time(3.1), force: true)
            #expect(policy.authRevision == 2)
            #expect(policy.shouldRead(reports: a.buckets, at: time(3.1)))
        }
    }

    @Test func rotatingCredentialsDuringEveryReadAllowsExactlyOneImmediateRetry() throws {
        try withRoot { root in
            let a = try limits("a", 0)
            var policy = CodexQuotaRefreshPolicy()
            policy.observeAuth(root: root.path, current: a, at: time(1))
            policy.started(at: time(1))
            try replaceAuth(root, modified: time(2))
            policy.observeAuth(root: root.path, current: a, at: time(2), force: true)
            #expect(policy.canRetryAuthImmediately)
            policy.finished(success: true, at: time(2))
            #expect(policy.shouldRead(reports: a.buckets, at: time(2)))
            policy.started(at: time(2))
            try replaceAuth(root, modified: time(3))
            policy.observeAuth(root: root.path, current: a, at: time(3), force: true)
            #expect(!policy.canRetryAuthImmediately)
            policy.finished(success: true, at: time(3))
            #expect(!policy.shouldRead(reports: a.buckets, at: time(3)))
            try FileManager.default.removeItem(at: root.appending(path: "auth.json"))
            policy.observeAuth(root: root.path, current: a, at: time(4))
            #expect(policy.shouldRead(reports: a.buckets, at: time(4)))
        }
    }

    @Test func switchSignalsSurviveFailureAndRespectBackoffEvenAfterAnotherSignIn() throws {
        try withRoot { root in
            let a = try limits("a", 0)
            var policy = CodexQuotaRefreshPolicy()
            policy.observeAuth(root: root.path, current: a, at: time(0))
            policy.noteActivity(try update(root, "b", 1), current: a, at: time(1))
            policy.started(at: time(1))
            policy.finished(success: false, at: time(1))
            #expect(policy.hasPendingSwitch)
            #expect(!policy.shouldRead(reports: a.buckets, at: time(120)))
            #expect(policy.shouldRead(reports: a.buckets, at: time(121)))
            policy.started(at: time(121))
            policy.finished(success: false, at: time(122))
            try replaceAuth(root, modified: time(123))
            policy.observeAuth(root: root.path, current: a, at: time(123))
            #expect(!policy.shouldRead(reports: [], at: time(361)))
            #expect(policy.shouldRead(reports: [], at: time(362)))
            policy.started(at: time(362))
            policy.finished(success: true, at: time(363))
            #expect(!policy.hasPendingSwitch)
        }
    }
}
