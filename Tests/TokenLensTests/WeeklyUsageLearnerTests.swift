import Foundation
import Testing
@testable import TokenLens

struct WeeklyUsageLearnerTests {
    private let epoch = Date(timeIntervalSince1970: 1_800_000_000)

    private func time(_ second: Int) -> Date { epoch.addingTimeInterval(Double(second)) }

    private func history(_ steps: Int) -> [CodexQuotaForecast.Point] {
        (0...steps).map { .init(date: time(120 * $0), used: 73 + Double($0)) }
    }

    // The synthetic meter charges a point per four equal outputs. Cache sizes vary.
    private func receipts(_ steps: Int) -> [CodexQuotaWork] {
        var work = [CodexQuotaWork]()
        for step in 0...steps {
            let tokens = step.isMultiple(of: 2) ? 800 : 1200
            for i in 0..<4 {
                let t = 120 * step + 10 + 30 * i
                work.append(.init(id: String(t), date: time(t), tokens: tokens, model: "gpt-test",
                                  cachedInput: tokens - 80, output: 40, confirmedAt: time(t)))
            }
        }
        return work
    }

    private func fit(_ points: [CodexQuotaForecast.Point], _ work: [CodexQuotaWork],
                     at second: Int, weekly: Bool = true) -> CodexQuotaEstimate? {
        .fit(points: points, work: work, reset: time(86_400), now: time(second), weekly: weekly, boosted: true)
    }

    @Test func learnsFromPastDeductionsAndImprovesUnseenMidpoints() throws {
        var learned = 0.0, scalar = 0.0
        for n in 4...10 {
            let work = receipts(n)
            let cutoff = 120 * n + 45
            let estimate = try #require(fit(history(n), work, at: cutoff))
            let withoutBreakdown = work.map { item in
                var item = item
                item.cachedInput = nil
                item.output = nil
                return item
            }
            let reference = try #require(fit(history(n), withoutBreakdown, at: cutoff))
            let actual = 100 - (73 + Double(n)) - 0.5
            learned += abs(estimate.remaining - actual)
            scalar += abs(reference.remaining - actual)
            #expect(estimate.learningChecks == n - 2)
            #expect(estimate.learningWeight > 0 && estimate.learningWeight <= 0.8)
            #expect(reference.learningWeight == 0)
            #expect(estimate == fit(history(n), Array(work.dropLast(2)), at: cutoff))
        }
        #expect(learned < scalar * 0.75)
        print("Synthetic midpoint MAE, learned / scalar:", learned / 7, scalar / 7)
    }

    @Test func repeatedReadingsDoNotTeachOrSpendAndNewWorkAdvances() throws {
        let cutoff = 120 * 8
        let work = receipts(8)
        let first = try #require(fit(history(8), work, at: cutoff + 20))
        let readings = history(8) + (1...12).map { .init(date: time(cutoff + 20 + $0), used: 81) }
        let idle = try #require(fit(readings, work, at: cutoff + 36))
        let next = try #require(fit(readings, work, at: cutoff + 50))
        #expect(first.learningWeight > 0 && first.learningWeight == idle.learningWeight)
        #expect(first.learningChecks == idle.learningChecks)
        #expect(abs(first.remaining - idle.remaining) < 1e-10)
        #expect(next.remaining < idle.remaining)
        #expect(next.remaining > 18 && next.remaining < 19)
        #expect(fit(history(8), work, at: cutoff + 20, weekly: false)?.learningWeight == 0)
    }

    @Test func excludesUnreliableBreakdownsLateWorkAndCorrections() throws {
        let cutoff = 4 * 120 + 20
        for change in 0..<4 {
            var work = receipts(4)
            switch change {
            case 0: work[5].provisional = true
            case 1: work[5].confirmedAt = time(241)
            case 2: work[5].cachedInput = nil
            default: work[5].cachedInput = work[5].tokens
            }
            #expect(fit(history(4), work, at: cutoff)?.learningWeight == 0)
        }
        let reset = history(4) + [.init(date: time(481), used: 1, direct: true)]
        #expect(fit(reset, receipts(4), at: cutoff) == nil)
    }

    @Test func oneTinyLateReceiptDoesNotEraseTheOtherConfirmedRequests() throws {
        let work = receipts(6)
        let known = try #require(fit(history(6), work, at: 740))
        var rows = work
        rows.append(.init(id: "tail", date: time(599), tokens: 30, model: "gpt-test",
                          cachedInput: 20, output: 5, confirmedAt: time(602)))
        rows.sort { $0.date < $1.date }
        let late = try #require(fit(history(6), rows, at: 740))
        #expect(late.intervals == known.intervals)
        #expect(late.learningChecks == known.learningChecks)
        #expect(late.remaining == known.remaining)
        let index = try #require(rows.firstIndex { $0.id == "tail" })
        rows[index].confirmedAt = time(620)
        #expect(fit(history(6), rows, at: 740)?.intervals == known.intervals - 1)
    }

    @Test func evenQuickLateReceiptsCannotBiasAWholeInterval() throws {
        let work = receipts(6)
        let known = try #require(fit(history(6), work, at: 740))
        for amounts in [[200], [20, 20]] {
            var rows = work
            for (i, tokens) in amounts.enumerated() {
                rows.append(.init(id: "tail-\(i)", date: time(599 - i), tokens: tokens,
                                  model: "gpt-test", cachedInput: 10, output: 5, confirmedAt: time(602)))
            }
            rows.sort { $0.date < $1.date }
            #expect(fit(history(6), rows, at: 740)?.intervals == known.intervals - 1)
        }
    }

    @Test func withdrawsPersonalizationWhenTheBaselineWinsAgain() {
        var learner = WeeklyUsageLearner()
        let typical = WeeklyUsageLearner.Work(tokens: 1000, fresh: 100, cached: 870, output: 30, requests: 4)
        learner.observe(typical, baseline: nil)
        for _ in 0..<6 { learner.observe(typical, baseline: 0.8) }
        #expect(learner.weight > 0.5)
        let shifted = WeeklyUsageLearner.Work(tokens: 2000, fresh: 200, cached: 1740, output: 60, requests: 8)
        for _ in 0..<3 { learner.observe(shifted, baseline: 1) }
        #expect(learner.weight == 0)
    }
}
