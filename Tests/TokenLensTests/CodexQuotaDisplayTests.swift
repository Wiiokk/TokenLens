import Foundation
import Testing
@testable import TokenLens

struct CodexQuotaDisplayTests {
    let origin = Date(timeIntervalSince1970: 1_800_000_000)

    private func reading(_ second: Double = 0, used: Double = 38, reset: Double = 500,
                         root: String = "root", account: String? = "a", pool: String = "codex",
                         window: String = "secondary", minutes: Int = 10_080,
                         direct: Bool = false, lastDirect: Double? = nil) -> CodexQuotaDisplay.Reading {
        .init(root: root, account: account, pool: pool,
              window: .init(id: window, usedPercent: used, minutes: minutes, resetsAt: origin.addingTimeInterval(reset)),
              observed: origin.addingTimeInterval(second), direct: direct, lastDirect: lastDirect.map(origin.addingTimeInterval))
    }

    @Test func equalIntegerRevisionsReuseTheFitOnlyWithinTheOriginalCycle() {
        let input = reading(), first = CodexQuotaDisplay(input)
        var display = first
        for second in 1...40 {
            let update = reading(Double(second), reset: second.isMultiple(of: 2) ? 502 : 499)
            display = display.receiving(update, at: update.observed)
            #expect(display.reading == update)
            #expect(display.resetAnchor == first.resetAnchor)
            #expect(update.allowsForecast(from: input, anchor: display.resetAnchor))
        }
        for change in [reading(41, reset: 503), reading(41, root: "other"), reading(41, account: "other"),
                       reading(41, pool: "other"), reading(41, window: "primary"), reading(41, minutes: 300),
                       reading(41, used: 39), reading(-1)] {
            #expect(!change.allowsForecast(from: input, anchor: display.resetAnchor))
        }
        #expect(reading(41, lastDirect: 39).allowsForecast(from: input, anchor: first.resetAnchor))
        let fractional = reading(0, used: 38.5)
        #expect(!reading(41, used: 38.5).allowsForecast(from: fractional, anchor: first.resetAnchor))
        let accountRead = reading(41, direct: true, lastDirect: 41)
        #expect(accountRead.allowsForecast(from: input, anchor: first.resetAnchor))
        #expect(accountRead.allowsForecast(from: accountRead, anchor: first.resetAnchor))
        #expect(reading(42, lastDirect: 41).allowsForecast(from: accountRead, anchor: first.resetAnchor))
    }

    @Test func aLaggingFullScanCannotRollBackAWeeklyMeasurementButNewCorrectionsWin() {
        let current = reading(40, used: 39, lastDirect: 30)
        let view = CodexQuotaDisplay(current)
        let older = reading(30, used: 38, direct: true, lastDirect: 30)
        #expect(view.receiving(older, at: origin.addingTimeInterval(41)).reading == current)
        let correction = reading(42, used: 38, direct: true, lastDirect: 42)
        #expect(view.receiving(correction, at: correction.observed).reading == correction)
        for change in [reading(30, account: "new"), reading(30, reset: 505)] {
            #expect(view.receiving(change, at: current.observed).reading == change)
        }
    }

    @Test func shortWindowLogDipCanRecoverOrExpireAtTheOriginalDeadlineWithoutAnotherEvent() throws {
        let source = reading(minutes: 300), display = CodexQuotaDisplay(source), dip = reading(1, used: 37, minutes: 300)
        let holding = display.receiving(dip, at: dip.observed)
        #expect(holding.reading == source)
        let deadline = try #require(holding.pending?.until)
        #expect(deadline == origin.addingTimeInterval(7))
        let repeatDip = reading(5, used: 37, minutes: 300)
        let repeated = holding.receiving(repeatDip, at: repeatDip.observed)
        #expect(repeated.reading == source && repeated.pending?.until == deadline)
        let expired = repeated.receiving(repeatDip, at: deadline)
        #expect(expired.reading == repeatDip && expired.pending == nil)
        let recovered = reading(6, minutes: 300)
        let restored = repeated.receiving(recovered, at: recovered.observed)
        #expect(restored.reading == recovered && restored.pending == nil)
        #expect(restored.reading.allowsForecast(from: source, anchor: restored.resetAnchor))
        // The first render after reopening a dashboard must not restart an old grace period.
        #expect(display.receiving(dip, at: origin.addingTimeInterval(50)).pending == nil)
    }

    @Test func realCorrectionsResetsAndScopeChangesTakeEffectWhileHolding() {
        let source = reading()
        let holding = CodexQuotaDisplay(source).receiving(reading(1, used: 37), at: origin.addingTimeInterval(1))
        let changes = [reading(2, used: 37, direct: true, lastDirect: 2),
                       reading(2, used: 37.5), reading(2, used: 36), reading(2, used: 39),
                       reading(2, used: 37, account: "b"), reading(2, used: 37, reset: 503),
                       reading(2, used: 37, pool: "b"), reading(2, used: 37, root: "b"),
                       reading(2, used: 37, window: "primary"), reading(92, used: 37)]
        for change in changes {
            let result = holding.receiving(change, at: change.observed)
            #expect(result.reading == change && result.pending == nil)
        }
        let unknown = reading(account: nil)
        #expect(CodexQuotaDisplay(unknown).receiving(reading(1, used: 37, account: nil), at: origin).pending == nil)
        let old = reading(reset: 1)
        #expect(CodexQuotaDisplay(old).receiving(reading(2, used: 37, reset: 1), at: origin.addingTimeInterval(2)).pending == nil)
    }

    @Test func isolatedWeeklyLogCannotRewindTheDisplayOrExpireIntoAnUnverifiedRecovery() throws {
        let high = reading(0, used: 10, reset: 9_000)
        let low = reading(113, used: 9, reset: 9_000)
        let holding = CodexQuotaDisplay(high).receiving(low, at: low.observed)
        #expect(holding.reading == high)
        let until = try #require(holding.pending?.until)
        #expect(until == low.observed.addingTimeInterval(90))
        #expect(holding.receiving(low, at: until).reading == high)
        let confirmed = reading(134, used: 10, reset: 9_000, direct: true, lastDirect: 134)
        let cleared = holding.receiving(confirmed, at: confirmed.observed)
        #expect(cleared.reading == confirmed && cleared.pending == nil)
        #expect(cleared.receiving(low, at: until).reading == confirmed)
        let otherWriter = reading(134, used: 9, reset: 9_000, lastDirect: 134)
        #expect(cleared.receiving(otherWriter, at: until).reading == confirmed)
        // A direct correction can be hidden behind a newer log in a batched refresh.
        var verified = reading(135, used: 9, reset: 9_000, lastDirect: 134)
        verified.lastDirectUsed = 9
        #expect(holding.receiving(verified, at: verified.observed).reading == verified)
        verified.lastDirectUsed = 10
        #expect(holding.receiving(verified, at: verified.observed).reading == high)
        let corroborated = reading(205, used: 9, reset: 9_000)
        #expect(holding.receiving(corroborated, at: corroborated.observed).reading == corroborated)
    }

    @Test func singleRapidWeeklyDipWaitsForOnlyOneCallback() throws {
        let first = reading(used: 36)
        let dip = reading(0.209, used: 34)
        let held = CodexQuotaDisplay(first).receiving(dip, at: dip.observed)
        let until = try #require(held.pending?.until)
        #expect(held.reading == first)
        #expect(held.receiving(dip, at: until).reading == dip)
        let recovery = reading(0.944, used: 36)
        #expect(held.receiving(recovery, at: recovery.observed).reading == recovery)
        for next in [reading(1, used: 34), reading(1, used: 34, direct: true),
                     reading(1, used: 34, reset: 999), reading(1, used: 0)] {
            #expect(held.receiving(next, at: next.observed).reading == next)
        }
        let direct = reading(0.1, used: 34, direct: true)
        #expect(CodexQuotaDisplay(first).receiving(direct, at: direct.observed).reading == direct)
    }

    @Test func ledgerRefreshDoesNotChangeTheReadoutOrExhaustionTime() throws {
        let input = reading(used: 60, reset: 86_400)
        var good = CodexQuotaForecast(sampleCount: 30, duration: 1800, pointsPerSecond: 0.005, trace: [])
        good.estimate = .init(remaining: 39.7, anchor: origin, lastWork: origin, intervals: 4, requests: 3,
                              validUntil: origin.addingTimeInterval(150), weeklyCalibrationPoints: 2)
        good.lastActivity = origin
        var state = CodexOutlookPreparation()
        state.receive(good, for: input, resetAnchor: input.window.resetsAt, revision: 0)
        let initial = state.readout(for: input, at: origin)
        #expect(initial.projection(for: input, at: origin).outcome == .beforeReset(origin.addingTimeInterval(7_940)))
        for revision in 1...85 {
            state.receive(nil, for: input, resetAnchor: input.window.resetsAt, revision: revision)
            #expect(state.syncing(reading: input, revision: revision))
            let refreshing = state.readout(for: input, at: origin)
            #expect(refreshing == initial)
            state.receive(good, for: input, resetAnchor: input.window.resetsAt, revision: revision)
            #expect(state.readout(for: input, at: origin) == initial)
        }
        let warming = CodexOutlookPreparation().readout(for: input, at: origin, fallback: state)
        #expect(warming.ordinary && warming.estimate == initial.estimate)
        #expect(warming.projection(for: input, at: origin) == initial.projection(for: input, at: origin))
        #expect(state.readout(for: input, at: origin.addingTimeInterval(150)).estimate == nil)
        #expect(state.readout(for: reading(used: 60, reset: 99_000), at: origin).estimate == nil)
        #expect(state.readout(for: reading(used: 60, reset: 86_400, account: "b"), at: origin).estimate == nil)
    }

    @Test func aPreviouslySupportedTenthCanBridgeAWholePointWhileWorkCatchesUp() throws {
        let base = reading(0, used: 9)
        let official = reading(20, used: 10, direct: true, lastDirect: 20)
        let receipt = origin.addingTimeInterval(10)
        var good = CodexQuotaForecast.empty
        good.estimate = .init(remaining: 89.9, anchor: origin, lastWork: receipt, intervals: 3, requests: 8,
                              validUntil: origin.addingTimeInterval(120), weeklyCalibrationPoints: 2)
        var state = CodexOutlookPreparation()
        state.receive(good, for: base, resetAnchor: base.window.resetsAt, revision: 1)
        #expect(state.previousEstimate(for: official, at: official.observed)?.remaining == 89.9)
        state.select(official)
        #expect(state.forecast(for: official) == nil)
        let bridge = state.readout(for: official, at: official.observed)
        #expect(bridge.bridged && bridge.estimate?.remaining == 89.9 && bridge.forecast == good)
        var idle = CodexQuotaForecast.empty
        idle.waitingReason = .awaitingConfirmedWork
        idle.lastActivity = receipt
        state.receive(idle, for: official, resetAnchor: official.window.resetsAt, revision: 2)
        #expect(state.previousEstimate(for: official, at: official.observed)?.remaining == 89.9)
        let deadline = try #require(state.bridgeDeadline)
        let later = reading(65, used: 10, lastDirect: 20)
        state.receive(idle, for: later, resetAnchor: later.window.resetsAt, revision: 3)
        #expect(state.bridgeDeadline == deadline)
        #expect(state.previousEstimate(for: later, at: deadline) == nil)
        for change in [reading(61, used: 11), reading(61, used: 8), reading(61, used: 10, reset: 1000),
                       reading(61, used: 10, account: "b"), reading(61, used: 10, pool: "b")] {
            #expect(state.previousEstimate(for: change, at: change.observed) == nil)
        }
        // Retraction of the underlying work immediately withdraws its previous estimate.
        idle.lastActivity = nil
        state.receive(idle, for: later, resetAnchor: later.window.resetsAt, revision: 4)
        #expect(state.previousEstimate(for: later, at: later.observed) == nil)
    }

    @Test func alternatingDiagnosticsDoNotFlickerAndAnUrgentChangeAppearsImmediately() {
        let base = reading()
        var message = CodexOutlookMessage().updating("正在计算估余", reading: base, anchor: base.window.resetsAt,
                                                       at: origin, computing: true)
        message = message.updating("暂无新请求", reading: base, anchor: base.window.resetsAt, at: origin)
        #expect(message.text == "暂无新请求")
        #expect(message.updating("正在计算估余", reading: base, anchor: base.window.resetsAt,
                                 at: origin, computing: true) == message)
        for t in 1...12 {
            let next = reading(Double(t))
            let label = t.isMultiple(of: 2) ? "消耗率波动" : "同步中"
            message = message.updating(label, reading: next, anchor: base.window.resetsAt, at: next.observed)
            #expect(message.text == "暂无新请求")
        }
        let stable = reading(27)
        message = message.updating("消耗率波动", reading: stable, anchor: base.window.resetsAt, at: stable.observed)
        #expect(message.text == "消耗率波动" && message.deadline == nil)
        let switched = reading(28, account: "b")
        message = message.updating("已与实测同步", reading: switched, anchor: switched.window.resetsAt, at: switched.observed)
        #expect(message.text == "已与实测同步")
        message = message.updating("等待新读数", reading: switched, anchor: switched.window.resetsAt, at: switched.observed, immediate: true)
        #expect(message.text == "等待新读数")
    }

    @MainActor @Test func boostingUsesItsOwnFitAndAccountChangesClearBoth() {
        let slot = CodexOutlookSlot()
        let base = reading(0, used: 10)
        func result(_ value: Double) -> CodexQuotaForecast {
            var forecast = CodexQuotaForecast.empty
            forecast.estimate = .init(remaining: value, anchor: origin, lastWork: origin, intervals: 3,
                                      requests: 8, validUntil: origin.addingTimeInterval(60), weeklyCalibrationPoints: 2)
            return forecast
        }
        slot[false].receive(result(89.9), for: base, resetAnchor: base.window.resetsAt, revision: 1)
        #expect(!slot[true].hasCurrentEstimate(for: base, revision: 1, at: origin))
        slot[true].receive(result(89.92), for: base, resetAnchor: base.window.resetsAt, revision: 1)
        #expect(slot[false].forecast(for: base)?.estimate?.remaining == 89.9)
        #expect(slot[true].forecast(for: base)?.estimate?.remaining == 89.92)
        slot.select(reading(10, account: "another"))
        #expect(slot[true].forecast(for: base) == nil && slot[false].forecast(for: base) == nil)
    }

    @Test func indexingCanRetainAValidFitButCompletedEmptyEvidenceAndScopeChangesWithdrawIt() throws {
        let initial = reading(0, used: 2)
        let repeated = reading(5, used: 2)
        var fitted = CodexQuotaForecast.empty
        fitted.estimate = .init(remaining: 97.6, anchor: origin, lastWork: origin, intervals: 3, requests: 62,
                                validUntil: origin.addingTimeInterval(30), weeklyCalibrationPoints: 2)
        var state = CodexOutlookPreparation()
        state.receive(fitted, for: initial, resetAnchor: initial.window.resetsAt, revision: 1)
        state.receive(nil, for: repeated, resetAnchor: repeated.window.resetsAt, revision: 2)
        #expect(state.syncing(reading: repeated, revision: 2))
        #expect(!state.hasCurrentEstimate(for: repeated, revision: 2, at: repeated.observed))
        let available = try #require(state.forecast(for: repeated)?.estimate)
        #expect(available.displayable(against: 98, at: repeated.observed)?.remaining == 97.6)
        #expect(available.displayable(against: 98, at: available.validUntil) == nil)
        for changed in [reading(6, used: 3), reading(6, used: 2, account: "b"), reading(6, used: 2, root: "elsewhere"),
                        reading(6, used: 2, pool: "chatgpt"), reading(6, used: 2, reset: 1000)] {
            #expect(state.forecast(for: changed) == nil)
        }
        var refreshed = state
        refreshed.receive(.empty, for: repeated, resetAnchor: repeated.window.resetsAt, revision: 3)
        #expect(!refreshed.syncing(reading: repeated, revision: 2) && refreshed.forecast(for: repeated)?.estimate == nil)
        var corrected = state
        corrected.select(reading(8, used: 3, direct: true))
        #expect(corrected.forecast(for: reading(10, used: 2)) == nil)
        state.select(reading(10, used: 2, account: "b"))
        #expect(state.forecast(for: initial) == nil && !state.syncing(reading: repeated, revision: 2))
    }
}
