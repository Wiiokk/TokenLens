import SwiftUI

/// Keep the visited dashboard, request list and trend charts ready for a return trip.
/// Only one hosting view is in the window, so hidden pages cannot receive events
/// or expose their controls to accessibility. Leaving this group releases the cache.
struct FrequentPageHost<Content: View>: NSViewRepresentable {
    let page: Page
    @ViewBuilder var content: () -> Content

    func makeNSView(context: Context) -> Viewport { Viewport() }

    func updateNSView(_ viewport: Viewport, context: Context) {
        // A separate SwiftUI host needs the document's environment, including
        // window actions, accessibility preferences and the current navigation visit.
        let root = AnyView(content().environment(\.self, context.environment))
        viewport.show(page, root: root)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Viewport, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    @MainActor final class Viewport: NSView, PageFocusBoundary {
        private var hosts: [Page: NSHostingView<AnyView>] = [:]
        private var current: Page?

        func show(_ page: Page, root: AnyView) {
            if current == page, let host = hosts[page] {
                host.rootView = root
                return
            }
            let incoming: NSHostingView<AnyView>
            let cached = hosts[page]
            if let cached {
                incoming = cached
            } else {
                let host = NSHostingView(rootView: root)
                // The split view supplies the viewport. Asking every chart or
                // table for a min/ideal size on reattachment would rebuild it.
                host.sizingOptions = []
                host.safeAreaRegions = []
                host.sceneBridgingOptions = []
                host.autoresizingMask = [.width, .height]
                incoming = host
                hosts[page] = host
            }
            if let current, let outgoing = hosts[current] {
                if let responder = window?.firstResponder as? NSView,
                   responder.isDescendant(of: outgoing) {
                    window?.makeFirstResponder(nil)
                }
                outgoing.removeFromSuperview()
            }
            current = page
            incoming.frame = bounds
            addSubview(incoming)
            // Refresh environment and accessibility after attachment to the window.
            if cached != nil { incoming.rootView = root }
            incoming.needsLayout = true
            NSAccessibility.post(element: self, notification: .layoutChanged)
        }
    }
}
