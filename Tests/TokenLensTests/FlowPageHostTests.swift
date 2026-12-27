import SwiftUI
import Testing
@testable import TokenLens

@MainActor
struct FlowPageHostTests {
    // Exercise a real scroll view. Unit tests on FlowGraph alone cannot catch
    // a layout loop when the filter strip is inserted above the result rows.
    @Test(.timeLimit(.minutes(1)))
    func pinningCacheReadsAndChangingProjectsReturnsToTheRunLoop() async throws {
        _ = NSApplication.shared
        let suite = "local.tokenlens.tests.flow." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults, deepSeekKeyExists: { false })
        let store = UsageStore(settings: settings, demo: true)
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        // The demo ledger is marked loaded before the first snapshot is published.
        while store.flowsGeneration < 0 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
            await store.prepareAnalysis(for: .flow)
        }
        try #require(store.flowsGeneration >= 0)
        let graph = store.exploration.tokenFlow
        let cache = try #require(graph.nodes.first { $0.category == .cacheRead })
        let project = try #require(graph.nodes.first { $0.column == 0 })
        let window = NSPanel(contentRect: .init(x: 0, y: 0, width: 1224, height: 860),
                             styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        let view = FlowPage().environment(store).environment(settings).defaultAppStorage(defaults)
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        window.contentView = host
        defer { window.orderOut(nil); window.contentView = nil }
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(230))
        for choice in [cache.filter, nil, project.filter, cache.filter, nil] {
            store.flowSelection = choice
            try await Task.sleep(for: .milliseconds(135))
            host.layoutSubtreeIfNeeded()
            #expect(store.flowSelection == choice)
            #expect(!host.visibleRect.isEmpty)
            #expect(host.bounds.size == window.contentLayoutRect.size)
        }
    }
}
