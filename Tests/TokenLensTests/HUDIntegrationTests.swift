import Foundation
import Testing
@testable import TokenLens

struct HUDIntegrationTests {
    @Test func islandUsesActualCameraLocationAndStaysOnDisplay() {
        let screen = CGRect(x: -1728, y: 80, width: 1728, height: 1117)
        let notch = CGRect(x: -961, y: 1159, width: 210, height: 38)
        let closed = HUDPosition.island(screen: screen, notch: notch, options: .init(), expanded: false)
        let opened = HUDPosition.island(screen: screen, notch: notch, options: .init(), expanded: true)
        #expect(closed.contains(notch))
        #expect(closed.maxY == screen.maxY)
        #expect(opened.midX == notch.midX)
        #expect(opened.contains(closed))
        #expect(screen.contains(opened))
        #expect(HUDOutline(attached: true).path(in: closed).boundingRect == closed)
    }

    @Test func modernChromeKeepsOldDockPreferences() throws {
        var style = HUDOptions()
        style.show(.deepseek, false)
        style.warnBelow = 20
        let data = try JSONEncoder().encode(style)
        #expect(!String(decoding: data, as: UTF8.self).contains("appearance"))
        var restored = HUDOptions.decode(data)
        #expect(restored.chrome.glow == .spectrum)
        #expect(restored.providers == style.providers)
        restored.chrome.seconds = 0
        restored.chrome.surface = .solid
        restored.chrome.intensity = 499
        let again = HUDOptions.decode(try JSONEncoder().encode(restored))
        #expect(again.chrome.seconds == 3 && again.chrome.intensity == 100)
        #expect(again.chrome.surface == .solid && again.warnBelow == 20)
    }

    @Test func rollingWindowsSeparateAgentsAndNeverPriceMissingReceiptsAsFree() {
        let now = Date(timeIntervalSince1970: 1800000000)
        func row(_ age: TimeInterval, _ client: Client = .codex) -> UsageEvent {
            UsageEvent(date: now.addingTimeInterval(-age), sessionId: "one", project: "Test",
                       model: "demo", vendor: .openai, client: client, input: 3, output: 2, write5m: 0,
                       write1h: 0, cacheRead: 5, fast: false)
        }
        let rows = [row(86400 * 31), row(86400 * 7), row(86400), row(900), row(600, .chat),
                    row(4, .antigravity), row(0), row(-1)]
        let usage = HUDRecentSession.build(rows, costs: [.complete(10), .complete(3), .unknown,
                                                        .complete(1), .complete(5), .complete(6)], now: now)
        let stats = usage.stats[.chatgpt]
        #expect(stats?.recent.total == 10 && stats?.prior.total == 10)
        #expect(stats?.periods[.day]?.total.total == 20)
        #expect(stats?.periods[.day]?.total.unpriced == 1)
        #expect(stats?.periods[.day]?.total.cost == 1)
        #expect(stats?.periods[.month]?.total.cost == 4)
        #expect(stats?.periods[.week]?.total.requests == 3)
        #expect(stats?.periods[.week]?.bins.last?.requests == 2)
        #expect(usage.stats[.claude]?.recent.cost == 5)
        #expect(usage.stats[.antigravity]?.recent.cost == 6)
    }

    @Test func burnNeedsEvidenceInOneAccountAndResetWindow() {
        let now = Date(timeIntervalSince1970: 1800000000)
        let reset = now.addingTimeInterval(300)
        let item = PetStats.Allowance(id: "codex/weekly", pool: "Codex", label: "W", remaining: 96, reset: reset,
                                      observed: now, direct: true, stale: false, codex: true)
        func point(_ seconds: Double, _ used: Double, _ deadline: Date) -> QuotaReading {
            .init(source: "a", account: "account1", window: "weekly", minutes: 10080,
                  date: now.addingTimeInterval(seconds), used: used, reset: deadline, poolID: "codex", direct: true)
        }
        let readings = [point(-800, 90, now), point(-180, 2, reset), point(0, 4, reset)]
        let series = QuotaSeries(readings, interval: .init(start: now.addingTimeInterval(-900), end: now.addingTimeInterval(1)))
        #expect(HUDBurn.measure(series, reading: item, account: "account1")?.used == 2)
        #expect(HUDBurn.measure(series, reading: item, account: "account2") == nil)
        #expect(HUDBurn.measure(series, reading: item, account: nil) == nil)
        let coincident = QuotaSeries([point(-180, 99, now), point(-180, 2, reset), point(0, 4, reset)],
            interval: .init(start: now.addingTimeInterval(-900), end: now.addingTimeInterval(1)))
        let value = HUDBurn.measure(coincident, reading: item, account: "account1")
        #expect(value?.trace.count == 2 && value?.trace.first?.y == 0 && value?.trace.last?.y == 1)
    }
}

extension HUDIntegrationTests {
    @Test func optionalAccountDisplayNeverEntersTheQuotaJournal() throws {
        let script = #"""
        read -r line
        echo '{"id":0,"result":{}}'
        read -r line
        read -r line
        echo '{"id":1,"result":{"accountId":"fixture","rateLimitsByLimitId":{}}}'
        read -r line
        case "$line" in *account/read*|*account\\/read*) echo '{"id":2,"result":{"account":{"accountId":"fixture","email":"hello@example.test"}}}' ;; esac
        """#
        for same in [true, false] {
            let source = same ? script : script.replacingOccurrences(of: "fixture\",\"email", with: "switched\",\"email")
            var address: String?
            let response = try CodexAccountLimits.request(binary: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", source], root: "/tmp", timeout: 1, onEmail: { address = $0 })
            #expect(address == (same ? "hello@example.test" : nil))
            let model = try CodexAccountLimits.decode(response, root: "/tmp", at: .now)
            let saved = try JSONEncoder().encode(model)
            #expect(!String(decoding: saved, as: UTF8.self).contains("@"))
        }
    }
}

import SwiftUI

extension HUDIntegrationTests {
    @Test @MainActor func menuOpensOnlyTheChosenSourceAndHidingRemovesThePanel() async throws {
        _ = NSApplication.shared
        let suite = "tokenlens.hud.tests." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: prefs)
        settings.hudEdge = HUDPosition.top.rawValue
        let store = UsageStore(settings: settings, demo: true)
        let controller = EdgeHUDController(store: store, motionDisabled: true) { _, _ in }
        defer { settings.hudEnabled = false }
        let deadline = Date().addingTimeInterval(10)
        while !store.hasLoaded, Date.now < deadline { try await Task.sleep(for: .milliseconds(30)) }
        #expect(store.hasLoaded)
        #expect(controller.haloVisible)
        controller.showFromMenu()
        #expect(!controller.haloVisible)
        #expect(controller.hover == settings.homeProvider)
        for source in HomeProvider.allCases { controller.choose(source); #expect(controller.hover == source) }
        controller.choose(.chatgpt)
        let summary = await controller.sessionSummary()
        #expect(summary?.stats[.chatgpt] != nil)
        if let output = ProcessInfo.processInfo.environment["LENS_HUD_QA"] {
            let progress = HUDReadProgress()
            progress.beginFiles(count: 3, bytes: 8192, oldestLog: .now.addingTimeInterval(-172800), cached: false)
            progress.checked(bytes: 2048, modified: .now, client: .codex, project: "Orbit Notes")
            store.readMonitor.ledger = progress
            try await Task.sleep(for: .seconds(1))
            // The rail and expanded pane are separate windows. Export the
            // latter with its real crossing gap, not a stretched rail.
            let display = CGRect(x: 0, y: 0, width: 1200, height: 900)
            let edge = HUDPosition.top
            let rail = edge.frame(visible: display, notch: nil, expanded: false, options: controller.options)
            let open = edge.frame(visible: display, notch: nil, expanded: true, options: controller.options)
            let size = edge.flyout(in: open, beside: rail).size
            let content = EdgeHUD(controller: controller, store: store, detachedDetail: true)
                .frame(width: size.width, height: size.height)
                .environment(store).environment(settings).environment(\.motionDisabled, true)
            let data = try #require(MenuBarDiagnostics.capture(content, scheme: .light))
            try data.write(to: URL(fileURLWithPath: output))
        }
        controller.closePane()
        #expect(controller.hover == nil)
        #expect(controller.haloVisible)
        settings.hudEnabled = false
        try await Task.sleep(for: .milliseconds(30))
        controller.showFromMenu()
        #expect(controller.hover == nil)
        #expect(!controller.haloVisible)
    }
}

extension HUDIntegrationTests {
    @Test @MainActor func haloSurroundsTheWholeSurfaceAtBothDisplayScales() throws {
        for scale: CGFloat in [1, 2] {
            for attached in [false, true] {
                let spec = HUDHalo.Spec(size: CGSize(width: 240, height: 40), attached: attached,
                                        pill: !attached, scale: scale)
                let bitmap = NSBitmapImageRep(cgImage: try #require(HUDHalo.maskImage(spec)))
                let top = attached ? 0 : HUDHalo.extent
                func alpha(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
                    bitmap.colorAt(x: Int(x * scale), y: Int(y * scale))?.alphaComponent ?? 0
                }
                let margin = attached ? HUDHalo.shoulderExtent : HUDHalo.extent
                let left = margin + (attached ? 9 : 0)
                let width = 240 + margin * 2
                #expect(bitmap.pixelsWide == Int(width * scale))
                if attached {
                    for sign: CGFloat in [-1, 1] {
                        func wing(_ dx: CGFloat, _ y: CGFloat) -> CGFloat {
                            alpha(width / 2 + sign * (120 + dx), y)
                        }
                        #expect(wing(17, 2) > 0.35)
                        #expect(wing(17, 2) > wing(32, 2) && wing(32, 2) > wing(46, 2))
                        #expect(wing(32, 2) > 0.1 && wing(54, 2) < 0.02)
                        #expect(wing(22, 2) > wing(22, 10) && wing(22, 18) == 0)
                    }
                }
                #expect(alpha(left - 2, top + 20) > 0.5)
                #expect(alpha(width - left + 2, top + 20) > 0.5)
                for x: CGFloat in [margin + 30, margin + 80, margin + 120, margin + 160, margin + 210] {
                    #expect(alpha(x, top + 42) > 0.5)
                    #expect(alpha(x, top + 42) > alpha(x, top + 51))
                    #expect(alpha(x, top + 20) == 0)
                    #expect(alpha(x, top + 59) < 0.01)
                }
            }
        }
    }

    @Test func progressUsesWorkOrPreviousTimingWithoutPretendingToFinish() {
        let measured = LensLoadEstimate(fraction: 0.25, elapsed: 3, remaining: nil, typical: 5)
        #expect(measured.remaining == 9)
        #expect(!measured.projected)
        let first = LensLoadEstimate(fraction: nil, elapsed: 8, remaining: nil, typical: nil)
        #expect(first.fraction == nil && first.remaining == nil)
        let predicted = LensLoadEstimate(fraction: nil, elapsed: 2, remaining: nil, typical: 4)
        #expect(predicted.projected && predicted.fraction == 0.5)
        let overrun = LensLoadEstimate(fraction: nil, elapsed: 6, remaining: nil, typical: 4)
        #expect(overrun.fraction == nil && overrun.remaining == nil)
    }
}
