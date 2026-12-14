import SwiftUI
import Testing
@testable import TokenLens

struct GlassSegmentsTests {
    @MainActor @Test func mountedSegmentsExposeSelectionAcceptKeysAndKeepTheirFittingHeight() async throws {
        _ = NSApplication.shared
        let options: [String?] = [nil, "Codex", "Claude"]
        var received: String? = "Codex"
        let selection = Binding { received } set: { received = $0 }
        let symbol = try #require(NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: nil))
        let choices = GlassSegments("筛选工具", selection: selection, values: options, image: { _ in symbol }) { $0 ?? "全部" }
        let host = NSHostingView(rootView: choices.frame(width: 250))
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
        #expect(control.frame.width == 248 && height > 16)
        #expect(control.segmentCount == options.count && control.selectedSegment == 1)
        #expect(control.accessibilityLabel() == "筛选工具")
        #expect(control.label(forSegment: 0) == "全部" && control.image(forSegment: 0) === symbol)
        #expect(control.borderShape == .capsule)
        #if compiler(>=6.4)
        if #available(macOS 27, *) { #expect(control.role == .tabs) }
        #endif
        func key(_ code: UInt16, _ characters: String) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                      timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                      characters: characters, charactersIgnoringModifiers: characters,
                                                      isARepeat: false, keyCode: code))
            control.keyDown(with: event)
        }
        try key(124, "\u{f703}")
        #expect(received == "Claude")
        try key(124, "\u{f703}")
        #expect(control.selectedSegment == 2)
        try key(123, "\u{f702}")
        #expect(received == "Codex")
        let cell = try #require(control.cell as? NSSegmentedCell)
        let first = try #require(cell.accessibilityChildren()?.first as? NSAccessibilityProtocol)
        _ = first.accessibilityPerformPress()
        #expect(received == nil)
        #expect(control.frame.height == height)
    }
}
