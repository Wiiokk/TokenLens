import SwiftUI

/// The sidebar indicates every input immediately. During a burst, expensive views
/// and their analysis jobs follow only the destination on which the user settles.
@Observable @MainActor final class PageNavigation {
    private static let coalescingInterval: TimeInterval = 0.092
    private(set) var selected: Page
    private(set) var displayed: Page
    private(set) var visit = MotionVisit.initial

    let modes = WorkspaceModes()
    private let defaults: UserDefaults
    private let cadence: MotionCadence<Page>
    @ObservationIgnored private var lastInput = -Double.infinity
    @ObservationIgnored private var pending: Task<Void, Never>?

    init(defaults: UserDefaults) {
        let initial = defaults.string(forKey: "page").flatMap(Page.init(rawValue:)) ?? .overview
        self.defaults = defaults
        // Perform the one-time migration without restoring a sender or
        // opening the Settings window unsolicited on launch.
        var page = initial
        if let old = defaults.string(forKey: "hud.workspaceSection") {
            defer { defaults.removeObject(forKey: "hud.workspaceSection") }
            if initial == .hud {
                switch AgentSection(rawValue: old) {
                case .library: page = .sources; modes.source = .library
                case .metrics: page = .activity; modes.byProject = true
                case .sessions: page = .sessions
                default: break
                }
                defaults.set(page.rawValue, forKey: "page")
            }
        }
        selected = page
        displayed = page
        cadence = MotionCadence(initial: page)
    }

    func openWorkspace(_ shortcut: AgentSection, settings: () -> Void) {
        switch shortcut {
        case .appearance:
            defaults.set(SettingsTab.hud.rawValue, forKey: "settingsTab")
            settings()
        case .sessions: modes.session = .timeline; select(.sessions)
        case .inbox: modes.agent = .tasks; select(.hud)
        case .compose: modes.agent = .compose; select(.hud)
        case .library: modes.source = .library; select(.sources)
        case .metrics: modes.byProject = true; select(.activity)
        }
    }

    func select(_ next: Page) {
        let now = ProcessInfo.processInfo.systemUptime
        // Main-thread layout can delay delivery of otherwise closely spaced clicks.
        // Use the native event clock for pointer/keyboard actions only.
        let event = NSApp?.currentEvent
        let time: TimeInterval
        switch event?.type {
        case .leftMouseDown, .leftMouseUp, .keyDown, .keyUp:
            let stamp = event?.timestamp ?? now
            time = (0...2).contains(now - stamp) ? stamp : now
        default:
            time = now
        }
        select(next, at: time, deliveryLag: max(0, now - time))
    }

    func select(_ next: Page, at time: TimeInterval, deliveryLag: TimeInterval = 0) {
        guard next != selected else { return }
        let prior = selected
        selected = next
        let interval = max(0, time - lastInput)
        lastInput = time
        let routeVisit = cadence.observe(next, at: time, distinctRoutes: true)
        pending?.cancel()
        pending = nil

        let frequent = prior.isFrequent && next.isFrequent
        let returningBetweenLivePages = prior == displayed && (
            (prior == .overview && next == .requests) || (prior == .requests && next == .overview)
        )
        // Only coalesce inputs arriving faster than the pending commit. A
        // slower reversal can already install its page with motion suppressed.
        let remaining = Self.coalescingInterval - deliveryLag
        if frequent && !returningBetweenLivePages && interval < Self.coalescingInterval && remaining > 0 {
            // A field editor in the outgoing page must not consume typing while
            // the next page is pending. Sidebar focus belongs to the sidebar.
            if next != displayed { Self.endPageEditing(in: NSApp?.keyWindow) }
            // Stop the current entrance as soon as the user changes direction.
            if visit.animated {
                visit = MotionVisit(sequence: visit.sequence, animated: false, changedAt: time)
            }
            guard next != displayed else { return }
            // Start the coalescing window at the click. A busy main actor can
            // start the task late and should not add another 92 ms after layout.
            let deadline = ContinuousClock.now.advanced(by: .seconds(remaining))
            pending = Task { [weak self] in
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                guard !Task.isCancelled, let self, selected == next else { return }
                commit(next, visit: routeVisit)
            }
        } else {
            commit(next, visit: routeVisit)
        }
    }

    static func endPageEditing(in window: NSWindow?) {
        guard let first = window?.firstResponder as? NSView else { return }
        let editor = first as? NSTextView
        var node: NSView? = editor?.isFieldEditor == true ? (editor?.delegate as? NSView ?? first) : first
        while let view = node {
            if view is PageFocusBoundary {
                window?.makeFirstResponder(nil)
                return
            }
            node = view.superview
        }
    }

    private func commit(_ page: Page, visit: MotionVisit) {
        pending = nil
        guard page != displayed else { return }
        displayed = page
        self.visit = visit
        // Companion is a utility. Opening it from the desktop must not replace
        // the ledger destination restored at the next launch.
        if page != .companion { defaults.set(page.rawValue, forKey: "page") }
    }
}

/// Marks the document viewport without taking focus from a toolbar or the sidebar.
@MainActor protocol PageFocusBoundary: AnyObject {}

extension Page {
    var usesResidentHost: Bool { isFrequent || self == .sessions }
    fileprivate var isFrequent: Bool { self == .overview || self == .requests || self == .trends }
}

/// Limit observation of pending input to the hit-test boundary and sidebar.
/// Titles, inspectors, shortcut exports and ledger demand use the displayed route.
struct NavigationInputGate<Content: View>: View {
    let navigation: PageNavigation
    let content: Content

    var body: some View {
        let active = navigation.selected == navigation.displayed
        content.allowsHitTesting(active).accessibilityHidden(!active)
    }
}
