import AppKit
import QuartzCore
import SwiftUI

/// Mounted only for the lifetime of a Boost tween. NSView's display link follows
/// the window's display, pauses offscreen and doesn't need a polling timer.
struct CountDisplayLink: NSViewRepresentable {
    var frame: (CFTimeInterval) -> Bool

    static func range(maximum: Int) -> CAFrameRateRange {
        guard maximum > 0 else { return .default }
        let hz = Float(maximum)
        return CAFrameRateRange(minimum: min(60, hz), maximum: hz, preferred: hz)
    }

    func makeNSView(context: Context) -> Clock { Clock() }
    func updateNSView(_ view: Clock, context: Context) {
        view.frameHandler = frame
        view.startIfNeeded()
    }

    static func dismantleNSView(_ view: Clock, coordinator: ()) {
        view.stop()
        view.frameHandler = nil
    }

    final class Clock: NSView {
        var frameHandler: ((CFTimeInterval) -> Bool)?
        private var link: CADisplayLink?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            stop()
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            startIfNeeded()
        }

        func startIfNeeded() {
            guard let window, link == nil, frameHandler != nil else { return }
            let driver = displayLink(target: self, selector: #selector(tick(_:)))
            link = driver
            syncRate()
            NotificationCenter.default.addObserver(self, selector: #selector(syncRate),
                name: NSWindow.didChangeScreenNotification, object: window)
            driver.add(to: .main, forMode: .common)
        }

        @objc private func syncRate() {
            link?.preferredFrameRateRange = CountDisplayLink.range(maximum: window?.screen?.maximumFramesPerSecond ?? 0)
        }

        @objc private func tick(_ driver: CADisplayLink) {
            guard driver === link else { return }
            if frameHandler?(driver.targetTimestamp) != true {
                frameHandler = nil
                stop()
            }
        }

        func stop() {
            guard let driver = link else { return }
            link = nil
            driver.invalidate()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: nil)
        }
    }
}
