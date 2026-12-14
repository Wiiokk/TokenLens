import SwiftUI
import Testing
@testable import TokenLens

@MainActor
struct FrequentPageHostTests {
    @Observable final class Route {
        var selection = Page.overview
        var reduced = false
    }

    private struct Marker: NSViewRepresentable {
        let page: Page
        @Environment(\.motionDisabled) var reduced

        func makeNSView(context: Context) -> NSTextField {
            let field = NSTextField(string: "initial")
            field.identifier = .init(page.rawValue)
            return field
        }

        func updateNSView(_ field: NSTextField, context: Context) {
            field.toolTip = reduced ? "quiet" : "motion"
        }
    }

    private struct Switcher: View {
        let route: Route
        var body: some View {
            FrequentPageHost(page: route.selection) { Marker(page: route.selection) }
                .environment(\.motionDisabled, route.reduced)
        }
    }

    @Test func liveDetailsRoundTripAndCloseKeepTheSameVisibleRequestTable() throws {
        _ = NSApplication.shared
        let name = "local.tokenlens.tests.requests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        let position = RequestTable.ScrollPosition()
        let row = UsageStore.feedItem(UsageTests().event(), index: 0, cost: .unknown, saved: 0)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 760, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        host.sizingOptions = []
        window.contentView = host

        func routeTo(_ page: Page, inspector: Bool) throws -> RequestTable.RowsView? {
            let surface = HSplitView {
                FrequentPageHost(page: page) {
                    if page == .requests {
                        RequestTable(rows: [row], selection: .constant(row.id),
                                     sortOrder: .constant(RequestLogQuery.newestOrder),
                                     scrollPosition: position, liveScope: nil, activate: { _ in }, fileForSession: { _ in nil })
                    } else { Marker(page: page) }
                }
                .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                if inspector { Text("请求详情").frame(width: 290) }
            }
            host.rootView = AnyView(surface.environment(settings))
            RunLoop.main.run(until: .now.addingTimeInterval(0.035))
            host.layoutSubtreeIfNeeded()
            func tables(in view: NSView) -> [RequestTable.RowsView] {
                if let table = view as? RequestTable.RowsView { return [table] }
                return view.subviews.flatMap(tables)
            }
            let visible = tables(in: host).filter { !$0.isHiddenOrHasHiddenAncestor }
            #expect(visible.count == (page == .requests ? 1 : 0))
            return visible.first
        }

        _ = try routeTo(.overview, inspector: false)
        let table = try #require(try routeTo(.requests, inspector: true))
        for _ in 0..<3 {
            _ = try routeTo(.overview, inspector: false)
            for opened in [true, false] {
                let returned = try #require(try routeTo(.requests, inspector: opened))
                #expect(returned === table && returned.window === window)
                #expect(returned.numberOfRows == 1 && returned.selectedRow == 0)
                #expect(!returned.visibleRect.isEmpty)
            }
        }
    }

    @Test func aWindowSizedIntermediateFrameStillLaysOutThePageInsideItsDocumentPane() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 620),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.toolbarStyle = .unified
        window.toolbar = NSToolbar(identifier: "DocumentFrame")
        let content = try #require(window.contentView)
        let split = NSSplitView(frame: content.bounds)
        split.isVertical = true
        content.addSubview(split)
        split.addArrangedSubview(NSView())
        let pane = NSView()
        split.addArrangedSubview(pane)
        let viewport = FrequentPageHost<Color>.Viewport()
        pane.addSubview(viewport)
        for sidebarWidth: CGFloat in [183, 229] {
            split.setPosition(sidebarWidth, ofDividerAt: 0)
            window.layoutIfNeeded()
            viewport.frame = pane.convert(content.bounds, from: content)
            viewport.show(.requests, root: AnyView(Color.red))
            let clipped = try #require(viewport.subviews.first)
            let page = try #require(clipped.subviews.first)
            let expected = window.contentLayoutRect.intersection(pane.convert(pane.bounds, to: nil))
            #expect(!expected.isEmpty && expected.width < content.bounds.width)
            #expect(clipped.clipsToBounds && clipped.layer?.masksToBounds == true)
            #expect(page.convert(page.bounds, to: nil) == expected)
            let settled = pane.convert(expected, from: nil)
            for entranceOffset: CGFloat in [26, 12, 0] {
                viewport.frame = settled.offsetBy(dx: entranceOffset, dy: 0)
                viewport.show(.requests, root: AnyView(Color.red))
                #expect(page.bounds.size == expected.size)
                #expect(page.convert(page.bounds, to: nil) == expected.offsetBy(dx: entranceOffset, dy: 0))
            }
        }
    }

    @Test func switchingReusesVisitedNativeContentAndOnlyExposesTheSelectedPage() async throws {
        _ = NSApplication.shared
        let route = Route()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 640, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let root = NSHostingView(rootView: Switcher(route: route))
        root.sizingOptions = []
        window.contentView = root

        func current(_ page: Page) throws -> NSTextField {
            RunLoop.main.run(until: .now.addingTimeInterval(0.035))
            root.layoutSubtreeIfNeeded()
            func fields(in view: NSView) -> [NSTextField] {
                if let text = view as? NSTextField { return [text] }
                return view.subviews.flatMap(fields)
            }
            let exposed = fields(in: root).filter { !$0.isHiddenOrHasHiddenAncestor }
            #expect(exposed.count == 1)
            return try #require(exposed.first { $0.identifier?.rawValue == page.rawValue })
        }

        let dashboard = try current(.overview)
        dashboard.stringValue = "remember selection"
        #expect(window.makeFirstResponder(dashboard))
        PageNavigation.endPageEditing(in: window)
        #expect(window.firstResponder !== dashboard && dashboard.currentEditor() == nil)
        route.selection = .requests
        let requests = try current(.requests)
        #expect(dashboard.isHiddenOrHasHiddenAncestor || dashboard.window == nil)
        route.selection = .trends
        let trends = try current(.trends)
        #expect(requests.window === window && requests.isHiddenOrHasHiddenAncestor)
        route.reduced = true
        route.selection = .overview
        let restored = try current(.overview)
        #expect(trends.isHiddenOrHasHiddenAncestor || trends.window == nil)
        try await Task.sleep(for: .milliseconds(1150))
        #expect(trends.window == nil)
        #expect(requests.isHiddenOrHasHiddenAncestor && requests.window === window)
        #expect(restored === dashboard)
        #expect(restored.stringValue == "remember selection")
        #expect(restored.toolTip == "quiet")
    }
}

@MainActor
struct PageNavigationTests {
    @Test func aBurstUpdatesSelectionImmediatelyAndOnlyCommitsTheFinalPage() async throws {
        let name = "local.tokenlens.tests.page-burst." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let navigation = PageNavigation(defaults: defaults)
        navigation.select(.requests, at: 100)
        #expect(navigation.displayed == .requests && navigation.visit.animated)
        navigation.select(.trends, at: 100.065)
        #expect(navigation.selected == .trends && navigation.displayed == .requests)
        #expect(!navigation.visit.animated)
        navigation.select(.overview, at: 100.13)
        #expect(navigation.selected == .overview && navigation.displayed == .requests)
        try await Task.sleep(for: .milliseconds(150))
        #expect(navigation.displayed == .overview && !navigation.visit.animated)
        #expect(PageNavigation(defaults: defaults).displayed == .overview)

        navigation.select(.trends, at: 101)
        #expect(navigation.displayed == .trends && navigation.visit.animated)
        navigation.select(.requests, at: 101.065)
        navigation.select(.trends, at: 101.13)
        try await Task.sleep(for: .milliseconds(150))
        #expect(navigation.displayed == .trends)
        navigation.select(.requests, at: 101.2)
        navigation.select(.sessions, at: 101.25)
        #expect(navigation.displayed == .sessions)
        try await Task.sleep(for: .milliseconds(150))
        #expect(navigation.displayed == .sessions && navigation.selected == .sessions)
    }
}
