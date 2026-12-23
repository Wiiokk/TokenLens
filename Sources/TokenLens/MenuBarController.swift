import AppKit
import SwiftUI
import Observation

/// The status button and the app's keyboard command open the same native popover.
/// Owning its lifecycle also lets navigation close it before activating another window.
@MainActor
final class MenuBarController: NSObject {
    let pet: PetController
    private let store: UsageStore
    private let settings: AppSettings
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var installed = false
    private let notices: ConsentNotifications?
    private static let usageIcon = NSImage(systemSymbolName: "chart.bar.xaxis", accessibilityDescription: tr("Token Lens 用量"))
    private static let waitingIcon = NSImage(systemSymbolName: "hand.raised.fill", accessibilityDescription: tr("会话等你确认"))

    init(store: UsageStore, settings: AppSettings) {
        pet = PetController(store: store)
        self.store = store
        self.settings = settings
        notices = store.isDemo ? nil : ConsentNotifications()
        super.init()
        item.autosaveName = "TokenLensStatusItem"
        if let button = item.button {
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            button.target = self
            button.action = #selector(toggle)
        }
        popover.behavior = .transient
        popover.animates = false
        updateStatus()
    }

    func install(motionDisabled: Bool, openDashboard: @escaping () -> Void, openSettings: @escaping () -> Void,
                 openSession: @escaping (ConsentSession) -> Void) {
        guard !installed else { return }
        installed = true
        pet.install(openDashboard: { [weak self] in self?.navigate(openDashboard) }, openSession: { [weak self] session in
            self?.navigate { openSession(session) }
        })
        notices?.openSession = { [weak self] destination in self?.navigate { openSession(destination) } }
        let content = MenuBarPanel(onOpen: { [weak self] in
            self?.navigate(openDashboard)
        }, onSettings: { [weak self] in
            self?.navigate(openSettings)
        }, onSession: { [weak self] destination in
            self?.navigate { openSession(destination) }
        }, screen: { [weak self] in self?.item.button?.window?.screen ?? NSScreen.main })
        .environment(store).environment(settings).environment(\.motionDisabled, motionDisabled)
        .environment(\.locale, AppLanguage.current.locale)
        .onExitCommand { [weak self] in self?.popover.performClose(nil) }
        let host = NSHostingController(rootView: content)
        popover.contentViewController = host
    }

    @objc func toggle() {
        if popover.isShown { popover.performClose(nil); return }
        guard installed, let button = item.button else { return }
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.title = tr("Token Lens 用量")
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
            let label = waiting.count > 1 ? tr("等待确认 · ") + String(waiting.count) : waiting.first.map {
                $0.displayName.count <= 12 ? $0.displayName + tr(" 等你确认") : tr("等你确认")
            }
            let title = mode == .icon ? "" : " " + (label ?? store.menuBarTitle)
            if let button = item.button {
                Self.updateButton(button, title: title, waiting: !waiting.isEmpty)
                let tip = waiting.first.map { $0.displayName + tr(" 等你确认 · 点击查看会话") }
                    ?? tr("Token Lens · 今日全部来源 · ⌘⇧M 打开用量面板")
                if button.toolTip != tip { button.toolTip = tip }
            }
            let appearance: NSAppearance.Name? = switch settings.theme {
            case .system: nil
            case .light: .aqua
            case .dark: .darkAqua
            }
            if popover.appearance?.name != appearance {
                popover.appearance = appearance.flatMap(NSAppearance.init(named:))
            }
        } onChange: { [weak self] in
            Task { @MainActor in self?.updateStatus() }
        }
    }

    /// The small system item uses the native title and hit target even during rapid updates.
    static func updateButton(_ button: NSStatusBarButton, title: String, waiting: Bool) {
        let image = waiting ? waitingIcon : usageIcon
        if button.image !== image { button.image = image }
        if button.title != title { button.title = title }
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
