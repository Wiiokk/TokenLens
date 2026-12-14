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
    private var motionDisabled = false
    private let statusRoll = StatusTitleRoll()
    private let notices: ConsentNotifications?
    private var showingWaitIcon = false
    private var lastMode: MenuBarMode?
    private var lastTheme: ThemeMode?
    private var visibilityObservation: NSKeyValueObservation?

    init(store: UsageStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
        notices = store.isDemo ? nil : ConsentNotifications()
        super.init()
        item.autosaveName = "TokenLensStatusItem"
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "chart.bar.xaxis", accessibilityDescription: "Token Lens 用量")
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            button.target = self
            button.action = #selector(toggle)
        }
        visibilityObservation = item.observe(\.isVisible, options: [.new]) { [weak self] _, change in
            if change.newValue == false { Task { @MainActor in self?.statusRoll.finish() } }
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        popover.behavior = .transient
        popover.animates = false
        updateStatus()
    }

    func install(motionDisabled: Bool, openDashboard: @escaping () -> Void, openSettings: @escaping () -> Void,
                 openSession: @escaping (ConsentSession) -> Void) {
        self.motionDisabled = motionDisabled
        if motionDisabled { statusRoll.finish() }
        guard !installed else { return }
        installed = true
        notices?.openSession = { [weak self] destination in self?.navigate { openSession(destination) } }
        let content = MenuBarPanel(onOpen: { [weak self] in
            self?.navigate(openDashboard)
        }, onSettings: { [weak self] in
            self?.navigate(openSettings)
        }, onSession: { [weak self] destination in
            self?.navigate { openSession(destination) }
        })
        .environment(store).environment(settings).environment(\.motionDisabled, motionDisabled)
        .onExitCommand { [weak self] in self?.popover.performClose(nil) }
        let host = NSHostingController(rootView: content)
        popover.contentViewController = host
    }

    @objc private func displayOptionsChanged() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { statusRoll.finish() }
    }

    @objc func toggle() {
        statusRoll.finish()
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
            let mode = settings.menuBarMode
            let waiting = store.waitingAgents
            notices?.update(waiting, enabled: settings.consentNotificationsEnabled)
            let label = waiting.count > 1 ? "等待确认 · " + String(waiting.count) : waiting.first.map {
                $0.displayName.count <= 12 ? $0.displayName + " 等你确认" : "等你确认"
            }
            let title = mode == .icon ? "" : " " + (label ?? store.menuBarTitle)
            let value: Double?
            switch mode {
            case .tokens: value = Double(store.today.total)
            case .cost: value = store.today.cost
            case .both, .icon: value = nil
            }
            if let button = item.button {
                if showingWaitIcon != !waiting.isEmpty {
                    showingWaitIcon = !waiting.isEmpty
                    button.image = NSImage(systemSymbolName: showingWaitIcon ? "hand.raised.fill" : "chart.bar.xaxis",
                                           accessibilityDescription: showingWaitIcon ? "会话等你确认" : "Token Lens 用量")
                }
                statusRoll.show(title, value: waiting.isEmpty ? value : nil, on: button,
                    animate: waiting.isEmpty && installed && item.isVisible && !motionDisabled && mode != .icon &&
                        mode == lastMode && settings.theme == lastTheme)
            }
            lastMode = mode
            lastTheme = settings.theme
            item.button?.toolTip = waiting.first.map { $0.displayName + " 等你确认 · 点击查看会话" }
                ?? "Token Lens · 今日全部来源 · ⌘⇧M 打开用量面板"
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
    @Environment(\.motionDisabled) private var motionDisabled

    var body: some View {
        Color.clear.frame(width: 0, height: 0).onAppear {
            controller.install(motionDisabled: motionDisabled, openDashboard: {
                openWindow(id: "dashboard")
                WindowKeeper.shared.bringForward()
            }, openSettings: { openSettings() }, openSession: { openWindow(value: $0) })
        }
    }
}
