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
                       reading(41, used: 39), reading(41, lastDirect: 39), reading(-1)] {
            #expect(!change.allowsForecast(from: input, anchor: display.resetAnchor))
        }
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

    @Test func localDipCanRecoverOrExpireAtTheOriginalDeadlineWithoutAnotherEvent() throws {
        let source = reading(), display = CodexQuotaDisplay(source), dip = reading(1, used: 37)
        let holding = display.receiving(dip, at: dip.observed)
        #expect(holding.reading == source)
        let deadline = try #require(holding.pending?.until)
        #expect(deadline == origin.addingTimeInterval(7))
        let repeatDip = reading(5, used: 37)
        let repeated = holding.receiving(repeatDip, at: repeatDip.observed)
        #expect(repeated.reading == source && repeated.pending?.until == deadline)
        let expired = repeated.receiving(repeatDip, at: deadline)
        #expect(expired.reading == repeatDip && expired.pending == nil)
        let recovered = reading(6)
        let restored = repeated.receiving(recovered, at: recovered.observed)
        #expect(restored.reading == recovered && restored.pending == nil)
        #expect(restored.reading.allowsForecast(from: source, anchor: restored.resetAnchor))
        // The first render after reopening a dashboard must not restart an old grace period.
        #expect(display.receiving(dip, at: origin.addingTimeInterval(50)).pending == nil)
    }

    @Test func realCorrectionsResetsAndScopeChangesTakeEffectWhileHolding() {
        let source = reading()
        let holding = CodexQuotaDisplay(source).receiving(reading(1, used: 37), at: origin.addingTimeInterval(1))
        let changes = [reading(2, used: 37, direct: true, lastDirect: 2), reading(2, used: 37, lastDirect: 1.5),
                       reading(2, used: 37.5), reading(2, used: 36), reading(2, used: 39),
                       reading(2, used: 37, account: "b"), reading(2, used: 37, reset: 503),
                       reading(2, used: 37, pool: "b"), reading(2, used: 37, root: "b"),
                       reading(2, used: 37, window: "primary"), reading(91, used: 37)]
        for change in changes {
            let result = holding.receiving(change, at: change.observed)
            #expect(result.reading == change && result.pending == nil)
        }
        let unknown = reading(account: nil)
        #expect(CodexQuotaDisplay(unknown).receiving(reading(1, used: 37, account: nil), at: origin).pending == nil)
        let old = reading(reset: 1)
        #expect(CodexQuotaDisplay(old).receiving(reading(2, used: 37, reset: 1), at: origin.addingTimeInterval(2)).pending == nil)
    }
}
