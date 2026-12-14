import Darwin
import Foundation
import SwiftUI

/// The permission hook fires just before Codex asks. Completion of the same
/// operation (or the end of its turn) retires the signal. No approval decision is returned.
struct CodexPermissionHook {
    struct Entry: Codable, Equatable {
        let signal: AgentSignal
        let turn: String
        let operation: String
    }

    let root: String
    let directory: URL
    private let executable: String
    init(root: String, directory: URL = ConsentLedger.directory, executable: String = "/Applications/Token Lens.app/Contents/MacOS/TokenLens") {
        self.root = SourceLocator.resolved(root)
        self.directory = directory
        self.executable = executable
    }
    private var rootKey: String { LedgerIndex.key(root) }
    private var journal: URL { directory.appending(path: "codex-" + rootKey + ".json") }
    private var config: URL { URL(fileURLWithPath: root).appending(path: "hooks.json") }

    func read() throws -> [Entry] {
        guard FileManager.default.fileExists(atPath: journal.path) else { return [] }
        let data = try Data(contentsOf: journal)
        return data.isEmpty ? [] : try JSONDecoder().decode([Entry].self, from: data)
    }

    func receive(_ data: Data, now: Date) throws {
        guard let p = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let sid = p["session_id"] as? String, UUID(uuidString: sid) != nil,
              let event = p["hook_event_name"] as? String,
              ["PermissionRequest", "PostToolUse", "Stop", "Interrupt"].contains(event),
              let turn = p["turn_id"] as? String, !turn.isEmpty, turn.count <= 160 else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = Darwin.open(journal.path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        defer { Darwin.close(fd) }
        while flock(fd, LOCK_EX) != 0 { if errno != EINTR { throw POSIXError(.EIO) } }
        let old = try read()
        var rows = old.filter { now.timeIntervalSince($0.signal.observed) < ConsentLedger.freshness }
        if event == "Stop" || event == "Interrupt" {
            rows.removeAll { $0.signal.session == sid && $0.turn == turn }
        } else {
            guard let name = p["tool_name"] as? String, var input = p["tool_input"] as? [String: Any] else { return }
            // PermissionRequest doesn't guarantee a tool_use_id. Digest the common input
            // fields to match PostToolUse without retaining commands, arguments or their descriptions.
            input.removeValue(forKey: "description")
            let encoded = try JSONSerialization.data(withJSONObject: input, options: [.sortedKeys])
            let key = LedgerIndex.key(name + "|" + encoded.base64EncodedString())
            if event == "PermissionRequest" {
                let folder = UsageLoader.projectName(cwd: p["cwd"] as? String)
                let signal = AgentSignal(client: .codex, session: sid, project: folder, phase: .waiting,
                                         agents: 0, observed: now, since: now)
                rows.append(Entry(signal: signal, turn: turn, operation: key))
            } else if let i = rows.firstIndex(where: { $0.signal.session == sid && $0.turn == turn && $0.operation == key }) {
                rows.remove(at: i)
            }
        }
        guard old != rows else { return }
        let output = rows.isEmpty ? Data() : try JSONEncoder().encode(rows)
        try output.write(to: journal, options: .atomic)
        DistributedNotificationCenter.default().postNotificationName(ConsentLedger.notification, object: nil, userInfo: nil, deliverImmediately: true)
    }

    static func capture(key: String) {
        let defaults = UserDefaults.standard
        let hook = Self(root: defaults.string(forKey: "codexPath") ?? SourceLocator.home + "/.codex")
        guard (defaults.object(forKey: "codexEnabled") as? Bool) != false, key == hook.rootKey,
              let data = try? ConsentLedger.readPayload(from: .standardInput) else { return }
        try? hook.receive(data, now: .now)
    }

    private var rules: [(String, [String: Any])] {
        func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let binary = quote(executable)
        return ["PermissionRequest", "PostToolUse", "Stop", "Interrupt"].map { event in
            let guardFile = event == "PermissionRequest" ? "" : "test -s " + quote(journal.path) + " && "
            let command = "if " + guardFile + "test -x " + binary + "; then " + binary + " --codex-consent-hook " + rootKey + "; fi"
            return (event, ["hooks": [["type": "command", "command": command]]])
        }
    }

    func installed() throws -> Bool {
        let hooks = try ClaudeUserSettings.read(config)["hooks"] as? [String: Any] ?? [:]
        return rules.allSatisfy { event, rule in (hooks[event] as? [NSDictionary])?.contains(rule as NSDictionary) == true }
    }

    func setEnabled(_ enabled: Bool) throws {
        try ClaudeUserSettings.update(config) { doc in
            guard doc["hooks"] == nil || doc["hooks"] is [String: Any] else { throw CocoaError(.coderReadCorrupt) }
            var hooks = doc["hooks"] as? [String: Any] ?? [:]
            for (event, rule) in rules {
                guard hooks[event] == nil || hooks[event] is [[String: Any]] else { throw CocoaError(.coderReadCorrupt) }
                var list = hooks[event] as? [[String: Any]] ?? []
                let matches: ([String: Any]) -> Bool = { NSDictionary(dictionary: $0).isEqual(to: rule) }
                if enabled {
                    if !list.contains(where: matches) { list.append(rule) }
                } else { list.removeAll(where: matches) }
                hooks[event] = list.isEmpty ? nil : list
            }
            doc["hooks"] = hooks.isEmpty ? nil : hooks
        }
    }
}

struct CodexPermissionSetupRow: View {
    let settings: AppSettings
    @Environment(UsageStore.self) private var store
    @ViewState private var installed = false
    @ViewState private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("Codex 输入与审批", systemImage: "hand.raised")
                Spacer()
                Button(installed ? "移除审批回调" : "接入权限审批") {
                    let hook = CodexPermissionHook(root: settings.codexPath)
                    do { try hook.setEnabled(!installed); installed = try hook.installed(); issue = nil }
                    catch { issue = error.localizedDescription }
                }.disabled(store.isDemo || !settings.codexEnabled)
            }
            Text(installed ? "输入提醒已自动接入。请在 Codex 的「设置 → Hooks」或 /hooks 审阅回调。审批提示保留至工具回报或此轮结束，最长 30 分钟。"
                           : "自动识别本地会话提问，未收到回复时最多保留 24 小时。权限审批可另外接入。")
                .foregroundStyle(.secondary)
            if let issue { Text(issue).foregroundStyle(.secondary) }
        }.font(.mono(10.5)).controlSize(.small)
        .task(id: settings.codexPath) {
            do { installed = store.isDemo ? false : try CodexPermissionHook(root: settings.codexPath).installed(); issue = nil }
            catch { issue = error.localizedDescription }
        }
    }
}
