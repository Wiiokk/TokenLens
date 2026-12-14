import SwiftUI
import Testing
@testable import TokenLens

@MainActor private final class RangeToolbarFixture: NSObject, NSToolbarDelegate {
    let host: NSView
    init(host: NSView) { self.host = host }
    let id = NSToolbarItem.Identifier("RangeFixture")
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [id] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [id] }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.view = host
        return item
    }
}

struct NativeRangeTests {
    @MainActor @Test func firstLayoutAndEveryActionKeepTheSameToolbarSize() throws {
        _ = NSApplication.shared
        let suite = "local.tokenlens.range-sizing." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: prefs)
        let store = UsageStore(settings: settings, demo: true)
        func findControl(_ view: NSView) -> NativeRangeSegments? {
            if let control = view as? NativeRangeSegments { return control }
            return view.subviews.lazy.compactMap(findControl).first
        }

        for appearance: NSAppearance.Name in [.aqua, .darkAqua] {
            for compact in [true, false] {
                store.select(.month)
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: compact ? 960 : 1260, height: 620),
                                      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.toolbarStyle = .unified
                let host = NSHostingView(rootView: RangePicker(compact: compact).environment(settings).environment(store))
                let first = host.fittingSize
                let expectedWidth: ClosedRange<CGFloat> = compact ? 310...330 : 340...360
                #expect(expectedWidth.contains(first.width))
                host.setFrameSize(first)
                let fixture = RangeToolbarFixture(host: host)
                let bar = NSToolbar(identifier: "RangeSizing")
                bar.delegate = fixture
                bar.centeredItemIdentifiers = [fixture.id]
                window.toolbar = bar
                window.layoutIfNeeded()
                host.layoutSubtreeIfNeeded()
                let control = try #require(findControl(host))
                let cell = try #require(control.cell as? NSSegmentedCell)
                let items = try #require(cell.accessibilityChildren() as? [NSAccessibilityProtocol])
                #expect(host.fittingSize == first)
                #expect(control.controlSize == (compact ? .regular : .large))
                for index in [0, 3, 2, 1, 4] {
                    _ = items[index].accessibilityPerformPress()
                    host.layoutSubtreeIfNeeded()
                    window.layoutIfNeeded()
                    #expect(store.range == TimeRange.allCases[index])
                    #expect(host.fittingSize == first)
                    #expect(control.controlSize == (compact ? .regular : .large))
                }
            }
        }
    }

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
