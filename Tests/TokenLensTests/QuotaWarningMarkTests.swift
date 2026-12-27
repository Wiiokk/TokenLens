import Foundation
import Testing
@testable import TokenLens

struct QuotaWarningMarkTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func reading(used: Double = 72, age: Double = 5, reset: Double = 1800) -> QuotaReading {
        QuotaReading(source: "fixture", account: "a", window: "weekly", minutes: 10080,
                     date: now.addingTimeInterval(-age), used: used, reset: now.addingTimeInterval(reset))
    }

    @Test func markUsesDisplayedMeterFractionRatherThanRoundedLabelOrOriginalReport() {
        let item = reading()
        func position(_ remaining: Double) -> Double? {
            QuotaWarningMark(reading: item, remaining: remaining, now: now)?.fraction
        }
        #expect(position(0.35001) == nil)
        #expect(position(0.35) == 0.20)
        #expect(position(0.20001) == 0.20)
        #expect(position(0.20) == 0.05)
        #expect(position(0.05) == 0.05)
        #expect(position(0.001) == 0.05)
        #expect(position(0) == nil)
        #expect(position(-0.02) == nil)
        #expect(position(.nan) == nil)
    }

    @Test func noMarkAfterExhaustionOrExpiration() {
        let samples: [QuotaReading?] = [nil, reading(used: 100), reading(age: 3600),
                                        reading(age: -2), reading(reset: 0), reading(reset: -20)]
        for sample in samples {
            #expect(QuotaWarningMark(reading: sample, remaining: 0.1, now: now) == nil)
        }
    }
}
