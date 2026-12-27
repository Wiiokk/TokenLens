import AppKit
import Testing
@testable import TokenLens

struct HUDStatusRingTests {
    @Test @MainActor func ringCacheDistinguishesZeroUnknownAndBalance() throws {
        let unknown = try #require(MenuBarController.quotaIcon(remaining: nil))
        let amount = try #require(MenuBarController.quotaIcon(remaining: nil, balance: true))
        let empty = try #require(MenuBarController.quotaIcon(remaining: 0))
        let partial = try #require(MenuBarController.quotaIcon(remaining: 19.1))
        #expect(unknown !== amount && empty !== unknown && empty !== amount)
        #expect(MenuBarController.quotaIcon(remaining: .nan) === unknown)
        #expect(MenuBarController.quotaIcon(remaining: 19.9) === partial)
        #expect(MenuBarController.quotaIcon(remaining: 20) !== partial)
        #expect(MenuBarController.quotaIcon(remaining: 101) === MenuBarController.quotaIcon(remaining: 100))
        #expect(partial.isTemplate && partial.size == NSSize(width: 17, height: 17))
    }
}
