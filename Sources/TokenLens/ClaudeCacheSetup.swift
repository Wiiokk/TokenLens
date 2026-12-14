import SwiftUI

/// The original command still runs under Claude's shell, in its original working
/// directory. The tap passes its stdin through byte for byte and writes no UI text.
struct ClaudeCacheSetup {
    let url: URL
    let binary: String

    init(url: URL = ClaudeUserSettings.url, binary: String = "/Applications/Token Lens.app/Contents/MacOS/TokenLens") {
        self.url = url.resolvingSymlinksInPath()
        self.binary = binary
    }

    private var quoted: String { "'" + binary.replacingOccurrences(of: "'", with: "'\"'\"'") + "'" }
    private var capture: String { quoted + " --claude-cache-statusline" }
    private var prefix: String {
        // If Token Lens is moved or uninstalled, preserve the configured command's input.
        "if [ -x \(quoted) ]; then \(quoted) --claude-cache-tap; else /bin/cat; fi | (\n"
    }
    private let suffix = "\n)"

    func installed() throws -> Bool {
        let line = try ClaudeUserSettings.read(url)["statusLine"] as? [String: Any]
        guard let command = line?["command"] as? String else { return false }
        return command == capture || (command.hasPrefix(prefix) && command.hasSuffix(suffix))
    }

    func setEnabled(_ enabled: Bool) throws {
        try ClaudeUserSettings.update(url) { settings in
            let entry = settings["statusLine"]
            var line = entry as? [String: Any] ?? [:]
            let command = line["command"] as? String
            if enabled {
                if let command, command == capture || (command.hasPrefix(prefix) && command.hasSuffix(suffix)) { return }
                if entry != nil {
                    guard line["type"] as? String == "command", let command, !command.isEmpty else { throw SetupError.unsupported }
                    line["command"] = prefix + command + suffix
                } else {
                    line = ["type": "command", "command": capture]
                }
                settings["statusLine"] = line
            } else if command == capture {
                settings.removeValue(forKey: "statusLine")
            } else if let command, command.hasPrefix(prefix), command.hasSuffix(suffix) {
                line["command"] = String(command.dropFirst(prefix.count).dropLast(suffix.count))
                settings["statusLine"] = line
            } else {
                return
            }
        }
    }

    enum SetupError: LocalizedError {
        case unsupported
        var errorDescription: String? {
            switch self {
            case .unsupported: tr("现有状态栏格式无法自动接入。可从自定义状态栏传入同一份 JSON。")
            }
        }
    }
}

struct ClaudeCacheSetupRow: View {
    @ViewState private var installed = false
    @ViewState private var issue: String?
    private let setup = ClaudeCacheSetup()
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(tr("Claude Code 额度与缓存回放"), systemImage: "point.3.connected.trianglepath.dotted")
                Spacer()
                Button(installed ? tr("断开") : tr("接入状态栏")) {
                    do {
                        try setup.setEnabled(!installed)
                        installed = try setup.installed()
                        issue = nil
                    } catch { issue = error.localizedDescription }
                }.controlSize(.small)
                    .help(tr("订阅额度在 Claude Code 收到服务端回复后读取。缓存回放需要 2.1.251 或更新版本，2.1.260 起支持重建原因。"))
            }.font(.mono(11))
            if let issue {
                Text(issue).font(.mono(10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.onAppear {
            do { installed = try setup.installed() }
            catch { issue = error.localizedDescription }
        }
    }
}
