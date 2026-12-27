import SwiftUI
import Testing
@testable import TokenLens

struct GlassSegmentsTests {
    @Test func mountedSegmentsExposeSelectionAcceptKeysAndKeepTheirFittingHeight() async throws {
        // The simulated accessibility press starts AppKit's event pump. On
        // macOS it can stop the Swift Testing runner between unrelated tests.
        try await #require(processExitsWith: .success) {
            try await Self.checkSegments()
        }
    }

    @MainActor private static func checkSegments() throws {
        _ = NSApplication.shared
        let options: [String?] = [nil, "Codex", "Claude"]
        var received: String? = "Codex"
        let selection = Binding { received } set: { received = $0 }
        let symbol = try #require(NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: nil))
        let choices = GlassSegments("筛选工具", selection: selection, values: options, image: { _ in symbol }) { $0 ?? "全部" }
        let suite = "lens.segments." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults, deepSeekKeyExists: { false })
        let store = UsageStore(settings: settings, demo: true)
        store.boost.toggle(in: store)
        let host = NSHostingView(rootView: choices.environment(store).frame(width: 250))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 60),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func locate(_ view: NSView) -> GlassSegmentControl? {
            if let control = view as? GlassSegmentControl { return control }
            return view.subviews.lazy.compactMap(locate).first
        }
        let control = try #require(locate(host))
        let height = control.frame.height
        try #require(control.frame.width == 248 && height > 16)
        try #require(control.segmentCount == options.count && control.selectedSegment == 1)
        try #require(control.accessibilityLabel() == "筛选工具")
        try #require(control.label(forSegment: 0) == "全部" && control.image(forSegment: 0) === symbol)
        try #require(control.borderShape == .capsule)
        // Boost may highlight its readouts, never the time or provider selectors.
        try #require(store.boost.enabled && control.selectedSegmentBezelColor == nil)
        #if compiler(>=6.4)
        if #available(macOS 27, *) { try #require(control.role == .tabs) }
        #endif
        func key(_ code: UInt16, _ characters: String) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                      timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                      characters: characters, charactersIgnoringModifiers: characters,
                                                      isARepeat: false, keyCode: code))
            control.keyDown(with: event)
        }
        try key(124, "\u{f703}")
        try #require(received == "Claude")
        try key(124, "\u{f703}")
        try #require(control.selectedSegment == 2)
        try key(123, "\u{f702}")
        try #require(received == "Codex")
        let cell = try #require(control.cell as? NSSegmentedCell)
        let first = try #require(cell.accessibilityChildren()?.first as? NSAccessibilityProtocol)
        _ = first.accessibilityPerformPress()
        try #require(received == nil)
        try #require(control.frame.height == height)
    }
}
