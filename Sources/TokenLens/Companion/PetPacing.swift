import Foundation

/// Screen sleep, computer sleep and user switching can overlap. A single
/// wake notification must never resume pointer tracking on a locked display.
struct PetClock {
    enum Pause { case display, computer, session, lock }
    enum Work: Equatable {
        case stopped, render, focusDeadline(Date)
    }

    var pauses: Set<Pause> = []
    private var previousFrame = -Double.infinity

    /// A display link can exceed its preferred rate on an external display.
    /// Keep the cost of drawing bounded even when the compositor ignores it.
    mutating func shouldDraw(at time: Double, rate: Int) -> Bool {
        guard rate > 0 else { return false }
        if rate <= 30, time >= previousFrame, time - previousFrame + 0.002 < 1 / Double(rate) {
            return false
        }
        previousFrame = time
        return true
    }

    func work(visible: Bool, focusDue: Date?) -> Work {
        guard pauses.isEmpty else { return .stopped }
        if visible { return .render }
        if let focusDue { return .focusDeadline(focusDue) }
        return .stopped
    }

    static func rate(native: Int, animating: Bool, tracking: Bool, conserving: Bool) -> Int {
        // Gaze steps are at least 85 ms apart. Typing or moving the cursor
        // anywhere on the desktop should not drive a 120 Hz animation.
        let limit = min(120, max(1, native))
        if animating { return min(limit, conserving ? 30 : 120) }
        if tracking { return min(limit, 30) }
        return min(limit, conserving ? 10 : 15)
    }
}

/// Automatic states have one entrance and a quiet middle. Only an explicit
/// replay or a one-off performance traverses a whole exposure sheet again.
enum PetPacing {
    static func delay(_ level: Int, roll: Double) -> Double {
        let f = min(1, max(0, roll))
        switch level {
        case 1: return 90 + f * 90
        case 2: return 45 + f * 45
        default: return .infinity
        }
    }

    static func hold(_ key: String, age: Double, span: Double) -> Double {
        guard age > 0, span > 0, age.isFinite else { return 0 }
        func sweep(_ from: Double, _ to: Double, _ start: Double, _ length: Double, _ t: Double) -> Double {
            let f = min(1, max(0, (t - start) / length))
            return from + (to - from) * (f * f * (3 - 2 * f))
        }
        if key == "idle" {
            // Three unequal gaps; preserve the original blink at its native speed.
            var clock = age.truncatingRemainder(dividingBy: 22.5)
            for gap in [6.3, 9.1, 7.1] {
                if clock < gap {
                    return min(span * 0.92, max(0, span * 0.445 + clock - gap + 0.69))
                }
                clock -= gap
            }
            return 0
        }
        let rest: Double, peak: Double, settle: Double, interval: Double, pulse: Double
        switch key {
        case "think":
            // Finger on chin, brief eye closure, then return to the same pose.
            (rest, peak, settle, interval, pulse) = (0.32, 0.53, 1.22, 7.8, 0.49)
        case "memo":
            (rest, peak, settle, interval, pulse) = (0.23, 0.55, 0.78, 6.2, 0.57)
        case "ask", "waiting":
            (rest, peak, settle, interval, pulse) = (0.222, 0.43, 0.84, 10.9, 0.64)
        case "permit":
            (rest, peak, settle, interval, pulse) = (0.218, 0.46, 0.87, 9.5, 0.62)
        case "bonus3-0":
            (rest, peak, settle, interval, pulse) = (0.30, 0.57, 0.77, 12.3, 0.84)
        case "bonus4-2":
            (rest, peak, settle, interval, pulse) = (0.52, 0.735, 1.73, 13.4, 1.3)
        default:
            return min(age, span * 0.78)
        }
        if age < settle { return span * sweep(0, rest, 0, settle, age) }
        let t = (age - settle).truncatingRemainder(dividingBy: interval)
        let offset = interval - 2 * pulse - 0.18
        let weight = sweep(0, 1, offset, pulse, t) - sweep(0, 1, offset + pulse + 0.15, pulse, t)
        return span * (rest + (peak - rest) * weight)
    }
}

/// Treat quick successive tool calls as a single stretch of work.
struct PetWorkRhythm {
    private(set) var action = "think"
    private(set) var busy = false
    private var candidate = ""
    private var changedAt = 0.0
    private var enteredAt = 0.0
    private var finishedAt: Double?
    private var lastCelebration = -Double.infinity

    mutating func observe(_ phase: AgentSignal.Phase, at time: Double) -> Bool {
        if phase == .waiting {
            busy = false
            finishedAt = nil
            return false
        }
        if phase == .idle {
            guard busy else { return false }
            if finishedAt == nil { finishedAt = time }
            guard time - (finishedAt ?? time) >= 2.2 else { return false }
            busy = false
            guard time - enteredAt >= 6, time - lastCelebration >= 45 else { return false }
            lastCelebration = time
            return true
        }
        finishedAt = nil
        let desired = phase == .tool ? "memo" : phase == .reviewing ? "bonus3-0" : "think"
        if !busy {
            busy = true
            enteredAt = time
            action = "think"
            candidate = ""
        }
        if desired != candidate {
            candidate = desired
            changedAt = time
        }
        if time - changedAt > 4.5 && time - enteredAt > 8 { action = candidate }
        return false
    }
}
