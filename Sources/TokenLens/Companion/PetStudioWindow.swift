import AppKit
import SwiftUI

extension PetController {
    @objc func openStudio() {
        guard installed else { return }
        dismissCard()
        if studio == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
                styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered,
                defer: false)
            w.title = "小绫 · 动作预览"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.isExcludedFromWindowsMenu = true
            w.delegate = self
            w.center()
            studio = w
        }
        if let studio, !(studio.contentView is NSHostingView<PetStudio>) {
            studio.contentView = NSHostingView(rootView: PetStudio(m: m, debug: m.debug))
        }
        if studio?.isMiniaturized == true { studio?.deminiaturize(nil) }
        NSApp.activate()
        studio?.makeKeyAndOrderFront(nil)
        visibility()
    }
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === hub || window === studio else { return }
        if window === studio {
            m.debug.stop()
        }

        // Keep the window and shared model, but release thumbnail grids and subscriptions.
        // A reopen in this run-loop turn must retain its newly visible content.
        DispatchQueue.main.async { [weak window] in
            guard let window, !window.isVisible, !window.isMiniaturized else { return }
            window.contentView = nil
        }
    }

    func previewChanged(_ cue: PetCue?) {
        stopPounce()
        if cue != nil {
            dismissCard()
            walking = nil
        }
        m.lastRandom = m.now
        visibility()
        switch cue?.id {
        case "pounce": debugPounce()
        case "done", "flower", "hug", "head": burst(symbol: "heart.fill")
        default: break
        }
        updateRate(force: true)
    }
}
