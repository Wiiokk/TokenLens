import Foundation
import SwiftUI
import Testing
@testable import TokenLens

struct QuotaPaceHistoryTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func receipt(_ age: Int, tokens: Int = 100) -> CodexQuotaWork {
        .init(id: String(age), date: now.addingTimeInterval(-Double(age)), tokens: tokens, model: "test")
    }

    @Test func fourTimesTheRangeKeepsEachComparisonExact() throws {
        let work = stride(from: 4800, through: 0, by: -5).map { receipt($0) }
        let pair = QuotaPaceHorizons.adaptive([], work: work, now: now)
        let quick = try #require(pair.short), slow = try #require(pair.long)
        #expect(quick.slotDuration == 5 && slow.slotDuration == 50)
        for sample in [quick, slow] {
            let values = sample.previewBars.compactMap { $0 }
            #expect(values.count == 48)
            #expect(values.reduce(0, +) == 48 * 100 * sample.slotDuration / 5)
            #expect(Array(values.suffix(12)) == sample.plotBars)
            #expect(sample.direction == .steady)
            #expect(values.suffix(12).prefix(6).reduce(0, +) == sample.previous)
            #expect(values.suffix(6).reduce(0, +) == sample.recent)
        }
        #expect(pair.preview(showing: slow, at: now) == pair)
        #expect(pair.preview(showing: quick, at: now) == pair)
        #expect(pair.preview(showing: nil, at: now.addingTimeInterval(1200)) == .init())
    }

    @Test func scopeAndConfirmationsAlsoApplyToOlderBars() throws {
        var work = stride(from: 300, through: 0, by: -10).map { receipt($0) }
        work[7].provisional = true
        work[12].confirmedAt = now.addingTimeInterval(9)
        let since = now.addingTimeInterval(-220)
        let sample = try #require(QuotaPaceComparison.localTrend(work, since: since, now: now))
        let older = sample.history.compactMap { $0 }
        #expect(older.count == 11)
        #expect(older.reduce(0, +) == 1000)
        #expect(sample.previous == 600 && sample.recent == 600)
        let partial = try #require(QuotaPaceComparison.localTrend([receipt(0)], since: since, now: now))
        #expect(partial.previewBars.count == 12 && partial.previewBars.compactMap { $0 } == [100])
    }

    @Test func measuredGapsAreNotIdleAndRefillsEndTheTrace() throws {
        let points: [CodexQuotaForecast.Point] = (0...96).compactMap { i in
            if (52...57).contains(i) { return nil }
            return .init(date: now.addingTimeInterval(Double(i - 96) * 5),
                         used: i < 32 ? 90 : Double(i - 32) * 0.1)
        }
        let sample = try #require(QuotaPaceComparison.shortTrend(points))
        let history = sample.history
        #expect(history.count == 20)
        #expect(history.contains(nil))
        #expect(history.compactMap { $0 }.allSatisfy { abs($0 - 0.2) < 0.000_001 })
        #expect(sample.previewBars.suffix(12).compactMap { $0 } == sample.plotBars)
        #expect(abs(sample.previous - 1.2) < 0.000_001 && abs(sample.recent - 1.2) < 0.000_001)
    }

    @MainActor @Test func previewRendersBothHorizonsAndPartialStates() throws {
        let work = stride(from: 4200, through: 0, by: -5).map { age in
            receipt(age, tokens: 13000 + (age < 30 ? 100 : 1) * 500 +
                    Int(10300 * (1.2 + sin(Double(age) / 60))) + abs(8500 * (age % 23 - 7)))
        }
        let pair = QuotaPaceHorizons.adaptive([], work: work, now: now)
        let folder = ProcessInfo.processInfo.environment["LENS_PACE_CAPTURE"]
        for (i, horizons) in [pair, .init(short: pair.short), .init(long: pair.long), .init()].enumerated() {
            let snapshot = QuotaPacePreview.Snapshot(horizons: horizons,
                scenario: .until(now.addingTimeInterval(10_320)), now: now, basis: "")
            for mode in [ColorScheme.light, .dark] {
                let content = QuotaPacePreview(snapshot: snapshot)
                    .background(mode == .dark ? Color(white: 0.16) : Color(white: 0.985))
                    .environment(\.colorScheme, mode)
                let renderer = ImageRenderer(content: content)
                renderer.scale = 2
                let image = try #require(renderer.cgImage)
                #expect(image.width == 828 && image.height < 1100)
                if let folder {
                    let target = URL(fileURLWithPath: folder).appendingPathComponent("pace-\(i)-\(mode).png")
                    let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                    try data.write(to: target)
                }
            }
        }
    }
}
