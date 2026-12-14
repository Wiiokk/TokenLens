import AppKit
import SwiftUI
import Observation

/// The status button and the app's keyboard command open the same native popover.
/// Owning its lifecycle also lets navigation close it before activating another window.
@MainActor
final class MenuBarController: NSObject {
    private let store: UsageStore
    private let settings: AppSettings
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var installed = false

    init(store: UsageStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
        super.init()
        item.autosaveName = "TokenLensStatusItem"
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "chart.bar.xaxis", accessibilityDescription: "Token Lens 用量")
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            button.target = self
            button.action = #selector(toggle)
        }
        popover.behavior = .transient
        popover.animates = false
        updateStatus()
    }

    func install(openDashboard: @escaping () -> Void, openSettings: @escaping () -> Void) {
        guard !installed else { return }
        installed = true
        let content = MenuBarPanel(onOpen: { [weak self] in
            self?.navigate(openDashboard)
        }, onSettings: { [weak self] in
            self?.navigate(openSettings)
        })
        .environment(store).environment(settings)
        .onExitCommand { [weak self] in self?.popover.performClose(nil) }
        let host = NSHostingController(rootView: content)
        popover.contentViewController = host
    }

    @objc func toggle() {
        if popover.isShown { popover.performClose(nil); return }
        guard installed, let button = item.button else { return }
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.title = "Token Lens 用量"
        popover.contentViewController?.view.window?.makeKey()
    }

    private func navigate(_ action: @escaping () -> Void) {
        popover.performClose(nil)
        DispatchQueue.main.async {
            NSApp.activate()
            action()
        }
    }

    private func updateStatus() {
        withObservationTracking {
            item.button?.title = settings.menuBarMode == .icon ? "" : " " + store.menuBarTitle
            item.button?.toolTip = "Token Lens · 今日全部来源 · ⌘⇧M 打开用量面板"
            switch settings.theme {
            case .system: popover.appearance = nil
            case .light: popover.appearance = NSAppearance(named: .aqua)
            case .dark: popover.appearance = NSAppearance(named: .darkAqua)
            }
        } onChange: { [weak self] in
            Task { @MainActor in self?.updateStatus() }
        }
    }
}

/// Capture SwiftUI scene actions while the dashboard exists; they can reopen it after it closes.
struct MenuBarInstaller: View {
    let controller: MenuBarController
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Color.clear.frame(width: 0, height: 0).onAppear {
            controller.install(openDashboard: {
                openWindow(id: "dashboard")
                WindowKeeper.shared.bringForward()
            }, openSettings: { openSettings() })
        }
    }
}
