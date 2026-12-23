import SwiftUI

/// Only publish meaningful status changes to the sidebar. Observing PetModel
/// directly here would also invalidate the list on animation and clock updates.
@MainActor @Observable
final class PetShortcut {
    enum Status: Equatable {
        case off, hidden, locked, available, focused, working, waiting

        var label: String {
            switch self {
            case .off: tr("桌宠未开启")
            case .hidden: tr("桌宠已隐藏")
            case .locked: tr("鼠标穿透中")
            case .available: tr("陪伴中")
            case .focused: tr("专注中")
            case .working: tr("陪你工作")
            case .waiting: tr("等你回应")
            }
        }

        var color: Color {
            switch self {
            case .off, .hidden: .secondary
            case .waiting: .orange
            case .locked, .focused: .blue
            case .available, .working: .mint
            }
        }
    }

    private(set) var available = false
    private(set) var status = Status.off
    @ObservationIgnored private var action: (() -> Void)?

    func connect(_ open: @escaping () -> Void) {
        action = open
        available = true
    }

    func open() { action?() }

    func update(enabled: Bool, visible: Bool, locked: Bool, waiting: Bool, focused: Bool, working: Bool) {
        let next: Status
        if !enabled { next = .off }
        else if !visible { next = .hidden }
        else if waiting { next = .waiting }
        else if locked { next = .locked }
        else if focused { next = .focused }
        else if working { next = .working }
        else { next = .available }
        if next != status { status = next }
    }
}

extension PetController {
    func publishShortcut() {
        shortcut.update(enabled: m.prefs.enabled, visible: panel.isVisible && !m.hidden,
                        locked: m.prefs.locked, waiting: !m.waits.isEmpty,
                        focused: m.focus.isActive, working: m.count > 0)
    }
}

/// A single action outside List(selection:) keeps the current page, filters,
/// request selection and scroll position intact while the companion is open.
struct PetSidebarButton: View {
    let shortcut: PetShortcut
    @ViewState private var hovered = false

    var body: some View {
        let status = shortcut.status
        Button(action: shortcut.open) {
            HStack(spacing: 9) {
                Image(nsImage: PetAtlas.shared.thumbnail("face"))
                    .resizable().scaledToFit().frame(width: 35, height: 35)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("小绫")).font(.system(size: 13, weight: .semibold))
                    HStack(spacing: 4) {
                        Circle().fill(status.color).frame(width: 6, height: 6)
                        Text(status.label).font(.system(size: 11)).foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.88)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 48)
            .background(.primary.opacity(hovered ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 14))
            .lensSurface(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(tr("打开桌面伙伴"))
        .accessibilityLabel(tr("打开桌面伙伴") + " · " + tr("小绫"))
        .accessibilityValue(status.label)
        .accessibilityIdentifier("sidebar.companion")
    }
}
