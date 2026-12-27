import AppKit

extension PetController {
    /// Rehearsals never open a desktop surface or drive the actual pointer. Keep their
    /// pose and timing separate from the character's work and idle animations.
    func drawPreview(_ cue: PetCue, in preview: PetPortraitView, at now: Double, quiet: Bool) {
        let age = m.debug.elapsed(at: now)
        let span = m.atlas[cue.key].span
        let time: Double
        let subtle: Bool
        if ["thinking", "working", "input", "authorization", "multi"].contains(cue.id) {
            time = PetPacing.hold(cue.key, age: age, span: span)
            subtle = age > 1.4
        } else if cue.id.hasPrefix("action-") || cue.id.hasPrefix("story-") || cue.key == "look" {
            time = age
            subtle = false
        } else {
            time = min(age, span * 0.97)
            subtle = age >= span
        }
        preview.stage.present(cue.key, time: time, clock: now, gaze: cue.gaze,
                              width: preview.bounds.width, height: min(211, preview.bounds.height * 0.80),
                              quiet: quiet, fx: m.prefs.fx && !subtle, plain: !m.prefs.inbetweens, subtle: subtle)
        preview.showTarget(cue.pointer ? time : nil)
    }
}
