import AppKit
import SwiftUI
import Testing
@testable import TokenLens

struct MenuBarPanelTests {
    @Test @MainActor func newInstallUsesGlassAndExistingMaterialChoiceSurvivesReload() throws {
        let name = "tokenlens.test.material." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.glassPanels)
        settings.glassPanels = false
        #expect(!AppSettings(defaults: defaults).glassPanels)
    }

    @Test @MainActor func reopenedPanelDropsExpiredLiveEntries() {
        let last = Date(timeIntervalSince1970: 1_800_000_000)
        let expiry = last.addingTimeInterval(120)
        let active = last.addingTimeInterval(119.9)
        let reopened = last.addingTimeInterval(180)
        #expect(StatusDot.refreshDates(last: last, presentedAt: active) == [active, expiry])
        #expect(StatusDot.refreshDates(last: last, presentedAt: expiry) == [expiry])
        #expect(StatusDot.refreshDates(last: last, presentedAt: reopened) == [reopened])
        #expect(!StatusDot.isLive(last, at: reopened))
    }

    @Test @MainActor func allSectionsShareOneTransparentScrollArea() throws {
        _ = NSApplication.shared
        let suite = "tokenlens.tests.menu." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let store = UsageStore(settings: settings, demo: true)

        let now = Date.now
        var sessions = ConsentLedger.demo(now: now)
        for index in 0..<30 {
            _ = sessions.apply(AgentSignal(client: .claudeCode, session: "fixture-\(index)",
                                           project: "Long synthetic project name \(index)", phase: .working,
                                           agents: 0, observed: now, since: now))
        }
        store.consent.apply(sessions)
        #expect(store.activeAgents.count > 30)
        #expect(store.reportedQuotas.first?.snapshot.windows.count == 2)

        let content = MenuBarPanel()
            .environment(settings).environment(store)
            .environment(\.motionDisabled, true)
        let host = NSHostingController(rootView: content)
        let size = host.sizeThatFits(in: CGSize(width: 400, height: 600))
        let panel = NSPanel(contentRect: CGRect(origin: CGPoint(x: -16_000, y: -16_000), size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentViewController = host
        panel.setContentSize(size)
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }
        RunLoop.main.run(until: .now.addingTimeInterval(0.1))
        host.view.layoutSubtreeIfNeeded()

        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(descendants)
        }
        let children = descendants(host.view)
        let scrollViews = children.compactMap { $0 as? NSScrollView }
        #expect(scrollViews.count == 1)
        #expect(!children.contains { $0 is NSSegmentedControl })
        let scroll = try #require(scrollViews.first)
        let document = try #require(scroll.documentView)
        #expect(document.bounds.height > scroll.contentView.bounds.height)
        #expect(scroll.contentView.bounds.height > 400)

        let bitmap = try #require(host.view.bitmapImageRepForCachingDisplay(in: host.view.bounds))
        host.view.cacheDisplay(in: host.view.bounds, to: bitmap)
        #expect(try #require(bitmap.colorAt(x: 2, y: 2)).alphaComponent < 0.01)
    }

    @Test @MainActor func viewportLeavesRoomForTheMenuBarAndSystemPopoverEdge() {
        #expect(MenuBarPanel.height(on: 982) == MenuBarPanel.preferredHeight)
        #expect(MenuBarPanel.height(on: 390) == 358)
    }
}
