import SwiftUI

/// One popover, with the detailed panel available even on displays where the
/// user has turned the HUD off. Quota and transcript views stay in the HUD.
struct HUDMenuSurface: View {
    let onOpen: () -> Void
    let onSettings: () -> Void
    let onSession: (ConsentSession) -> Void
    let onWorkspace: (AgentSection) -> Void
    let onUsage: () -> Void
    let onUpdate: () -> Void
    let screen: () -> NSScreen?

    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @AppStorage(HUDOptions.defaultsKey, store: AppPreferences.defaults) private var stored = Data()

    var body: some View {
        if settings.hudEnabled {
            quickSettings
        } else {
            MenuBarPanel(onOpen: onOpen, onSettings: onSettings, onSession: onSession, screen: screen)
        }
    }

    private var quickSettings: some View {
        @Bindable var preferences = settings
        let options = HUDOptions.decode(stored)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                AppIconView().frame(width: 22, height: 22)
                Text("Token Lens").font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 4)
                Button(action: onSettings) { Image(systemName: "gearshape").frame(width: 24, height: 22) }
                    .help(tr("设置…")).accessibilityLabel(tr("设置…")).keyboardShortcut(",")
            }
            .buttonStyle(.borderless)
            alerts(hideNames: options.hideNames)
            Button(action: onUsage) {
                HStack(spacing: 7) {
                    Image(systemName: "rectangle.topthird.inset.filled")
                    Text(tr("展开用量")).fontWeight(.medium)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 26)
            }.buttonStyle(.glassProminent)
            HStack(spacing: 10) {
                shortcut(tr("控制台"), icon: "gauge.with.dots.needle.50percent", action: onOpen)
                shortcut(tr("会话"), icon: "bubble.left.and.bubble.right") { onWorkspace(.sessions) }
                shortcut(tr("智能体"), icon: "rectangle.3.group") { onWorkspace(.inbox) }
            }
            Divider()
            HStack(spacing: 6) {
                Toggle(isOn: $preferences.hudEnabled) {
                    Label(tr("桌面浮条"), systemImage: "menubar.rectangle").frame(maxWidth: .infinity, alignment: .leading)
                }.toggleStyle(.switch)
                Button { onWorkspace(.appearance) } label: {
                    Image(systemName: "slider.horizontal.3")
                }.buttonStyle(.borderless).accessibilityLabel(tr("自定义")).help(tr("自定义"))
            }.controlSize(.small)
            Divider()
            HStack {
                Button(tr("检查更新…"), action: onUpdate)
                Spacer()
                Button(tr("退出 Token Lens")) { NSApp.terminate(nil) }.keyboardShortcut("q")
            }.buttonStyle(.borderless).font(.system(size: 11.5))
        }
        .font(.system(size: 12.5)).padding(14)
        .frame(width: AppLanguage.current.defaultUnits == .western ? 356 : 318)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func alerts(hideNames: Bool) -> some View {
        let waiting = store.waitingAgents
        let replies = store.replies.items
        if !waiting.isEmpty || !replies.isEmpty {
            HStack {
                if let first = waiting.first {
                    Menu {
                        ForEach(waiting) { signal in
                            Button(hideNames ? signal.client.short : signal.displayName) { onSession(signal.destination) }
                        }
                    } label: {
                        Label(tr("\(waiting.count) 个待确认"), systemImage: "hand.raised.fill")
                    } primaryAction: { onSession(first.destination) }
                    .foregroundStyle(.orange)
                }
                if !replies.isEmpty {
                    Menu {
                        ForEach(replies) { reply in
                            Button((hideNames || reply.project.isEmpty ? reply.client.short : reply.project) + " · " + reply.label) {
                                store.replies.dismiss(reply)
                                onSession(reply.destination)
                            }
                        }
                    } label: {
                        Label(tr("任务动态") + " · \(replies.count)", systemImage: "tray.full")
                    }
                }
            }.controlSize(.small)
        }
    }

    private func shortcut(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.82)
                .frame(maxWidth: .infinity, minHeight: 23)
        }.buttonStyle(.borderless)
    }
}
