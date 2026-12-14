import Foundation
import Testing
@testable import TokenLens

struct PeriodComparisonTests {
    @Test func inclusiveDatesHandleDaylightSavingAndOlderPreferences() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let march7 = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 8)))
        let march8 = try #require(calendar.date(byAdding: .day, value: 1, to: march7))
        let period = CustomPeriod.dates(DayRange(first: march7, last: march8, calendar: calendar))
        let window = TimeRange.custom.interval(now: march8, earliest: nil, calendar: calendar, custom: period)
        #expect(window.duration == 47 * 3600)
        let domain = "local.tokenlens.range-test." + UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: domain))
        defer { preferences.removePersistentDomain(forName: domain) }
        preferences.set(30, forKey: "customDays")
        #expect(CustomPeriod.load(from: preferences) == .recent(30))
        let local = CustomPeriod.dates(DayRange(first: march7, last: march8))
        local.save(to: preferences)
        #expect(CustomPeriod.load(from: preferences) == local)
        CustomPeriod.recent(14).save(to: preferences)
        #expect(CustomPeriod.load(from: preferences) == .recent(14))
    }

    @Test func comparisonRespectsVendorAndExclusiveEndsEvenForOverlappingPeriods() {
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        let helper = UsageTests()
        var events = [helper.event(at: start), helper.event(vendor: .anthropic, at: start),
                      helper.event(at: start.addingTimeInterval(10)), helper.event(at: start.addingTimeInterval(20))]
        let x = DateInterval(start: start, duration: 20)
        let y = DateInterval(start: start.addingTimeInterval(10), duration: 10)
        let rule = PriceRule(pattern: events[0].model, vendor: .openai, input: 10_000, output: 0, cacheRead: 0)
        let book = PriceBook(rules: [rule], usdToCny: 1, display: .usd)
        events[2].model = "unpriced"
        let result = PeriodComparison.build(events: events, vendor: .openai, first: x, second: y, book: book)
        #expect(result.first.totals.requests == 2 && result.first.totals.cost == 1 && result.first.totals.unpriced == 1)
        #expect(result.second.totals.amount.entirelyUnpriced && result.second.totals.requests == 1)
        #expect(result.first.projects.values.reduce(0, +) == result.first.totals.total)
        #expect(result.second.models.values.reduce(0, +) == result.second.totals.total)
    }
}
