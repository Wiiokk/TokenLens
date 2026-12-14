import AppKit
import SwiftUI
import Testing
@testable import TokenLens

@Suite(.serialized)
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
            _ = sessions.apply(AgentSignal(client: .codex, session: "fixture-\(index)",
                                           project: "Long synthetic project name \(index)", phase: .working,
                                           agents: 0, observed: now, since: now))
        }
        store.consent.apply(sessions)
        #expect(store.activeAgents.count > 30)
        #expect(store.scopedActiveAgents.count >= 30)
        #expect(!store.scopedActiveAgents.contains { $0.client == .claudeCode })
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
        #expect(children.compactMap { $0 as? MenuProviderControl }.count == HomeProvider.allCases.count)
        #expect(size.width == MenuBarPanel.width)
        let scroll = try #require(scrollViews.first)
        let document = try #require(scroll.documentView)
        #expect(document.bounds.height > scroll.contentView.bounds.height)
        #expect(scroll.contentView.bounds.height > 400)

        let bitmap = try #require(host.view.bitmapImageRepForCachingDisplay(in: host.view.bounds))
        host.view.cacheDisplay(in: host.view.bounds, to: bitmap)
        #expect(try #require(bitmap.colorAt(x: 2, y: 2)).alphaComponent < 0.01)
    }

    @Test @MainActor func providerIconsSwitchInPlaceAndPersistTheSameScopeAsSettings() async throws {
        _ = NSApplication.shared
        let suite = "tokenlens.tests.menu-provider." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let store = UsageStore(settings: settings, demo: true)
        var opened = 0
        let content = MenuBarPanel(onOpen: { opened += 1 }, onSettings: { opened += 1 }, onSession: { _ in opened += 1 })
            .environment(settings).environment(store).environment(\.motionDisabled, true)
        let host = NSHostingView(rootView: content)
        let panel = NSPanel(contentRect: NSRect(x: -16_000, y: -16_000, width: MenuBarPanel.width,
                                                height: MenuBarPanel.preferredHeight),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host

        func controls(in view: NSView) -> [MenuProviderControl] {
            if let value = view as? MenuProviderControl { return [value] }
            return view.subviews.flatMap(controls)
        }
        host.layoutSubtreeIfNeeded()
        let buttons = controls(in: host)
        #expect(buttons.map(\.provider) == HomeProvider.allCases)
        for button in buttons {
            let name = button.provider.label
            #expect(button.imagePosition == .imageOnly && button.image === ProviderMarks.image(for: button.provider))
            #expect(button.toolTip == name && button.accessibilityLabel() == name)
            #expect(button.accessibilityRole() == .radioButton)
            #expect(button.frame.width >= 24 && button.frame.height >= 24)
        }
        func isSelected(_ button: MenuProviderControl) -> Bool {
            (button.accessibilityValue() as? NSNumber)?.boolValue == true
        }
        #expect(buttons.filter(isSelected).map(\.provider) == [.chatgpt])

        // A closed dashboard receives no navigation callback. Its next launch should
        // still observe both the preference and the client/vendor-specific live scope.
        for provider in [HomeProvider.claude, .deepseek, .chatgpt, .antigravity] {
            let button = try #require(buttons.first { $0.provider == provider })
            _ = button.accessibilityPerformPress()
            try await Task.sleep(for: .milliseconds(15))
            #expect(settings.homeProvider == provider && store.scope == provider.scope)
            #expect(buttons.filter(isSelected).map(\.provider) == [provider])
            #expect(AppSettings(defaults: defaults).homeProvider == provider)
            #expect(host.fittingSize.width == MenuBarPanel.width && host.window === panel)
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while store.analysisGeneration == 0 || store.appliedRevision != store.revision {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.snapshot.client == .antigravity && store.snapshot.vendor == nil)
        settings.homeProvider = .claude
        try await Task.sleep(for: .milliseconds(20))
        #expect(buttons.filter(isSelected).map(\.provider) == [.claude])
        store.selectScope(.all)
        try await Task.sleep(for: .milliseconds(20))
        #expect(buttons.filter(isSelected).isEmpty)
        _ = buttons[1].accessibilityPerformPress()
        #expect(store.scope == .vendor(.anthropic))
        #expect(opened == 0)
    }

    @Test @MainActor func viewportLeavesRoomForTheMenuBarAndSystemPopoverEdge() {
        #expect(MenuBarPanel.height(on: 982) == MenuBarPanel.preferredHeight)
        #expect(MenuBarPanel.height(on: 390) == 358)
    }
}
