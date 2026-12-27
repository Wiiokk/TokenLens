import SwiftUI
import AppKit
import Observation

enum HUDPosition: String, CaseIterable {
    case top, notch, left, right, bottom
    var forExpandedNotice: Self { self == .bottom ? .bottom : .top }
    var vertical: Bool { self == .left || self == .right }

    static let paneGap: CGFloat = 6
    var gapEdge: Edge.Set {
        switch self {
        case .left: .leading
        case .right: .trailing
        case .bottom: .bottom
        case .top, .notch: .top
        }
    }

    /// Screen coordinates. Keep the 6 pt crossing gap inside the hover area.
    func flyout(in expanded: CGRect, beside rail: CGRect) -> CGRect {
        switch self {
        case .left: expanded.divided(atDistance: rail.width, from: .minXEdge).remainder
        case .right: expanded.divided(atDistance: rail.width, from: .maxXEdge).remainder
        case .bottom: expanded.divided(atDistance: rail.height, from: .minYEdge).remainder
        case .top, .notch: expanded.divided(atDistance: rail.height, from: .maxYEdge).remainder
        }
    }

    /// Flipped view coordinates used by the hosting view and the reveal mask.
    func detailContent(in bounds: CGRect) -> CGRect {
        switch self {
        case .left: bounds.divided(atDistance: Self.paneGap, from: .minXEdge).remainder
        case .right: bounds.divided(atDistance: Self.paneGap, from: .maxXEdge).remainder
        case .bottom: bounds.divided(atDistance: Self.paneGap, from: .maxYEdge).remainder
        case .top, .notch: bounds.divided(atDistance: Self.paneGap, from: .minYEdge).remainder
        }
    }
    var name: String {
        switch self {
        case .top: tr("顶部")
        case .notch: tr("自动 · 刘海或胶囊")
        case .left: tr("左侧")
        case .right: tr("右侧")
        case .bottom: tr("底部")
        }
    }

    /// A real camera island reaches the screen edge, above visibleFrame.
    /// The ordinary strip stays below the menu so it cannot cover native items.
    static func island(screen: CGRect, notch: CGRect, options: HUDOptions, expanded: Bool) -> CGRect {
        let width = min(screen.width, max(notch.width + 22, expanded ? CGFloat(options.panelWidth) + 18 : 0))
        let height = min(screen.height, notch.height + 2 + (expanded ? options.notchBodyHeight : 0))
        let left = min(screen.maxX - width, max(screen.minX, (notch.midX - width / 2).rounded()))
        return CGRect(x: left, y: screen.maxY - height, width: width, height: height)
    }

    /// The four targets stay in exactly the same screen coordinates on hover.
    func frame(visible: CGRect, notch: CGRect?, expanded: Bool, options: HUDOptions = .init(),
               folded: Bool = false) -> CGRect {
        let margin: CGFloat = self == .notch || options.rest != .dock ? 0 : 4
        let compact = options.railSize(vertical: vertical, folded: folded && !expanded)
        let width = CGFloat(options.panelWidth)
        let open = vertical
            ? CGSize(width: width + compact.width + Self.paneGap, height: max(compact.height, options.bodyHeight))
            : CGSize(width: max(width, compact.width), height: options.bodyHeight + compact.height + Self.paneGap)
        let preferred = expanded ? open : compact
        let size = CGSize(width: min(preferred.width, max(1, visible.width - 2 * margin)),
                          height: min(preferred.height, max(1, visible.height - 2 * margin)))
        let mid = self == .notch ? (notch?.midX ?? visible.midX) : visible.midX
        var x = mid - size.width / 2, y = visible.midY - size.height / 2
        switch self {
        case .left: x = visible.minX + margin
        case .right: x = visible.maxX - size.width - margin
        case .bottom: y = visible.minY + margin
        case .top: y = visible.maxY - size.height - margin
        case .notch: y = visible.maxY - size.height
        }
        return CGRect(origin: CGPoint(x: max(visible.minX, min(visible.maxX - size.width, x)).rounded(),
                                      y: max(visible.minY, min(visible.maxY - size.height, y)).rounded()), size: size)
    }
}

private extension NSScreen {
    var hudID: String {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return "" }
        return CFUUIDCreateString(nil, uuid) as String
    }
    var notch: CGRect? {
        guard let a = auxiliaryTopLeftArea, let b = auxiliaryTopRightArea, b.minX > a.maxX else { return nil }
        return CGRect(x: a.maxX, y: a.minY, width: b.minX - a.maxX, height: a.height)
    }
}

struct EdgeHUDSettings: View {
    @Environment(AppSettings.self) private var settings
    @ViewState private var screens = NSScreen.screens
    var body: some View {
        @Bindable var settings = settings
        Section(tr("桌面浮条")) {
            Toggle(tr("在屏幕边缘显示用量和任务"), isOn: $settings.hudEnabled)
            if settings.hudEnabled {
                Picker(tr("位置"), selection: $settings.hudEdge) {
                    ForEach(HUDPosition.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
                }
                Picker(tr("显示器"), selection: $settings.hudScreen) {
                    Text(tr("主显示器")).tag("")
                    ForEach(screens, id: \.hudID) { screen in
                        Text(screen.localizedName).tag(screen.hudID)
                    }
                    if !settings.hudScreen.isEmpty && !screens.contains(where: { $0.hudID == settings.hudScreen }) {
                        Text(tr("已断开，暂用主显示器")).tag(settings.hudScreen)
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
                    screens = NSScreen.screens
                }
            }
        }
    }
}

/// A display waking does not imply that the user unlocked it. Keep each
/// reason until its matching resume event, including fast user switching.
struct HUDScreenActivity {
    static let locked = Notification.Name("com.apple.screenIsLocked")
    static let unlocked = Notification.Name("com.apple.screenIsUnlocked")
    static let workspaceEvents = [
        NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
        NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
        NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification
    ]
    private var reasons = Set<Notification.Name>()

    mutating func suspended(after event: Notification.Name) -> Bool {
        switch event {
        case NSWorkspace.didWakeNotification: reasons.remove(NSWorkspace.willSleepNotification)
        case NSWorkspace.screensDidWakeNotification: reasons.remove(NSWorkspace.screensDidSleepNotification)
        case NSWorkspace.sessionDidBecomeActiveNotification: reasons.remove(NSWorkspace.sessionDidResignActiveNotification)
        case Self.unlocked: reasons.remove(Self.locked)
        case NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
             NSWorkspace.sessionDidResignActiveNotification, Self.locked: reasons.insert(event)
        default: break
        }
        return !reasons.isEmpty
    }
}

/// Keep the icon rail fixed on screen. A single AppKit frame change allocates
/// space, then only the material and its contents move inside the hosting view.
@MainActor @Observable final class EdgeHUDController: NSObject {
    private(set) var hover: HomeProvider?
    // Pre-layout only within the user's dwell interval. The real window,
    // hit targets, glass, halo and Boost visibility stay in their rest state.
    struct Preparation {
        let provider: HomeProvider
        let size: CGSize
        let rest: CGRect
        enum Part: Int, CaseIterable { case header, tools, live, metrics, sessions }
    }
    private(set) var preparedPart = Preparation.Part.sessions
    private(set) var preparation: Preparation?
    @ObservationIgnored private var layoutTask: Task<Void, Never>?
    @ObservationIgnored private var prepareTask: Task<Void, Never>?
    private(set) var section = HUDSection.glance
    private(set) var edge: HUDPosition = .top
    private(set) var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    private(set) var revealed = false
    private(set) var notice: HUDNotice?
    private(set) var noticePhase: HUDNoticePhase = .parked
    private(set) var noticeTicket: UInt = 0
    private(set) var noticeCountdown = HUDNoticeCountdown(seconds: 0)
    private(set) var noticeWidth: CGFloat = 0
    private(set) var noticeLead: CGFloat = 0
    private(set) var noticeSpring = HUDNoticeSpring(ticket: 0, returning: false)
    private(set) var noticeEdge: HUDPosition = .top
    private(set) var options = HUDOptions()
    private(set) var pinned = false
    private(set) var folded = false
    private(set) var islandHeight: CGFloat = 0
    private(set) var islandRest = CGRect.zero
    private(set) var transitionID: UInt = 0
    private(set) var asleep = false
    @ObservationIgnored private var screenActivity = HUDScreenActivity()
    @ObservationIgnored var onSuspend: (() -> Void)?
    @ObservationIgnored private let halo = HUDHalo()
    @ObservationIgnored private var glowActivity = HUDGlowActivity()
    @ObservationIgnored private var glowDeadline: Date?
    @ObservationIgnored private var glowCheck: Task<Void, Never>?
    var taskLightActive: Bool { glowActivity.working }
    @ObservationIgnored var workspace: ((AgentSection) -> Void)?
    private var selected: HomeProvider?
    var railSelection: HomeProvider { startingProvider }
    @ObservationIgnored private var presentedFromMenu = false
    @ObservationIgnored private var insideRail = false
    @ObservationIgnored private var insideDetail = false
    @ObservationIgnored private var inside = false
    @ObservationIgnored private var hasPendingWait = false
    @ObservationIgnored private var configData: Data?
    @ObservationIgnored private var summaryCache: (generation: Int, limit: Int, date: Date, value: HUDRecentSession.Summary)?
    // This window never grows to cover the flyout. In particular, there
    // is no expanded black backing store for Show Desktop to restore.
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var flyout: NSPanel?
    @ObservationIgnored private var lastScreen: ScreenMetrics?
    private struct ScreenMetrics: Equatable {
        let id: String, frame: CGRect, visible: CGRect, notch: CGRect?, scale: CGFloat
        init(_ screen: NSScreen) {
            id = screen.hudID
            frame = screen.frame
            visible = screen.visibleFrame
            notch = screen.notch
            scale = screen.backingScaleFactor
        }
    }
    @ObservationIgnored private var banner: NSPanel?
    @ObservationIgnored private var flight: HUDUnfold.Flight?
    @ObservationIgnored private var flightFallback: Task<Void, Never>?
    @ObservationIgnored private var hoverTask: Task<Void, Never>?
    @ObservationIgnored private var closeTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var receiptRevision: UInt?
    @ObservationIgnored private var interruptedReceipt: (item: HUDNotice, countdown: HUDNoticeCountdown)?
    @ObservationIgnored private var landedWhileCarried: UInt?
    @ObservationIgnored private var cooldown = Date.distantPast
    @ObservationIgnored private var queue = HUDNoticeQueue()
    @ObservationIgnored private var heldNotice = false
    @ObservationIgnored private let store: UsageStore
    @ObservationIgnored private let open: (HomeProvider, ConsentSession?) -> Void
    @ObservationIgnored private let motionDisabled: Bool

    init(store: UsageStore, motionDisabled: Bool, open: @escaping (HomeProvider, ConsentSession?) -> Void) {
        self.store = store
        self.motionDisabled = motionDisabled
        self.open = open
        super.init()
        let notifications = NotificationCenter.default
        notifications.addObserver(self, selector: #selector(displayChanged),
                                  name: NSApplication.didChangeScreenParametersNotification, object: nil)
        notifications.addObserver(self, selector: #selector(powerChanged),
                                  name: .NSProcessInfoPowerStateDidChange, object: nil)
        notifications.addObserver(self, selector: #selector(optionsChanged),
                                  name: UserDefaults.didChangeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
                                                          name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in HUDScreenActivity.workspaceEvents {
            workspace.addObserver(self, selector: #selector(activityChanged(_:)), name: name, object: nil)
        }
        for name in [HUDScreenActivity.locked, HUDScreenActivity.unlocked] {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(activityChanged(_:)), name: name, object: nil,
                suspensionBehavior: .deliverImmediately)
        }
        workspace.addObserver(self, selector: #selector(powerChanged), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        watch()
        watchEvents()
    }
    @objc private func powerChanged() {
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        if lowPower { discardPreparation() }
        layout()
        resolveMotionPreference()
    }
    @objc private func activityChanged(_ notification: Notification) {
        let paused = screenActivity.suspended(after: notification.name)
        guard paused != asleep else { return }
        asleep = paused
        if paused {
            inside = false
            insideRail = false
            insideDetail = false
            onSuspend?()
            resetGlow()
            hideBanner()
            collapse(immediate: true)
            halo.hide()
            panel?.orderOut(nil)
        } else if panel != nil {
            // Restore only the collapsed indicator. Reconcile the notification
            // queue against current sessions before presenting any pending task.
            syncGlow(display: false)
            updateRest()
            layout()
            panel?.orderFrontRegardless()
            updateNotices()
        }
    }
    @objc private func displayChanged() {
        // Mission Control and Show Desktop may re-announce an unchanged space.
        // Do not detach the glass, restart the halo or cancel a pinned panel.
        guard !asleep, panel != nil, let screen else { return }
        let current = ScreenMetrics(screen)
        guard current != lastScreen else { return }
        if current.id != lastScreen?.id || current.frame != lastScreen?.frame ||
           current.notch != lastScreen?.notch || current.scale != lastScreen?.scale {
            insideRail = false
            insideDetail = false
            inside = false
            collapse(immediate: true)
        }
        layout()
        layoutBanner()
    }
    @objc private func spaceChanged() {
        guard !asleep else { return }
        displayChanged()
        if let panel, !panel.isVisible { panel.orderFrontRegardless() }
    }
    @objc nonisolated private func optionsChanged() {
        Task { @MainActor [weak self] in
            guard let self, self.panel != nil else { return }
            self.readSettings()
        }
    }
    @ObservationIgnored private var preferences: [Bool] = []
    private var bannerPreferences: [Bool] {
        let defaults = store.settings.defaults
        return ["hudWaitBanners", "hudDoneBanners", "hudIssueBanners"].map {
            defaults.object(forKey: $0) as? Bool ?? true
        }
    }
    private var panelAppearance: NSAppearance? {
        guard let scheme = store.settings.theme.scheme else { return nil }
        return NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
    }

    private func readSettings(force: Bool = false) {
        // A non-activating NSPanel has no SwiftUI scene to apply the preference.
        // Make the glass, foreground and the detached countdown use one scheme.
        if panel?.appearance != panelAppearance { panel?.appearance = panelAppearance }
        if flyout?.appearance != panelAppearance { flyout?.appearance = panelAppearance }
        if banner?.appearance != panelAppearance { banner?.appearance = panelAppearance }
        let data = store.settings.defaults.data(forKey: HUDOptions.defaultsKey)
        let banners = bannerPreferences
        guard force || configData != data || preferences != banners else { return }
        configData = data
        let newValue = HUDOptions.decode(data)
        if !force, preferences == banners {
            var lighting = options
            lighting.chrome.copyLighting(from: newValue.chrome)
            if newValue == lighting {
                guard options != newValue else { return }
                // Dragging a brightness slider must not resize the panel, rebuild
                // the hover view, or restart the pending notification countdown.
                options = newValue
                syncGlow(display: false)
                updateGlow()
                return
            }
        }
        preferences = banners
        if newValue != options {
            discardPreparation()
            if newValue.pinnedSource != options.pinnedSource { selected = nil }
            options = newValue
            if !HUDSection.sections(options: newValue).contains(section) { section = .glance }
            if let hover, !options.providers.contains(hover) { collapse(immediate: true) }
        }
        syncGlow(display: false)
        updateRest()
        layout()
        updateNotices()
        resolveMotionPreference()
        layoutBanner()
        if notice != nil { scheduleDismissal() }
    }
    private func watch() {
        let settings = store.settings
        let state = withObservationTracking {
            (settings.hudEdge, settings.hudScreen, settings.hudEnabled)
        } onChange: { [weak self] in Task { @MainActor in self?.watch() } }
        edge = HUDPosition(rawValue: state.0) ?? .notch
        inside = false
        insideRail = false
        insideDetail = false
        collapse(immediate: true)
        guard state.2 else {
            resetGlow()
            halo.hide()
            queue = HUDNoticeQueue()
            interruptedReceipt = nil
            receiptRevision = nil
            summaryCache = nil
            hideBanner()
            flyout?.orderOut(nil)
            flyout?.contentView = nil
            flyout = nil
            lastScreen = nil
            panel?.orderOut(nil)
            panel?.contentView = nil
            panel = nil
            return
        }
        if panel == nil { panel = makePanel(EdgeHUD(controller: self, store: store)) }
        readSettings(force: true)
        if !asleep { panel?.orderFrontRegardless() }
    }

    private func makePanel<Content: View>(_ content: Content) -> NSPanel {
        let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: true)
        window.appearance = panelAppearance
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        window.acceptsMouseMovedEvents = true
        window.isExcludedFromWindowsMenu = true
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: content.environment(store).environment(store.settings)
            .environment(\.motionDisabled, motionDisabled).environment(\.locale, AppLanguage.current.locale))
        host.sizingOptions = []
        window.contentView = HUDMotionHost(body: host)
        return window
    }
    private var screen: NSScreen? {
        let id = store.settings.hudScreen
        return NSScreen.screens.first(where: { !id.isEmpty && $0.hudID == id }) ?? NSScreen.screens.first
    }
    private func panelPlacement(screen: NSScreen, expanding: Bool) -> (frame: CGRect, rest: CGRect) {
        let notch = edge == .notch ? screen.notch : nil
        let rect: CGRect
        if let notch {
            let bottom = max(screen.visibleFrame.minY, screen.frame.minY)
            let inset = !expanding ? 0 : HUDPillGeometry.reserve
            let available = min(screen.frame.maxY - bottom, max(1, screen.frame.maxY - bottom - inset))
            let usable = CGRect(x: screen.frame.minX, y: screen.frame.maxY - available,
                                width: screen.frame.width, height: available)
            rect = HUDPosition.island(screen: usable, notch: notch, options: options, expanded: expanding)
            let rest = HUDPosition.island(screen: usable, notch: notch, options: options, expanded: false)
            let origin = CGRect(x: rest.minX - rect.minX, y: 0, width: rest.width, height: rest.height)
            return (rect, origin)
        } else {
            var visible = screen.visibleFrame
            if expanding {
                let pad = min(HUDPillGeometry.reserve, visible.height / 4)
                if edge.vertical { visible = visible.insetBy(dx: 0, dy: pad) }
                else {
                    if edge != .bottom { visible.origin.y += pad }
                    visible.size.height -= pad
                }
            }
            rect = edge.frame(visible: visible, notch: nil, expanded: expanding,
                              options: options, folded: folded)
            return (rect, .zero)
        }
    }

    private func prepareFlyout(in frame: CGRect, beside rail: CGRect) {
        let target = islandHeight > 0 ? frame : edge.flyout(in: frame, beside: rail)
        guard !target.isEmpty else { return }
        if flyout == nil { flyout = makePanel(EdgeHUD(controller: self, store: store, detachedDetail: true)) }
        if flyout?.frame != target { flyout?.setFrame(target, display: false) }
        (flyout?.contentView as? HUDMotionHost)?.useNotchBackdrop(islandHeight > 0) {
            let glass = NSHostingView(rootView: HUDNotchBackdrop(controller: self))
            glass.sizingOptions = []
            return glass
        }
    }

    private func layout() {
        guard let panel, let screen else { return }
        lastScreen = ScreenMetrics(screen)
        let notch = edge == .notch ? screen.notch : nil
        let height = notch.map { $0.height + 2 } ?? 0
        if height != islandHeight { islandHeight = height }
        let (rect, rest) = panelPlacement(screen: screen, expanding: hover != nil)
        if islandRest != rest { islandRest = rest }
        // Keep a hardware-sized hit target even when the moving panel
        // owns the silhouette. The idle backing store never grows.
        let glow = !asleep && hover == nil && (!folded || notch != nil || options.rest == .logos)
        if !glow { halo.hide() }
        let rail = hover != nil ? panelPlacement(screen: screen, expanding: false).frame : rect
        if panel.frame != rail { panel.setFrame(rail, display: false) }
        if hover != nil {
            prepareFlyout(in: rect, beside: rail)
        } else if flyout?.isVisible == true {
            flyout?.orderOut(nil)
        }
        if glow { updateGlow() }
    }

    private func updateGlow(stateChange: Bool = false) {
        guard let panel, let screen, !asleep, hover == nil,
              !folded || islandHeight > 0 || options.rest == .logos else { return }
        halo.update(frame: panel.frame, attached: islandHeight > 0, pill: islandHeight == 0,
                    style: options.chrome, scale: screen.backingScaleFactor, animated: animateNotice,
                    working: glowActivity.working, stateChange: stateChange, position: edge)
    }

    private func resetGlow() {
        glowCheck?.cancel()
        glowCheck = nil
        glowDeadline = nil
        glowActivity = HUDGlowActivity()
    }

    /// Agent callbacks drive state changes. A single expiry covers *all*
    /// concurrent tasks so an abandoned client can't leave the light running.
    private func syncGlow(signals: [AgentSignal]? = nil, display: Bool = true) {
        guard !asleep, store.settings.hudEnabled, panel != nil,
              options.chrome.workingLight.emitsLight || options.chrome.idleLight.emitsLight else {
            resetGlow()
            return
        }
        let now = Date.now, rules = options.chrome.lightRules
        let expires = rules.lastExpiry(signals ?? store.activeAgents, visible: options.providers,
                                       selected: startingProvider, now: now)
        let old = glowActivity.working
        let next = glowActivity.reconcile(expires: expires, hold: rules.hold, now: now)
        if display && old != glowActivity.working { updateGlow(stateChange: true) }
        guard glowDeadline != next else { return }
        glowCheck?.cancel()
        glowDeadline = next
        guard let next else { glowCheck = nil; return }
        glowCheck = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow) + 0.02)) }
            catch { return }
            guard let self, !Task.isCancelled, self.glowDeadline == next else { return }
            self.glowDeadline = nil
            self.syncGlow()
        }
    }
    var haloVisible: Bool { halo.isVisible }

    private func updateRest() {
        let rest = options.rest != .dock && !inside && hover == nil && notice == nil && !hasPendingWait
        if folded != rest { folded = rest; layout() }
    }

    // A pointer crossing controls *visibility* only. Provider selection is
    // committed by button/keyboard activation and is retained across glances.
    func choose(_ provider: HomeProvider) {
        guard !asleep, panel != nil, options.providers.contains(provider) else { return }
        selected = provider
        if options.chrome.lightRules.scope == .selected { syncGlow(display: false) }
        cooldown = .distantPast
        present(provider)
    }

    func selectSection(_ destination: HUDSection) {
        guard revealed, section != destination, HUDSection.sections(options: options).contains(destination) else { return }
        section = destination
    }

    private func present(_ provider: HomeProvider) {
        hoverTask?.cancel()
        hoverTask = nil
        closeTask?.cancel()
        closeTask = nil
        let needsLayout = hover == nil
        if needsLayout { section = options.firstSection }
        if hover != provider { hover = provider }
        if needsLayout && preparation == nil && animateNotice && options.interaction.prepareOnHover {
            // A click or zero dwell has no head start. Build in the order
            // exposed by the reveal mask and never delay its start.
            layoutTask?.cancel()
            preparedPart = .header
            layoutTask = Task { [weak self] in await self?.finishPreparingParts() }
        }
        preparation = nil
        guard !revealed else { return }
        transitionID &+= 1
        revealed = true
        if needsLayout { layout() }
        if animateNotice { movePane(opening: true) }
        else { settleMotion() }
        // Install the initial mask before the first compositor upload.
        if flyout?.isVisible != true { orderFlyout() }
    }

    private func orderFlyout() {
        guard let flyout else { return }
        if islandHeight > 0, let panel, panel.isVisible {
            // Keep the small tracking window above the glass. Only one
            // window paints the notch at a time, including the handoff.
            flyout.order(.below, relativeTo: panel.windowNumber)
        } else {
            flyout.orderFrontRegardless()
        }
    }

    /// One Core Animation transaction owns both outlines. The AppKit window
    /// itself never resizes mid-flight, even when a receipt arrives.
    private func movePane(opening: Bool) {
        guard let host = flyout?.contentView as? HUDMotionHost else {
            settleMotion()
            return
        }
        let ticket = transitionID
        let now = CACurrentMediaTime()
        let rail = options.railSize(vertical: edge.vertical, folded: false)
        let start = flight.map { prior in
            host.presentedPhase(edge: edge, rest: islandRest, rail: rail) ?? prior.position(at: now)
        } ?? (opening ? 0 : 1)
        let velocity = islandRest.isEmpty ? 0 : flight?.velocity(at: now) ?? 0
        let motion = HUDUnfold.Flight(origin: start, opening: opening, start: now,
                                      initialVelocity: velocity, attached: !islandRest.isEmpty,
                                      elasticLanding: options.elasticLanding)
        flightFallback?.cancel()
        flight = motion
        // A floating side rail changes its launch axis on expansion. Top
        // and bottom keep the same axis, so even a half-formed bead can
        // ride the travelling edge without being destroyed and replayed.
        if noticePhase != .visible && !(noticePhase.moving && !edge.vertical) { parkBanner() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        carryBanner(motion)
        if islandHeight > 0 {
            (panel?.contentView as? HUDMotionHost)?.showCamera(!opening, after: opening ? 0 : motion.duration)
        }
        host.reveal(motion, edge: edge, rest: islandRest, rail: rail) { [weak self] in
            self?.finishMotion(ticket)
        }
        CATransaction.commit()
        // A detached screen or an inactive Space may not present the layer.
        flightFallback = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(motion.duration + 0.18)) } catch { return }
            if !Task.isCancelled { self?.finishMotion(ticket) }
        }
    }

    private func finishMotion(_ ticket: UInt) {
        guard ticket == transitionID, flight != nil else { return }
        settleMotion()
    }

    private func settleMotion() {
        flightFallback?.cancel()
        flightFallback = nil
        flight = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let host = flyout?.contentView as? HUDMotionHost
        (panel?.contentView as? HUDMotionHost)?.showCamera(!revealed || islandHeight == 0)
        if !revealed { finishClose() }
        host?.reset()
        if let banner, noticePhase == .visible || noticePhase.moving {
            layoutBanner()
            (banner.contentView as? HUDMotionHost)?.reset()
            if noticePhase == .visible {
                banner.ignoresMouseEvents = false
                heldNotice = banner.frame.contains(NSEvent.mouseLocation)
                scheduleDismissal()
            }
        }
        CATransaction.commit()
        if let ticket = landedWhileCarried {
            landedWhileCarried = nil
            completeNoticeTransition(ticket)
        }
        if !asleep, notice != nil || queue.current != nil { showNext() }
    }

    func showFromMenu() {
        guard !asleep, panel != nil else { return }
        cooldown = .distantPast
        present(startingProvider)
        pinned = true
        presentedFromMenu = true
        orderFlyout()
    }
    func showWorkspace(_ section: AgentSection) {
        closePane()
        workspace?(section)
    }
    private var startingProvider: HomeProvider {
        let home = store.settings.homeProvider
        if let selected, options.providers.contains(selected) { return selected }
        return options.preferred ?? (options.providers.contains(home) ? home : options.providers[0])
    }

    func togglePin() {
        pinned.toggle()
        if pinned { closeTask?.cancel() }
        else if !inside { scheduleClose() }
    }
    func closePane() {
        cooldown = Date.now.addingTimeInterval(0.45)
        collapse(immediate: false)
    }

    /// Repeated glances at an unchanged ledger reuse a small value snapshot.
    /// The worker never retains the ledger after returning to the main actor.
    var cachedSummary: HUDRecentSession.Summary? {
        guard let cache = summaryCache, cache.limit == options.slots,
              cache.generation == store.analysisGeneration,
              Calendar.current.isDateInToday(cache.date) else { return nil }
        return cache.value
    }

    func sessionSummary(preparing: Bool = false) async -> HUDRecentSession.Summary? {
        if !preparing, let prepareTask { await prepareTask.value }
        guard !Task.isCancelled else { return nil }
        let generation = store.analysisGeneration, limit = options.slots, now = Date.now
        if let cache = summaryCache, cache.generation == generation, cache.limit == limit,
           Int(cache.date.timeIntervalSince1970 / 60) == Int(now.timeIntervalSince1970 / 60) { return cache.value }
        let input = store.hudUsageInput()
        let worker = Task.detached(priority: .userInitiated) {
            HUDRecentSession.build(input.events, costs: input.costs, savings: input.savings, limit: limit, now: now)
        }
        let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        guard !Task.isCancelled, generation == store.analysisGeneration, limit == options.slots,
              panel != nil, hover != nil || (preparing && preparation != nil) else { return nil }
        summaryCache = (generation, limit, now, result)
        return result
    }

    private func discardPreparation() {
        layoutTask?.cancel()
        layoutTask = nil
        prepareTask?.cancel()
        prepareTask = nil
        preparation = nil
        preparedPart = .sessions
    }

    private func finishPreparingParts() async {
        // Yield to AppKit between sections. During a reveal keep pacing the
        // work instead of materialising all unfinished sections at once.
        for part in Preparation.Part.allCases.dropFirst() {
            do { try await Task.sleep(for: .milliseconds(revealed ? 6 : 12)) } catch { return }
            guard !Task.isCancelled, preparation != nil || revealed else { return }
            preparedPart = part
        }
    }

    private func prepareDuringDwell(_ delay: Int) {
        guard delay >= 150, options.interaction.prepareOnHover, !lowPower else { return }
        let thermal = ProcessInfo.processInfo.thermalState
        guard thermal != .serious, thermal != .critical else { return }
        layoutTask = Task { [weak self] in
            // Ignore short passes across the menu bar. Do not extend the
            // user's delay, even if the ledger is still being indexed.
            do { try await Task.sleep(for: .milliseconds(min(80, delay / 5))) } catch { return }
            guard let self, self.inside, !self.asleep, self.hover == nil,
                  self.hoverTask != nil, !Task.isCancelled, let screen = self.screen,
                  !self.options.requireOption || NSEvent.modifierFlags.contains(.option) else { return }
            let target = self.panelPlacement(screen: screen, expanding: true)
            self.preparedPart = .header
            self.preparation = Preparation(provider: self.startingProvider, size: target.frame.size, rest: target.rest)
            if let panel = self.panel {
                self.prepareFlyout(in: target.frame, beside: panel.frame)
                self.flyout?.contentView?.layoutSubtreeIfNeeded()
            }
            self.prepareTask = Task { [weak self] in
                _ = await self?.sessionSummary(preparing: true)
            }
            await self.finishPreparingParts()
        }
    }

    /// AppKit may recreate tracking areas while the desktop slides past.
    /// Accept a new hover only if the pointer is over this surface on screen.
    func trackedPointer(_ entered: Bool, detail: Bool, location: CGPoint) {
        let target = detail ? flyout : panel
        if entered {
            guard let target, target.isVisible, target.frame.contains(location) else { return }
        } else if panelBounds?.contains(location) != true {
            insideRail = false
            insideDetail = false
        }
        crossed(entered, detail: detail)
    }

    func crossed(_ entered: Bool, detail: Bool = false) {
        guard !asleep, panel != nil else { return }
        if detail {
            guard hover != nil else { return }
            if entered && islandHeight > 0 { insideRail = false }
            insideDetail = entered
        } else { insideRail = entered }
        let inside = insideRail || insideDetail
        self.inside = inside
        updateRest()
        guard inside else { scheduleClose(); return }
        if presentedFromMenu { pinned = false; presentedFromMenu = false }
        guard Date.now >= cooldown else { return }
        closeTask?.cancel()
        closeTask = nil
        if let hover {
            // Reversing a close reuses the same mounted panel and selection.
            if !revealed { present(hover) }
            return
        }
        if options.requireOption && !NSEvent.modifierFlags.contains(.option) { return }
        guard hoverTask == nil else { return }
        let delay = options.enterMS
        prepareDuringDwell(delay)
        hoverTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.hoverTask = nil
            guard self.inside, self.panel != nil, !self.asleep, Date.now >= self.cooldown,
                  !self.options.requireOption || NSEvent.modifierFlags.contains(.option) else {
                self.discardPreparation()
                return
            }
            self.present(self.startingProvider)
        }
    }

    private func scheduleClose() {
        if hover == nil { discardPreparation() }
        hoverTask?.cancel()
        hoverTask = nil
        guard hover != nil, !pinned, revealed, !heldNotice else { return }
        closeTask?.cancel()
        // Crossing the gap to the pill is still inside the same experience.
        let delay = noticePhase == .retreating ? max(options.leaveMS, 540) :
            noticePhase == .visible ? max(options.leaveMS, 320) : options.leaveMS
        closeTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard let self, !Task.isCancelled, !self.pinned, !self.inside, !self.heldNotice else { return }
            self.collapse(immediate: false)
        }
    }

    private func collapse(immediate: Bool) {
        discardPreparation()
        hoverTask?.cancel()
        hoverTask = nil
        closeTask?.cancel()
        closeTask = nil
        pinned = false
        presentedFromMenu = false
        if !revealed && !immediate { return }
        if revealed || flight != nil { transitionID &+= 1 }
        revealed = false
        if immediate || hover == nil || !animateNotice { settleMotion() }
        else { movePane(opening: false) }
    }

    func didRetract(_ ticket: UInt) {
        guard !revealed, ticket == transitionID, hover != nil else { return }
        finishMotion(ticket)
    }

    private func finishClose() {
        closeTask?.cancel()
        closeTask = nil
        insideDetail = false
        inside = insideRail
        hover = nil
        section = .glance
        updateRest()
        layout()
    }

    func select(_ row: HUDItem) {
        activate(row.provider, destination: row.waiting.first?.destination ?? row.replies.first?.destination)
    }
    func activate(_ provider: HomeProvider, destination: ConsentSession? = nil) {
        closePane()
        if let destination {
            let displayed = notice.flatMap { $0.destination == destination ? $0 : nil }
            if let response = store.replies.items.first(where: { $0.destination == destination }),
               displayed == nil || displayed?.id == "reply|" + response.id {
                store.replies.dismiss(response)
            }
            if let displayed { dismissNotice(displayed.id) }
        }
        open(provider, destination)
    }

    private func watchEvents() {
        var signals: [AgentSignal] = []
        withObservationTracking {
            if !asleep, store.settings.hudEnabled {
                signals = store.activeAgents
                if options.chrome.lightRules.scope == .selected { _ = store.settings.homeProvider }
                _ = store.replies.items
                _ = store.replies.sourceRevision
                _ = store.replies.lastDismissedID
                _ = store.replies.correctedIssues
                if options.warnBelow > 0 { _ = quotaNotices() }
            }
        } onChange: { [weak self] in Task { @MainActor in self?.watchEvents() } }
        syncGlow(signals: signals)
        updateNotices()
    }
    private func quotaNotices() -> [HUDNotice] {
        guard options.warnBelow > 0 else { return [] }
        let now = Date.now
        return options.providers.filter(options.accepts).flatMap { provider in
            HUDItem(provider, store: store, signals: [], now: now).readings.compactMap {
                HUDNotice(provider: provider, reading: $0, threshold: options.warnBelow, now: now)
            }
        }
    }
    private func updateNotices() {
        guard !asleep, panel != nil, preferences.count == 3 else { return }
        let waits = preferences[0] ? store.waitingAgents.map(HUDNotice.init).filter { options.accepts($0.provider) } : []
        hasPendingWait = !waits.isEmpty
        let replies = store.replies.items.filter { item in
            guard options.accepts(.hudProvider(item.client)) else { return false }
            return switch item.outcome {
            case .completed: preferences[1]
            case .failed, .interrupted: preferences[2]
            case .running: false
            }
        }.map(HUDNotice.init)
        let shown = interruptedReceipt?.item ?? notice
        let protected: HUDNotice? = shown.flatMap { item in
            guard receiptRevision == store.replies.sourceRevision,
                  options.accepts(item.provider),
                  item.kind != .issue || store.replies.correctedIssues[item.id] == nil,
                  (item.kind == .completion && preferences[1]) || (item.kind == .issue && preferences[2]),
                  store.replies.lastDismissedID.map({ "reply|" + $0 != item.id }) ?? true,
                  Date.now.timeIntervalSince(item.date) < WorkReply.lifetime else { return nil }
            return item
        }
        if protected == nil { interruptedReceipt = nil }
        queue.reconcile(waits + replies + quotaNotices(), preserving: protected)
        if let protected, queue.current?.kind == .waiting, notice?.id == protected.id,
           noticePhase == .visible || noticePhase == .entering,
           queue.queued.contains(where: { $0.id == protected.id }) {
            var saved = noticeCountdown
            saved.pause(at: .now)
            interruptedReceipt = (protected, saved)
        }
        showNext()
    }

    private var animateNotice: Bool {
        !lowPower && !motionDisabled && options.motion && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func resolveMotionPreference() {
        guard !animateNotice else { return }
        halo.stopResponse()
        if flight != nil { settleMotion() }
        if noticePhase.moving { completeNoticeTransition(noticeTicket) }
        else if noticePhase == .awaitingGlow { presentBanner() }
    }

    func holdNotice(_ held: Bool) {
        guard noticePhase == .visible, heldNotice != held else { return }
        heldNotice = held
        if held {
            pauseCountdown()
            if revealed { closeTask?.cancel() }
        } else {
            scheduleDismissal()
            if !inside { scheduleClose() }
        }
    }
    func dismissNotice(_ id: String) {
        let leaving = heldNotice && notice?.id == id
        queue.dismiss(id)
        showNext()
        if leaving && !inside { scheduleClose() }
    }

    /// Release the host when the display sleeps or when the source changes.
    /// A fully formed pill is kept alive across ordinary panel transitions.
    private func parkBanner() {
        guard noticePhase != .parked || banner != nil else { return }
        noticeTicket &+= 1
        noticeTask?.cancel()
        noticeTask = nil
        noticePhase = .parked
        landedWhileCarried = nil
        halo.stopResponse()
        noticeCountdown = HUDNoticeCountdown(seconds: 0)
        banner?.orderOut(nil)
        banner?.contentView = nil
        banner = nil
        heldNotice = false
    }
    private func hideBanner() {
        parkBanner()
        notice = nil
    }

    private func showNext() {
        guard !asleep, panel != nil else { return }
        let next = queue.current
        // Never retarget the bead halfway through its morph. A changing
        // queue is reconciled at touchdown, before the pill accepts input.
        if noticePhase.moving { return }
        if flight != nil {
            // During a reveal a visible pill is travelling with the surface.
            // New items wait for the final edge instead of opening on top.
            if noticePhase == .visible && next?.id == notice?.id { return }
            parkBanner()
            if next != notice { notice = next }
            return
        }
        if next?.id != notice?.id {
            if banner != nil, animateNotice {
                beginNoticeTransition(.retreating)
                return
            }
            parkBanner()
        }
        if next != notice { notice = next }
        updateRest()
        guard next != nil else { return }
        guard noticePhase == .parked else {
            if noticePhase == .visible { layoutBanner() }
            return
        }
        if animateNotice && (halo.phase == .settling || halo.phase == .igniting) {
            // The light has to reach the launch point before a new drop
            // can separate from it after a glance or a display wake.
            noticePhase = .awaitingGlow
            noticeTicket &+= 1
            let ticket = noticeTicket
            noticeTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(550)) } catch { return }
                guard let self, self.noticeTicket == ticket, !Task.isCancelled else { return }
                self.presentBanner()
            }
        } else {
            presentBanner()
        }
    }

    private func presentBanner() {
        guard !asleep, flight == nil, panel != nil, notice != nil, banner == nil else { return }
        noticeTask?.cancel()
        let seconds = options.seconds(for: notice?.kind)
        if let saved = interruptedReceipt, saved.item.id == notice?.id, saved.countdown.seconds == seconds {
            noticeCountdown = saved.countdown
        } else {
            noticeCountdown = HUDNoticeCountdown(seconds: seconds)
        }
        if notice?.kind == .completion || notice?.kind == .issue {
            interruptedReceipt = nil
            receiptRevision = store.replies.sourceRevision
        }
        banner = makePanel(HUDNotification(controller: self, store: store))
        if animateNotice {
            beginNoticeTransition(.entering)
        } else {
            noticePhase = .visible
            layoutBanner()
            scheduleDismissal()
        }
        banner?.orderFrontRegardless()
    }

    private func beginNoticeTransition(_ phase: HUDNoticePhase) {
        pauseCountdown()
        noticePhase = phase
        noticeTicket &+= 1
        heldNotice = false
        banner?.ignoresMouseEvents = true
        layoutBanner()
        // Detached Spaces can stop presenting SwiftUI frames. Normal
        // progression is driven by the animation's removal callback.
        let ticket = noticeTicket
        noticeTask = Task { [weak self] in
            let seconds = phase == .entering ? HUDNoticeSpring.entryDuration : HUDNoticeSpring.exitDuration
            do { try await Task.sleep(for: .seconds(seconds + 0.38)) } catch { return }
            if !Task.isCancelled { self?.completeNoticeTransition(ticket) }
        }
    }

    func respondToNotice(_ ticket: UInt) {
        guard ticket == noticeTicket, noticePhase.moving, animateNotice, options.interaction.recoil, !asleep, flight == nil else { return }
        let spring = HUDNoticeSpring(ticket: ticket, returning: noticePhase == .retreating)
        if hover == nil && islandHeight > 0 {
            halo.respond(spring)
        } else {
            noticeSpring = spring
        }
    }

    func completeNoticeTransition(_ ticket: UInt) {
        guard noticeTicket == ticket, !asleep, noticePhase.moving else { return }
        noticeTask?.cancel()
        guard flight == nil else {
            landedWhileCarried = ticket
            return
        }
        if noticePhase == .retreating {
            hideBanner()
            showNext()
        } else if queue.current?.id != notice?.id {
            if animateNotice {
                beginNoticeTransition(.retreating)
                return
            }
            hideBanner()
            showNext()
        } else {
            noticePhase = .visible
            layoutBanner()
            banner?.ignoresMouseEvents = false
            heldNotice = banner?.frame.contains(NSEvent.mouseLocation) == true
            scheduleDismissal()
        }
    }

    private func pauseCountdown() {
        noticeTask?.cancel()
        noticeTask = nil
        if noticeCountdown.deadline != nil { noticeCountdown.pause(at: .now) }
    }

    private func scheduleDismissal() {
        guard noticePhase == .visible else { return }
        noticeTask?.cancel()
        if noticeCountdown.seconds != options.seconds(for: notice?.kind) {
            noticeCountdown = HUDNoticeCountdown(seconds: options.seconds(for: notice?.kind))
        }
        guard !asleep, !heldNotice, flight == nil, let id = notice?.id else {
            pauseCountdown()
            return
        }
        noticeCountdown.resume(at: .now)
        guard let deadline = noticeCountdown.deadline else { return }
        let ticket = noticeTicket
        noticeTask = Task { [weak self] in
            do { try await Task.sleep(until: deadline, tolerance: .milliseconds(20), clock: .continuous) }
            catch { return }
            guard let self, !Task.isCancelled, self.noticeTicket == ticket, self.notice?.id == id,
                  self.noticeCountdown.deadline == deadline else { return }
            self.dismissNotice(id)
        }
    }

    private func closedAnchor(on screen: NSScreen) -> CGRect {
        if edge == .notch, let notch = screen.notch {
            return HUDPosition.island(screen: screen.frame, notch: notch, options: options, expanded: false)
        }
        return edge.frame(visible: screen.visibleFrame, notch: nil, expanded: false, options: options)
    }

    private func noticeAnchor(_ frame: CGRect, expanded: Bool) -> CGRect {
        guard expanded, edge.vertical else { return frame }
        let inset = options.railSize(vertical: true, folded: false).width + 6
        guard inset < frame.width else { return frame }
        return frame.divided(atDistance: inset, from: edge == .left ? .minXEdge : .maxXEdge).remainder
    }

    private func carryBanner(_ motion: HUDUnfold.Flight) {
        guard let banner, noticePhase == .visible || noticePhase.moving, let panelBounds, let screen,
              let host = banner.contentView as? HUDMotionHost else { return }
        // The moving phase owns a completion fallback, not a dwell timer.
        if noticePhase == .visible { pauseCountdown() }
        heldNotice = false
        banner.ignoresMouseEvents = true
        let closed = HUDPillGeometry.frame(edge: edge, rail: closedAnchor(on: screen),
            visible: screen.visibleFrame, width: noticeWidth, flying: noticePhase.moving)
        let expanded = HUDPillGeometry.frame(edge: edge.forExpandedNotice,
            rail: noticeAnchor(panelBounds, expanded: true), visible: screen.visibleFrame,
            width: noticeWidth, flying: noticePhase.moving)
        let goal = motion.opening ? expanded : closed
        let distance = HUDUnfold.Aperture.reach
        // Use the mask's actual displayed phase for both windows. Querying
        // their separate presentation layers can read two different frames
        // in a quick reversal, causing the pill to cross the moving edge.
        let origin: CGRect
        if edge.vertical {
            origin = host.presentedFrame ?? banner.frame
        } else {
            let amount = distance(motion.origin)
            origin = closed.offsetBy(dx: amount * (expanded.midX - closed.midX),
                                     dy: amount * (expanded.midY - closed.midY))
        }
        let span = distance(motion.end) - distance(motion.origin)
        let fractions = motion.samples.map {
            abs(span) < 0.0001 ? CGFloat(1) : (distance($0) - distance(motion.origin)) / span
        }
        // A reversal can ride a few points beyond the new launch point
        // before turning. Include those frames in the notification window.
        var union = origin.union(goal)
        for f in fractions where f < 0 || f > 1 {
            union = union.union(origin.offsetBy(dx: f * (goal.midX - origin.midX), dy: f * (goal.midY - origin.midY)))
        }
        union = union.integral
        banner.setFrame(union, display: false)
        host.carry(from: origin, to: goal, in: union, fractions: fractions, duration: motion.duration)
    }

    var railBounds: CGRect? { panel?.frame }
    var panelBounds: CGRect? {
        guard let rail = panel?.frame else { return nil }
        if hover != nil, let flyout { return rail.union(flyout.frame) }
        return rail
    }
    var pillBounds: CGRect? { banner?.frame }

    private func layoutBanner() {
        guard flight == nil, let banner, let panelBounds, let notice, let rect = screen?.visibleFrame else { return }
        let direction = hover == nil ? edge : edge.forExpandedNotice
        if noticeEdge != direction { noticeEdge = direction }
        let anchor = noticeAnchor(panelBounds, expanded: hover != nil)
        let width = notice.pillWidth(hideNames: options.hideNames)
        let target = HUDPillGeometry.frame(edge: direction, rail: anchor, visible: rect, width: width, flying: false)
        let lead = HUDPillGeometry.lead(edge: direction, rail: anchor, target: target)
        if lead != noticeLead { noticeLead = lead }
        if noticeWidth != target.width { noticeWidth = target.width }
        let frame = noticePhase.moving ? HUDPillGeometry.frame(
            edge: direction, rail: anchor, visible: rect, width: width, flying: true) : target
        if banner.frame != frame { banner.setFrame(frame, display: false) }
    }
}
