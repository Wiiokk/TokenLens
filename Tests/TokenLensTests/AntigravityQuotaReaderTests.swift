import Foundation
import Testing
@testable import TokenLens

struct AntigravityQuotaReaderTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let result = #"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.0005,"reset_time":"1970-01-01T00:00:00Z"},{"id":"gemini-5h","window":"5h","remaining_amount":0},{"id":"missing","name":"Calls","disabled":false}]}]}},"response":"private words","usage":{"total_tokens":123456}}"#

    @Test func groupedQuotaPreservesUnitsAndUnknowns() throws {
        let snapshot = try AntigravityQuota.parseUsage(Data(result.utf8), at: now)
        #expect(snapshot.source == .usageCommand && snapshot.buckets.count == 3)
        #expect(snapshot.buckets[0].label == "Gemini · 每周" && snapshot.buckets[0].readout == "剩余 0.05%")
        #expect(snapshot.buckets[0].reset == nil && snapshot.buckets[1].fraction == nil && snapshot.buckets[1].amount == 0)
        #expect(snapshot.buckets[2].readout == "暂无读数" && snapshot.buckets[2].label == "Gemini · Calls")
        #expect(snapshot.isStale(at: now.addingTimeInterval(3600)) && !snapshot.isStale(at: now))
        let encoded = String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self)
        #expect(!encoded.contains("private") && !encoded.contains("123456"))
        let legacy = Data(#"{"observed":0,"buckets":[{"id":"3p-5h","fraction":0.75,"disabled":false}]}"#.utf8)
        let migrated = try JSONDecoder().decode(AntigravityQuota.self, from: legacy)
        #expect(migrated.sourceLabel == "CLI 状态栏快照" && migrated.buckets[0].label == "Claude / GPT · 5 小时")
    }

    @Test func unknownMalformedExpiredAndSuccessfulEmptyAreDistinct() throws {
        let json = Data(#"{"product":"antigravity","quota":{"empty":{},"fraction":{"remaining_fraction":0,"reset_in_seconds":3},"bad":{"remaining_fraction":false}}}"#.utf8)
        let parsed = try AntigravityQuota.parse(json, at: now)
        let snapshot = try #require(parsed)
        #expect(snapshot.buckets.map(\.id) == ["empty", "fraction"])
        #expect(snapshot.buckets[1].isExpired(at: now.addingTimeInterval(3)))
        #expect(!snapshot.buckets[1].isExpired(at: now))
        let noLimits = Data(#"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[]}}}"#.utf8)
        #expect(try AntigravityQuota.parseUsage(noLimits, at: now).buckets.isEmpty)
        let invalid = [result.replacingOccurrences(of: "0.0005", with: "false"), result.replacingOccurrences(of: "gemini-5h", with: "gemini-weekly"), "{}"]
        for json in invalid {
            #expect(throws: AntigravityQuotaError.invalid) { try AntigravityQuota.parseUsage(Data(json.utf8), at: now) }
        }
        let err = Data(#"{"status":"ERROR","error":"Authentication required"}"#.utf8)
        #expect(throws: AntigravityQuotaError.authentication) { try AntigravityQuota.parseUsage(err, at: now) }
    }

    @Test func commandLineReaderUsesSupportedSubcommandAndBoundsFailures() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let binary = directory.appending(path: "agy")
        func write(_ script: String) throws {
            try Data(("#!/bin/sh\n" + script).utf8).write(to: binary, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        }
        let version = "if [ \"$*\" = --version ]; then echo 'Antigravity CLI v1.5.22'; exit 0; fi\n"
        try write(version + "[ \"$*\" = 'usage --json' ] || exit 2\necho '" + result + "'")
        #expect(try AntigravityQuota.read(binary: binary).buckets.count == 3)
        try write("if [ \"$*\" = --version ]; then echo v1.5.21; else echo x > '" + directory.appending(path: "prompt").path + "'; fi")
        #expect(throws: AntigravityQuotaError.outdated) { try AntigravityQuota.read(binary: binary) }
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "prompt").path))
        try write(version + "echo 'Unavailable with Gemini API key' >&2\nexit 1")
        #expect(throws: AntigravityQuotaError.apiKey) { try AntigravityQuota.read(binary: binary) }
        try write(version + "exec /bin/sleep 5")
        #expect(throws: AntigravityQuotaError.timeout) { try AntigravityQuota.read(binary: binary, timeout: 0.35) }
    }
}

extension AntigravityQuotaReaderTests {
    @Test func authenticationInvalidationSurvivesColdReadAndOldStatusLineProcess() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try AntigravityQuota.parseUsage(Data(result.utf8), at: now)
        let invalidAt = now.addingTimeInterval(15)
        try AntigravityQuota.save(first, root: directory.path)
        try AntigravityQuota.invalidate(.authentication, root: directory.path, at: invalidAt)
        #expect(AntigravityQuota.load(root: directory.path) == nil)
        let callback = AntigravityQuota(observed: now.addingTimeInterval(30), buckets: first.buckets, source: .statusLine)
        try AntigravityQuota.save(callback, root: directory.path)
        try AntigravityQuota.save(first, root: directory.path)
        // Re-read through a fresh handle, as after a disabled source or app restart.
        guard case .invalid(let marker) = AntigravityQuota.cached(root: directory.path) else {
            Issue.record("expected persisted account invalidation"); return
        }
        #expect(marker.date == invalidAt && marker.reason == .authentication)
        let history = CLIQuotaJournal.read(AntigravityQuota.self, beside: AntigravityQuota.file(root: directory.path), in: DateInterval(start: now, duration: 3600))
        #expect(history == [first])
        let fresh = try AntigravityQuota.parseUsage(Data(result.utf8), at: now.addingTimeInterval(45))
        try AntigravityQuota.save(fresh, root: directory.path)
        try AntigravityQuota.invalidate(.apiKey, root: directory.path, at: invalidAt)
        #expect(AntigravityQuota.load(root: directory.path) == fresh)
    }

    @Test func onlyActivityOrReportedResetSchedulesAnotherReadAcrossCards() {
        var policy = AntigravityQuotaRefreshPolicy()
        #expect(policy.next(snapshot: nil, activity: nil, now: now) == now)
        let bucket = AntigravityQuota.Bucket(id: "weekly", fraction: 0.75, amount: nil, reset: now.addingTimeInterval(500), disabled: false)
        let first = AntigravityQuota(observed: now, buckets: [bucket], source: .usageCommand)
        policy.attemptedAt = now
        #expect(policy.next(snapshot: nil, activity: nil, now: now.addingTimeInterval(5000)) == nil)
        #expect(policy.next(snapshot: first, activity: now, now: now) == bucket.reset)
        let nextActivity = now.addingTimeInterval(3)
        #expect(policy.next(snapshot: first, activity: nextActivity, now: nextActivity) == now.addingTimeInterval(300))
        policy.attemptedAt = now.addingTimeInterval(300)
        #expect(policy.next(snapshot: first, activity: nextActivity, now: now.addingTimeInterval(310)) == now.addingTimeInterval(600))
        policy.attemptedAt = now.addingTimeInterval(600)
        #expect(policy.next(snapshot: first, activity: nextActivity, now: now.addingTimeInterval(601)) == nil)
        policy.manualRetryOnly = true
        #expect(policy.next(snapshot: nil, activity: nextActivity, now: now.addingTimeInterval(601)) == nil)
    }

    @Test func percentageReadoutPreservesAvailablePrecision() {
        func readout(_ fraction: Double) -> String {
            AntigravityQuota.Bucket(id: "week", fraction: fraction, amount: nil, reset: nil, disabled: false).readout
        }
        #expect(readout(0.9513) == "剩余 95.13%")
        #expect(readout(0.5) == "剩余 50%" && readout(1) == "剩余 100%" && readout(0) == "剩余 0%")
        #expect(readout(0.00009) == "剩余 <0.01%" && readout(0.99999) == "剩余 >99.99%")
    }
}
