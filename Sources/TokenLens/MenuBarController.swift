import AppKit
import SwiftUI
import Observation

/// The status button and the app's keyboard command open the same native popover.
/// Owning its lifecycle also lets navigation close it before activating another window.
@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    let pet: PetController
    private let store: UsageStore
    private let settings: AppSettings
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var installed = false
    private var makeContent: (() -> NSViewController?)?
    private var hud: EdgeHUDController?
    private let notices: ConsentNotifications?
    private static let usageIcon = NSImage(systemSymbolName: "chart.bar.xaxis", accessibilityDescription: tr("Token Lens 用量"))
    private static let waitingIcon = NSImage(systemSymbolName: "hand.raised.fill", accessibilityDescription: tr("会话等你确认"))

    private static let unknownIcon = NSImage(systemSymbolName: "circle.dashed", accessibilityDescription: tr("等待新读数"))
    private static let balanceIcon = NSImage(systemSymbolName: "banknote", accessibilityDescription: tr("余额"))
    private static var rings: [Int: NSImage] = [:]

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
        popover.delegate = self
        popover.behavior = .transient
        popover.animates = false
        updateStatus()
    }

    func install(navigation: PageNavigation, motionDisabled: Bool, openDashboard: @escaping () -> Void, openSettings: @escaping () -> Void,
                 openSession: @escaping (ConsentSession) -> Void) {
        guard !installed else { return }
        installed = true
        hud = EdgeHUDController(store: store, motionDisabled: motionDisabled) { [weak self] provider, destination in
            self?.navigate {
                if let destination { openSession(destination) }
                else {
                    self?.settings.homeProvider = provider
                    navigation.select(.overview)
                    openDashboard()
                }
            }
        }
        hud?.onSuspend = { [weak self] in
            guard let self, self.popover.isShown else { return }
            self.popover.performClose(nil)
        }
        hud?.workspace = { [weak self] section in
            self?.navigate {
                navigation.openWorkspace(section, settings: openSettings)
                if section != .appearance { openDashboard() }
            }
        }
        pet.m.showPreferences = { [weak self] in
            self?.navigate {
                AppPreferences.defaults.set(SettingsTab.companion.rawValue, forKey: "settingsTab")
                openSettings()
            }
        }
        pet.install(openCompanion: { [weak self] in
            self?.navigate {
                navigation.select(.companion)
                openDashboard()
            }
        }, openDashboard: { [weak self] in
            self?.navigate {
                navigation.select(.overview)
                openDashboard()
            }
        }, openSession: { [weak self] session in
            self?.navigate { openSession(session) }
        })
        notices?.openSession = { [weak self] destination in
            if let item = self?.store.replies.items.first(where: { $0.destination == destination }) {
                self?.store.replies.dismiss(item)
            }
            self?.navigate { openSession(destination) }
        }
        // Keep inactive menus out of the update graph. The detailed fallback can
        // otherwise keep tracking charts and session changes under a closed popover.
        makeContent = { [weak self] in
            guard let self else { return nil }
            let content = HUDMenuSurface(onOpen: { [weak self] in
                self?.navigate {
                    navigation.select(.overview)
                    openDashboard()
                }
            }, onSettings: { [weak self] in
                self?.navigate(openSettings)
            }, onSession: { [weak self] destination in
                self?.navigate { openSession(destination) }
            }, onWorkspace: { [weak self] section in
                self?.hud?.showWorkspace(section)
            }, onUsage: { [weak self] in
                self?.popover.performClose(nil)
                DispatchQueue.main.async { [weak self] in
                    self?.hud?.showFromMenu()
                }
            }, onUpdate: { [weak self] in
                self?.navigate { SoftwareUpdatePanel.show() }
            }, screen: { [weak self] in self?.item.button?.window?.screen ?? NSScreen.main })
            .environment(self.store).environment(self.settings).environment(\.motionDisabled, motionDisabled)
            .environment(\.locale, AppLanguage.current.locale)
            .onExitCommand { [weak self] in self?.popover.performClose(nil) }
            return NSHostingController(rootView: content)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if !popover.isShown { popover.contentViewController = nil }
    }

    @objc func toggle() {
        if popover.isShown { popover.performClose(nil); return }
        guard installed, hud?.asleep != true, let button = item.button, let content = makeContent?() else { return }
        popover.contentViewController = content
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
            let replies = store.replies.items
            notices?.updateReplies(replies, enabled: settings.replyNotificationsEnabled)
            let hideNames = !waiting.isEmpty &&
                (hud?.options.hideNames ?? HUDOptions.decode(settings.defaults.data(forKey: HUDOptions.defaultsKey)).hideNames)
            let label = waiting.count > 1 ? tr("等待确认 · ") + String(waiting.count) : waiting.first.map {
                !hideNames && $0.displayName.count <= 12 ? $0.displayName + tr(" 等你确认") : tr("等你确认")
            }
            let badge = replies.isEmpty ? "" : "  • " + String(replies.count)
            let showQuota = mode == .quota && waiting.isEmpty
            let source = showQuota && store.hasLoaded ?
                HUDItem(settings.homeProvider, store: store, signals: [], now: .now) : nil
            let title = mode == .icon ? (waiting.isEmpty ? badge : "") :
                " " + (label ?? (source?.compactValue(used: false) ?? store.menuBarTitle) + badge)
            if let button = item.button {
                let icon = showQuota ? Self.quotaIcon(remaining: source?.quota?.remaining,
                                                      balance: source?.quota?.amount != nil) : nil
                Self.updateButton(button, title: title, waiting: !waiting.isEmpty, icon: icon)
                let tip = waiting.first.map { (hideNames ? $0.client.short : $0.displayName) + tr(" 等你确认 · 点击查看会话") }
                    ?? source.map { $0.provider.label + " · " + ($0.quota == nil ? $0.unavailable : $0.description(used: false)) }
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

    /// One template per displayed integer. AppKit tints these for both menu bar
    /// appearances without animating a layer or invalidating the native button.
    static func quotaIcon(remaining: Double?, balance: Bool = false) -> NSImage? {
        guard let remaining, remaining.isFinite else { return balance ? balanceIcon : unknownIcon }
        let key = Int(min(100, max(0, remaining)).rounded(.down))
        if let cached = rings[key] { return cached }
        let image = NSImage(size: NSSize(width: 17, height: 17), flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let track = NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2))
            track.lineWidth = 2.25
            NSColor.black.withAlphaComponent(0.26).setStroke()
            track.stroke()
            if key == 100 {
                NSColor.black.setStroke()
                track.stroke()
            } else if key > 0 {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: center, radius: 6.5, startAngle: 90,
                              endAngle: 90 - CGFloat(key) * 3.6, clockwise: true)
                arc.lineWidth = track.lineWidth
                arc.lineCapStyle = .round
                NSColor.black.setStroke()
                arc.stroke()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = tr("剩余额度")
        rings[key] = image
        return image
    }

    /// The small system item uses the native title and hit target even during rapid updates.
    static func updateButton(_ button: NSStatusBarButton, title: String, waiting: Bool, icon: NSImage? = nil) {
        let image = waiting ? waitingIcon : (icon ?? usageIcon)
        if button.image !== image { button.image = image }
        if button.title != title { button.title = title }
    }
}

/// Capture SwiftUI scene actions while the dashboard exists; they can reopen it after it closes.
struct MenuBarInstaller: View {
    let controller: MenuBarController
    let navigation: PageNavigation
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.motionDisabled) private var motionDisabled

    var body: some View {
        Color.clear.frame(width: 0, height: 0).onAppear {
            controller.install(navigation: navigation, motionDisabled: motionDisabled, openDashboard: {
                openWindow(id: "dashboard")
                WindowKeeper.shared.bringForward()
            }, openSettings: { openSettings() }, openSession: { openWindow(value: $0) })
        }
    }
}
