import Cocoa
import Combine
import QuartzCore
import SwiftUI

final class PetSurface: NSView {
    var drawing = NSRect.zero
    weak var manager: PetController?
    var press = CGPoint.zero
    var windowStart = CGPoint.zero
    var dragged = false
    var pressTime = 0.0
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    let stage = PetStage()
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
            return
        }
        pressTime = event.timestamp
        press = NSEvent.mouseLocation
        windowStart = window?.frame.origin ?? .zero
        dragged = false
        manager?.walking = nil
        manager?.pressed = true
    }
    override func mouseDragged(with event: NSEvent) {
        let m = NSEvent.mouseLocation
        if hypot(m.x - press.x, m.y - press.y) < 3 && !dragged { return }
        if !dragged {
            dragged = true
            manager?.dragging = true
            manager?.updateRate()
        }
        let x = windowStart.x + m.x - press.x
        let y = windowStart.y + m.y - press.y
        if abs(event.deltaX) > 0.6 { manager?.dragSide = event.deltaX > 0 ? "running-right" : "running-left" }
        window?.setFrameOrigin(CGPoint(x: x, y: y))
    }
    override func mouseUp(with event: NSEvent) {
        guard let d = manager, d.pressed else { return }
        d.pressed = false
        d.dragging = false

        if dragged {
            d.fit()
            d.savePoint()
            d.m.play("jumping")
            return
        }
        if event.timestamp - pressTime >= 0.75 {
            d.m.play("bonus9-2", manual: true)
            d.m.bond()
            d.burst(symbol: "heart.fill")
            d.m.say(tr("哇啊——我抓紧啦！"))
            return
        }
        d.open(event.clickCount >= 2 ? .home : .usage)
    }
    override func rightMouseDown(with event: NSEvent) {
        if let d = manager { NSMenu.popUpContextMenu(d.menu(), with: event, for: self) }
    }
    override func scrollWheel(with event: NSEvent) {
        if let p = manager?.m.prefs {
            p.scale = min(
                360, max(90, p.scale + event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.7 : 5)))
        }
    }
}
final class PetWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    init(_ view: NSView) {
        super.init(
            contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: false
        )
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        contentView = view
        isExcludedFromWindowsMenu = true
    }
}
struct PetStroll {
    let origin: CGPoint
    let dx: Double
    let start: Double
    let duration: Double
}
@MainActor
final class PetController: NSObject {
    let m: PetModel
    let signals = PetSignals()
    let shortcut = PetShortcut()
    private(set) weak var pageHost: NSView?
    var available: Bool { !m.test || CommandLine.arguments.contains("--pet-preview") }
    private var pageVisible: Bool { Self.visible(pageHost?.window) }
    var pursuit = PetPursuit()
    var pounce: PetPounce?
    var curiosityAfter = 0.0
    var lastPoll = Date.distantPast
    var observers = Set<AnyCancellable>()
    var installed = false
    var lastRevision = 0
    var lastStamp: Date?
    init(store: UsageStore) {
        m = PetModel(store: store, test: store.isDemo)
        super.init()
    }
    let pet = PetSurface(frame: NSMakeRect(0, 0, 148, 205))
    lazy var panel = PetWindow(pet)
    private let notice = PetNotice()
    lazy var talk: PetWindow = {
        let root = PetNoticeView(frame: NSMakeRect(0, 0, 210, 34))
        root.pressed = { [weak self] in
            guard let self else { return }
            if self.m.waits.count == 1, let wait = self.m.waits.first {
                self.m.openAnswer(wait)
            } else if !self.m.waits.isEmpty {
                self.open(.usage)
            }
        }
        let bubble = NSHostingView(rootView: PetNoticeLabel(notice: notice)
            .environment(m.store.settings))
        bubble.sizingOptions = []
        bubble.frame = root.bounds
        bubble.autoresizingMask = [.width, .height]
        root.addSubview(bubble)
        let w = PetWindow(root)
        w.ignoresMouseEvents = true
        return w
    }()
    private var clock = PetClock()
    private var deadline: Timer?
    private var pageTick: Timer?
    private var link: CADisplayLink?
    private weak var clockView: NSView?
    private var nativeRate = 60
    private var conservative = false
    private var reducedMotion = false
    private var nextPoll = 0.0
    private var nextHitTest = 0.0
    var walking: PetStroll?
    var pressed = false, dragging = false
    var dragSide = "running-right"
    var scaled = 0.0, lastPointer = CGPoint.zero, lastMove = 0.0, gazeIndex: Int?
    var shown = ""
    var actions = [() -> Void]()
    var safeRect: NSRect {
        panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 720)
    }
    var shouldShow: Bool {
        if m.hidden || !m.prefs.enabled { return false }
        if !m.prefs.onlyFront { return true }
        let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        return id == "com.openai.chat" || id == "com.openai.codex" || id == Bundle.main.bundleIdentifier
    }
    func install(openCompanion: @escaping () -> Void, openDashboard: @escaping () -> Void, openSession: @escaping (ConsentSession) -> Void) {
        guard !installed, available else { return }
        guard m.atlas.original("pounce") != nil else { return }
        installed = true
        shortcut.connect(openCompanion)
        m.showDashboard = openDashboard
        m.showSession = openSession
        m.debug.onChange = { [weak self] _ in
            self?.stopPounce()
            self?.updateRate(force: true)
        }
        m.refreshRequested = { [weak self] in
            guard let self, !self.m.test, !self.m.loading else { return }
            self.m.loading = true
            Task { @MainActor in
                await self.m.store.reload()
                self.m.loading = false
                self.m.refresh()
            }
        }
        m.prefs.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.settingsChanged() }
        }.store(in: &observers)
        m.$hidden.removeDuplicates().dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.visibility() }
        }.store(in: &observers)
        m.$tab.removeDuplicates().dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.syncClock() }
        }.store(in: &observers)
        m.$focus.map(\.due).removeDuplicates().dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.syncClock() }
        }.store(in: &observers)
        NotificationCenter.default.addObserver(
            self, selector: #selector(willQuit), name: NSApplication.willTerminateNotification, object: nil)
        pet.manager = self
        pet.wantsLayer = true
        pet.stage.install(pet.layer!)
        m.resetPosition = { [weak self] in self?.reset() }
        m.presentPet = { [weak self] in self?.visibility() }
        m.effect = { [weak self] x in self?.burst(symbol: x) }
        m.beginWalk = { [weak self] dir, dt in self?.walk(dir, dt) }
        m.stopWalk = { [weak self] in self?.walking = nil }
        size()
        let saved = m.prefs.d.string(forKey: "origin")
        if shouldShow { panel.orderFrontRegardless() }
        if let location = saved {
            panel.setFrameOrigin(NSPointFromString(location))
            fit()
        } else {
            let screen = NSScreen.main?.visibleFrame ?? safeRect
            panel.setFrameOrigin(NSPoint(x: screen.maxX - panel.frame.width - 36, y: screen.minY + 24))
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(self, selector: #selector(hostChanged), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(frontChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        installClockObservers()
        NotificationCenter.default.addObserver(
            self, selector: #selector(screens), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
        hostChanged()
        if m.prefs.enabled {
            m.refresh()
            m.play("waving")
            m.say("单击看用量，双击打开小绫", seconds: 5)
        }
        if panel.isVisible { step() }
        publishShortcut()
    }
    @objc func willQuit() {
        installed = false
        link?.invalidate()
        deadline?.invalidate()
        pageTick?.invalidate()
        observers.removeAll()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        stopPounce()
        savePoint()
    }
    func settingsChanged() {
        if !m.prefs.keepsakes {
            if !m.pocket.stamps.isEmpty { m.pocket = PetPocket(day: Calendar.current.startOfDay(for: Date())) }
            if !m.test && m.prefs.d.object(forKey: PetPocket.key) != nil {
                m.prefs.d.removeObject(forKey: PetPocket.key)
            }
        }
        if !m.prefs.enabled {
            stopPounce()
            walking = nil
            talk.orderOut(nil)
        }
        if !m.prefs.events { m.recentID = nil }
        if !m.prefs.events || !m.prefs.prompts {
            lastPoll = .distantPast
            poll()
        }
        if !m.prefs.lens {
            m.statsCache.clear()
            if m.data != PetStats() { m.data = PetStats() }
        }
        if m.prefs.lens && !m.data.loaded { m.refresh() }
        visibility()
    }
    func poll() {
        let now = Date()
        guard now.timeIntervalSince(lastPoll) > 0.46 else { return }
        lastPoll = now
        let snap = signals.poll(m.store, now: now)
        m.updateActivity(snap.agents, visible: panel.isVisible)
        if !m.store.settings.codexEnabled, m.recentID != nil { m.recentID = nil }
        if m.prefs.events, let id = snap.recentID, id != m.recentID {
            m.recentID = id
            m.lastRefresh = .distantPast
        }
        if snap.newWait != nil, m.prefs.prompts, !m.waits.isEmpty {
            stopPounce()
            walking = nil
            burst(symbol: "questionmark.circle.fill")
        }
        let revision = m.store.codexQuotaRevision
        if m.prefs.lens
            && (lastStamp != m.store.lastUpdated || revision != lastRevision
                || m.data.scope != m.store.scope
                || now.timeIntervalSince(m.lastRefresh) > (pageVisible && m.tab == .usage ? 4 : 25))
        {
            m.refresh()
            lastStamp = m.store.lastUpdated
            lastRevision = revision
        }
        if panel.isVisible && m.prefs.events && (m.prefs.chatter || m.prefs.keepsakes) {
            m.noticeMoment(visible: !pressed && pounce == nil && walking == nil)
        }
        publishShortcut()
    }
    // Use the host view as the display-link source only while this destination is mounted.
    // An outgoing host may detach after a rapid return to the companion page.
    func attachPage(_ view: NSView) {
        guard view.window != nil else { return }
        pageHost = view
        // AppKit can attach during a SwiftUI update. Publish after that transaction.
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, self.pageHost === view, view.window != nil else { return }
            self.syncClock()
        }
    }

    func detachPage(_ view: NSView) {
        guard pageHost === view else { return }
        pageHost = nil
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pageHost == nil else { return }
            self.m.endPreview()
            self.syncClock()
        }
    }

    @objc func screens() {
        stopPounce()
        fit()
        syncClock()
    }
    @objc func frontChanged() {
        if m.prefs.onlyFront { visibility() }
    }
    @objc func hostChanged() {
        let ids = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }.compactMap {
            $0.bundleIdentifier
        }
        let codex = ids.contains("com.openai.codex")
        let classic = ids.contains("com.openai.chat")
        if codex != m.connected { m.connected = codex }
        if classic != m.classic { m.classic = classic }
        visibility()
    }
    func visibility() {
        guard installed else { return }
        if shouldShow {
            if !panel.isVisible {
                panel.orderFrontRegardless()
                lastPointer = NSEvent.mouseLocation
            }
        } else if panel.isVisible {
            stopPounce()
            panel.orderOut(nil)
            talk.orderOut(nil)
        }
        if panel.alphaValue != m.prefs.alpha { panel.alphaValue = m.prefs.alpha }
        if m.prefs.scale != scaled { size() }
        syncClock()
        if clockView === pet { updateHitTestAndNotice() }
    }

    private func updateHitTestAndNotice() {
        if talk.isVisible {
            let pass = m.prefs.locked || m.waits.isEmpty
            if talk.ignoresMouseEvents != pass { talk.ignoresMouseEvents = pass }
        }
        if panel.isVisible && !pressed && pounce == nil {
            let q = NSEvent.mouseLocation
            let hit = pet.drawing.insetBy(dx: -9, dy: -7).offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
            let pass = m.prefs.locked || (panel.frame.contains(q) && !hit.contains(q))
            if panel.ignoresMouseEvents != pass { panel.ignoresMouseEvents = pass }
        }
        if panel.isVisible && (!m.tip.isEmpty || !m.waits.isEmpty) {
            showTip()
        } else if talk.isVisible {
            talk.orderOut(nil)
        }
    }
    private var lastBubbleLift = 0.0
    func showTip() {
        let waiting = !m.waits.isEmpty
        let message = waiting ? (m.waits.count > 1 ? tr("\(m.waits.count) 个会话等你回应") : tr("那个……这里等你点个头。")) : m.tip
        if shown != message || notice.waiting != waiting {
            shown = message
            notice.text = message
            notice.waiting = waiting
            talk.ignoresMouseEvents = !waiting || m.prefs.locked
            let width = (message as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]).width
            talk.setContentSize(NSSize(width: min(288, max(86, ceil(width) + (waiting ? 66 : 30))), height: 32))
        }
        let r = panel.frame
        let s = safeRect
        let lift = pet.stage.lift
        lastBubbleLift = lift
        let y = r.minY + scaled + 11 + lift
        let origin = NSPoint(
            x: min(max(s.minX, r.midX - talk.frame.width / 2), s.maxX - talk.frame.width),
            y: y + 34 > s.maxY ? max(s.minY, r.minY - 36) : y)
        if talk.frame.origin != origin { talk.setFrameOrigin(origin) }
        if !talk.isVisible { talk.orderFrontRegardless() }
    }
    func fit() {
        let v = safeRect
        let r = panel.frame
        panel.setFrameOrigin(
            NSPoint(x: max(v.minX, min(r.minX, v.maxX - r.width)), y: max(v.minY, min(r.minY, v.maxY - r.height))))
    }
    func savePoint() {
        if m.test || pounce != nil { return }
        m.prefs.d.set(NSStringFromPoint(panel.frame.origin), forKey: "origin")
    }
    func size() {
        stopPounce()
        let r = panel.frame
        scaled = m.prefs.scale
        let w = round(scaled * 0.91)
        panel.setFrame(NSMakeRect(round(r.midX - w / 2), r.minY, w, round(scaled * 1.23) + 9), display: true)
        fit()
    }
    func reset() {
        guard installed else { return }
        stopPounce()
        m.prefs.enabled = true
        m.hidden = false
        m.prefs.locked = false
        walking = nil
        let frame = NSScreen.main?.visibleFrame ?? safeRect
        panel.setFrameOrigin(NSPoint(x: frame.maxX - panel.frame.width - 36, y: frame.minY + 24))
        savePoint()
        visibility()
    }
    func walk(_ d: Int, _ duration: Double) {
        guard panel.isVisible else { return }
        let x = panel.frame.minX
        let dx = Double(d) * min(scaled * 1.05, 160)
        let maxX = safeRect.maxX - panel.frame.width
        let minX = safeRect.minX
        let delta = min(maxX, max(minX, x + dx)) - x
        guard abs(delta) > 25 else {
            m.action = "bonus4-1"
            return
        }
        walking = PetStroll(origin: panel.frame.origin, dx: delta, start: m.now, duration: duration)
    }
    func gaze() -> Int? {
        guard m.prefs.follow else {
            gazeIndex = nil
            return nil
        }
        let q = NSEvent.mouseLocation
        let t = m.now
        if hypot(lastPointer.x - q.x, lastPointer.y - q.y) > 1.5 {
            lastPointer = q
            lastMove = t
        }
        guard t - lastMove < 1.8 else {
            gazeIndex = nil
            return nil
        }
        let dx = q.x - panel.frame.midX
        let dy = q.y - panel.frame.minY - scaled * 0.59
        guard hypot(dx, dy) > scaled * 0.13 else { return nil }
        let f = atan2(dx, dy) * 8 / Double.pi
        if let prev = gazeIndex, abs((f - Double(prev) + 24).truncatingRemainder(dividingBy: 16) - 8) < 0.62 {
            return prev
        }
        gazeIndex = (Int(round(f)) + 16) % 16
        return gazeIndex
    }
    // A visible portrait can drive the same clock even when the desktop
    // character is disabled. Never run an independent polling or preview loop.
    private static func visible(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        return window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
    }

    private static let screenLocked = Notification.Name("com.apple.screenIsLocked")
    private static let screenUnlocked = Notification.Name("com.apple.screenIsUnlocked")
    private func installClockObservers() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(suspensionChanged(_:)), name: name, object: nil)
        }
        // Locking a Mac does not always put the display to sleep.
        for name in [Self.screenLocked, Self.screenUnlocked] {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(suspensionChanged(_:)), name: name, object: nil, suspensionBehavior: .deliverImmediately)
        }
        center.addObserver(self, selector: #selector(powerChanged), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(powerChanged), name: name, object: nil)
        }
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didChangeScreenNotification,
                     NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowChanged(_:)), name: name, object: nil)
        }
    }

    @objc private func suspensionChanged(_ notification: Notification) {
        switch notification.name {
        case NSWorkspace.willSleepNotification: clock.pauses.insert(.computer)
        case NSWorkspace.didWakeNotification: clock.pauses.remove(.computer)
        case NSWorkspace.screensDidSleepNotification: clock.pauses.insert(.display)
        case NSWorkspace.screensDidWakeNotification: clock.pauses.remove(.display)
        case NSWorkspace.sessionDidResignActiveNotification: clock.pauses.insert(.session)
        case NSWorkspace.sessionDidBecomeActiveNotification: clock.pauses.remove(.session)
        case Self.screenLocked: clock.pauses.insert(.lock)
        case Self.screenUnlocked: clock.pauses.remove(.lock)
        default: return
        }
        if clock.pauses.isEmpty {
            hostChanged()
        } else {
            syncClock()
        }
    }

    @objc private nonisolated func powerChanged() {
        Task { @MainActor [weak self] in self?.syncClock() }
    }

    @objc private func windowChanged(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === panel || window === pageHost?.window else { return }
        if notification.name == NSWindow.willCloseNotification, window === pageHost?.window {
            m.endPreview()
        }
        // AppKit posts willClose before isVisible changes.
        DispatchQueue.main.async { [weak self] in self?.syncClock() }
    }

    private func syncClock() {
        guard installed else { return }
        publishShortcut()
        let desktop = Self.visible(panel)
        let source = desktop ? pet : pageVisible ? pageHost : nil
        let work = clock.work(visible: source != nil, focusDue: m.focus.due)
        if !desktop || work != .render {
            if pounce != nil { stopPounce() }
            if talk.isVisible { talk.orderOut(nil) }
            pressed = false
            dragging = false
            walking = nil
        }
        // Usage and settings have no animated portrait. A display link may still
        // wake at the screen's minimum refresh rate despite a low preferred rate.
        let staticPage = work == .render && !desktop && !m.tab.showsPortrait
        if !staticPage {
            pageTick?.invalidate()
            pageTick = nil
        }
        if staticPage || work != .render || source !== clockView {
            link?.invalidate()
            link = nil
            clockView = nil
        }
        if case let .focusDeadline(due) = work {
            if deadline?.fireDate == due { return }
            deadline?.invalidate()
            let alarm = Timer(fire: due, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.m.focus.due == due else { return }
                    self.m.lastTick = .distantPast
                    self.m.oneSecond()
                    self.syncClock()
                }
            }
            deadline = alarm
            RunLoop.main.add(alarm, forMode: .common)
            return
        }
        deadline?.invalidate()
        deadline = nil
        guard work == .render, let source else { return }
        if staticPage {
            guard pageTick == nil else { return }
            let tick = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self else { timer.invalidate(); return }
                    guard self.pageTick === timer, self.clock.pauses.isEmpty,
                          self.pageVisible, !self.m.tab.showsPortrait else { return }
                    self.poll()
                    self.m.oneSecond()
                }
            }
            tick.tolerance = 0.15
            pageTick = tick
            RunLoop.main.add(tick, forMode: .common)
            return
        }
        let process = ProcessInfo.processInfo
        conservative = process.isLowPowerModeEnabled || process.thermalState == .serious || process.thermalState == .critical
        reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        nativeRate = source.window?.screen?.maximumFramesPerSecond ?? 60
        if link == nil {
            clockView = source
            lastPoll = .distantPast
            nextPoll = 0
            nextHitTest = 0
            lastPointer = NSEvent.mouseLocation
            let display = source.displayLink(target: self, selector: #selector(render(_:)))
            display.add(to: .main, forMode: .common)
            link = display
        }
        updateRate(force: true)
    }

    private var requestedRate = 0
    func updateRate(force: Bool = false) {
        guard let link else { return }
        let now = m.now
        let high =
            walking != nil || dragging || now < m.activeUntil || m.pinned != nil || pounce != nil
            || (m.debug.current != nil && pageVisible) || (m.playing != "idle" && m.playing != "look" && now - m.started < 1.5)
        let hz = PetClock.rate(native: nativeRate, animating: high, tracking: m.playing == "look",
                               conserving: conservative || reducedMotion || m.prefs.eco)
        guard force || requestedRate != hz else { return }
        requestedRate = hz
        link.preferredFrameRateRange = CAFrameRateRange(
            minimum: Float(min(hz, 30)), maximum: Float(hz), preferred: Float(hz))
    }
    @objc func render(_ link: CADisplayLink) {
        guard link === self.link, clock.shouldDraw(at: link.targetTimestamp, rate: requestedRate) else { return }
        let t = m.now
        if t >= nextPoll {
            nextPoll = t + 0.5
            poll()
            m.oneSecond()
        }
        step()
        if clockView === pet, t >= nextHitTest {
            nextHitTest = t + 0.12
            updateHitTestAndNotice()
        }
        updateRate()
    }
    func step() {
        let t = m.now
        guard clockView === pet || (link == nil && panel.isVisible) || m.tab.showsPortrait else { return }
        if m.debug.current != nil && pageVisible { m.debug.tick(t) }
        if let w = walking {
            let phase = min(1, max(0, (t - w.start) / w.duration))
            // Short acceleration and braking, steady velocity through the middle of the run.
            let u =
                phase < 0.15
                ? phase * phase / 0.255
                : phase > 0.85 ? 1 - (1 - phase) * (1 - phase) / 0.255 : (phase - 0.075) / 0.85
            panel.setFrameOrigin(CGPoint(x: w.origin.x + w.dx * u, y: w.origin.y))
            if phase >= 1 {
                walking = nil
                savePoint()
            }
        }
        let quiet = reducedMotion
        let look = clockView === pet ? gaze() : nil
        if pounce != nil { m.lastRandom = t }
        let catchAge = clockView === pet ? catchPointer(t, quiet: quiet) : nil
        if catchAge == nil { m.choose(look) }
        let key: String
        let time: Double
        var gaze: Int?
        var shift = CGPoint.zero
        var subtle = false
        if let age = catchAge, let jump = pounce {
            key = "pounce"
            time = age
            shift = CGPoint(
                x: (jump.hand.x - jump.destination.x - panel.frame.width / 2) * 500 / scaled,
                y: (jump.destination.y + 3 + scaled * 0.39 - jump.hand.y) * 500 / scaled)
        } else if dragging {
            key = dragSide
            time = t
        } else {
            key = m.playing
            if key == "look" { gaze = m.loopFrame }
            let age = max(0, t - m.started)
            if m.resting {
                time = PetPacing.hold(key, age: age, span: m.atlas[key].span)
                subtle = true
            } else {
                time = age * m.prefs.speed
            }
        }
        func draw(_ stage: PetStage, _ width: Double, _ height: Double, preview: Bool = false) -> CGRect {
            stage.present(
                key, time: time, clock: t, gaze: gaze, width: width, height: height,
                quiet: quiet, fx: !subtle && m.prefs.fx,
                target: preview ? .zero : shift, plain: !m.prefs.inbetweens, subtle: subtle)
        }
        if pageVisible {
            if let portrait = m.portrait, portrait.window != nil {
                _ = draw(portrait.stage, portrait.bounds.width, 209, preview: true)
            }
            if let preview = m.studioPortrait, preview.window != nil {
                if let cue = m.debug.current {
                    drawPreview(cue, in: preview, at: t, quiet: quiet)
                } else {
                    _ = draw(preview.stage, preview.bounds.width, 211, preview: true)
                    preview.showTarget(nil)
                }
            }
        }
        if clockView === pet || (link == nil && panel.isVisible && clock.pauses.isEmpty) {
            pet.drawing = draw(pet.stage, pet.bounds.width, scaled)
            // The speech panel and the character share a display clock during motion.
            if talk.isVisible && (pounce != nil || walking != nil || dragging || pet.stage.lift > 0 || lastBubbleLift > 0) {
                showTip()
            }
        }
    }
    func burst(symbol: String) {
        guard m.prefs.fx, let layer = pet.layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            return
        }
        let style = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold).applying(
            .init(paletteColors: [symbol == "sparkle" ? .systemOrange : .systemPink]))
        guard
            let mark = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(
                style)
        else { return }
        for i in 0..<7 {
            let s = CALayer()
            s.contents = mark
            s.bounds = CGRect(x: 0, y: 0, width: 15, height: 15)
            let x = pet.bounds.midX
            let y = scaled * 0.75
            let dx = CGFloat(i - 3) * scaled * 0.135
            let dy = CGFloat.random(in: 0.32...0.45) * scaled
            let p = CGMutablePath()
            p.move(to: CGPoint(x: x, y: y))
            p.addQuadCurve(to: CGPoint(x: x + dx, y: y + dy), control: CGPoint(x: x + dx * 0.75, y: y + dy * 1.2))
            let a = CAKeyframeAnimation(keyPath: "position")
            a.path = p
            let b = CABasicAnimation(keyPath: "opacity")
            b.fromValue = 1
            b.toValue = 0
            let g = CAAnimationGroup()
            g.animations = [a, b]
            g.duration = Double.random(in: 0.55...0.92)
            g.timingFunction = CAMediaTimingFunction(name: .easeOut)
            s.opacity = 0
            layer.addSublayer(s)
            s.add(g, forKey: "burst")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { s.removeFromSuperlayer() }
        }
    }
}

final class PetNoticeView: NSView {
    var pressed: (() -> Void)?
    override func hitTest(_ point: NSPoint) -> NSView? { bounds.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { pressed?() }
}
