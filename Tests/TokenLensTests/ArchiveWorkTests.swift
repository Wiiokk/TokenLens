import Foundation
import Testing
@testable import TokenLens

struct ArchiveWorkTests {
    @Test func emptyArchiveDoesNotClaimACompletionTime() {
        var progress = ArchiveWork(total: 0)
        let advanced = progress.advance()
        #expect(!advanced)
        #expect(progress.fraction == nil)
        #expect(progress.remaining == nil)
    }

    @Test func throttledUpdatesCountEveryItemAndAlwaysPublishCompletion() {
        let start = SuspendingClock.now
        var progress = ArchiveWork(total: 4, at: start)
        let first = progress.advance(at: start.advanced(by: .milliseconds(100)))
        #expect(!first)
        #expect(progress.remaining == nil)
        let second = progress.advance(at: start.advanced(by: .seconds(2)))
        #expect(second)
        #expect(progress.fraction == 0.5)
        #expect(progress.remaining == 2)
        _ = progress.advance(at: start.advanced(by: .milliseconds(2050)))
        let last = progress.advance(at: start.advanced(by: .milliseconds(2100)))
        #expect(last)
        #expect(progress.fraction == 1)
        #expect(progress.remaining == nil)
    }
}
