import AppKit
import Testing
@testable import TokenLens

struct HUDScreenActivityTests {
    @Test @MainActor func wakeDoesNotResumeUnderAnotherPause() {
        var state = HUDScreenActivity()
        func paused(_ name: Notification.Name) -> Bool { state.suspended(after: name) }
        #expect(paused(HUDScreenActivity.locked))
        #expect(paused(NSWorkspace.screensDidSleepNotification))
        #expect(paused(NSWorkspace.willSleepNotification))
        #expect(paused(NSWorkspace.sessionDidResignActiveNotification))
        #expect(paused(NSWorkspace.didWakeNotification))
        #expect(paused(NSWorkspace.screensDidWakeNotification))
        #expect(paused(NSWorkspace.sessionDidBecomeActiveNotification))
        #expect(!paused(HUDScreenActivity.unlocked))
        #expect(!paused(NSWorkspace.screensDidWakeNotification))
    }
}
