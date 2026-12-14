import SwiftUI

/// The collector observes prompts only. It prints no hook decision or tool payload.
struct ConsentHookInstaller {
    private let file: URL
    private let executable: String
    private let marker: String
    init(file: URL = ClaudeUserSettings.url, executable: String = "/Applications/Token Lens.app/Contents/MacOS/TokenLens",
         marker: String = ConsentLedger.directory.appending(path: "claude-pending").path) {
        self.file = file
        self.executable = executable
        self.marker = marker
    }

    private static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private var rules: [(String, [String: Any])] {
        let binary = Self.quote(executable)
        let run = "if test -x " + binary + "; then " + binary + " --claude-consent-hook; fi"
        let whenPending = "if test -f " + Self.quote(marker) + "; then " + run + "; fi"
        return ["Notification", "PostToolBatch", "Stop", "UserPromptSubmit", "SessionEnd"].map { event in
            var rule: [String: Any] = ["hooks": [["type": "command", "command": event == "Notification" ? run : whenPending]]]
            if event == "Notification" { rule["matcher"] = "permission_prompt" }
            return (event, rule)
        }
    }

    func installed() throws -> Bool {
        let hooks = try ClaudeUserSettings.read(file)["hooks"] as? [String: Any] ?? [:]
        return rules.allSatisfy { event, rule in (hooks[event] as? [NSDictionary])?.contains(rule as NSDictionary) == true }
    }

    func setEnabled(_ enabled: Bool) throws {
        try ClaudeUserSettings.update(file) { document in
            guard document["hooks"] == nil || document["hooks"] is [String: Any] else { throw CocoaError(.coderReadCorrupt) }
            var hooks = document["hooks"] as? [String: Any] ?? [:]
            for (event, rule) in rules {
                if hooks[event] != nil && !(hooks[event] is [[String: Any]]) { throw CocoaError(.coderReadCorrupt) }
                var existing = hooks[event] as? [[String: Any]] ?? []
                let matches: ([String: Any]) -> Bool = { NSDictionary(dictionary: $0).isEqual(to: rule) }
                if enabled {
                    if !existing.contains(where: matches) { existing.append(rule) }
                } else { existing.removeAll(where: matches) }
                hooks[event] = existing.isEmpty ? nil : existing
            }
            document["hooks"] = hooks.isEmpty ? nil : hooks
        }
    }
}

struct ConsentHookSetup: View {
    let settings: AppSettings
    @Environment(UsageStore.self) private var store
    @ViewState private var enabled = false
    @ViewState private var error: String?
    private let installer = ConsentHookInstaller()

    var body: some View {
        HStack(spacing: 7) {
            Label("等待确认", systemImage: "hand.raised")
            Spacer()
            Button(enabled ? "断开提醒" : "接入权限提醒") {
                do {
                    try installer.setEnabled(!enabled)
                    enabled = try installer.installed()
                    error = nil
                } catch { self.error = error.localizedDescription }
            }
            .disabled(store.isDemo || !settings.claudeEnabled)
            .help("在 Claude Code 的用户设置中添加或移除 Token Lens 的权限通知回调。已有终端可重新启动以加载。")
        }
        .font(.mono(10.5)).controlSize(.small)
        .onAppear { do { enabled = try installer.installed() } catch { self.error = error.localizedDescription } }
        if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
    }
}

extension UsageStore {
    func acceptsActivity(_ client: Client) -> Bool {
        (client == .codex && settings.codexEnabled) || (client == .antigravity && settings.antigravityEnabled) || (client == .claudeCode && settings.claudeEnabled)
    }

    private func waitKey(_ signal: AgentSignal) -> String {
        LedgerIndex.key(SourceLocator.resolved(settings.codexPath) + "|" + signal.id)
    }

    var activeAgents: [AgentSignal] {
        let handled = handledCodexWaits
        return consent.sessions.filter { signal in
            guard acceptsActivity(signal.client) else { return false }
            guard !handled.isEmpty, signal.client == .codex, signal.phase == .waiting,
                  let cutoff = handled[waitKey(signal)] else { return true }
            return signal.observed.timeIntervalSince1970 > cutoff
        }
    }

    /// Acknowledges only the displayed batch in Token Lens. A later prompt in the
    /// same thread must become visible even while an older answer is still missing.
    func acknowledgeCodexWait(_ signal: AgentSignal) {
        guard signal.client == .codex, signal.phase == .waiting else { return }
        let key = waitKey(signal)
        var markers = handledCodexWaits.filter { $0.value > Date.now.timeIntervalSince1970 - CodexWaitState.unansweredLifetime }
        markers[key] = max(markers[key] ?? 0, signal.observed.timeIntervalSince1970)
        handledCodexWaits = markers
        settings.defaults.set(markers, forKey: "handledCodexWaits")
    }

    var waitingAgents: [AgentSignal] { activeAgents.filter { $0.phase == .waiting } }
}

/// One list serves both the status item and the pinned LIVE strip. The list is bounded when many sessions run.
struct ConsentList: View {
    @Environment(UsageStore.self) private var store
    private var sessions: [AgentSignal] { store.activeAgents }
    let openSession: (ConsentSession) -> Void
    var scrollsInternally = true

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("运行中的会话", systemImage: "terminal").font(.mono(10, weight: .semibold)).foregroundStyle(.secondary)
            if sessions.isEmpty { Text("当前没有已接入的活跃会话").font(.caption).foregroundStyle(.secondary) }
            else if scrollsInternally {
                ScrollView { rows }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: CGFloat(min(4, sessions.count)) * 38)
            } else { rows }
        }
    }

    private var rows: some View {
        LazyVStack(alignment: .leading, spacing: 6) {
            ForEach(sessions) { agent in
                HStack(spacing: 6) {
                    Button { openSession(agent.destination) } label: {
                        sessionRow(agent)
                    }
                    .buttonStyle(.plain)
                    .onKeyPress(.return) {
                        openSession(agent.destination)
                        return .handled
                    }
                    .accessibilityHint("打开此会话的记录")
                    if agent.client == .codex {
                        if agent.phase == .waiting {
                            Button("已处理") { store.acknowledgeCodexWait(agent) }
                                .controlSize(.small)
                                .accessibilityLabel("在 Token Lens 收起这次提醒")
                                .help("收起这次提醒。该会话的新问题会再次显示。")
                        }
                        CodexThreadButton(destination: agent.destination, compact: true)
                    }
                }
            }
        }
    }

    private func sessionRow(_ agent: AgentSignal) -> some View {
        HStack(spacing: 7) {
            Circle().fill(agent.phase == .waiting ? Palette.warning : Palette.accent).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.displayName).font(.mono(11, weight: .semibold)).lineLimit(2)
                Text(agent.client.short + " · " + String(agent.session.prefix(8)) +
                     (agent.agents > 0 ? " · \(agent.agents) 个子代理" : ""))
                    .font(.mono(9)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                Text(agent.phase.label).font(.mono(10)).foregroundStyle(agent.phase == .waiting ? Palette.warning : .secondary)
                if agent.phase == .waiting {
                    Text(agent.since, style: .relative).font(.mono(9)).foregroundStyle(.secondary)
                        .help("从收到等待信号起")
                }
            }
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct ConsentLiveButton: View {
    let sessions: [AgentSignal]
    let width: CGFloat
    @Environment(\.openWindow) private var openWindow
    @ViewState private var open = false
    var body: some View {
        let waiting = sessions.filter { $0.phase == .waiting }
        Button { open.toggle() } label: {
            HStack(spacing: 7) {
                Circle().fill(Palette.warning).frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 2) {
                    Text(waiting.count > 1 ? "\(waiting.count) 个会话等你确认" : "等你确认").font(.system(size: 12, weight: .semibold))
                    Text(waiting.first?.displayName ?? "").lineLimit(1).truncationMode(.middle)
                        .font(.mono(10)).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.down").font(.system(size: 8)).foregroundStyle(.secondary)
            }.frame(width: width, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).popover(isPresented: $open) {
            ConsentList { destination in
                open = false
                openWindow(value: destination)
            }.padding(12).frame(width: 305)
        }
    }
}

/// Separate tracks prevent waits in different sessions from being added to Codex tool time.
struct ConsentScoreCard: View {
    let spans: [ConsentSpan]
    @ViewState private var all = false
    var body: some View {
        GlassCard(padding: 12, spacing: 7) {
            CardHeader(title: "执行乐谱 · 等待确认", subtitle: nil, symbol: "hand.raised") {
                Text("\(spans.count) 段").font(.mono(10)).foregroundStyle(.secondary)
            }
            let ordered = spans.sorted { $0.end > $1.end }
            let rows = Array(ordered.prefix(all ? 64 : 4))
            let lower = rows.map(\.signal.since).min() ?? .now
            let upper = rows.map(\.end).max() ?? lower
            let axis = max(1, upper.timeIntervalSince(lower))
            ForEach(rows) { span in
                let elapsed = span.end.timeIntervalSince(span.signal.since)
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(span.signal.displayName).font(.mono(11, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        Text(span.signal.client.short + " · " + String(span.signal.session.prefix(8))).font(.mono(9)).foregroundStyle(.secondary)
                    }.frame(minWidth: 80, idealWidth: 170, maxWidth: 220, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.12))
                            let start = geo.size.width * CGFloat(span.signal.since.timeIntervalSince(lower) / axis)
                            Capsule().fill(Palette.warning.opacity(0.88))
                                .frame(width: min(geo.size.width - start, max(1, geo.size.width * CGFloat(elapsed / axis))))
                                .offset(x: start)
                        }
                    }.frame(height: 5).accessibilityHidden(true)
                    Text((span.measured ? "" : "至回报 ") + (elapsed < 60 ? "\(Int(elapsed.rounded())) 秒" : Fmt.shortDuration(elapsed))).font(.mono(10)).frame(minWidth: 82, alignment: .trailing)
                }.help(span.signal.client == .codex ? "从 Codex 发出请求到收到回复或结束的记录区间。" : span.measured ? "Antigravity 两次状态回调之间的等待区间" : "从权限通知到工具批次或会话回报，可能包含工具执行时间。")
            }
            HStack {
                Text(lower.formatted(.dateTime.month().day().hour().minute().second()))
                Spacer()
                Text(upper.formatted(.dateTime.month().day().hour().minute().second()))
            }.font(.mono(9)).foregroundStyle(.secondary)
            if rows.contains(where: { !$0.measured }) {
                Text("Claude 显示从权限通知至工具批次或会话回报的间隔，含可能的工具执行耗时。")
                    .font(.mono(9)).foregroundStyle(.secondary)
            }
            if ordered.count > 4 {
                Button(all ? "收起" : "展开最近 \(min(64, ordered.count)) 段") { all.toggle() }.controlSize(.small)
            }
        }.fixedSize(horizontal: false, vertical: true)
            .interactionMotion(value: all)
    }
}
