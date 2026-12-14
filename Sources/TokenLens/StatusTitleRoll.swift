import AppKit
import SwiftUI

/// The status item keeps the final native title, layout and accessibility throughout a change.
/// A pass-through hosting view takes over only the title's drawing for the digit transition.
@MainActor final class StatusTitleRoll {
    private weak var button: NSStatusBarButton?
    private var native: NSAttributedString?
    private var lastValue: Double?
    private var state: StatusTitleState?
    private var host: StatusTitleHost?
    private var finishTask: Task<Void, Never>?

    func show(_ title: String, value: Double?, on button: NSStatusBarButton, animate: Bool) {
        let priorValue = lastValue
        lastValue = value
        if !animate { finish(); button.title = title; return }
        let previous = button.title
        guard previous != title else { return }
        let oldValue = state?.value ?? priorValue
        finishTask?.cancel()
        if let native { button.attributedTitle = native }
        button.title = title
        guard previous.contains(where: \.isNumber), title.contains(where: \.isNumber),
              !button.isHiddenOrHasHiddenAncestor, button.window?.isVisible == true,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let cell = button.cell else {
            self.native = nil; finish()
            return
        }
        self.button = button
        let original = button.attributedTitle
        let hidden = NSMutableAttributedString(attributedString: original)
        hidden.addAttribute(.foregroundColor, value: NSColor.clear, range: NSRange(location: 0, length: hidden.length))
        native = original
        button.attributedTitle = hidden
        let model = state ?? StatusTitleState(text: previous, value: oldValue)
        let overlay = host ?? StatusTitleHost(rootView: StatusTitleText(state: model, font: button.font ?? .menuBarFont(ofSize: 0)))
        if host == nil {
            state = model; host = overlay
            overlay.sizingOptions = []
            overlay.setAccessibilityElement(false)
            button.addSubview(overlay)
            let appearance = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
            overlay.appearanceChanged = { [weak self, weak button] in
                if button?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) != appearance { self?.finish() }
            }
            overlay.onHidden = { [weak self] in self?.finish() }
        }
        overlay.frame = cell.titleRect(forBounds: button.bounds)
        overlay.layoutSubtreeIfNeeded()
        overlay.displayIfNeeded()
        finishTask = Task { @MainActor [weak self, weak button] in
            // Let AppKit settle the final status-item width and SwiftUI mount the previous text.
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled, let button, let self, self.host === overlay else { return }
            overlay.frame = cell.titleRect(forBounds: button.bounds)
            guard !overlay.bounds.isEmpty, button.window?.isVisible == true else { self.finish(); return }
            model.value = value
            model.text = title
            try? await Task.sleep(for: .milliseconds(660))
            guard !Task.isCancelled else { return }
            self.finish()
        }
    }

    func finish() {
        finishTask?.cancel()
        finishTask = nil
        host?.appearanceChanged = nil; host?.onHidden = nil
        host?.removeFromSuperview()
        if let native { button?.attributedTitle = native }
        self.native = nil; state = nil; host = nil; button = nil
    }
}

@MainActor private final class StatusTitleState: ObservableObject {
    @Published var text: String
    var value: Double?
    init(text: String, value: Double?) { self.text = text; self.value = value }
}

private struct StatusTitleText: View {
    @ObservedObject var state: StatusTitleState
    let font: NSFont
    var body: some View {
        RollingNumber(state.text, value: state.value).font(Font(font))
            .foregroundStyle(Color(nsColor: .labelColor))
            .fixedSize().frame(maxWidth: .infinity, alignment: .leading).clipped()
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private final class StatusTitleHost: NSHostingView<StatusTitleText> {
    var appearanceChanged: (() -> Void)?
    var onHidden: (() -> Void)?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var acceptsFirstResponder: Bool { false }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        appearanceChanged?()
    }
    override func viewDidHide() {
        super.viewDidHide()
        onHidden?()
    }
}
