import AppKit
import SwiftUI
import Testing
@testable import TokenLens

struct MenuBarPanelTests {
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

    /// Switching to a long list must never move the tabs or grow a status popover past a small screen.
    @Test @MainActor func sectionsShareACompactViewport() throws {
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

        for scheme in [ColorScheme.light, .dark] {
            var sizes: [CGSize] = []
            for section in MenuPanelSection.allCases {
                let content = MenuBarPanel(section: section)
                    .environment(settings).environment(store)
                    .environment(\.colorScheme, scheme)
                    .environment(\.motionDisabled, true)
                let host = NSHostingController(rootView: content)
                let size = host.sizeThatFits(in: CGSize(width: 400, height: 600))
                #expect(size.width > 300 && size.width < 380)
                #expect(size.height > 200 && size.height < 440)
                sizes.append(size)
            }
            #expect(sizes.dropFirst().allSatisfy { $0 == sizes.first })
        }
    }
}
