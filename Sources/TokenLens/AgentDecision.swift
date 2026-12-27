import AppKit
import SwiftUI

/// A live PermissionRequest on stdin is the only way to answer a request.
/// No serialized decision queue, retained command body or reusable grants.
struct AgentDecision {
    static let preference = "hud.approveOnce"
    static let callback = "/Applications/Token Lens.app/Contents/MacOS/TokenLens"

    let detail: String
    let session: String
    enum Choice: String { case allow, deny }

    init?(_ data: Data) {
        guard data.count <= 32_768,
              let p = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              p["hook_event_name"] as? String == "PermissionRequest",
              let sid = p["session_id"] as? String, sid.utf8.count == 36, UUID(uuidString: sid) != nil,
              let cwd = p["cwd"] as? String, cwd.hasPrefix("/"),
              let name = p["tool_name"] as? String, !name.isEmpty,
              !["AskUserQuestion", "ExitPlanMode", "EnterPlanMode", "Elicitation"].contains(name),
              let input = p["tool_input"] as? [String: Any], !input.isEmpty,
              let raw = try? JSONSerialization.data(withJSONObject: ["cwd":cwd,"tool":name,"input":input],
                                                    options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let string = String(data: raw, encoding: .utf8),
              !string.unicodeScalars.contains(where: { $0.properties.generalCategory == .format }) else { return nil }
        session = sid
        detail = string
    }

    static func response(_ choice: Choice?) -> Data? {
        guard let choice else { return nil }
        let output: [String: Any] = ["hookEventName":"PermissionRequest", "decision":["behavior":choice.rawValue]]
        guard var result = try? JSONSerialization.data(withJSONObject: ["hookSpecificOutput":output]) else { return nil }
        result.append(10)
        return result
    }

    /// Invoked synchronously on the main thread of the existing CLI callback.
    /// Let the provider handle all other requests, including closed/expired forms.
    @MainActor
    static func handle(_ data: Data, client: Client) -> Bool {
        guard UserDefaults.standard.bool(forKey: preference), !AppPreferences.isDemo,
              UserDefaults.standard.object(forKey: client == .codex ? "codexEnabled" : "claudeEnabled") as? Bool != false,
              let request = AgentDecision(data),
              let bundle = Bundle.main.bundleIdentifier,
              let host = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first(where: {
                  $0.processIdentifier != getpid() && $0.activationPolicy == .regular &&
                  $0.executableURL == Bundle.main.executableURL && !$0.isTerminated
              }) else { return false }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let decision = request.present(title: client.short)
        guard !host.isTerminated, UserDefaults.standard.bool(forKey: preference),
              let output = response(decision) else { return false }
        do { try FileHandle.standardOutput.write(contentsOf: output); return true } catch { return false }
    }

    @MainActor
    func present(title: String) -> Choice? {
        let alert = NSAlert()
        alert.messageText = "Token Lens · " + title + " · " + tr("权限请求")
        alert.informativeText = session + "\n" + tr("仅本次有效。关闭或超时后回到原客户端确认。")
        let area = NSScrollView(frame: NSRect(x: 0, y: 0, width: 450, height: 218))
        area.hasVerticalScroller = true
        area.borderType = .bezelBorder
        let text = NSTextView(frame: area.contentView.bounds)
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        text.textContainerInset = NSSize(width: 6, height: 6)
        text.isEditable = false
        text.isSelectable = true
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.string = detail
        area.documentView = text
        alert.accessoryView = area
        alert.addButton(withTitle: tr("回到客户端")).keyEquivalent = "\r"
        alert.addButton(withTitle: tr("拒绝"))
        alert.addButton(withTitle: tr("仅允许本次"))
        alert.window.level = .floating
        let start = ContinuousClock.now
        let timer = Timer(timeInterval: 20, repeats: false) { _ in
            MainActor.assumeIsolated { NSApplication.shared.abortModal() }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate(); alert.window.orderOut(nil) }
        NSApplication.shared.activate()
        let answer = alert.runModal()
        guard start.duration(to: .now) < .seconds(20) else { return nil }
        switch answer {
        case .alertSecondButtonReturn: return .deny
        case .alertThirdButtonReturn: return .allow
        default: return nil
        }
    }
}

struct AgentDecisionSettings: View {
    @AppStorage(AgentDecision.preference, store: AppPreferences.defaults) private var enabled = false
    @Environment(UsageStore.self) private var store

    var body: some View {
        Section(tr("权限请求")) {
            Toggle(tr("在本机弹窗中逐次确认"), isOn: $enabled)
                .disabled(store.isDemo)
            Text(tr("需在数据源中接入 Codex 或 Claude Code 回调。20 秒未选择时由原客户端处理。"))
                .font(.caption).foregroundStyle(.secondary)
            Button(tr("预览弹窗")) {
                let example = Data(#"{"hook_event_name":"PermissionRequest","session_id":"00000000-0000-4000-8000-000000000001","cwd":"/tmp/Orbit","tool_name":"Bash","tool_input":{"command":"swift test"}}"#.utf8)
                _ = AgentDecision(example)?.present(title: tr("预览"))
            }
        }
    }
}
