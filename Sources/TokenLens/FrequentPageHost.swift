import SwiftUI

/// Chart hosts leave the window when inactive. The request host keeps its native
/// table attached but hidden so a round trip doesn't rebuild the scroll view.
struct FrequentPageHost<Content: View>: NSViewRepresentable {
    let page: Page
    @ViewBuilder var content: () -> Content

    func makeNSView(context: Context) -> Viewport { Viewport() }

    func updateNSView(_ viewport: Viewport, context: Context) {
        let root = AnyView(content().environment(\.self, context.environment))
        viewport.show(page, root: root)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Viewport, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    @MainActor final class Viewport: NSView, PageFocusBoundary {
        private var hosts: [Page: NSHostingView<AnyView>] = [:]
        private var current: Page?
        private let document = NSView()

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
                if current == .requests {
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
            arrangeDocument()
            if cached != nil { incoming.rootView = root }
            if incoming.superview == nil { document.addSubview(incoming) }
            incoming.isHidden = false
            NSAccessibility.post(element: self, notification: .layoutChanged)
        }
    }
}
