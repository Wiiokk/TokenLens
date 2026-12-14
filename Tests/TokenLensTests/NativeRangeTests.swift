import AppKit
import Testing
@testable import TokenLens

struct NativeRangeTests {
    @MainActor @Test func mapsNativeSegmentsAndRepeatedCustomPressesWithoutCommitting() throws {
        _ = NSApplication.shared
        let control = NativeRangeSegments.make()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 450, height: 80),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView?.addSubview(control)
        var actions: [TimeRange] = []
        let collect = { (range: TimeRange) in actions.append(range) }
        control.apply(.week, compact: true, activate: collect)
        control.sizeToFit()
        #expect(control.segmentCount == TimeRange.allCases.count)
        #expect(control.borderShape == .capsule)
        #if compiler(>=6.4)
        if #available(macOS 27, *) { #expect(control.role == .tabs) }
        #endif
        let compactSize = control.intrinsicContentSize
        control.apply(.week, compact: false, activate: collect)
        #expect(control.intrinsicContentSize.width > compactSize.width)
        let cell = try #require(control.cell as? NSSegmentedCell)
        let segments = try #require(cell.accessibilityChildren())
        let custom = try #require(segments.last as? NSAccessibilityProtocol)
        _ = custom.accessibilityPerformPress()
        #expect(actions == [.custom])
        #expect(TimeRange.allCases[control.selectedSegment] == .week)
        control.apply(.custom, compact: false, activate: collect)
        _ = custom.accessibilityPerformPress()
        _ = custom.accessibilityPerformPress()
        #expect(actions == [.custom, .custom, .custom])
        #expect(TimeRange.allCases[control.selectedSegment] == .custom)
        for (index, range) in TimeRange.allCases.enumerated() {
            #expect(control.label(forSegment: index) == range.label)
            #expect(control.toolTip(forSegment: index)?.isEmpty == false)
        }
    }

    @MainActor @Test func arrowKeysStopAtTheEdgesAndSpaceCanReopenCustom() throws {
        _ = NSApplication.shared
        let control = NativeRangeSegments.make()
        var actions: [TimeRange] = []
        control.apply(.all, compact: true) { actions.append($0) }
        func key(_ code: UInt16, _ characters: String) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                       timestamp: 0, windowNumber: 0, context: nil,
                                                       characters: characters, charactersIgnoringModifiers: characters,
                                                       isARepeat: false, keyCode: code))
            control.keyDown(with: event)
        }
        try key(124, "\u{f703}")
        try key(124, "\u{f703}")
        #expect(actions.isEmpty)
        try key(49, " ")
        #expect(actions == [.custom])
        try key(123, "\u{f702}")
        #expect(actions == [.custom, .all])
    }
}
