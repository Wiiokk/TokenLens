import AppKit
import Foundation
import Testing
@testable import TokenLens

@Suite(.serialized) struct HUDGlowTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func signal(_ phase: AgentSignal.Phase, _ client: Client = .codex,
                        age: TimeInterval = 1, remaining: TimeInterval = 24, now: Date = Self.now) -> AgentSignal {
        AgentSignal(client: client, session: "work", project: "", phase: phase, agents: 0,
                    observed: now.addingTimeInterval(-age), since: now.addingTimeInterval(-age),
                    expires: now.addingTimeInterval(remaining))
    }

    @Test func oldLightSettingsMigrateWithoutReEnablingOrOverwritingEitherState() throws {
        var options = HUDOptions()
        #expect(options.chrome.idleLight == .idle)
        #expect(options.chrome.workingLight == .working)
        #expect(options.chrome.workingLight.moves && options.chrome.workingLight.pulses)
        #expect(!options.chrome.idleLight.moves && options.chrome.idleLight.pulses)
        #expect(options.chrome.idleLight.first == 0x103BDF)
        options.chrome.glow = .off
        options.chrome.seconds = 24
        options.chrome.surface = .clear
        options.show(.antigravity, false)
        let data = try JSONEncoder().encode(options)
        #expect(!String(decoding: data, as: UTF8.self).contains("activeRecipe"))
        var restored = HUDOptions.decode(data)
        #expect(restored == options)
        #expect(!restored.chrome.workingLight.emitsLight && !restored.chrome.idleLight.emitsLight)
        restored.chrome.workingLight.mode = .duo
        restored.chrome.workingLight.first = 0x010203
        restored.chrome.workingLight.second = 0xFCADEF
        restored.chrome.workingLight.reversed = true
        restored.chrome.workingLight.coverage = 140
        restored.chrome.workingLight.depth = 140
        restored.chrome.workingLight.seconds = -1
        restored.chrome.idleLight.coverage = 0
        #expect(!restored.chrome.idleLight.emitsLight)
        restored.chrome.lightRules.hold = -2
        restored.chrome.lightRules.transitionMS = 5000
        restored.chrome.lightRules.scope = .selected
        let saved = HUDOptions.decode(try JSONEncoder().encode(restored))
        #expect(saved == restored)
        #expect(saved.chrome.workingLight.moves)
        #expect(saved.chrome.workingLight.depth == 90 && saved.chrome.workingLight.coverage == 100)
        #expect(saved.chrome.workingLight.seconds == 3)
        #expect(saved.chrome.idleLight.coverage == 8 && saved.chrome.idleLight.mode == .off)
        #expect(saved.chrome.lightRules.hold == 0 && saved.chrome.lightRules.transitionMS == 2000)
        #expect(saved.chrome.surface == .clear && !saved.providers.contains(.antigravity))
    }

    @Test func sourceScopeUsesLiveWorkAndIgnoresReplaysAndUnansweredPromptsByDefault() {
        var rules = HUDGlowRules()
        func until(_ signals: [AgentSignal]) -> Date? {
            rules.lastExpiry(signals, visible: [.chatgpt, .claude], selected: .claude, now: Self.now)
        }
        #expect(until([]) == nil)
        #expect(until([signal(.idle), signal(.working, age: -1), signal(.tool, remaining: 0),
                       signal(.waiting), signal(.working, .harness)]) == nil)
        for phase in [AgentSignal.Phase.working, .reviewing, .tool] {
            #expect(until([signal(phase)]) == Self.now.addingTimeInterval(24))
        }
        let many = [signal(.working, remaining: 10), signal(.tool, .claudeCode, remaining: 6),
                    signal(.working, .antigravity, remaining: 30)]
        #expect(until(many) == Self.now.addingTimeInterval(10))
        rules.scope = .selected
        #expect(until(many) == Self.now.addingTimeInterval(6))
        rules.scope = .all
        #expect(until(many) == Self.now.addingTimeInterval(30))
        rules.includeWaiting = true
        #expect(until([signal(.waiting)]) != nil)
    }

    @Test func lastTaskStartsOneGracePeriodAndASecondTaskCanReverseIt() {
        var light = HUDGlowActivity()
        let t = Self.now
        let end = t.addingTimeInterval(24)
        #expect(light.reconcile(expires: nil, hold: 2, now: t) == nil)
        #expect(!light.working)
        #expect(light.reconcile(expires: end, hold: 2, now: t) == end)
        for delta in [1.0, 1.1, 1.5, 2.8] {
            #expect(light.reconcile(expires: nil, hold: 2, now: t.addingTimeInterval(delta)) == t.addingTimeInterval(3))
            #expect(light.working)
        }
        #expect(light.reconcile(expires: end, hold: 2, now: t.addingTimeInterval(2.9)) == end)
        #expect(light.reconcile(expires: nil, hold: 2, now: end) == end.addingTimeInterval(2))
        #expect(light.reconcile(expires: nil, hold: 2, now: end.addingTimeInterval(2)) == nil)
        #expect(!light.working)
        _ = light.reconcile(expires: end, hold: 0, now: t)
        #expect(light.reconcile(expires: nil, hold: 0, now: t) == nil)
        #expect(!light.working)
    }

    @MainActor @Test func lightReturnsFromOneEdgeAndSettlesWithoutAVisibleSeam() throws {
        for shape in [CGSize(width: 356, height: 60), CGSize(width: 58, height: 294)] {
            for coverage in [8, 35, 100] {
                var profile = HUDGlowProfile.working
                profile.coverage = coverage
                let sweep = HUDIgnition(canvas: shape, rail: 240, profile: profile)
                let mask = sweep.mask(duration: 1.8)
                let motion = try #require(mask.animation(forKey: "kindle") as? CAKeyframeAnimation)
                #expect(motion.duration == 1.8 && motion.repeatCount == 0)
                let left = (sweep.length - sweep.span) / 2
                let right = left + sweep.span
                #expect(sweep.tip(at: 0) < left && sweep.tip(at: 1) > right)
                #expect(sweep.tip(at: 0.30) < sweep.length / 2)
                #expect(sweep.tip(at: 0.72) > sweep.length / 2)
                let steps = (0...500).map { sweep.tip(at: CGFloat($0) / 500) }
                #expect(steps == steps.sorted())
                #expect(steps[300] - steps[200] > 2 * (steps[100] - steps[0]))
                #expect(steps[300] - steps[200] > 2 * (steps[500] - steps[400]))
                let final = sweep.vertical ? mask.frame.minY : sweep.length - mask.frame.maxX
                #expect(final <= left + 0.001)
                #expect(sweep.tip(at: 0.12) >= left && sweep.tip(at: 0.80) <= right)
                #expect(sweep.tip(at: 1) - 0.12 * sweep.feather >= right)
                let finalColors = try #require(mask.colors as? [CGColor])
                #expect(finalColors.prefix(5).allSatisfy { $0.alpha == 1 })
            }
        }
    }

    @Test func olderGlowSettingsKeepTheirOverridesAndGetTheNewReturnTime() throws {
        var rules = HUDGlowRules()
        rules.transitionMS = 500
        let before = try JSONEncoder().encode(rules)
        #expect(!String(decoding: before, as: UTF8.self).contains("returnDurationMS"))
        var restored = try JSONDecoder().decode(HUDGlowRules.self, from: before)
        #expect(restored.relightMS == 1800 && restored.transitionMS == 500)
        restored.relightMS = 9999
        let saved = try JSONDecoder().decode(HUDGlowRules.self, from: JSONEncoder().encode(restored))
        #expect(saved.relightMS == 3600)
        restored.relightMS = -100
        #expect(restored.relightMS == 0)
    }

    @MainActor @Test func aSingleEmitterRetargetsWithoutRebuildingAnIdenticalCycle() {
        for vertical in [false, true] {
            let ribbon = HUDLightRibbon()
            let frame = CGRect(x: 0, y: 0, width: vertical ? 60 : 356, height: vertical ? 356 : 60)
            ribbon.place(in: frame, span: 240)
            let idle = HUDGlowProfile.idle
            let active = HUDGlowProfile.working
            #expect(idle.apertureScale(rail: 240, canvas: 356) * 356 < 66)
            #expect(active.apertureScale(rail: 240, canvas: 356) > 3.125)
            ribbon.apply(idle, animated: true, duration: 0.9)
            #expect(ribbon.breathing && !ribbon.flowing)
            ribbon.apply(active, animated: true, duration: 0.9)
            #expect(ribbon.flowing && ribbon.breathing)
            let spread = ribbon.layer.sublayers?.first?.mask?.animation(forKey: "transform")
            #expect(spread?.duration == 0.9)
            ribbon.apply(active, animated: true, duration: 0.05)
            #expect(ribbon.layer.sublayers?.first?.mask?.animation(forKey: "transform")?.duration == 0.9)
            ribbon.apply(idle, animated: true, duration: 0.6)
            #expect(!ribbon.flowing && ribbon.breathing)
            ribbon.apply(active, animated: false, duration: 0.9)
            #expect(!ribbon.animating)
            ribbon.stop()
            #expect(!ribbon.animating)
        }
    }

    @MainActor @Test func startingWorkUsesTheDirectionalFrontAndCancelsOnExpand() async throws {
        _ = NSApplication.shared
        let halo = HUDHalo()
        defer { halo.hide() }
        var style = HUDChrome()
        style.lightRules.transitionMS = 300
        let rect = CGRect(x: -16000, y: -16000, width: 230, height: 40)
        halo.update(frame: rect, attached: true, pill: false, style: style, scale: 2, animated: true, working: false)
        try await Task.sleep(for: .milliseconds(1020))
        #expect(halo.phase == .running)
        halo.update(frame: rect, attached: true, pill: false, style: style, scale: 2,
                    animated: true, working: true, stateChange: true)
        #expect(halo.phase == .igniting)
        halo.hide()
        try await Task.sleep(for: .milliseconds(440))
        #expect(halo.phase == .hidden && !halo.hasRunningAnimations)
    }

    @MainActor @Test func offMeansNoWindowOrAnimationsEvenAfterAnInterruptedFade() async throws {
        _ = NSApplication.shared
        let halo = HUDHalo()
        defer { halo.hide() }
        var style = HUDChrome()
        style.idleLight.mode = .off
        style.lightRules.transitionMS = 200
        func show(_ active: Bool, animated: Bool = true) {
            halo.update(frame: CGRect(x: -2000, y: -800, width: 213, height: 36), attached: true, pill: false,
                        style: style, scale: 2, animated: animated, working: active, stateChange: true)
        }
        show(false)
        #expect(!halo.isVisible)
        show(true)
        try await Task.sleep(for: .milliseconds(400))
        show(false)
        try await Task.sleep(for: .milliseconds(60))
        show(true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(halo.isVisible && halo.hasRunningAnimations)
        show(false)
        try await Task.sleep(for: .milliseconds(300))
        #expect(!halo.isVisible && !halo.hasRunningAnimations)
        show(true, animated: false)
        #expect(halo.isVisible && !halo.hasRunningAnimations)
        show(false, animated: false)
        #expect(!halo.isVisible)
    }

    @MainActor @Test func controllerReactsToActualTasksWhileHiddenAndTimesOutSilentSources() async throws {
        _ = NSApplication.shared
        let name = "lens.glow.tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var options = HUDOptions()
        options.chrome.idleLight.mode = .off
        options.chrome.lightRules.scope = .selected
        options.chrome.lightRules.hold = 0
        options.pinnedSource = HomeProvider.chatgpt.rawValue
        defaults.set(try JSONEncoder().encode(options), forKey: HUDOptions.defaultsKey)
        defaults.set(false, forKey: "hudWaitBanners")
        let settings = AppSettings(defaults: defaults, deepSeekKeyExists: { false })
        settings.hudEdge = HUDPosition.top.rawValue
        let store = UsageStore(settings: settings, demo: true)
        let deadline = Date.now.addingTimeInterval(6)
        while !store.hasLoaded && Date.now < deadline { try await Task.sleep(for: .milliseconds(25)) }
        store.consent.apply(ConsentLedger())
        let controller = EdgeHUDController(store: store, motionDisabled: true) { _, _ in }
        defer { settings.hudEnabled = false }
        #expect(!controller.haloVisible && !controller.taskLightActive)
        var ledger = ConsentLedger()
        _ = ledger.apply(signal(.tool, .claudeCode, now: .now))
        store.consent.apply(ledger)
        try await Task.sleep(for: .milliseconds(65))
        #expect(!controller.haloVisible)
        controller.choose(.claude)
        #expect(controller.taskLightActive && !controller.haloVisible)
        controller.closePane()
        #expect(controller.haloVisible)
        controller.choose(.chatgpt)
        _ = ledger.apply(signal(.working, remaining: 0.52, now: .now))
        store.consent.apply(ledger)
        try await Task.sleep(for: .milliseconds(70))
        #expect(controller.taskLightActive && !controller.haloVisible)
        controller.closePane()
        #expect(controller.haloVisible)
        try await Task.sleep(for: .milliseconds(610))
        #expect(!controller.haloVisible && !controller.taskLightActive)
    }
}
