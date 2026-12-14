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

    @Test func switchingReusesVisitedNativeContentAndOnlyExposesTheSelectedPage() throws {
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
            let exposed = fields(in: root)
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
        #expect(dashboard.window == nil)
        route.selection = .trends
        let trends = try current(.trends)
        #expect(requests.window == nil)
        route.reduced = true
        route.selection = .overview
        let restored = try current(.overview)
        #expect(trends.window == nil)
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
