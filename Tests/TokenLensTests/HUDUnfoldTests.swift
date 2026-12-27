import Foundation
import SwiftUI
import Testing
@testable import TokenLens

@Suite(.serialized) struct HUDUnfoldTests {
    @Test func interruptedPaneAndPillUseTheSameCompositedProgress() {
        let rail: CGFloat = 40, open: CGFloat = 536
        var worst: CGFloat = 0
        for i in 0...1024 {
            let value = CGFloat(i) / 1024
            let depth = rail + (open - rail) * HUDUnfold.Aperture.reach(value)
            let position = HUDUnfold.Aperture.phase(forReach: (depth - rail) / (open - rail))
            let pill = rail + (open - rail) * HUDUnfold.Aperture.reach(position) + HUDPillGeometry.gap
            worst = max(worst, abs(pill - depth - HUDPillGeometry.gap))
        }
        #expect(worst < 0.0001)
    }

    @Test func originalCameraTravelIsIndependentOfTheFloatingCapsule() {
        let screen = CGRect(x: -1512, y: 0, width: 1512, height: 982)
        let notch = CGRect(x: screen.midX - 110, y: screen.maxY - 38, width: 220, height: 38)
        func frame(_ options: HUDOptions, expanded: Bool = true, room: CGFloat = 982) -> CGRect {
            let space = CGRect(x: screen.minX, y: screen.maxY - room, width: screen.width, height: room)
            return HUDPosition.island(screen: space, notch: notch, options: options, expanded: expanded)
        }
        var options = HUDOptions()
        let rest = frame(options, expanded: false)
        #expect(rest.size == CGSize(width: 242, height: 40))
        #expect(frame(options).size == CGSize(width: 558, height: 668))
        #expect(frame(options, room: 528).height == 528)
        #expect(frame(options, room: 528).contains(rest))
        #expect(options.bodyHeight == 496)
        options.chrome.showSessions = false
        #expect(frame(options).height - rest.height == 568)
        options.compact = true
        #expect(frame(options).height - rest.height == 388)
        #expect(frame(options, expanded: false) == rest)
    }

    @Test func reversalKeepsTheCameraVelocityAndShade() {
        for opening in [false, true] {
            let first = HUDUnfold.Flight(origin: opening ? 0 : 1, opening: opening, start: 12, attached: true)
            let now = first.start + first.duration * 0.31
            let speed = first.velocity(at: now)
            let next = HUDUnfold.Flight(origin: first.position(at: now), opening: !opening, start: now,
                                        initialVelocity: speed, attached: true)
            #expect(abs(speed) > 1)
            #expect(abs(next.velocity(at: now + 0.0001) - speed) < 0.2)
            #expect(abs(next.position(at: now + next.duration) - first.origin) < 0.001)
            let currentFrame = HUDUnfold.Notch(amount: first.position(at: now))
            let nextFrame = HUDUnfold.Notch(amount: next.value(0))
            #expect(currentFrame.shade == nextFrame.shade)
            #expect(currentFrame.contentOpacity == nextFrame.contentOpacity && currentFrame.offset == nextFrame.offset)
        }
    }

    // Independent samples of the two cubic curves, the negative exposure
    // reflection and the two opacity ramps from the 18:05 build 76 source.
    @Test func notchTracksTheBuild76MaterialAndContent() {
        let open = HUDUnfold.Flight(origin: 0, opening: true, start: 1, attached: true)
        let shut = HUDUnfold.Flight(origin: 1, opening: false, start: 2, attached: true)
        #expect(open.duration == 0.42 && shut.duration == 0.43)
        let reference: [(HUDUnfold.Flight, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (open, 0.00, 0, 1, 0, -24),
            (open, 0.04, 0.12120545, 0.92382055, 0, -21.091069),
            (open, 0.10, 0.30875051, 0.41058443, 0.06416649, -16.589988),
            (open, 0.16, 0.48456923, 0.01554121, 0.49873302, -12.370339),
            (open, 0.22, 0.62670164, 0, 0.87387083, -8.959161),
            (open, 0.45, 0.89207096, 0, 1, -2.590297),
            (open, 1, 1, 0, 1, 0),
            (shut, 0.10, 0.96281430, 0, 1, -0.892457),
            (shut, 0.30, 0.57508522, 0, 0.75393402, -10.197955),
            (shut, 0.40, 0.32564251, 0.35908671, 0.09231654, -16.184580),
            (shut, 0.50, 0.16460379, 0.83282365, 0, -20.049509),
            (shut, 0.67, 0.02912336, 1, 0, -23.301039),
            (shut, 0.80, 0.00491810, 1, 0, -23.881966),
            (shut, 0.86, 0.00779327, 1, 0, -23.812962),
            (shut, 0.94, 0.00553381, 1, 0, -23.867189),
            (shut, 1, 0, 1, 0, -24)
        ]
        for (flight, time, progress, black, text, offset) in reference {
            let frame = HUDUnfold.Notch(amount: flight.value(time))
            #expect(abs(frame.amount - progress) < 0.00001)
            #expect(abs(frame.shade - black) < 0.00004)
            #expect(abs(frame.contentOpacity - text) < 0.00004)
            #expect(abs(frame.offset - offset) < 0.00025)
        }
        #expect(HUDUnfold.Notch.amount(for: -0.4) == 0.011)
        for flight in [open, shut] {
            var previousPreference = flight
            previousPreference.elasticLanding = true
            #expect(previousPreference.duration == flight.duration && previousPreference.samples == flight.samples)
        }
    }

    @Test func floatingCapsuleKeepsItsOwnEntranceAndLandingPreference() throws {
        let original = HUDUnfold.Flight(origin: 0, opening: true, start: 0)
        var elastic = original
        elastic.elasticLanding = true
        let old = original.samples, path = elastic.samples
        #expect(path.count == 37)
        #expect(abs(elastic.duration / 36 - original.duration / 30) < 1e-10)
        for i in 0...22 {
            #expect(abs(path[i] - old[i]) < 1e-10)
        }
        #expect(path.allSatisfy { (0...1).contains($0) })
        // Check at 30 Hz too: the turn must be visible beyond a single frame.
        let samples = (0...14).map { elastic.value(CGFloat($0) / 14) }.map(HUDUnfold.Aperture.reach)
        for depth: CGFloat in [315, 406, 496] {
            let drop = (samples[9] - samples[12]) * depth
            #expect(drop > 3.5 && drop < 10)
            #expect((1 - HUDUnfold.Aperture.reach(path[30])) * depth < 10)
        }
        #expect(path[24] > path[30] && path[30] < path[36] && path[36] == 1)
        let closing = HUDUnfold.Flight(origin: 1, opening: false, start: 1)
        var back = closing
        back.elasticLanding = true
        #expect(back.samples == closing.samples && back.duration == closing.duration)
        var options = HUDOptions()
        #expect(options.elasticLanding)
        options.elasticLanding = false
        let data = try JSONEncoder().encode(options)
        let saved = try JSONDecoder().decode(HUDOptions.self, from: data)
        #expect(!saved.elasticLanding)
    }

    @MainActor @Test func cameraHandoffEndsWithTheFlightAndCancelsOnReentry() throws {
        _ = NSApplication.shared
        let rail = HUDMotionHost(body: NSView())
        rail.frame = CGRect(x: 0, y: 0, width: 240, height: 40)
        let close = HUDUnfold.Flight(origin: 1, opening: false, start: 0, attached: true)
        rail.showCamera(false)
        let cover = try #require(rail.layer?.mask)
        #expect(cover.opacity == 0 && cover.frame == rail.bounds)
        rail.showCamera(true, after: close.duration)
        let handoff = try #require(cover.animation(forKey: "handoff") as? CABasicAnimation)
        #expect(handoff.duration == close.duration)
        #expect((handoff.fromValue as? NSNumber)?.intValue == 0)
        #expect((handoff.toValue as? NSNumber)?.intValue == 0 && cover.opacity == 1)
        rail.showCamera(false)
        #expect(cover.animationKeys()?.isEmpty != false && cover.opacity == 0)
        rail.showCamera(true)
        #expect(rail.layer?.mask == nil)
    }

    @MainActor @Test func cameraInkIsLocalToTheFoldAndCannotSurviveTheAnimation() throws {
        _ = NSApplication.shared
        let host = HUDMotionHost(body: NSView())
        host.frame = CGRect(x: 0, y: 0, width: 540, height: 562)
        let rest = CGRect(x: 150, y: 0, width: 240, height: 40)
        let rail = CGSize(width: 240, height: 40)
        let glass = NSView()
        host.useNotchBackdrop(true) { glass }
        host.useNotchBackdrop(true) { Issue.record("recreated the mounted background"); return NSView() }
        #expect(glass.frame == host.bounds && host.subviews.count == 2)
        func ink() -> CALayer? {
            host.layer?.sublayers?.first { $0.name == "cameraJoin" }
        }
        for opening in [true, false] {
            let flight = HUDUnfold.Flight(origin: opening ? 0 : 1, opening: opening,
                                          start: CACurrentMediaTime(), attached: true, elasticLanding: true)
            host.reveal(flight, edge: .notch, rest: rest, rail: rail) {}
            let join = try #require(ink())
            #expect(join.backgroundColor == NSColor.black.cgColor && join.opacity == 0)
            #expect(join.frame.height < host.bounds.height / 2)
            #expect(join.zPosition < (host.body.layer?.zPosition ?? 0))
            #expect(join.zPosition > (glass.layer?.zPosition ?? 0))
            let content = try #require(host.body.layer)
            let y = content.position.y
            let offset = try #require(content.animation(forKey: "unfoldOffset") as? CAKeyframeAnimation)
            let fade = try #require(content.animation(forKey: "unfoldContent") as? CAKeyframeAnimation)
            let positions = try #require(offset.values as? [NSNumber])
            let opacities = try #require(fade.values as? [NSNumber])
            #expect(offset.duration == flight.duration && fade.duration == flight.duration)
            #expect(join.mask == nil && !(join is CAShapeLayer))
            #expect(join.superlayer === host.layer)
            let fades = try #require((join.animation(forKey: "ink") as? CAKeyframeAnimation)?.values as? [NSNumber])
            let contour = try #require((host.layer?.mask?.animation(forKey: "reveal") as? CAKeyframeAnimation)?.values as? [CGPath])
            let samples = flight.samples
            try #require(fades.count == contour.count && contour.count == samples.count)
            try #require(positions.count == contour.count && opacities.count == contour.count)
            for i in samples.indices {
                let frame = HUDUnfold.Notch(amount: samples[i])
                #expect(abs(positions[i].doubleValue - y - frame.offset) < 0.001)
                #expect(abs(opacities[i].doubleValue - frame.contentOpacity) < 0.0001)
                #expect(abs(fades[i].doubleValue - frame.shade) < 0.0001)
            }
            let alpha = fades.map { $0.doubleValue }
            #expect(alpha.first == (opening ? 1 : 0) && alpha.last == (opening ? 0 : 1))
            #expect(alpha.contains { $0 > 0.15 && $0 < 0.85 })
            for i in alpha.indices.dropFirst() where alpha[i] > 0 || alpha[i - 1] > 0 {
                #expect(join.frame.contains(contour[i].boundingBoxOfPath))
                #expect(join.frame.contains(contour[i - 1].boundingBoxOfPath))
            }
        }
        host.reset()
        #expect(ink() == nil && host.layer?.mask == nil)
        #expect(host.body.layer?.animation(forKey: "unfoldOffset") == nil)
        #expect(host.body.layer?.animation(forKey: "unfoldContent") == nil)
        host.useNotchBackdrop(false) { NSView() }
        #expect(host.body.layer?.zPosition == 0 && glass.superview == nil)
        for edge in HUDPosition.allCases {
            host.reveal(.init(origin: 0, opening: true, start: CACurrentMediaTime()),
                        edge: edge, rest: .zero, rail: rail) {}
            #expect(ink() == nil)
            host.reset()
        }
    }

    @Test func contourAlwaysReturnsToItsOwnEdge() {
        let full = CGRect(x: 0, y: 0, width: 540, height: 562)
        let notch = CGRect(x: 158, y: 0, width: 224, height: 39)
        for edge in HUDPosition.allCases {
            let rail = edge.vertical ? CGSize(width: 36, height: 260) : CGSize(width: 260, height: 36)
            func bounds(_ amount: CGFloat) -> CGRect {
                HUDUnfold.Aperture(amount: amount, edge: edge, rest: edge == .notch ? notch : .zero, rail: rail).bounds(in: full)
            }
            let origin = bounds(0)
            switch edge {
            case .notch: #expect(origin == notch)
            case .top: #expect(origin.midX == full.midX && origin.minY == full.minY)
            case .bottom: #expect(origin.midX == full.midX && origin.maxY == full.maxY)
            case .left: #expect(origin.midY == full.midY && origin.minX == full.minX)
            case .right: #expect(origin.midY == full.midY && origin.maxX == full.maxX)
            }
            #expect(bounds(-0.1) == origin && bounds(1.1) == full)
            var prior = origin
            for step in 1...120 {
                let rect = bounds(CGFloat(step) / 120)
                #expect(rect.insetBy(dx: -0.001, dy: -0.001).contains(prior))
                #expect(full.insetBy(dx: -0.001, dy: -0.001).contains(rect))
                prior = rect
            }
            #expect(prior == full)
        }
    }

    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func sample(_ id: String, _ offset: Double, _ count: Int, _ client: Client = .codex,
                        project: String = "Atlas") -> UsageEvent {
        UsageEvent(recordID: id, date: start.addingTimeInterval(offset), sessionId: "s",
                   project: project, model: client.rawValue, vendor: client == .codex ? .openai : .anthropic,
                   client: client, input: count - 1, output: 1, write5m: 0, write1h: 0, cacheRead: 0, fast: false)
    }

    @Test func rapidCounterSplitsProjectsAndSourcesAcrossCorrections() {
        var counter = BoostCounter(start: start, scope: .all)
        let a = sample("a", 1, 80)
        let b = sample("b", 2, 20, .claudeCode)
        let c = sample("c", 3, 40, .claudeCode, project: "Orbit")
        let first = [a, b, c, b].compactMap { BoostReading($0, scope: .all, since: start) }
        counter.append(first, at: start.addingTimeInterval(4))
        #expect(counter.providerReadouts(project: nil)[.chatgpt]?.tokens == 80)
        #expect(counter.providerReadouts(project: nil)[.claude]?.tokens == 60)
        #expect(counter.providerReadouts(project: "Atlas")[.claude]?.tokens == 20)
        #expect(counter.providerReadouts(project: "Orbit")[.chatgpt] == nil)
        let revised = sample("c", 3, 45, .claudeCode)
        counter.append([revised].compactMap { BoostReading($0, scope: .all, since: start) }, at: start.addingTimeInterval(5))
        #expect(counter.providerReadouts(project: "Orbit").isEmpty)
        counter.reconcile(sorted: [a, b, c], scannedFrom: start.addingTimeInterval(4))
        #expect(counter.providerReadouts(project: "Atlas")[.claude]?.tokens == 65)
        counter.reconcile(sorted: [a, b, revised], scannedFrom: start.addingTimeInterval(6))
        #expect(counter.providerReadouts(project: nil)[.claude]?.requests == 2)
        #expect(counter.readout(project: nil).tokens == 145)
    }

    @Test func liveReadoutMatchesRollingTotalsWithoutFutureOrCrossAgentLeaks() throws {
        let rows = [sample("a", 0, 8), sample("b", 1, 16), sample("c", 2701, 32),
                    sample("d", 3595, 64, .claudeCode), sample("e", 3600, 128),
                    sample("future", 3601, 256)]
        let now = start.addingTimeInterval(3600)
        let snapshot = HUDRecentSession.build(rows, costs: Array(repeating: LedgerCharge(0.5), count: 6),
                                              savings: Array(repeating: 3, count: 6), now: now)
        let live = try #require(snapshot.stats[.chatgpt])
        #expect(snapshot.asOf == now)
        #expect(live.pulse.tokensLast15 == 160)
        #expect(live.pulse.requestsLastHour == 4)
        #expect(live.pulse.perMinute[0] == 24 && live.pulse.perMinute[59] == 128)
        #expect(live.latest?.date == now && live.latest?.tokens == 128)
        #expect(live.periods[.day]?.total.cost == 2 && live.periods[.day]?.total.saved == 12)
        #expect(snapshot.stats[.claude]?.pulse.requestsLastHour == 1)
        #expect(snapshot.stats[.deepseek] == nil)
        let today = rows.filter { $0.date <= now && $0.client == .codex && Calendar.current.isDate($0.date, inSameDayAs: now) }
        #expect(live.today.total == today.map(\.total).reduce(0, +))
        #expect(live.models.values.reduce(0, +) == live.today.total)
    }

    @Test @MainActor func visibilityIsSharedAndConservesPowerWhenBothViewsClose() {
        let monitor = BoostMonitor()
        monitor.setVisibility(true, conserving: false, surface: .hud)
        monitor.setVisibility(true, conserving: false)
        monitor.setVisibility(false, conserving: false)
        #expect(monitor.hudVisible)
        monitor.setVisibility(true, conserving: true, surface: .hud)
        #expect(!monitor.hudVisible && !monitor.acceptsRapidUpdates)
        monitor.setVisibility(false, conserving: false, surface: .hud)
        #expect(!monitor.hudVisible)
    }
}

extension HUDUnfoldTests {
    @MainActor @Test func hoverReversesWithoutSwitchingOrReleasingTheWrongPanel() async throws {
        _ = NSApplication.shared
        let suite = "tokenlens.motion." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        var options = HUDOptions()
        options.leaveMS = 0
        options.enterMS = 0
        options.pinnedSource = HomeProvider.chatgpt.rawValue
        prefs.set(try JSONEncoder().encode(options), forKey: HUDOptions.defaultsKey)
        let settings = AppSettings(defaults: prefs, deepSeekKeyExists: { false })
        settings.hudEdge = HUDPosition.notch.rawValue
        let store = UsageStore(settings: settings, demo: true)
        let controller = EdgeHUDController(store: store, motionDisabled: false) { _, _ in }
        defer { settings.hudEnabled = false }
        let limit = Date.now.addingTimeInterval(10)
        while !store.hasLoaded, .now < limit { try await Task.sleep(for: .milliseconds(30)) }
        #expect(store.hasLoaded)
        controller.crossed(true)
        try await Task.sleep(for: .milliseconds(100))
        #expect(controller.revealed && controller.hover == .chatgpt)
        let first = controller.transitionID
        controller.choose(.claude)
        for _ in 0..<12 { controller.crossed(true) }
        #expect(controller.transitionID == first && controller.hover == .claude)
        try await Task.sleep(for: .milliseconds(440))
        controller.crossed(false)
        try await Task.sleep(for: .milliseconds(60))
        let closing = controller.transitionID
        #expect(!controller.revealed && closing != first)
        let animated = !controller.lowPower && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animated { #expect(controller.hover == .claude) }
        controller.crossed(true)
        try await Task.sleep(for: .milliseconds(50))
        controller.didRetract(closing)
        #expect(controller.revealed && controller.hover == .claude)
        controller.choose(.chatgpt)
        controller.togglePin()
        controller.crossed(false)
        try await Task.sleep(for: .milliseconds(380))
        #expect(controller.pinned && controller.hover == .chatgpt)
        #expect(controller.preparedPart == .sessions)
        controller.closePane()
        try await Task.sleep(for: .milliseconds(570))
        #expect(!controller.revealed && controller.hover == nil && !controller.pinned)
        #expect(!store.boost.hudVisible)
        #expect(controller.haloVisible)
    }

    /// Optional on-device frame export. Uses only the in-process synthetic
    /// HUD host, never the desktop or a user's data.
    @MainActor @Test func captureNativeMotion() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let directory = env["LENS_HUD_MOTION_QA"] else { return }
        _ = NSApplication.shared
        let suite = "tokenlens.native." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        var options = HUDOptions()
        options.leaveMS = 0
        options.enterMS = 0
        options.panelWidth = Int(env["LENS_HUD_WIDTH"] ?? "") ?? 540
        prefs.set(try JSONEncoder().encode(options), forKey: HUDOptions.defaultsKey)
        let settings = AppSettings(defaults: prefs, deepSeekKeyExists: { false })
        settings.hudEdge = env["LENS_HUD_EDGE"] ?? HUDPosition.notch.rawValue
        let store = UsageStore(settings: settings, demo: true)
        let known = Set(NSApp.windows.map(\.windowNumber))
        let controller = EdgeHUDController(store: store, motionDisabled: false) { _, _ in }
        defer { settings.hudEnabled = false }
        let limit = Date.now.addingTimeInterval(10)
        while !store.hasLoaded, .now < limit { try await Task.sleep(for: .milliseconds(30)) }
        // The hit target now stays at the size of the camera. Resolve the
        // moving panel at capture time, after it has been mounted.
        func ownedPanel(_ window: NSWindow) -> Bool {
            window is NSPanel && window.windowNumber > 0 && !known.contains(window.windowNumber) &&
                window.isVisible && window.level.rawValue == NSWindow.Level.statusBar.rawValue + 1
        }
        let rail = try #require(NSApp.windows.first {
            ownedPanel($0) && $0.contentView is HUDMotionHost && $0.frame == controller.railBounds
        })
        // A backing-store copy cannot see presentation-layer motion and renders
        // system glass as a placeholder. Only export this test's own window.
        guard CGPreflightScreenCaptureAccess() else { return }
        var captures: [(process: Process, image: URL)] = []
        let folder = URL(fileURLWithPath: directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        @MainActor func render(_ step: String, from origin: Date, at delay: Int) async throws {
            let gap = delay - Int(-origin.timeIntervalSinceNow * 1000)
            if gap > 0 { try await Task.sleep(for: .milliseconds(gap)) }
            let ms = Int(-origin.timeIntervalSinceNow * 1000)
            // A busy first presentation can put successive captures in the same millisecond.
            let name = "\(step)-\(delay)-\(ms)"
            let window: NSWindow
            if step == "halo" {
                window = try #require(NSApp.windows.first {
                    ownedPanel($0) && $0.ignoresMouseEvents && !($0.contentView is HUDMotionHost)
                })
            } else if let expanded = NSApp.windows.first(where: {
                ownedPanel($0) && $0 !== rail && !$0.ignoresMouseEvents && $0.contentView is HUDMotionHost
            }) {
                window = expanded
            } else {
                // Only the resting rail may be visible at the two endpoints.
                try #require(step == "enter" || step == "leave")
                window = rail
            }
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            let image = folder.appendingPathComponent(name + ".png")
            capture.arguments = ["-x", "-o", "-l\(window.windowNumber)", image.path]
            try capture.run()
            captures.append((capture, image))
            print("frame \(name) · \(window.frame.size) · HUD \(controller.islandHeight)")
        }
        if env["LENS_HUD_BOOST"] != nil { store.boost.toggle(in: store) }
        let began = Date()
        controller.crossed(true)
        for ms in [25, 90, 147, 227, 350, 675] { try await render("enter", from: began, at: ms) }
        // screencapture reads the window asynchronously. Finish each
        // settled frame before switching providers to avoid mixed snapshots.
        func finishFrame() async throws {
            while captures.last?.0.isRunning == true { try await Task.sleep(for: .milliseconds(10)) }
        }
        try await finishFrame()
        controller.choose(.antigravity)
        try await render("antigravity", from: .now, at: 390)
        try await finishFrame()
        controller.choose(.chatgpt)
        try await render("return", from: .now, at: 390)
        try await Task.sleep(for: .milliseconds(400))
        let ended = Date()
        controller.crossed(false)
        for ms in [10, 68, 137, 218, 340, 524] { try await render("leave", from: ended, at: ms) }
        if controller.haloVisible {
            for ms in [565, 630, 692, 795, 945, 1115, 1510] { try await render("halo", from: ended, at: ms) }
        }
        #expect(Set(captures.map(\.image)).count == captures.count)
        for (capture, image) in captures {
            capture.waitUntilExit()
            #expect(capture.terminationStatus == 0)
            #expect(FileManager.default.fileExists(atPath: image.path))
        }
    }
}

extension HUDUnfoldTests {
    @MainActor @Test func glowStartsFromTransparentAndCannotResumeOffscreen() async throws {
        _ = NSApplication.shared
        let halo = HUDHalo()
        defer { halo.hide() }
        let rect = CGRect(x: -16000, y: -16000, width: 242, height: 40)
        func display(animated: Bool = true) {
            halo.update(frame: rect, attached: true, pill: false, style: .init(), scale: 2, animated: animated)
        }
        display()
        #expect(halo.phase == .settling && !halo.hasRunningAnimations)
        halo.hide()
        try await Task.sleep(for: .milliseconds(140))
        #expect(!halo.isVisible && halo.phase == .hidden && !halo.hasRunningAnimations)
        display()
        try await Task.sleep(for: .milliseconds(180))
        #expect(halo.phase == .igniting && halo.hasRunningAnimations)
        display()
        #expect(halo.phase == .igniting)
        halo.hide()
        #expect(halo.phase == .hidden && !halo.hasRunningAnimations)
        display()
        try await Task.sleep(for: .milliseconds(940))
        #expect(halo.phase == .igniting && halo.hasRunningAnimations)
        try await Task.sleep(for: .milliseconds(1220))
        #expect(halo.phase == .running && halo.hasRunningAnimations)
        display(animated: false)
        #expect(halo.phase == .still && !halo.hasRunningAnimations)
        halo.hide()
        #expect(!halo.hasRunningAnimations)
    }
}

extension HUDUnfoldTests {
    @MainActor @Test func preparingAFirstGlanceDoesNotResizeRevealOrStartBoost() async throws {
        _ = NSApplication.shared
        let suite = "tokenlens.preparation." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        var options = HUDOptions()
        options.enterMS = 1500
        options.interaction.firstPage = "cost"
        options.pinnedSource = HomeProvider.chatgpt.rawValue
        prefs.set(try JSONEncoder().encode(options), forKey: HUDOptions.defaultsKey)
        let settings = AppSettings(defaults: prefs, deepSeekKeyExists: { false })
        let store = UsageStore(settings: settings, demo: true)
        let hud = EdgeHUDController(store: store, motionDisabled: false) { _, _ in }
        defer { settings.hudEnabled = false }
        let start = hud.panelBounds
        let generation = hud.transitionID
        hud.crossed(true)
        hud.crossed(false)
        try await Task.sleep(for: .milliseconds(115))
        #expect(hud.preparation == nil && hud.transitionID == generation)
        hud.crossed(true)
        try await Task.sleep(for: .milliseconds(350))
        #expect(!hud.revealed && hud.hover == nil && hud.section == .glance)
        #expect(start == hud.panelBounds && !store.boost.hudVisible)
        let thermal = ProcessInfo.processInfo.thermalState
        if !hud.lowPower && thermal != .serious && thermal != .critical && NSScreen.screens.first != nil {
            #expect(hud.preparation?.provider == .chatgpt)
        }
        hud.crossed(false)
        #expect(hud.preparation == nil && hud.transitionID == generation)
        #expect(hud.preparedPart == .sessions && !store.boost.hudVisible)
        hud.crossed(true)
        try await Task.sleep(for: .milliseconds(105))
        hud.choose(.claude)
        #expect(hud.hover == .claude && hud.section == .cost && hud.preparation == nil)
        try await Task.sleep(for: .milliseconds(120))
        #expect(hud.hover == .claude && hud.revealed && hud.preparation == nil)
        hud.closePane()
    }
}
