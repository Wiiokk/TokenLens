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
            manager?.dismissCard()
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
            d.m.say("抱紧一点，再抱一会儿")
            return
        }
        if event.clickCount >= 2 {
            d.open(0)
            return
        }
        d.toggleCard()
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
final class PetController: NSObject, NSWindowDelegate, NSPopoverDelegate {
    let m: PetModel
    let shortcut = PetShortcut()
    let signals = PetSignals()
    let card = NSPopover()
    var studio: NSWindow?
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
    let bubble = NSTextField(labelWithString: "")
    lazy var talk: PetWindow = {
        let root = PetNoticeView(frame: NSMakeRect(0, 0, 210, 34))
        root.pressed = { [weak self] in
            guard let self, self.m.debug.current == nil else { return }
            if self.m.waits.count == 1, let a = self.m.waits.first {
                self.m.openAnswer(a)
            } else if !self.m.waits.isEmpty {
                self.toggleCard()
            }
        }
        root.wantsLayer = true
        root.layer?.cornerRadius = 15
        root.layer?.backgroundColor = NSColor(red: 0.96, green: 1, blue: 0.975, alpha: 0.97).cgColor
        root.layer?.borderColor = NSColor(red: 0.52, green: 0.77, blue: 0.68, alpha: 0.8).cgColor
        root.layer?.borderWidth = 1
        bubble.textColor = NSColor(red: 0.03, green: 0.32, blue: 0.28, alpha: 1)
        bubble.alignment = .center
        bubble.font = .systemFont(ofSize: 12, weight: .medium)
        bubble.maximumNumberOfLines = 1
        root.addSubview(bubble)
        let w = PetWindow(root)
        w.ignoresMouseEvents = true
        w.hasShadow = true
        return w
    }()
    var hub: NSWindow?
    private var clock = PetClock()
    private var deadline: Timer?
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
        if m.debug.current != nil { return true }
        if m.hidden || !m.prefs.enabled { return false }
        if !m.prefs.onlyFront { return true }
        let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        return id == "com.openai.chat" || id == "com.openai.codex" || id == Bundle.main.bundleIdentifier
    }
    func install(openDashboard: @escaping () -> Void, openSession: @escaping (ConsentSession) -> Void) {
        guard !installed, !m.test || CommandLine.arguments.contains("--pet-preview") else { return }
        guard m.atlas.original("pounce") != nil else { return }
        installed = true
        m.debug.onChange = { [weak self] cue in self?.previewChanged(cue) }
        m.showStudio = { [weak self] in self?.openStudio() }
        shortcut.connect { [weak self] in
            guard let self else { return }
            // Keep the active tab when bringing an existing panel back to the front.
            self.open(self.hub?.isVisible == true || self.hub?.isMiniaturized == true ? self.m.tab : 0)
        }
        m.showDashboard = { [weak self] in
            self?.dismissCard()
            openDashboard()
        }
        m.showSession = { [weak self] id in
            self?.dismissCard()
            openSession(id)
        }
        m.openPage = { [weak self] in self?.open($0) }
        m.refreshRequested = { [weak self] in
            guard let self, !self.m.test, !self.m.loading else { return }
            self.m.loading = true
            Task { @MainActor in
                await self.m.store.reload()
                self.m.loading = false
                self.m.refresh()
            }
        }
        card.behavior = .transient
        card.animates = true
        card.delegate = self
        m.prefs.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.settingsChanged() }
        }.store(in: &observers)
        m.$hidden.removeDuplicates().dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.visibility() }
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
        observers.removeAll()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        stopPounce()
        savePoint()
    }
    func settingsChanged() {
        if !m.prefs.enabled {
            stopPounce()
            walking = nil
            dismissCard()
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
        m.updateActivity(snap.agents)
        if card.isShown { fitCard() }
        if !m.store.settings.codexEnabled, m.recentID != nil { m.recentID = nil }
        if m.prefs.events, let id = snap.recentID, id != m.recentID {
            m.recentID = id
            m.lastRefresh = .distantPast
        }
        if snap.newWait != nil, m.prefs.prompts, !m.waits.isEmpty {
            if pounce?.simulated != true { stopPounce() }
            walking = nil
            burst(symbol: "questionmark.circle.fill")
        }
        let revision = m.store.codexQuotaRevision
        if m.prefs.lens
            && (lastStamp != m.store.lastUpdated || revision != lastRevision
                || m.data.scope != m.store.scope
                || now.timeIntervalSince(m.lastRefresh) > (card.isShown || Self.visible(hub) ? 4 : 25))
        {
            m.refresh()
            lastStamp = m.store.lastUpdated
            lastRevision = revision
        }
        publishShortcut()
    }
    func fitCard() {
        let desired = PetCard.size(waitCount: m.waits.count)
        if card.contentSize != desired { card.contentSize = desired }
    }
    func toggleCard() {
        if card.isShown {
            dismissCard()
            return
        }
        if card.contentViewController == nil {
            card.contentViewController = NSHostingController(rootView: PetCard(m: m, p: m.prefs))
        }
        stopPounce()
        walking = nil
        m.lastRandom = m.now
        lastPoll = .distantPast
        m.lastRefresh = .distantPast
        poll()
        let edge: NSRectEdge = panel.frame.midX > safeRect.midX ? .minX : .maxX
        let r = pet.drawing.isEmpty ? pet.bounds : pet.drawing
        fitCard()
        card.show(relativeTo: r.insetBy(dx: -3, dy: 0), of: pet, preferredEdge: edge)
        card.contentViewController?.view.window?.level = .floating
        fitCard()
    }
    func dismissCard() { if card.isShown { card.performClose(nil) } }
    func popoverDidClose(_ notification: Notification) {
        m.lastRandom = m.now
        curiosityAfter = m.now + 0.25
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
            dismissCard()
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
            let pass = m.prefs.locked || m.waits.isEmpty || m.debug.current != nil
            if talk.ignoresMouseEvents != pass { talk.ignoresMouseEvents = pass }
        }
        if panel.isVisible && !pressed && pounce == nil {
            let q = NSEvent.mouseLocation
            let hit = pet.drawing.insetBy(dx: -9, dy: -7).offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
            let pass = m.prefs.locked || (panel.frame.contains(q) && !hit.contains(q))
            if panel.ignoresMouseEvents != pass { panel.ignoresMouseEvents = pass }
        }
        if panel.isVisible && (!m.tip.isEmpty || !m.waits.isEmpty || m.debug.current != nil) && !card.isShown {
            showTip()
        } else if talk.isVisible {
            talk.orderOut(nil)
        }
    }
    private var lastBubbleLift = 0.0
    func showTip() {
        let cue = m.debug.current
        let waiting = cue?.isAlert ?? !m.waits.isEmpty
        let message =
            cue.map { "预览 · " + $0.message }
            ?? (waiting ? (m.waits.count > 1 ? "？  \(m.waits.count) 个会话等你回应  ›" : "？  有件事等你回应  ›") : m.tip)
        if shown != message {
            shown = message
            bubble.stringValue = message
            bubble.textColor =
                waiting
                ? NSColor(red: 0.54, green: 0.25, blue: 0.04, alpha: 1)
                : NSColor(red: 0.03, green: 0.32, blue: 0.28, alpha: 1)
            talk.contentView?.layer?.backgroundColor =
                (waiting
                ? NSColor(red: 1, green: 0.95, blue: 0.80, alpha: 1)
                : NSColor(red: 0.96, green: 1, blue: 0.975, alpha: 0.97)).cgColor
            talk.ignoresMouseEvents = cue != nil || !waiting || m.prefs.locked
            let width = min(265, max(75, bubble.intrinsicContentSize.width + 25))
            talk.setContentSize(NSSize(width: width, height: 32))
            bubble.frame = NSRect(x: 6, y: 5, width: width - 12, height: 21)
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
              window === panel || window === hub || window === studio else { return }
        // AppKit posts willClose before isVisible changes.
        DispatchQueue.main.async { [weak self] in self?.syncClock() }
    }

    private func syncClock() {
        guard installed else { return }
        publishShortcut()
        let desktop = Self.visible(panel)
        let source = desktop ? pet : Self.visible(hub) ? hub?.contentView : Self.visible(studio) ? studio?.contentView : nil
        let work = clock.work(visible: source != nil, focusDue: m.focus.due)
        if !desktop || work != .render {
            if pounce != nil { stopPounce() }
            if talk.isVisible { talk.orderOut(nil) }
            pressed = false
            dragging = false
            walking = nil
        }
        if work != .render || source !== clockView {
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
            || m.debug.current != nil || (m.playing != "idle" && m.playing != "look" && now - m.started < 1.5)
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
        m.debug.tick(t)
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
        let look = gaze()
        let cue = m.debug.current
        if card.isShown || pounce != nil || cue != nil { m.lastRandom = t }
        let catchAge = clockView === pet ? catchPointer(t, quiet: quiet) : nil
        if cue == nil && catchAge == nil { m.choose(look) }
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
        } else if let cue {
            key = cue.pointer ? "idle" : cue.key
            gaze = cue.gaze
            let age = m.debug.elapsed(at: t)
            let span = m.atlas[key].span
            if ["thinking", "working", "input", "authorization", "multi"].contains(cue.id) {
                time = PetPacing.hold(key, age: age, span: span)
                subtle = age > 1.4
            } else if cue.id.hasPrefix("action-") || cue.id.hasPrefix("story-") || key == "look" || cue.pointer {
                time = age
            } else {
                time = min(age, span * 0.97)
                subtle = age >= span
            }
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
                quiet: quiet && cue == nil, fx: !subtle && (m.prefs.fx || cue != nil),
                target: preview ? .zero : shift, plain: !m.prefs.inbetweens, subtle: subtle)
        }
        if Self.visible(hub), let portrait = m.portrait {
            _ = draw(portrait.stage, portrait.bounds.width, 209, preview: true)
        }
        if Self.visible(studio), let preview = m.studioPortrait {
            _ = draw(preview.stage, preview.bounds.width, 211, preview: true)
            preview.showTarget(key == "pounce" ? time : nil)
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
