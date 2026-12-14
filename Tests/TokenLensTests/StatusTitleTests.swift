import AppKit
import Testing
@testable import TokenLens

struct StatusTitleTests {
    @Test @MainActor func rapidUpdatesKeepNativeTitleIconAndHitTarget() {
        _ = NSApplication.shared
        let button = NSStatusBarButton(frame: NSRect(x: 0, y: 0, width: 130, height: 24))
        let nativeSubviews = button.subviews
        for title in [" 18K", " 888K", " 8K", " 8K", ""] {
            MenuBarController.updateButton(button, title: title, waiting: false)
            #expect(button.title == title && button.attributedTitle.string == title)
            #expect(button.subviews == nativeSubviews)
        }
        let usageIcon = button.image
        MenuBarController.updateButton(button, title: " 等你确认", waiting: true)
        let waitingIcon = button.image
        #expect(waitingIcon != nil && usageIcon != nil && waitingIcon !== usageIcon)
        #expect(waitingIcon?.accessibilityDescription == "会话等你确认" && button.title == " 等你确认")
        MenuBarController.updateButton(button, title: " 等待确认 · 2", waiting: true)
        #expect(button.image === waitingIcon)
        MenuBarController.updateButton(button, title: "", waiting: false)
        #expect(button.image === usageIcon && button.title.isEmpty)
        #expect(button.subviews == nativeSubviews && button.hitTest(NSPoint(x: 65, y: 12)) === button)
    }
}
