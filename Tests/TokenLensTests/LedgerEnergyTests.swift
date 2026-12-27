import Foundation
import Testing
@testable import TokenLens

struct LedgerEnergyTests {
    @Test func projectedBoostWritesShareOneDeadlineButGapsStillAdvanceIt() {
        var plan = LedgerReloadPlan()
        let start = ContinuousClock.now
        plan.started(at: start)
        plan.completedIncremental(elapsedMillis: 1100)
        let afterScan = start.advanced(by: .milliseconds(1100))
        let target = plan.request(boostWrite: false, active: false, scanMillis: 1100,
                                  ambient: true, projectedBoost: true, now: afterScan)
        #expect(target == start.advanced(by: .milliseconds(6600)))
        for ms in stride(from: 1200, through: 1900, by: 20) {
            let next = start.advanced(by: .milliseconds(ms))
            #expect(plan.request(boostWrite: false, active: true, scanMillis: 1100,
                                 ambient: true, projectedBoost: true, now: next) == nil)
        }
        #expect(plan.request(boostWrite: true, active: false, scanMillis: 1100,
                             now: start.advanced(by: .seconds(2))) == start.advanced(by: .milliseconds(2200)))
    }

    @Test func compactHistoryMergeHonorsScopeDeduplicationAndChronology() {
        let now = Date.now
        func snapshot(_ offset: Double, account: String = "a") -> CodexQuota {
            let window = CodexQuota.Window(id: "weekly", usedPercent: 10, minutes: 10080,
                                           resetsAt: now.addingTimeInterval(600))
            return CodexQuota(observedAt: now.addingTimeInterval(offset), planType: nil,
                              windows: [window], accountKey: account, limitID: "codex")
        }
        var log = CodexQuotaLog(root: "/test")
        for value in [snapshot(-1), snapshot(-2), snapshot(-1)] { log.add(value) }
        let tail = [snapshot(-2), snapshot(-1, account: "b"), snapshot(0), snapshot(0)]
        let recent = log.history(direct: [], since: now.addingTimeInterval(-20), extra: tail)
        #expect(recent == log.history(direct: [], extra: tail))
        #expect(recent.map { $0.date.timeIntervalSince(now) } == [-2, -1, 0])
        #expect(recent.allSatisfy { $0.account == "a" })
    }

    @Test @MainActor func localRelaunchUsesTheRunStartOnlyWithinTheLastDay() throws {
        let suite = "tokenlens.tests.relaunch." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let store = UsageStore(settings: AppSettings(defaults: prefs), demo: true)
        let now = Date.now
        defer { store.boost.reset(scope: nil) }
        for delta in [-240.0, -90000, 1] {
            let proposed = now.addingTimeInterval(delta)
            store.boost.begin(in: store, since: proposed, now: now)
            #expect(store.boost.started == (delta == -240 ? proposed : now))
        }
    }

    @Test func onlyRoutineBackgroundEventsUseTheSlowLedgerBudget() {
        var plan = LedgerReloadPlan()
        let start = ContinuousClock.now
        plan.started(at: start)
        plan.completedIncremental(elapsedMillis: 6_000)
        let now = start.advanced(by: .seconds(6))
        #expect(plan.request(boostWrite: false, active: false, scanMillis: 6000, ambient: true, now: now)
                == start.advanced(by: .seconds(72)))
        #expect(plan.request(boostWrite: false, active: false, scanMillis: 6000, ambient: true, now: now) == nil)
        #expect(plan.request(boostWrite: false, active: false, scanMillis: 6000, now: now)
                == start.advanced(by: .seconds(30)))
        #expect(plan.request(boostWrite: false, active: true, scanMillis: 6000, ambient: true, now: now)
                == start.advanced(by: .seconds(12)))
        #expect(plan.request(boostWrite: true, active: false, scanMillis: 6000, ambient: true, now: now)
                == start.advanced(by: .seconds(9)))
        plan.started(at: start)
        for _ in 0..<3 { plan.completedIncremental(elapsedMillis: 800) }
        #expect(plan.request(boostWrite: false, active: false, scanMillis: 800, ambient: true, now: now)
                == start.advanced(by: .seconds(30)))
    }

    @Test func stableVerifiedSuffixCompletesAPartialRowAndUpdatesItsProof() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("{\"type\":\"fixture\"}\n{\"type\":".utf8).write(to: url)
        let previous = try #require(UsageLoader.originalFile(url.path, kind: .codex))
        let original = try #require(LedgerFileIdentity(url))
        let writer = try FileHandle(forWritingTo: url)
        defer { try? writer.close() }
        try writer.seekToEnd()
        try writer.write(contentsOf: Data("\"next\"}".utf8))
        let partial = try #require(previous.verifiedQuotaPrefix(at: url, identity: original))
        #expect(UsageLoader.catchUpVerifiedCodex(previous, url: url, verified: partial) == nil)
        try writer.write(contentsOf: Data("\n".utf8))
        let final = try #require(previous.verifiedQuotaPrefix(at: url, identity: original))
        let complete = try #require(UsageLoader.catchUpVerifiedCodex(previous, url: url, verified: final))
        #expect(complete.size == Int(final.bytes))
        #expect(complete.offset == complete.size)
        #expect(complete.verifiedQuotaPrefix(at: url, identity: final) == final)
        try writer.write(contentsOf: Data("{}\n".utf8))
        #expect(UsageLoader.catchUpVerifiedCodex(previous, url: url, verified: final) == nil)
    }
}
