import AppKit
import SwiftUI
import Testing

@testable import TokenLens

@MainActor
struct PetStudioTests {
    private final class Clock { var now = 100.0 }

    @Test func inlineUsageFitsNarrowAndWidePanesWithoutClippingWaits() throws {
        _ = NSApplication.shared
        let domain = "tokenlens.tests.pet-usage." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let settings = AppSettings(defaults: defaults)
        let model = PetModel(store: UsageStore(settings: settings, demo: true), test: true)
        model.refresh()

        let page = NSHostingController(rootView: PetLensPage(m: model, p: model.prefs)
            .environment(settings).environment(model.store).environment(\.motionDisabled, true))
        let pantry = NSHostingController(rootView: PetPantry(m: model).environment(settings))
        for width: CGFloat in [360, 950] {
            let pane = CGSize(width: width, height: 420)
            var previous: CGFloat = 0
            for count in [1, 2, 3] {
                model.waits = (0..<count).map { _ in
                    AgentSignal(client: .codex, session: UUID().uuidString, project: "Demo",
                                phase: .waiting, agents: 0, observed: .now, since: .now)
                }
                // Extra rows belong to the main scroll view, never to a second scrolling card.
                let waits = NSHostingController(rootView: PetWaits(m: model)
                    .fixedSize(horizontal: false, vertical: true).environment(settings))
                let size = waits.sizeThatFits(in: pane)
                #expect(size.height > previous && size.width <= width)
                previous = size.height
                let viewport = page.sizeThatFits(in: pane)
                #expect(viewport.width == width && viewport.height <= pane.height)
            }
            let food = pantry.sizeThatFits(in: pane)
            #expect(food.width == width && food.height <= pane.height)
        }
    }

    @Test func everyButtonUsesAnExistingRigAndAllGazeDirectionsAreReachable() {
        let atlas = PetAtlas.shared
        let scenarios = PetScenario.allCases.map(PetCue.scenario)
        let dances = atlas.items.map(PetCue.action)
        let foods = PetSnack.pantry.flatMap { food in
            PetCue.Appetite.allCases.map { PetCue.treat(food, when: $0) }
        }
        let stories = PetStory.all.flatMap { PetCue.story($0, atlas: atlas) }
        let directions = (0..<16).map { PetCue.look($0) }
        #expect(dances.map(\.key) == atlas.items.map(\.key))
        #expect(directions.compactMap(\.gaze) == Array(0..<16))
        #expect(foods.count == 24)
        #expect(Set(foods.map(\.id)).count == foods.count)
        #expect(stories.count == PetStory.all.reduce(0) { $0 + $1.keys.count })
        #expect(Set(scenarios.map(\.id)).count == scenarios.count)
        for cue in scenarios + dances + foods + stories + directions + PetCue.daily {
            #expect(atlas.all[cue.key] != nil)
            #expect(cue.duration > 0 && !cue.message.isEmpty)
        }
        #expect(PetCue.scenario(.input).key == "ask")
        #expect(PetCue.scenario(.authorization).key == "permit")
        #expect(PetCue.scenario(.quota).isAlert)
    }

    @Test func changingSpeedDoesNotResetThePoseOrLeakIntoTheNextScene() {
        let clock = Clock()
        let debug = PetDebug { clock.now }
        var updates: [String] = []
        debug.onChange = { updates.append($0?.id ?? "stop") }
        debug.play([.scenario(.thinking), .scenario(.authorization)])
        clock.now += 2
        debug.speed = 0.5
        #expect(debug.elapsed(at: clock.now) == 2)
        clock.now += 4
        #expect(debug.elapsed(at: clock.now) == 4)
        debug.speed = 4
        #expect(debug.rate == 1.5 && debug.elapsed(at: clock.now) == 4)
        clock.now += 2
        debug.tick(clock.now)
        #expect(debug.index == 1 && debug.elapsed(at: clock.now) == 0)
        debug.stop()
        debug.stop()
        #expect(debug.current == nil)
        #expect(updates == ["thinking", "authorization", "stop"])
        debug.replay()
        #expect(debug.current?.id == "thinking" && debug.index == 0)
    }

    @Test func virtualPointerLoopsAtNormalSpeedAndRestoresPlaybackSpeedOnExit() {
        let clock = Clock()
        let debug = PetDebug { clock.now }
        debug.speed = 0.5
        debug.loop = true
        debug.play(.scenario(.pounce))
        #expect(debug.rate == 1)
        clock.now += 3
        debug.tick(clock.now)
        #expect(debug.current?.id == "pounce")
        #expect(debug.elapsed(at: clock.now) == 0)
        debug.loop = false
        clock.now += 3
        debug.tick(clock.now)
        #expect(debug.current == nil && debug.rate == 0.5)
        debug.play(.scenario(.quota))
        debug.play(.scenario(.input))
        #expect(debug.count == 1 && debug.current?.id == "input")
        debug.stop()
        clock.now += 60
        debug.tick(clock.now)
        #expect(debug.current == nil)
    }
}
