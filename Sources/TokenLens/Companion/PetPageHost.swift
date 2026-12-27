import AppKit
import SwiftUI

private struct CompanionKey: EnvironmentKey {
    static let defaultValue: PetController? = nil
}

extension EnvironmentValues {
    var companion: PetController? {
        get { self[CompanionKey.self] }
        set { self[CompanionKey.self] = newValue }
    }
}

/// Attach the existing dashboard's display to the companion only while the page is mounted.
/// The controller never owns this view or the containing window.
struct PetPageHost: NSViewRepresentable {
    let controller: PetController

    final class Anchor: NSView {
        weak var controller: PetController?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { controller?.detachPage(self) }
            else { controller?.attachPage(self) }
        }
    }

    func makeNSView(context: Context) -> Anchor {
        let view = Anchor()
        view.controller = controller
        return view
    }

    func updateNSView(_ view: Anchor, context: Context) {}

    static func dismantleNSView(_ view: Anchor, coordinator: ()) {
        view.controller?.detachPage(view)
        view.controller = nil
    }
}

/// Only the short desktop hint floats with the character. It never takes keyboard focus.
@MainActor @Observable final class PetNotice {
    var text = ""
    var waiting = false
}

struct PetNoticeLabel: View {
    let notice: PetNotice
    @Environment(AppSettings.self) private var settings

    var body: some View {
        HStack(spacing: 6) {
            if notice.waiting {
                Image(systemName: "questionmark.bubble.fill").foregroundStyle(PetInk.amber)
            }
            Text(notice.text).font(.system(size: 12, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.85)
            if notice.waiting {
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .lensSurface(in: Capsule())
        .environment(\.colorScheme, settings.theme.scheme ?? colorScheme)
    }

    @Environment(\.colorScheme) private var colorScheme
}
