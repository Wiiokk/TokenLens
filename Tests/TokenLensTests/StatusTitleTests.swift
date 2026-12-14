import AppKit
import Testing
@testable import TokenLens

struct StatusTitleTests {
    @Test @MainActor func coalescesUpdatesAndRestoresTheNativeStatusButton() async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 130, height: 24),
                              styleMask: .borderless, backing: .buffered, defer: false)
        let button = NSStatusBarButton(frame: window.contentView!.bounds)
        window.contentView = button
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        let roll = StatusTitleRoll()
        roll.show(" 18K", value: 18_000, on: button, animate: false)
        let originalChildren = button.subviews.count
        roll.show(" 888K", value: 888_000, on: button, animate: true)
        roll.show(" 8K", value: 8_000, on: button, animate: true)
        #expect(button.title == " 8K")
        #expect(button.subviews.count <= originalChildren + 1)
        #expect(button.hitTest(NSPoint(x: 65, y: 12)) === button)
        roll.show("", value: nil, on: button, animate: false)
        #expect(button.title.isEmpty && button.subviews.count == originalChildren)
        roll.show(" 9K", value: 9_000, on: button, animate: false)
        roll.show(" 10K", value: 10_000, on: button, animate: true)
        // The overlay first yields to AppKit for layout, then starts its own completion
        // delay. A busy main actor can defer either step when other suites run in parallel.
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while button.subviews.count != originalChildren && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(button.attributedTitle.string == " 10K" && button.subviews.count == originalChildren)
        let color = button.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        #expect(color != NSColor.clear)
    }
}
