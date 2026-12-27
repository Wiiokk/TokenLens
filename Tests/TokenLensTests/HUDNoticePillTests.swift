import AppKit
import Foundation
import Testing
@testable import TokenLens

@Suite(.serialized) struct HUDNoticePillTests {
    @Test func closeButtonSplitsOnlyAfterLandingAndRetractsFirst() {
        for i in 0...300 {
            let t = CGFloat(i) / 300
            let pose = HUDPillGeometry.Stages(t)
            if pose.pill < 1 { #expect(pose.split == 0 && pose.glyph == 0) }
            if pose.glyph > 0 { #expect(pose.pill == 1 && pose.split > 0) }
        }
        let stable = HUDPillGeometry.Stages(0.7)
        #expect(stable.pill == 1 && stable.split == 0)
        #expect(HUDPillGeometry.Stages(1).glyph == 1)
    }

    @Test func glassKeepsItsBoundsAndCoverageWhileTheCloseButtonSplits() {
        let body = CGRect(x: 0, y: 14, width: 215, height: 38)
        for tick in 0...100 {
            let t = CGFloat(tick) / 100
            let x = body.maxX - 15 + HUDPillGeometry.tail * t
            let scale = 0.58 + 0.42 * t + 0.06 * sin(.pi * t)
            let path = HUDPillGeometry.separatedOutline(body: body, closeX: x, radius: 15 * scale)
            #expect(path.contains(CGPoint(x: x, y: body.midY)))
            #expect(path.contains(CGPoint(x: body.maxX - 12, y: body.midY)))
            #expect(path.boundingRect.maxX <= body.maxX + HUDPillGeometry.tail + 0.01)
            if tick == 100 { #expect(!path.contains(CGPoint(x: body.maxX + 3, y: body.midY))) }
        }
    }

    @Test func countdownUsesVisibleTimeAndPreservesTheRemainder() {
        let start = ContinuousClock.now
        var watch = HUDNoticeCountdown(seconds: 15)
        #expect(watch.deadline == nil && watch.fraction(at: start) == 1)
        watch.resume(at: start)
        watch.pause(at: start + .seconds(6))
        #expect(watch.fraction(at: start + .seconds(53)) == 0.6)
        watch.resume(at: start + .seconds(60))
        watch.resume(at: start + .seconds(64))
        #expect(watch.deadline == start + .seconds(69))
        #expect(watch.fraction(at: start + .seconds(70)) == 0)
        var manual = HUDNoticeCountdown(seconds: 0)
        manual.resume(at: start)
        #expect(manual.deadline == nil && manual.fraction(at: start) == 0)
    }

    @Test func dropletMovesOutOfEveryRailAndLandsWithoutAJump() {
        let visible = CGRect(x: -1720, y: 22, width: 1720, height: 980)
        for edge in HUDPosition.allCases {
            let rail = edge == .notch
                ? CGRect(x: -982, y: 1000, width: 244, height: 39)
                : edge.frame(visible: visible, notch: nil, expanded: false)
            for width: CGFloat in [196, 244, 304, 368, HUDPillGeometry.maximumWidth] {
                let canvas = HUDPillGeometry.frame(edge: edge, rail: rail, visible: visible, width: width, flying: true)
                let final = HUDPillGeometry.frame(edge: edge, rail: rail, visible: visible, width: width, flying: false)
                #expect(visible.contains(final) && canvas.contains(final))
                #expect(final.height == 38 && final.width == width)
                #expect(!final.intersects(rail))
                func pose(_ p: CGFloat) -> HUDPillGeometry.Pose {
                    .init(progress: p, edge: edge, canvas: canvas.size, width: width,
                          lead: HUDPillGeometry.lead(edge: edge, rail: rail, target: final))
                }
                let source = pose(0).source
                let start = CGPoint(x: canvas.minX + source.x, y: canvas.maxY - source.y)
                #expect(rail.insetBy(dx: -0.01, dy: -0.01).contains(start))
                if edge.vertical { #expect(start.y == rail.midY) }
                else { #expect(start.x == rail.midX) }
                #expect(pose(0).alpha == 0 && pose(1).alpha == 1)
                #expect(pose(0.28).attachment == 1 && pose(0.28).ink == 0)
                #expect(pose(0.37).body.width > 1.4 * pose(0.37).body.height)
                #expect(pose(0.37).attachment > pose(0.48).attachment)
                #expect(pose(0.45).ink == 0 && pose(0.58).attachment == 0)
                #expect(pose(1).ink == 1 && pose(1).body.width == width - HUDPillGeometry.tail)
                let last = pose(1).bead
                #expect(last.offsetBy(dx: canvas.minX, dy: canvas.maxY - last.maxY - last.minY) == final)
                let bounds = CGRect(origin: .zero, size: canvas.size).insetBy(dx: -0.001, dy: -0.001)
                var clipped = 0, jumps = 0
                var previous = pose(0).bead
                for tick in 1...240 {
                    let current = pose(CGFloat(tick) / 240).bead
                    if !bounds.contains(current) { clipped += 1 }
                    if abs(previous.midY - current.midY) > 3 || abs(previous.midX - current.midX) > 3 ||
                        current.width < previous.width || current.width - previous.width > 4 { jumps += 1 }
                    previous = current
                }
                #expect(clipped == 0 && jumps == 0)
            }
        }
    }

    @Test func withOneSmallProviderTheLaunchPointIsStillInsideTheGlow() {
        for edge in HUDPosition.allCases {
            let rail = CGRect(x: 400, y: 400, width: 28, height: 28)
            let frame = HUDPillGeometry.frame(edge: edge, rail: rail, visible: CGRect(x: 0, y: 0, width: 1000, height: 1000), width: 220, flying: false)
            #expect(HUDPillGeometry.lead(edge: edge, rail: rail, target: frame) == 0)
        }
    }

    private func reply(project: String, outcome: WorkReply.Outcome = .failed) -> WorkReply {
        WorkReply(client: .codex, session: UUID().uuidString, turn: UUID().uuidString, project: project,
                  date: .now, outcome: outcome, unread: true)
    }

    @MainActor @Test func measuredNamesGrowWithoutExposingLengthOrMovingTheCloseButton() {
        let names = ["App", "星河音乐制作工作台", "星河音乐制作工作台 · HarmonyKit", String(repeating: "录音室", count: 80)]
        let notices = names.map { HUDNotice(reply(project: $0)) }
        let widths = notices.map { $0.pillWidth(hideNames: false) }
        #expect(zip(widths, widths.dropFirst()).allSatisfy { $0 < $1 })
        #expect(widths[0] <= 244 && widths[2] > 304 && widths[3] == 420)
        #expect(Set(notices.map { $0.pillWidth(hideNames: true) }).count == 1)
        let narrow = HUDNotice(reply(project: String(repeating: "i", count: 20)))
        let wide = HUDNotice(reply(project: String(repeating: "W", count: 20)))
        #expect(narrow.pillWidth(hideNames: false) < wide.pillWidth(hideNames: false))
        let screen = CGRect(x: -360, y: 0, width: 360, height: 600)
        for edge in HUDPosition.allCases {
            let rail = edge == .notch ? CGRect(x: -288, y: 600, width: 216, height: 36)
                : edge.frame(visible: screen, notch: nil, expanded: false)
            let target = HUDPillGeometry.frame(edge: edge, rail: rail, visible: screen, width: widths[3], flying: false)
            let flight = HUDPillGeometry.frame(edge: edge, rail: rail, visible: screen, width: widths[3], flying: true)
            #expect(screen.contains(target) && flight.contains(target))
            #expect(!target.intersects(rail))
            #expect(target.width < widths[3] && target.height == HUDPillGeometry.height)
        }
    }

    @MainActor @Test func namesStayHiddenAndLongLabelsAreCapped() {
        let notice = HUDNotice(reply(project: String(repeating: "Project Ω ", count: 500)))
        #expect(notice.shortTitle(hideNames: true) == notice.provider.label)
        #expect(notice.pillWidth(hideNames: true) < notice.pillWidth(hideNames: false))
        #expect(notice.pillWidth(hideNames: false) == HUDPillGeometry.maximumWidth)
    }

    @MainActor @Test func noticeLifeCycle() async throws {
        _ = NSApplication.shared
        let suite = "tokenlens.pill." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        var options = HUDOptions()
        options.fadeSeconds = 0
        options.enterMS = 0
        options.leaveMS = 0
        options.warnBelow = 0
        let env = ProcessInfo.processInfo.environment
        let folder = env["LENS_PILL_QA"].map { URL(fileURLWithPath: $0) }
        if folder == nil { options.chrome.glow = .off }
        prefs.set(try JSONEncoder().encode(options), forKey: HUDOptions.defaultsKey)
        prefs.set(false, forKey: "hudWaitBanners")
        let settings = AppSettings(defaults: prefs, deepSeekKeyExists: { false })
        settings.hudEdge = env["LENS_HUD_EDGE"] ?? HUDPosition.notch.rawValue
        let store = UsageStore(settings: settings, demo: true)
        var opened: ConsentSession?
        let hud = EdgeHUDController(store: store, motionDisabled: false) { _, destination in opened = destination }
        defer { settings.hudEnabled = false }
        let timeout = Date.now.addingTimeInterval(10)
        while !store.hasLoaded, .now < timeout { try await Task.sleep(for: .milliseconds(30)) }
        if folder != nil { try await Task.sleep(for: .milliseconds(970)) }
        let known = Set(NSApp.windows.map(\.windowNumber))
        let isolated = ReplySources(paths: [.codex: "/nonexistent/\(UUID().uuidString)"])
        store.replies.configure(isolated)
        let item = reply(project: env["LENS_PILL_PROJECT"] ?? "Orbit Notes",
                         outcome: env["LENS_PILL_REPLY"] != nil ? .completed : .failed)
        store.replies.ingest([item], sources: isolated)
        store.replies.apply([:], now: .now)
        // Other suites may be mounting their own panels on the main actor.
        // Wait for the real host, not a guessed delay since a receipt arrived.
        let deadline = Date.now.addingTimeInterval(2.5)
        while hud.noticePhase != .entering && hud.noticePhase != .visible && .now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let began = Date()
        let ticket = hud.noticeTicket
        #expect(hud.notice?.destination == item.destination)
        #expect(hud.noticePhase == .entering || hud.noticePhase == .visible)
        let window = try #require(NSApp.windows.first {
            $0 is NSPanel && !known.contains($0.windowNumber) && $0.isVisible && $0.frame.width == hud.noticeWidth &&
                $0.level.rawValue == NSWindow.Level.statusBar.rawValue + 1
        })
        var captures: [Process] = []
        @MainActor func frame(_ label: String, _ start: Date, _ ms: Int) async throws {
            guard let folder, CGPreflightScreenCaptureAccess() else { return }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let gap = ms - Int(-start.timeIntervalSinceNow * 1000)
            if gap > 0 { try await Task.sleep(for: .milliseconds(gap)) }
            guard window.isVisible else { return }
            let capture = Process()
            let name = "\(label)-\(Int(-start.timeIntervalSinceNow * 1000))"
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l\(window.windowNumber)", folder.appendingPathComponent(name + ".png").path]
            try capture.run()
            captures.append(capture)
            print("pill \(name) · \(hud.noticePhase) · \(window.frame)")
        }
        for ms in [50, 102, 156, 224, 285, 340, 405, 498, 586, 765] { try await frame("in", began, ms) }
        let landing = Date.now.addingTimeInterval(2)
        while hud.noticePhase == .entering && .now < landing { try await Task.sleep(for: .milliseconds(15)) }
        #expect(hud.noticePhase == .visible)
        #expect(!window.ignoresMouseEvents && window.frame.height == 38 && window.frame.width <= HUDPillGeometry.maximumWidth)
        // Keep the final QA capture separate from the reverse animation.
        try await frame("steady", began, 1150)
        while captures.last?.isRunning == true { try await Task.sleep(for: .milliseconds(10)) }
        hud.holdNotice(true)
        store.replies.apply([:], now: .now)
        #expect(hud.noticeTicket == ticket)
        hud.holdNotice(false)
        let ended = Date()
        hud.dismissNotice(HUDNotice(item).id)
        for ms in [12, 95, 151, 208] { try await frame("out", ended, ms) }
        for capture in captures { capture.waitUntilExit(); #expect(capture.terminationStatus == 0) }
        let absorbed = Date.now.addingTimeInterval(1.5)
        while hud.noticePhase == .retreating && .now < absorbed { try await Task.sleep(for: .milliseconds(15)) }
        #expect(hud.noticePhase == .parked && hud.notice == nil && !window.isVisible)
        #expect(store.replies.items.contains(where: { $0.id == item.id }))
        #expect(opened == nil)

        // An in-flight alert yields immediately to the main panel. An old
        // animation completion may not bring it back or open a stale session.
        let second = reply(project: "Orbit Notes", outcome: .completed)
        store.replies.ingest([second], sources: isolated)
        store.replies.apply([:], now: .now)
        let deliveryDeadline = Date.now.addingTimeInterval(2)
        while hud.notice?.destination != second.destination && .now < deliveryDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let old = hud.noticeTicket
        hud.choose(.claude)
        hud.completeNoticeTransition(old)
        #expect(hud.hover == .claude)
        let settled = Date.now.addingTimeInterval(3)
        while hud.noticePhase != .visible && .now < settled { try await Task.sleep(for: .milliseconds(20)) }
        #expect(hud.notice?.destination == second.destination && hud.noticePhase == .visible)
        #expect(hud.noticeEdge == .top)
        let pane = try #require(hud.panelBounds)
        let pill = try #require(hud.pillBounds)
        #expect(pill.maxY <= pane.minY - HUDPillGeometry.gap + 1)
        hud.holdNotice(true)
        hud.crossed(false)
        try await Task.sleep(for: .milliseconds(440))
        #expect(hud.revealed)
        hud.holdNotice(false)
        hud.activate(.chatgpt, destination: second.destination)
        let deadlineClose = Date.now.addingTimeInterval(1)
        while hud.hover != nil && .now < deadlineClose {
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(opened == second.destination)
        #expect(hud.noticePhase == .parked && hud.notice == nil)
    }
}

extension HUDNoticePillTests {
    @MainActor @Test func disabledMotionAndBurstOnASideRail() async throws {
        _ = NSApplication.shared
        let suite = "tokenlens.pill.still." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        var options = HUDOptions()
        options.fadeSeconds = 0
        options.rest = .hidden
        options.hideNames = true
        prefs.set(try JSONEncoder().encode(options), forKey: HUDOptions.defaultsKey)
        prefs.set(false, forKey: "hudWaitBanners")
        let settings = AppSettings(defaults: prefs, deepSeekKeyExists: { false })
        settings.hudEdge = HUDPosition.right.rawValue
        let store = UsageStore(settings: settings, demo: true)
        var destination: ConsentSession?
        let hud = EdgeHUDController(store: store, motionDisabled: true) { _, session in destination = session }
        defer { settings.hudEnabled = false }
        let limit = Date.now.addingTimeInterval(10)
        while !store.hasLoaded && .now < limit { try await Task.sleep(for: .milliseconds(20)) }
        let source = ReplySources(paths: [.codex: "/nonexistent/\(UUID().uuidString)"])
        store.replies.configure(source)
        let first = reply(project: "X")
        let second = reply(project: "Y", outcome: .interrupted)
        store.replies.ingest([first, second], sources: source)
        store.replies.apply([:], now: .now)
        let deadline = Date.now.addingTimeInterval(1.5)
        while hud.notice == nil && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        let shown = try #require(hud.notice)
        let remaining = shown.destination == first.destination ? second : first
        #expect(hud.noticePhase == .visible && !hud.folded)
        #expect(shown.shortTitle(hideNames: hud.options.hideNames) == shown.provider.label)
        let ticket = hud.noticeTicket
        hud.dismissNotice(shown.id)
        #expect(hud.notice?.destination == remaining.destination && hud.noticePhase == .visible)
        hud.completeNoticeTransition(ticket)
        hud.dismissNotice(shown.id)
        #expect(hud.notice?.destination == remaining.destination)
        hud.choose(.chatgpt)
        #expect(hud.noticePhase == .visible && hud.noticeEdge == .top)
        let pane = try #require(hud.panelBounds)
        let pill = try #require(hud.pillBounds)
        #expect(pill.maxY <= pane.minY)
        hud.closePane()
        #expect(hud.noticePhase == .visible && hud.noticeEdge == .right)
        hud.activate(.chatgpt, destination: remaining.destination)
        #expect(destination == remaining.destination)
        #expect(hud.notice == nil && hud.noticePhase == .parked)
        #expect(store.replies.items.count == 1 && store.replies.items.first?.destination == shown.destination)
    }
}

extension HUDNoticePillTests {
    @Test func entireCameraContourRemainsLevelAndSettlesWithTheBead() {
        let camera = CGSize(width: 240, height: 40)
        for returning in [true, false] {
            let spring = HUDNoticeSpring(ticket: 1, returning: returning)
            #expect(spring.response(0) == 0 && spring.response(1) == 0)
            let curve = (0...240).map { spring.response(CGFloat($0) / 240) }
            let peak = curve.max() ?? 0
            #expect(peak > 0.48 && peak <= 1)
            #expect(zip(curve, curve.dropFirst()).allSatisfy { abs($0 - $1) < 0.07 })
            var invalid = 0
            for i in 0...240 {
                let p = CGFloat(i) / 240
                let scale = spring.cameraScale(p, size: camera)
                if !(1...1.05).contains(scale.width) || !(1...1.07).contains(scale.height) { invalid += 1 }
                let split = HUDNoticeSpring.stages(p, returning: returning)
                if split.split > 0, split.pill < 1 { invalid += 1 }
            }
            #expect(invalid == 0)
        }
        #expect(HUDNoticeSpring.stages(0.25, returning: true).pill == 0)
    }

    @MainActor @Test func longAndMultilineTitlesKeepBothEndsAndThePrivateSetting() {
        let name = "开头 🚀\n" + String(repeating: "今夜 · Atlas 🧑🏾‍💻 ", count: 1000) + "终点"
        let notice = HUDNotice(reply(project: name))
        let compact = notice.compactTitle(hideNames: false)
        #expect(compact.count <= 80 && !compact.contains("\n"))
        #expect(compact.hasPrefix("开头 🚀") && compact.hasSuffix("终点"))
        #expect(notice.shortTitle(hideNames: false) == name)
        #expect(notice.pillWidth(hideNames: false) == HUDPillGeometry.maximumWidth)
        #expect(notice.compactTitle(hideNames: true) == notice.provider.label)
    }
}

extension HUDNoticePillTests {
    @MainActor @Test func interruptionsKeepTheSameBeadThroughLandingAndAbsorption() async throws {
        _ = NSApplication.shared
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        let suite = "tokenlens.pill.carry." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var options = HUDOptions()
        options.chrome.glow = .off
        options.warnBelow = 0
        options.fadeSeconds = 15
        defaults.set(try JSONEncoder().encode(options), forKey: HUDOptions.defaultsKey)
        defaults.set(false, forKey: "hudWaitBanners")
        let settings = AppSettings(defaults: defaults, deepSeekKeyExists: { false })
        settings.hudEdge = HUDPosition.notch.rawValue
        let store = UsageStore(settings: settings, demo: true)
        let hud = EdgeHUDController(store: store, motionDisabled: false) { _, _ in Issue.record("Unexpected navigation") }
        defer { settings.hudEnabled = false }
        @MainActor func waitUntil(_ condition: () -> Bool) async throws {
            let due = Date.now.addingTimeInterval(4)
            while !condition() && .now < due { try await Task.sleep(for: .milliseconds(15)) }
            try #require(condition())
        }
        try await waitUntil { store.hasLoaded }
        let isolated = ReplySources(paths: [.codex: "/nonexistent/\(UUID().uuidString)"])
        store.replies.configure(isolated)
        let first = reply(project: "Atlas")
        let second = reply(project: "Beta", outcome: .completed)
        let third = reply(project: "Gamma", outcome: .interrupted)
        store.replies.ingest([first], sources: isolated)
        store.replies.apply([:], now: .now)
        try await waitUntil { hud.noticePhase == .entering }
        let arrival = hud.noticeTicket
        for index in 0..<7 {
            if index.isMultiple(of: 2) { hud.choose(.chatgpt) } else { hud.closePane() }
            #expect(hud.noticeTicket == arrival && hud.pillBounds != nil)
            try await Task.sleep(for: .milliseconds(43))
        }
        store.replies.ingest([second, third], sources: isolated)
        store.replies.apply([:], now: .now)
        try await waitUntil { hud.noticePhase == .visible }
        #expect(hud.noticeTicket == arrival && hud.notice?.destination == first.destination)
        let pane = try #require(hud.panelBounds)
        let pill = try #require(hud.pillBounds)
        #expect(pill.maxY <= pane.minY - HUDPillGeometry.gap + 1)
        hud.holdNotice(true)
        let remaining = hud.noticeCountdown.remaining(at: .now)
        #expect(hud.noticeCountdown.deadline == nil && remaining > .seconds(12))
        hud.holdNotice(false)
        hud.dismissNotice(HUDNotice(first).id)
        let departure = hud.noticeTicket
        #expect(hud.noticePhase == .retreating)
        hud.closePane()
        hud.completeNoticeTransition(arrival)
        hud.dismissNotice(HUDNotice(first).id)
        #expect(hud.noticeTicket == departure && hud.notice?.destination == first.destination)
        try await waitUntil { hud.noticePhase == .entering && hud.noticeTicket > departure }
        let midFlight = try #require(hud.notice)
        let survivor = midFlight.destination == third.destination ? second : third
        // A disappearing receipt must not replace the rendered payload
        // or reverse the curve midway through a morphological transition.
        let midTicket = hud.noticeTicket
        hud.dismissNotice(midFlight.id)
        #expect(hud.noticeTicket == midTicket && hud.noticePhase == .entering)
        try await waitUntil { hud.noticePhase == .visible && hud.notice?.destination == survivor.destination }
        hud.completeNoticeTransition(midTicket)
        #expect(hud.notice?.destination == survivor.destination)
        hud.dismissNotice(HUDNotice(survivor).id)
        try await waitUntil { hud.noticePhase == .parked && hud.pillBounds == nil }
        #expect(store.replies.items.count == 3 && hud.notice == nil)
    }
}

extension HUDNoticePillTests {
    @Test func theGlassOpensWhileStillAttachedToTheReceiver() throws {
        for edge in HUDPosition.allCases {
            let rail = CGRect(x: 400, y: 450, width: 220, height: 40)
            let frame = HUDPillGeometry.frame(edge: edge, rail: rail, visible: CGRect(x: 0, y: 0, width: 1400, height: 980),
                                              width: 242, flying: true)
            var formed = 0, pinched = 0, legible = 0
            var lastWaist: CGFloat?
            for sample in 0...180 {
                let pose = HUDPillGeometry.Pose(progress: CGFloat(sample) / 180, edge: edge, canvas: frame.size, width: 242, lead: 0)
                if let neck = HUDLiquidContact(pose, edge: edge) {
                    #expect(pose.ink == 0 && neck.distance <= HUDPillGeometry.gap + 0.01)
                    if neck.distance > 6 && neck.halfAttachment >= 6 && pose.alpha > 0.6 { legible += 1 }
                    #expect(CGRect(origin: .zero, size: frame.size).insetBy(dx: -0.01, dy: -0.01).contains(neck.path.boundingRect))
                    #expect(neck.path.boundingRect.contains(CGPoint(x: pose.body.midX, y: pose.body.midY)))
                    if neck.distance > 0.5 {
                        if let lastWaist, neck.halfAttachment < lastWaist { pinched += 1 }
                        lastWaist = neck.halfAttachment
                    }
                    formed += 1
                }
            }
            #expect(formed > 20 && pinched > 5 && legible >= 4)
        }
    }

    @Test func configurableTimeoutProtectsQuestionsAndLegacyMutes() throws {
        var p = HUDOptions()
        #expect(p.seconds(for: .completion) == 20 && p.seconds(for: .issue) == 20)
        #expect(p.seconds(for: .waiting) == 0)
        p.interaction.keepFailures = true
        p.interaction.keepQuestions = false
        p.fadeSeconds = 115
        let copy = HUDOptions.decode(try JSONEncoder().encode(p))
        #expect(copy.seconds(for: .waiting) == 115 && copy.seconds(for: .issue) == 0)
        p.automaticDismissal = false
        #expect(p.seconds(for: .lowQuota) == 0 && p.seconds(for: .waiting) == 0 && p.seconds(for: .completion) == 0)
        p.automaticDismissal = true
        #expect(p.seconds(for: .completion) == 115)
        p.interaction.firstPage = "sessions"
        #expect(p.firstSection == .sessions)
        p.chrome.showSessions = false
        #expect(p.firstSection == .glance)
        var legacy = HUDOptions()
        legacy.fadeSeconds = 0
        legacy.muted = [HomeProvider.claude.rawValue]
        var old = HUDOptions.decode(try JSONEncoder().encode(legacy))
        #expect(!old.automaticDismissal && !old.accepts(.claude) && old.interaction.keepQuestions)
        old.automaticDismissal = true
        #expect(old.seconds(for: .completion) == 20)
    }
}

extension HUDNoticePillTests {
    @Test func questionsSurviveReceiptBurstsAndMoveOnAsTheyAreResolved() {
        let now = Date()
        let waits = (0..<9).map {
            HUDNotice(AgentSignal(client: .codex, session: "check-\($0)", project: "Fixture",
                                  phase: .waiting, agents: 0, observed: now, since: now))
        }
        var queue = HUDNoticeQueue()
        queue.reconcile(waits)
        #expect(queue.queued.count == 9)
        queue.reconcile(Array(waits.suffix(2)))
        #expect(queue.current == waits[7])
        queue.dismiss(waits[7].id)
        queue.reconcile(Array(waits.suffix(2)))
        #expect(queue.current == waits[8])
        queue.reconcile([])
        #expect(queue.current == nil)
    }

    @MainActor @Test func protectedQuestionHasNoDeadlineAndResolvesWithClient() async throws {
        _ = NSApplication.shared
        let suite = "tokenlens.sticky." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        var options = HUDOptions()
        options.fadeSeconds = 1
        prefs.set(try JSONEncoder().encode(options), forKey: HUDOptions.defaultsKey)
        let settings = AppSettings(defaults: prefs, deepSeekKeyExists: { false })
        let store = UsageStore(settings: settings, demo: true)
        let hud = EdgeHUDController(store: store, motionDisabled: true) { _, _ in }
        defer { settings.hudEnabled = false }
        let now = Date()
        let question = AgentSignal(client: .codex, session: "demo-question", project: "Atlas",
                                   phase: .waiting, agents: 0, observed: now, since: now)
        store.consent.replaceCodex(sessions: [question], spans: [])
        try await Task.sleep(for: .milliseconds(1250))
        #expect(hud.notice?.kind == .waiting && hud.noticePhase == .visible)
        #expect(hud.noticeCountdown.seconds == 0 && hud.noticeCountdown.deadline == nil)
        store.consent.replaceCodex(sessions: [], spans: [])
        let timeout = Date.now.addingTimeInterval(1)
        while hud.notice != nil && Date.now < timeout { try await Task.sleep(for: .milliseconds(15)) }
        #expect(hud.notice == nil && hud.noticePhase == .parked)
    }
}


extension HUDNoticePillTests {
    @MainActor @Test func seenOrNewTurnDoesNotDismissAnAlreadyVisibleReceipt() async throws {
        _ = NSApplication.shared
        let suite = "tokenlens.receipt.persist." + UUID().uuidString
        let d = try #require(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        var options = HUDOptions()
        options.fadeSeconds = 30
        options.interaction.keepFailures = false
        d.set(try JSONEncoder().encode(options), forKey: HUDOptions.defaultsKey)
        d.set(false, forKey: "hudWaitBanners")
        let settings = AppSettings(defaults: d, deepSeekKeyExists: { false })
        settings.hudEdge = HUDPosition.top.rawValue
        let store = UsageStore(settings: settings, demo: true)
        let hud = EdgeHUDController(store: store, motionDisabled: true) { _, _ in }
        defer { settings.hudEnabled = false }
        let limit = Date.now.addingTimeInterval(8)
        while !store.hasLoaded && .now < limit { try await Task.sleep(for: .milliseconds(20)) }
        let sources = ReplySources(paths: [.codex: "/nonexistent/\(UUID().uuidString)"])
        store.replies.configure(sources)
        for outcome in [WorkReply.Outcome.completed, .failed] {
            let row = reply(project: "demo", outcome: outcome)
            store.replies.ingest([row], sources: sources)
            store.replies.apply([:], now: .now)
            let deadline = Date.now.addingTimeInterval(1.5)
            while hud.notice == nil && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            let shown = try #require(hud.notice)
            #expect(shown.id == HUDNotice(row).id && hud.noticePhase == .visible)
            let ticket = hud.noticeTicket
            #expect(hud.noticeCountdown.seconds == 30)
            if outcome == .completed {
                store.replies.apply([row.id: .seen], now: .now)
            } else {
                let next = WorkReply(client: row.client, session: row.session, turn: UUID().uuidString,
                                     project: row.project, date: .now, outcome: .running)
                store.replies.ingest([next], sources: sources)
            }
            try await Task.sleep(for: .milliseconds(80))
            #expect(!store.replies.items.contains { $0.id == row.id })
            #expect(hud.notice?.id == shown.id && hud.noticeTicket == ticket)
            let rail = try #require(hud.railBounds)
            for _ in 0..<3 {
                hud.choose(.chatgpt)
                let pane = try #require(hud.panelBounds)
                let pill = try #require(hud.pillBounds)
                #expect(pane.height > rail.height && pill.maxY <= pane.minY)
                #expect(hud.railBounds == rail)
                hud.closePane()
                #expect(hud.panelBounds == rail)
                #expect(hud.notice?.id == shown.id && hud.noticePhase == .visible)
                #expect(hud.noticeCountdown.remaining(at: .now) > .seconds(20))
            }
            hud.dismissNotice(shown.id)
            #expect(hud.notice == nil)
        }
    }

    @MainActor @Test func stationarySurfaceIgnoresRecreatedDesktopTrackingAreas() async throws {
        _ = NSApplication.shared
        let suite = "tokenlens.desktop." + UUID().uuidString
        let d = try #require(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        var options = HUDOptions()
        options.enterMS = 0
        d.set(try JSONEncoder().encode(options), forKey: HUDOptions.defaultsKey)
        let settings = AppSettings(defaults: d, deepSeekKeyExists: { false })
        settings.hudEdge = HUDPosition.notch.rawValue
        let store = UsageStore(settings: settings, demo: true)
        let hud = EdgeHUDController(store: store, motionDisabled: true) { _, _ in }
        defer { settings.hudEnabled = false }
        let anchor = try #require(hud.railBounds)
        let away = CGPoint(x: anchor.midX, y: anchor.minY - 300)
        hud.trackedPointer(true, detail: false, location: away)
        try await Task.sleep(for: .milliseconds(50))
        #expect(!hud.revealed && hud.hover == nil)
        hud.showFromMenu()
        let full = try #require(hud.panelBounds)
        let ticket = hud.transitionID
        #expect(hud.revealed && hud.pinned && full.height > anchor.height && hud.railBounds == anchor)
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        #expect(hud.revealed && hud.pinned && hud.transitionID == ticket)
        #expect(hud.panelBounds == full && hud.railBounds == anchor)
        hud.closePane()
        #expect(hud.panelBounds == anchor)
    }

    @Test func resolvedQuestionCannotBePreservedAsAnUnreadMessage() {
        let pending = AgentSignal(client: .codex, session: "s", project: "A", phase: .waiting,
                                  agents: 0, observed: .now, since: .now)
        let wait = HUDNotice(pending)
        let receipt = HUDNotice(reply(project: "A"))
        var queue = HUDNoticeQueue()
        queue.reconcile([receipt])
        queue.reconcile([wait], preserving: receipt)
        #expect(queue.current == wait && queue.queued.count == 2)
        queue.reconcile([], preserving: receipt)
        #expect(queue.current == receipt)
        queue.dismiss(receipt.id)
        queue.reconcile([], preserving: receipt)
        #expect(queue.current == nil)
        queue.reconcile([wait])
        queue.reconcile([], preserving: wait)
        #expect(queue.current == nil)
    }
}
