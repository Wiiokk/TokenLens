import Foundation
import Testing

@testable import TokenLens

struct PetPacingTests {
    @Test func aHiddenCompanionKeepsOnlyAnExplicitFocusDeadline() {
        let due = Date(timeIntervalSinceReferenceDate: 900)
        let clock = PetClock()
        #expect(clock.work(visible: false, focusDue: nil) == .stopped)
        #expect(clock.work(visible: false, focusDue: due) == .focusDeadline(due))
        #expect(clock.work(visible: true, focusDue: due) == .render)
        #expect(clock.work(visible: true, focusDue: nil) == .render)
    }

    @Test func screenWakeCannotResumeInteractionDuringLockOrUserSwitch() {
        var clock = PetClock()
        clock.pauses = [.lock, .computer, .display, .session]
        for reason in [PetClock.Pause.display, .computer, .lock, .session] {
            #expect(clock.work(visible: true, focusDue: nil) == .stopped)
            #expect(clock.work(visible: false, focusDue: Date()) == .stopped)
            clock.pauses.remove(reason)
        }
        #expect(clock.work(visible: true, focusDue: nil) == .render)
    }

    @Test func fullRefreshIsReservedForActiveMotion() {
        for native in [60, 90, 120, 144] {
            #expect(PetClock.rate(native: native, animating: false, tracking: false, conserving: false) == 15)
            #expect(PetClock.rate(native: native, animating: false, tracking: true, conserving: false) == 30)
            #expect(PetClock.rate(native: native, animating: true, tracking: true, conserving: false) == min(native, 120))
            #expect(PetClock.rate(native: native, animating: true, tracking: false, conserving: true) == 30)
            #expect(PetClock.rate(native: native, animating: false, tracking: false, conserving: true) == 10)
        }
        #expect(PetClock.rate(native: 24, animating: true, tracking: false, conserving: false) == 24)
    }

    @Test func aFixedRateDisplayCannotForceHighFrequencyIdleDrawing() {
        for rate in [10, 15, 30, 120] {
            var clock = PetClock()
            let draws = (0..<1200).filter { clock.shouldDraw(at: Double($0) / 120, rate: rate) }
            #expect(draws.count == rate * 10)
        }
        var clock = PetClock()
        let idle = clock.shouldDraw(at: 1, rate: 10)
        let repeated = clock.shouldDraw(at: 1.010, rate: 10)
        let resumed = clock.shouldDraw(at: 1.015, rate: 120)
        #expect(idle && !repeated && resumed)
    }

    @Test func sustainedActionsStartAtZeroAndRemainInsideTheirClip() {
        let clips: [(String, Double)] = [
            ("idle", 3.865), ("think", 3.3), ("memo", 2.2), ("waiting", 1.855),
            ("ask", 2.5), ("permit", 2.8), ("bonus3-0", 1.025), ("bonus4-2", 3.58),
        ]
        for (key, span) in clips {
            #expect(PetPacing.hold(key, age: 0, span: span) == 0)
            let ages = [span - 0.001, span, span + 0.001, 2 * span, 3600]
                + (0...1800).map { Double($0) / 10 }
            let staysInClip = ages.allSatisfy { age in
                let t = PetPacing.hold(key, age: age, span: span)
                return t >= 0 && t < span
            }
            #expect(staysInClip, "Invalid playhead for \(key)")
        }
    }

    @Test func thinkingRestsOnTheChinWithoutRepeatingTheOpeningOrIdea() {
        let span = 3.3
        let samples = (0...(177 * 30)).map { tick in
            PetPacing.hold("think", age: 3 + Double(tick) / 30, span: span)
        }
        #expect(samples.allSatisfy { (0.25 * span...0.60 * span).contains($0) })

        // Inspect ten seconds at display cadence, independent of wall-clock scheduling.
        let window = samples.prefix(301)
        let held = zip(window, window.dropFirst()).filter { abs($0 - $1) < 0.000001 }.count
        #expect(held > 150)
        #expect(held < 300)
    }

    @Test func automaticPerformancesRespectTheSelectedFrequency() {
        for step in 0...100 {
            let roll = Double(step) / 100
            #expect(PetPacing.delay(0, roll: roll) == Double.infinity)
            #expect((90.0...180.0).contains(PetPacing.delay(1, roll: roll)))
            #expect((45.0...90.0).contains(PetPacing.delay(2, roll: roll)))
        }
        for level in [1, 2] {
            #expect(PetPacing.delay(level, roll: 0) < PetPacing.delay(level, roll: 1))
        }
    }
}

extension PetPacingTests {
    @Test func shortGapsAndBriefToolsDoNotRestartTheShow() {
        var r = PetWorkRhythm()
        func step(_ phase: AgentSignal.Phase, _ at: Double, finished: Bool = false) {
            let signaled = r.observe(phase, at: at)
            #expect(signaled == finished)
        }
        step(.working, 0)
        step(.tool, 3)
        step(.working, 5)
        step(.idle, 8)
        #expect(r.busy && r.action == "think")
        step(.tool, 9)
        step(.tool, 14)
        #expect(r.action == "memo")
        step(.idle, 16)
        step(.idle, 19, finished: true)
        #expect(!r.busy)
        step(.idle, 20)
        step(.working, 22)
        step(.idle, 30)
        step(.idle, 33)
        step(.working, 68)
        step(.waiting, 76)
        step(.idle, 80)
        #expect(!r.busy)
    }
}
