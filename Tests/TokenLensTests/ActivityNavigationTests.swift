import Testing
@testable import TokenLens

struct ActivityNavigationTests {
    @Test func halfHourNavigationKeepsTheSlotAndStopsAtRowBoundaries() {
        let grid = ActivityGrid.hours
        #expect(grid.move(from: 47, dx: 1, dy: 0, count: 336) == 47)
        #expect(grid.move(from: 48, dx: -1, dy: 0, count: 336) == 48)
        #expect(grid.move(from: 47, dx: 0, dy: 1, count: 336) == 95)
        #expect(grid.move(from: 335, dx: 0, dy: 1, count: 336) == 335)
    }

    @Test func calendarNavigationStopsAtTheLastRecordedDayOfAPartialWeek() {
        let grid = ActivityGrid.calendar
        #expect(grid.move(from: 1, dx: 1, dy: 0, count: 10) == 8)
        #expect(grid.move(from: 3, dx: 1, dy: 0, count: 10) == 3)
        #expect(grid.move(from: 6, dx: 0, dy: 1, count: 10) == 6)
        #expect(grid.move(from: 7, dx: 0, dy: -1, count: 10) == 7)
        #expect(grid.move(from: 9, dx: 0, dy: 1, count: 10) == 9)
        #expect(grid.move(from: 0, dx: 0, dy: 1, count: 0) == 0)
    }
}
