import SwiftUI
import QuartzCore

@Observable final class VisibleDocument {
    var page: Page?
}

/// A hidden table can stay attached for scroll and selection continuity. Its
/// retained SwiftUI subtree no longer animates incoming ledger updates.
private struct ResidentTable<Content: View>: View {
    let page: Page
    let visibility: VisibleDocument
    let content: Content
    @Environment(\.motionDisabled) private var disabled

    var body: some View {
        let paused = disabled || visibility.page != page
        content.environment(\.motionDisabled, paused)
            .transaction {
                if paused {
                    $0.animation = nil
                    $0.disablesAnimations = true
                }
            }
    }
}

/// Keep table views warm during rapid navigation. Detach chart pages as soon
/// as they leave the screen to avoid compositing their inactive glass layers.
struct FrequentPageHost<Content: View>: NSViewRepresentable {
    let page: Page
    @ViewBuilder var content: () -> Content

    func makeNSView(context: Context) -> Viewport { Viewport() }

    func updateNSView(_ viewport: Viewport, context: Context) {
        let body = content()
        let root: AnyView
        if page == .requests || page == .sessions {
            root = AnyView(ResidentTable(page: page, visibility: viewport.visibility, content: body)
                .environment(\.self, context.environment).environment(viewport.visibility))
        } else {
            root = AnyView(body.environment(\.self, context.environment).environment(viewport.visibility))
        }
        viewport.show(page, root: root)
        viewport.present(context.environment.documentEntrance)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Viewport, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    @MainActor final class Viewport: NSView, PageFocusBoundary {
        private var hosts: [Page: NSHostingView<AnyView>] = [:]
        let visibility = VisibleDocument()
        private var current: Page?
        private let document = NSView()
        private var coolDown: Task<Void, Never>?
        private var lastEntrance: UInt?

        // Only the document layer moves. AppKit's split panes, table geometry,
        // toolbar and hit targets remain at their final positions throughout.
        func present(_ sequence: UInt?) {
            guard lastEntrance != sequence else { return }
            lastEntrance = sequence
            guard let layer = document.layer else { return }
            let key = "TokenLens.documentEntrance"
            layer.removeAnimation(forKey: key)
            guard sequence != nil else { return }
            let slide = CABasicAnimation(keyPath: "transform.translation.x")
            slide.isAdditive = true
            slide.fromValue = MotionVisit.pageTravel
            slide.toValue = 0
            slide.duration = MotionVisit.pageEntranceDuration
            slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(slide, forKey: key)
        }

        private func coolHiddenPages() {
            for (page, host) in hosts where page != current && page != .requests && host.superview != nil {
                host.removeFromSuperview()
            }
        }

        private func scheduleCoolDown() {
            coolDown?.cancel()
            if ProcessInfo.processInfo.isLowPowerModeEnabled || window?.occlusionState.contains(.visible) != true {
                coolHiddenPages()
                return
            }
            coolDown = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(950)) } catch { return }
                self?.coolHiddenPages()
            }
        }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            document.wantsLayer = true
            document.clipsToBounds = true
            document.layer?.masksToBounds = true
            addSubview(document)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        // During a split-view update, AppKit can offer the hosting view the full
        // window before the detail pane settles. Constrain both the page's layout
        // and its drawing to the actual pane and the unobscured window content.
        private func arrangeDocument() {
            var frame = bounds
            if let window {
                var pane = convert(window.contentLayoutRect, from: nil)
                var child: NSView = self
                while let parent = child.superview {
                    if parent is NSSplitView {
                        pane = pane.intersection(convert(child.bounds, from: child))
                    }
                    child = parent
                }
                if pane.isEmpty || !bounds.intersects(pane) {
                    frame = .zero
                } else {
                    // Size against the pane itself, not how much of it is visible
                    // during a slide. Translating a correctly sized page must only
                    // change its presentation, never repack the dashboard's columns.
                    let width = min(bounds.width, pane.width)
                    let height = min(bounds.height, pane.height)
                    frame = CGRect(x: min(max(bounds.minX, pane.minX), bounds.maxX - width),
                                   y: min(max(bounds.minY, pane.minY), bounds.maxY - height),
                                   width: width, height: height)
                }
            }
            if document.frame != frame { document.frame = frame }
            if let current, let host = hosts[current], host.frame != document.bounds {
                host.frame = document.bounds
            }
        }

        override func layout() {
            super.layout()
            arrangeDocument()
        }

        override func resizeSubviews(withOldSize oldSize: NSSize) {
            arrangeDocument()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                coolDown?.cancel()
                present(nil)
                coolHiddenPages()
            }
            needsLayout = true
        }

        func show(_ page: Page, root: AnyView) {
            if current == page, let host = hosts[page] {
                arrangeDocument()
                host.rootView = root
                return
            }
            if let current, let outgoing = hosts[current] {
                if let responder = window?.firstResponder as? NSView, responder.isDescendant(of: outgoing) {
                    window?.makeFirstResponder(nil)
                }
                if current == .requests || current == .sessions {
                    outgoing.isHidden = true
                } else {
                    outgoing.removeFromSuperview()
                }
            }
            let incoming: NSHostingView<AnyView>
            let cached = hosts[page]
            if let cached {
                incoming = cached
            } else {
                incoming = NSHostingView(rootView: root)
                incoming.sizingOptions = []
                incoming.safeAreaRegions = []
                incoming.sceneBridgingOptions = []
                hosts[page] = incoming
            }
            current = page
            visibility.page = page
            arrangeDocument()
            if cached != nil { incoming.rootView = root }
            if incoming.superview == nil { document.addSubview(incoming) }
            incoming.isHidden = false
            if page == .overview || page == .trends {
                // SwiftUI's session table can be heavy even while hidden. Once
                // the user returns to charts, retain its state off-window.
                coolDown?.cancel()
                coolHiddenPages()
            } else if page == .sessions {
                coolDown?.cancel()
            } else if hosts[.sessions]?.superview != nil {
                scheduleCoolDown()
            }
            NSAccessibility.post(element: self, notification: .layoutChanged)
        }
    }
}
