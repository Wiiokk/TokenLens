import Foundation
import Testing
@testable import TokenLens

struct DeepSeekCalendarTests {
    @Test func beijingHolidaysIn2027AndAdjacentPeakHours() throws {
        let iso = ISO8601DateFormatter()
        let book = PriceBook(rules: Pricing.defaults, usdToCny: 7, display: .cny)
        func flashFee(on localDate: String) throws -> Double? {
            let date = try #require(iso.date(from: localDate + "+08:00"))
            let event = UsageEvent(date: date, sessionId: "day", project: "", model: "deepseek-flash",
                                   vendor: .deepseek, client: .harness, input: 1_000_000, output: 0,
                                   write5m: 0, write1h: 0, cacheRead: 0, fast: false)
            return book.cost(event)
        }
        for day in ["01-01", "02-05", "02-12", "04-05", "05-05", "06-09", "09-15", "10-07"] {
            #expect(try flashFee(on: "2027-" + day + "T10:00:00") == 1)
        }
        #expect(try flashFee(on: "2027-01-04T10:00:00") == 2)
        #expect(try flashFee(on: "2027-10-08T14:00:00") == 2)
        #expect(try flashFee(on: "2027-10-08T12:00:00") == 1)
        #expect(try flashFee(on: "2027-10-09T10:00:00") == 1)
    }
}
