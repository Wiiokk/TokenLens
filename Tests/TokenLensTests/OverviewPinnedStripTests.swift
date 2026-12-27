import SwiftUI
import Testing
@testable import TokenLens

/// Opt in to native screenshots using a synthetic ledger. Never activates the user’s window.
struct OverviewPinnedStripTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LENS_OVERVIEW_QA"] != nil))
    @MainActor func scrollPinnedStripInBothAppearances() async throws {
        let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["LENS_OVERVIEW_QA"]))
        let composited = ProcessInfo.processInfo.environment["LENS_OVERVIEW_COMPOSITE"] == "1"
        _ = NSApplication.shared
        let suite = "tokenlens.tests.strip." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: prefs)
        let store = UsageStore(settings: settings, demo: true)
        let deadline = Date.now.addingTimeInterval(10)
        while !store.hasLoaded, Date.now < deadline { try await Task.sleep(for: .milliseconds(30)) }
        try #require(store.hasLoaded && store.eventCount > 0)
        defer { if store.boost.enabled { store.boost.toggle(in: store) } }

        func scrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView, scroll.bounds.width > 700 { return scroll }
            for child in view.subviews {
                if let scroll = scrollView(in: child) { return scroll }
            }
            return nil
        }

        let size = CGSize(width: 920, height: 520)
        for boost in [false, true] {
            if store.boost.enabled != boost { store.boost.toggle(in: store) }
            for scheme in [ColorScheme.light, .dark] {
                let name = "strip-\(boost ? "boost" : "normal")-\(scheme == .light ? "light" : "dark")"
                let root = OverviewPage(page: .constant(.overview), showWeeklyReport: .constant(false)) { _ in }
                    .frame(width: size.width, height: size.height)
                    .background(WindowBackdrop(boosted: boost))
                    .background(Color(nsColor: .windowBackgroundColor))
                    .environment(settings).environment(store)
                    .environment(\.motionDisabled, true).environment(\.colorScheme, scheme)
                let host = NSHostingController(rootView: root)
                let origin = composited ? NSPoint(x: 80, y: 80) : NSPoint(x: -16000, y: -16000)
                let panel = NSPanel(contentRect: CGRect(origin: origin, size: size),
                                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                panel.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                panel.contentViewController = host
                panel.setContentSize(size)
                panel.orderBack(nil)
                defer { panel.orderOut(nil) }
                try await Task.sleep(for: .milliseconds(320))
                host.view.layoutSubtreeIfNeeded()
                let scroll = try #require(scrollView(in: host.view))
                for offset in [0, 195, 465] {
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    try await Task.sleep(for: .milliseconds(170))
                    host.view.layoutSubtreeIfNeeded()
                    #expect(abs(scroll.documentVisibleRect.minY - CGFloat(offset)) < 2)
                    let target = directory.appendingPathComponent("\(name)-\(offset).png")
                    if composited {
                        // Only the test-owned, non-activating demo window. cacheDisplay omits
                        // WindowServer's Liquid Glass layers and cannot verify occlusion.
                        let capture = Process()
                        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                        capture.arguments = ["-x", "-o", "-l", String(panel.windowNumber), target.path]
                        try capture.run()
                        capture.waitUntilExit()
                        try #require(capture.terminationStatus == 0)
                    } else {
                        let image = try #require(host.view.bitmapImageRepForCachingDisplay(in: host.view.bounds))
                        host.view.cacheDisplay(in: host.view.bounds, to: image)
                        let data = try #require(image.representation(using: .png, properties: [:]))
                        try data.write(to: target)
                    }
                }
            }
        }
    }
}
