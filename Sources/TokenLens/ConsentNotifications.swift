import AppKit
import SwiftUI
import UserNotifications

extension ConsentSession {
    /// The desktop client accepts a local thread UUID. Arbitrary hook text never becomes a URL.
    var codexURL: URL? {
        guard client == .codex, let id = UUID(uuidString: session) else { return nil }
        return URL(string: "codex://threads/" + id.uuidString.lowercased())
    }
}

struct CodexThreadButton: View {
    let destination: ConsentSession
    var compact = false
    @Environment(UsageStore.self) private var store
    @ViewState private var openFailed = false

    var body: some View {
        if let url = destination.codexURL,
           let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex") {
            Button {
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init()) { _, error in
                    if error != nil { Task { @MainActor in openFailed = true } }
                }
            } label: {
                if compact { Image(systemName: "arrow.up.forward.app") }
                else { Label(tr("回到 Codex"), systemImage: "arrow.up.forward.app") }
            }
            .controlSize(.small)
            .disabled(store.isDemo)
            .accessibilityLabel(tr("在 Codex 中打开此会话"))
            .help(store.isDemo ? tr("合成会话仅供预览") : tr("在 Codex 中打开此会话"))
            .alert(tr("无法打开 Codex 会话"), isPresented: $openFailed) { Button(tr("好")) {} }
                message: { Text(tr("可以从会话详情复制会话 ID，在原客户端继续。")) }
        }
    }
}

/// A waiting episode survives repeated log writes. Completed or disabled episodes are retired.
struct ConsentNoticeState {
    static let prefix = "tokenlens.consent."
    private(set) var active: Set<String> = []
    let startedAt: Date

    static func identifier(_ signal: AgentSignal) -> String {
        prefix + LedgerIndex.key(signal.id + "|" + String(signal.since.timeIntervalSince1970))
    }

    mutating func update(_ sessions: [AgentSignal], enabled: Bool) -> (new: [AgentSignal], removed: Set<String>) {
        let waiting = enabled ? sessions.filter { $0.phase == .waiting } : []
        let current = Set(waiting.map(Self.identifier))
        let fresh = waiting.filter { $0.since >= startedAt && !active.contains(Self.identifier($0)) }
        let retired = active.subtracting(current)
        active = current
        return (fresh, retired)
    }
}

@MainActor
final class ConsentNotifications: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private var state = ConsentNoticeState(startedAt: .now)
    private var pendingDestination: ConsentSession?
    var openSession: ((ConsentSession) -> Void)? {
        didSet {
            if let pending = pendingDestination, let openSession {
                pendingDestination = nil
                openSession(pending)
            }
        }
    }

    override init() {
        super.init()
        center.delegate = self
        Task {
            let old = await center.deliveredNotifications()
            let ids = old.map(\.request.identifier).filter { $0.hasPrefix(ConsentNoticeState.prefix) && !state.active.contains($0) }
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    func update(_ sessions: [AgentSignal], enabled: Bool) {
        let changes = state.update(sessions, enabled: enabled)
        if !changes.removed.isEmpty {
            let ids = Array(changes.removed)
            center.removePendingNotificationRequests(withIdentifiers: ids)
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }
        for signal in changes.new {
            let id = ConsentNoticeState.identifier(signal)
            let content = UNMutableNotificationContent()
            content.title = signal.client.short + tr(" 等你确认")
            content.body = tr("打开会话查看待处理事项。")
            content.userInfo = ["client": signal.client.rawValue, "session": signal.session]
            Task {
                guard state.active.contains(id) else { return }
                try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
                if !state.active.contains(id) {
                    center.removePendingNotificationRequests(withIdentifiers: [id])
                    center.removeDeliveredNotifications(withIdentifiers: [id])
                }
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                              withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        completion(notification.request.identifier.hasPrefix(ConsentNoticeState.prefix) ? [.banner, .list] : [])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                              withCompletionHandler completion: @escaping () -> Void) {
        let request = response.notification.request
        let info = request.content.userInfo
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              request.identifier.hasPrefix(ConsentNoticeState.prefix), let raw = info["client"] as? String,
              let client = Client(rawValue: raw), let session = info["session"] as? String else { completion(); return }
        Task { @MainActor in
            let destination = ConsentSession(client: client, session: session)
            if let openSession { openSession(destination) } else { pendingDestination = destination }
            completion()
        }
    }
}

struct ConsentNotificationSetting: View {
    @Environment(AppSettings.self) private var settings
    @Environment(UsageStore.self) private var store
    @ViewState private var requesting = false
    @ViewState private var notice = ""

    var body: some View {
        Toggle(tr("会话等你确认时发系统通知"), isOn: Binding(get: { settings.consentNotificationsEnabled }, set: { enabled in
            notice = ""
            if !enabled { settings.consentNotificationsEnabled = false; return }
            requesting = true
            Task {
                defer { requesting = false }
                do {
                    let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                    settings.consentNotificationsEnabled = allowed
                    if !allowed { notice = tr("请在系统设置 → 通知中允许 Token Lens 发送提醒。") }
                } catch { notice = tr("未能开启系统通知：") + error.localizedDescription }
            }
        }))
        .disabled(requesting || store.isDemo)
        if !notice.isEmpty { Text(notice).font(.caption).foregroundStyle(.secondary) }
    }
}
