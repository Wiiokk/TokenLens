import AppKit
import QuartzCore

// All distances below are fractions of the pet height. Original drawings stay rigid.
struct PetMotion {
    var dx = 0.0, dy = 0.0
    var mark: String?
    init(_ k: String, _ f: PetSprite, _ seconds: Double, _ span: Double, quiet: Bool = false) {
        dy = f.dy
        guard !quiet else { return }
        let t = max(0, seconds).truncatingRemainder(dividingBy: span)
        let u = t / span
        let a = u * 2 * Double.pi
        func hop(_ start: Double, _ end: Double, _ height: Double) -> Double {
            let p = min(1, max(0, (u - start) / (end - start)))
            return height * 4 * p * (1 - p)
        }
        switch k {
        case "pounce":
            // The window travels to the cursor. The drawing lands before contact.
            dy = hop(0.42 / span, 0.95 / span, 0.134)
        case "think":
            dx = 0.009 * sin(a)
            dy = hop(0.51, 0.79, 0.016)
            if u > 0.49 && u < 0.84 { mark = "sparkle" }
        case "ask":
            dx = 0.021 * sin(a)
            dy = hop(0.16, 0.48, 0.021) + hop(0.61, 0.92, 0.016)
        case "permit":
            dx = 0.009 * sin(2 * a)
            dy = hop(0.23, 0.72, 0.012)
        case "quota":
            dx = 0.012 * sin(6 * a) * pow(sin(a / 2), 4)
        case "coffee", "cake", "carrot", "memo":
            dx = 0.011 * sin(a)
            dy = 0.007 * pow(sin((k == "memo" ? 3 : 2) * a), 2)
            if k != "memo" { mark = "heart.fill" }
        case "fish", "shy", "kiss":
            dx = 0.022 * sin(a)
            dy = hop(0.18, 0.48, 0.015) + hop(0.56, 0.88, 0.025)
            if k != "shy" { mark = "heart.fill" }
        case "birthday", "moon", "mail", "wink", "salute":
            dx = 0.014 * sin(a)
            dy = hop(0.21, 0.74, k == "salute" ? 0.015 : 0.033)
            mark = k == "birthday" || k == "moon" ? "star.fill" : "sparkle"
        case "sneeze":
            dy = hop(0.11, 0.40, 0.024) + hop(0.58, 0.80, 0.045)
            dx = -0.031 * sin(2 * a) * hop(0.52, 0.78, 1)
        case "peek", "listen", "drift":
            dx = (k == "peek" ? 0.045 : 0.018) * sin(a)
            dy = 0.009 * (1 - cos(a))
        case "nod", "bow", "curtsey":
            dy = (k == "nod" ? 0.016 : 0.011) * pow(sin((k == "nod" ? 2 : 1) * a), 2)
            if k == "curtsey" { mark = "sparkle" }
        case "shake": dx = 0.023 * sin(3 * a) * pow(sin(a / 2), 2)
        case "twirl", "wiggle", "flutter":
            dx = (k == "wiggle" ? 0.026 : 0.043) * sin(a)
            dy = hop(0.1, 0.43, 0.04) + hop(0.54, 0.95, k == "flutter" ? 0.088 : 0.034)
            if k != "wiggle" { mark = "music.note" }
        case "breathe", "tiptoe", "stretch":
            dy = (k == "tiptoe" ? 0.041 : 0.019) * pow(sin(a / 2), 2)
            if k == "stretch" { dx = -0.026 * sin(a) }
        case "rub": mark = "zzz"
        case "clap":
            dy = 0.021 * pow(sin(1.5 * a), 2)
            mark = "music.note"
        case "leap":
            dx = -0.065 * sin(a)
            dy = hop(0.15, 0.80, 0.17)
            mark = "sparkle"
        case "catchsnow":
            dx = 0.014 * sin(a)
            mark = "snowflake"
        case "skip":
            dx = 0.017 * sin(a)
            dy = 0.035 * pow(sin(2 * a), 2)
        case "jumping":
            dy = hop(0.155, 0.79, 0.245)
            mark = "sparkle"
        case "running-right", "running-left": dy = 0.036 * pow(sin(2 * a + 1.25), 2)
        case "waving", "bonus17-0", "bonus1-1":
            dx = sin(a) * 0.012
            dy = hop(0.27, 0.68, 0.023)
            mark = "sparkle"
        case "bonus8-0", "bonus13-1", "bonus14-1":
            dx = sin(a) * 0.034
            dy = hop(0.08, 0.41, 0.048) + hop(0.55, 0.92, 0.070)
            mark = k == "bonus14-1" ? "star.fill" : "music.note"
        case "bonus13-0", "bonus16-0", "bonus6-1", "bonus8-1":
            dx = sin(a) * 0.014
            dy = 0.009 * pow(sin(a), 2)
            mark = "music.note"
        case "bonus5-2", "bonus8-2":
            dy = hop(0.23, 0.78, k == "bonus8-2" ? 0.12 : 0.075)
            mark = "star.fill"
        case "bonus5-1", "failed": dx = 0.011 * sin(4 * a) * pow(sin(a / 2), 4)
        case "bonus1-0", "bonus9-0", "bonus9-2", "bonus17-1", "bonus9-1", "bonus5-0":
            dy = hop(0.32, 0.78, 0.014)
            mark = "heart.fill"
        case "bonus7-0", "bonus7-1", "bonus13-2": dx = 0.02 * sin(a)
        case "bonus7-2":
            dx = 0.028 * sin(a) * pow(sin(a / 2), 2)
            dy = hop(0.12, 0.53, 0.02)
        case "bonus4-2", "bonus4-0": mark = "zzz"
        case "bonus15-1": mark = "snowflake"
        case "bonus14-0", "bonus14-2", "bonus6-2", "bonus11-2", "bonus16-2", "running": mark = "sparkle"
        case "bonus12-2", "bonus12-1", "bonus12-0": dy = hop(0.40, 0.74, 0.035)
        case "bonus2-1", "bonus2-2", "bonus10-0", "bonus10-1", "bonus10-2": mark = "heart.fill"
        default: break
        }
    }
    func target(_ f: PetSprite, width: Double, scale: Double) -> CGRect {
        let room = max(0, (width - scale * f.w) / 2 - 0.75)
        let x = width / 2 + max(-room, min(room, dx * scale))
        return CGRect(x: x - scale * f.w / 2, y: 3 + dy * scale, width: scale * f.w, height: scale * f.h)
    }
}
