import SwiftUI

/// Separate from the dashboard so menu-bar users can update with it closed.
@MainActor
final class SoftwareUpdatePanel: NSObject, NSWindowDelegate {
    private static let shared = SoftwareUpdatePanel()

    private lazy var window: NSWindow = {
        let content = SoftwareUpdateView(updater: .shared) { [weak self] in
            self?.window.performClose(nil)
        }
        let panel = NSWindow(contentViewController: NSHostingController(rootView: content))
        panel.styleMask = [.titled, .closable]
        panel.title = tr("软件更新")
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self
        panel.center()
        return panel
    }()

    static func show() {
        let window = shared.window
        if !window.isVisible {
            switch AppUpdater.shared.phase {
            case .checking, .transferring, .installing: break
            default: AppUpdater.shared.check()
            }
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if case .installing = AppUpdater.shared.phase { return false }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        if case .transferring = AppUpdater.shared.phase { AppUpdater.shared.cancelDownload() }
    }
}

private struct SoftwareUpdateView: View {
    let updater: AppUpdater
    let close: () -> Void
    @AppStorage("theme", store: AppPreferences.defaults) private var theme: ThemeMode = .system
    @AppStorage("glassPanels", store: AppPreferences.defaults) private var glassPanels = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var release: UpdateRelease? {
        switch updater.phase {
        case .available(let release), .transferring(let release, _): release
        default: nil
        }
    }

    private var title: String {
        switch updater.phase {
        case .idle, .checking: tr("正在检查更新…")
        case .current: tr("Token Lens 已是最新版本")
        case .available(let release): tr("发现新版本 \(release.version)")
        case .transferring(let release, .downloading): tr("正在下载 \(release.version)")
        case .transferring(let release, .verifying): tr("正在验证 \(release.version)")
        case .installing: tr("正在安装更新…")
        case .failed: tr("未能完成更新")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                AppIconView().frame(width: 50, height: 50).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 17, weight: .semibold))
                        .contentTransition(.opacity)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: title)
                    Text(tr("Token Lens \(updater.currentVersion) · 构建 \(updater.currentBuild)"))
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer(minLength: 0)
                switch updater.phase {
                case .checking, .transferring(_, .verifying), .installing:
                    ProgressView().controlSize(.small).accessibilityLabel(title)
                case .current:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title2)
                case .failed:
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.title2)
                default: EmptyView()
                }
            }
            details
                .font(.callout)
                .lineSpacing(3)
                .frame(maxWidth: .infinity, minHeight: 78, maxHeight: 78, alignment: .leading)
            Divider()
            HStack(spacing: 10) {
                Link(destination: release?.url ?? updater.releasesURL) {
                    Label(tr("发行说明"), systemImage: "arrow.up.right.square")
                }
                .help(tr("在 GitHub 查看完整更新日志"))
                Spacer()
                actions
            }
            .controlSize(.large)
            .frame(height: 34)
        }
        .padding(20)
        .frame(width: 444)
        .preferredColorScheme(theme.scheme)
    }

    @ViewBuilder private var details: some View {
        switch updater.phase {
        case .idle, .checking:
            Text(tr("正在从 GitHub 获取正式版本信息。")).foregroundStyle(.secondary)
        case .current:
            Text(tr("暂时没有可用的更新。")).foregroundStyle(.secondary)
        case .available(let release):
            let notes = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("本次更新 · ") + UpdateTransferView.bytes(Double(release.size)))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(verbatim: notes.isEmpty ? tr("详细改动请查看发行说明。") : notes)
                    .lineLimit(3)
            }
        case .transferring(let release, let transfer):
            UpdateTransferView(transfer: transfer, total: release.size)
        case .installing:
            Text(tr("更新完成后，Token Lens 会自动重新打开。")).foregroundStyle(.secondary)
        case .failed(let reason):
            ScrollView {
                Text(verbatim: reason).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.scrollBounceBehavior(.basedOnSize)
        }
    }

    @ViewBuilder private var actions: some View {
        switch updater.phase {
        case .idle, .checking:
            Button(tr("关闭"), action: close).keyboardShortcut(.cancelAction)
        case .current:
            Button(tr("完成"), action: close).keyboardShortcut(.defaultAction)
        case .available:
            Button(tr("稍后"), action: close).keyboardShortcut(.cancelAction)
            // No default shortcut: restarting always requires a deliberate action.
            if glassPanels && !reduceTransparency {
                Button(tr("更新并重新启动"), action: updater.install).buttonStyle(.glassProminent)
            } else {
                Button(tr("更新并重新启动"), action: updater.install).buttonStyle(.borderedProminent)
            }
        case .transferring(_, .downloading):
            Button(tr("取消下载"), action: updater.cancelDownload).keyboardShortcut(.cancelAction)
        case .transferring(_, .verifying):
            Button(tr("取消更新"), action: updater.cancelDownload).keyboardShortcut(.cancelAction)
        case .installing:
            EmptyView()
        case .failed:
            Button(tr("关闭"), action: close).keyboardShortcut(.cancelAction)
            Button(tr("重试"), action: updater.check).keyboardShortcut(.defaultAction)
        }
    }
}
