import Foundation
import Testing
@testable import TokenLens

struct AdaptivePaceTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private typealias Point = CodexQuotaForecast.Point

    private func receipt(_ age: Int, tokens: Int = 100) -> CodexQuotaWork {
        .init(id: String(age), date: now.addingTimeInterval(-Double(age)), tokens: tokens, model: "test")
    }

    private func readings(span: Int, step: Int) -> [Point] {
        stride(from: span, through: 0, by: -step).enumerated().map { index, age in
            .init(date: now.addingTimeInterval(-Double(age)), used: Double(index) * 0.1)
        }
    }

    @Test func denseMeasurementsCanBeLevelOverThreeMinutesAndFasterOverFifteen() throws {
        let series = (0...60).map { i in
            let amount = Double(min(30, i)) * 0.1 + Double(max(0, i - 30)) * 0.3
            return Point(date: now.addingTimeInterval(Double(i - 60) * 15), used: amount)
        }
        let result = QuotaPaceHorizons.adaptive(series, now: now)
        let short = try #require(result.short), long = try #require(result.long)
        #expect(short.period == 90 && short.direction == .steady)
        #expect(long.period == 450 && long.direction == .faster)
        #expect(short.unit == .quota && long.unit == .quota)
        #expect(abs(long.previous - 3) < 1e-6 && abs(long.recent - 9) < 1e-6)
        #expect(short.plotBars.count == 12 && long.plotBars.count == 12)
    }

    @Test func automaticCoverageExpandsForSparseSamplesAndShortensAtStartup() {
        for (span, step, expected) in [(30, 5, 15), (60, 5, 30), (120, 10, 60), (300, 30, 150)] {
            let result = QuotaPaceHorizons.adaptive(readings(span: span, step: step), now: now)
            #expect(result.short?.period == Double(expected))
            #expect(result.long == nil)
        }
        for (span, step, expected) in [(600, 60, 300), (1800, 150, 900), (3600, 300, 1800)] {
            let result = QuotaPaceHorizons.adaptive(readings(span: span, step: step), now: now)
            #expect(result.long?.period == Double(expected))
        }
    }

    @Test func cadenceSelectsIndependentWindowsForReadingsAndReceipts() throws {
        for (step, brief, extended) in [(5, 60, 600), (15, 180, 900), (20, 240, 1200), (30, 300, 1800)] {
            let measured = QuotaPaceHorizons.adaptive(readings(span: 1800, step: step), now: now)
            let work = stride(from: 1800, through: 0, by: -step).map { receipt($0) }
            let local = QuotaPaceHorizons.adaptive([], work: work, now: now)
            for result in [measured, local] {
                let short = try #require(result.short), long = try #require(result.long)
                #expect(short.period * 2 == Double(brief))
                #expect(long.period * 2 == Double(extended))
                #expect(short.direction == .steady && long.direction == .steady)
                #expect(short.plotBars.count == 12 && long.plotBars.count == 12)
            }
        }
    }

    @Test func newActivityChangesTheShortViewBeforeTheLongView() throws {
        let older = stride(from: 1800, through: 60, by: -20).map { receipt($0) }
        let recent = stride(from: 55, through: 0, by: -5).map { receipt($0) }
        let result = QuotaPaceHorizons.adaptive([], work: older + recent, now: now)
        let short = try #require(result.short), long = try #require(result.long)
        #expect(short.period * 2 == 60 && short.direction == .steady)
        #expect(long.period * 2 == 1200 && long.direction == .faster)
    }

    @Test func isolatedSpikeAndConcurrentReceiptsDoNotResizeTheWindows() throws {
        var items = stride(from: 1800, through: 0, by: -20).map { receipt($0) }
        items.insert(receipt(1, tokens: 1_000_000), at: items.count - 1)
        for index in 0..<20 {
            items.append(.init(id: "simultaneous-\(index)", date: now, tokens: 100, model: "test"))
        }
        let result = QuotaPaceHorizons.adaptive([], work: items, now: now)
        let short = try #require(result.short), long = try #require(result.long)
        #expect(short.period * 2 == 240 && long.period * 2 == 1200)
        #expect(short.recent == 1_002_600 && long.recent == 1_005_000)
    }

    @Test func coarseQuotaSelectsAConsistentLocalPairWithIndependentDirections() throws {
        let items = stride(from: 900, through: 0, by: -15).map { age in
            receipt(age, tokens: age >= 450 ? 300 : 100)
        }
        let points = (0...60).map { i in
            Point(date: now.addingTimeInterval(Double(i - 60) * 15), used: Double(i / 10))
        }
        #expect(QuotaPaceHorizons.adaptive(points, now: now).long?.direction == .steady)
        let result = QuotaPaceHorizons.adaptive(points, work: items, now: now)
        let short = try #require(result.short), long = try #require(result.long)
        #expect(short.unit == .tokens && long.unit == .tokens)
        #expect(short.period == 90 && short.direction == .steady)
        #expect(long.period == 450 && long.direction == .slower)
        #expect(long.previous == 9000 && long.recent == 3000)
        #expect(!short.recentRateIsReliable && !long.recentRateIsReliable)
    }

    @Test func restoredQuotaAndExplicitCycleStartCutReceiptsAtResponseTime() throws {
        let series = readings(span: 900, step: 10)
        let corrected = series.map { point in
            point.date < now.addingTimeInterval(-60) ? point : Point(date: point.date, used: 0)
        }
        var items = stride(from: 900, through: 0, by: -5).map { receipt($0) }
        var pending = receipt(0, tokens: 80_000)
        pending.provisional = true
        var late = receipt(0, tokens: 90_000)
        late.confirmedAt = now.addingTimeInterval(1)
        items += [pending, late, receipt(-1, tokens: 100_000)]
        let afterReset = QuotaPaceHorizons.adaptive(corrected, work: items, now: now)
        let explicit = QuotaPaceHorizons.adaptive([], work: items, since: now.addingTimeInterval(-60), now: now)
        #expect(afterReset == explicit && afterReset.long == nil)
        let sample = try #require(afterReset.short)
        #expect(sample.period == 30 && sample.previous == 600 && sample.recent == 600)
    }

    @Test func gapsOldActivityAndFutureSamplesCannotEstablishADirection() {
        let interrupted = readings(span: 900, step: 15).filter {
            let age = now.timeIntervalSince($0.date)
            return age >= 600 || age <= 15
        }
        let items = [900, 770, 450, 15, 0].map { receipt($0) }
        let result = QuotaPaceHorizons.adaptive(interrupted, work: items, now: now)
        #expect(result.short?.direction == nil && result.long == nil)
        var idle = readings(span: 900, step: 15).map { point in
            Point(date: point.date, used: min(point.used, 4))
        }
        idle.append(Point(date: now.addingTimeInterval(1), used: 9))
        let old = [900, 600, 450, 300, 120].map { receipt($0) }
        #expect(QuotaPaceHorizons.adaptive(idle, work: old, now: now) == QuotaPaceHorizons())
    }
}
