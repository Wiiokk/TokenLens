import SwiftUI

/// The collector observes prompts. Live one-time decisions require separate opt-in.
struct ConsentHookInstaller {
    private let file: URL
    private let executable: String
    private let marker: String
    init(file: URL = ClaudeUserSettings.url, executable: String = AgentDecision.callback,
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
        // PermissionRequest is immediate. Notification is a delayed fallback for
        // prompts (such as sandbox network access) that do not emit that event.
        let starts = ["Notification", "PermissionRequest", "PreToolUse", "Elicitation"]
        let ends = ["PostToolUse", "PostToolUseFailure", "PostToolBatch", "ElicitationResult", "Stop", "UserPromptSubmit", "SessionEnd"]
        return (starts + ends).map { event in
            var rule: [String: Any] = ["hooks": [["type": "command", "command": starts.contains(event) ? run : whenPending]]]
            if event == "Notification" { rule["matcher"] = "permission_prompt" }
            if event == "PreToolUse" { rule["matcher"] = "^(AskUserQuestion|ExitPlanMode)$" }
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
            Label(tr("等待确认"), systemImage: "hand.raised")
            Spacer()
            Button(enabled ? tr("断开提醒") : tr("接入提问与审批")) {
                do {
                    try installer.setEnabled(!enabled)
                    enabled = try installer.installed()
                    error = nil
                } catch { self.error = error.localizedDescription }
            }
            .disabled(store.isDemo || !settings.claudeEnabled)
            .help(tr("在 Claude Code 中接入提问、审批及 MCP 输入提醒，不替你回答或批准。已有终端可重新启动以加载。"))
        }
        .font(.mono(10.5)).controlSize(.small)
        .onAppear { do { enabled = try installer.installed() } catch { self.error = error.localizedDescription } }
        if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
    }
}

extension UsageStore {
    func acceptsActivity(_ client: Client) -> Bool {
        (client == .harness && settings.harnessEnabled) || (client == .codex && settings.codexEnabled) || (client == .antigravity && settings.antigravityEnabled) || (client == .claudeCode && settings.claudeEnabled)
    }

    private func waitKey(_ signal: AgentSignal) -> String {
        LedgerIndex.key(SourceLocator.resolved(settings.codexPath) + "|" + signal.id)
    }

    var activeAgents: [AgentSignal] {
        let handled = handledCodexWaits
        let callbacks = consent.sessions.filter { signal in
            guard acceptsActivity(signal.client) else { return false }
            guard !handled.isEmpty, signal.client == .codex, signal.phase == .waiting,
                  let cutoff = handled[waitKey(signal)] else { return true }
            return signal.observed.timeIntervalSince1970 > cutoff
        }
        guard !replies.running.isEmpty else { return callbacks }
        let ids = Set(callbacks.map(\.id))
        return callbacks + replies.running.filter { acceptsActivity($0.client) && !ids.contains($0.id) }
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
    var scopedActiveAgents: [AgentSignal] { activeAgents.filter { scope.includesSession($0) } }
    var hasScopedWait: Bool { scopedActiveAgents.contains { $0.phase == .waiting } }
}

/// One list serves both the status item and the pinned LIVE strip. The list is bounded when many sessions run.
struct ConsentList: View {
    @Environment(UsageStore.self) private var store
    private var sessions: [AgentSignal] { visibleSessions ?? store.activeAgents }
    let openSession: (ConsentSession) -> Void
    var scrollsInternally = true
    var title = tr("运行中的会话")
    var visibleSessions: [AgentSignal]? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: "terminal").font(.mono(10, weight: .semibold)).foregroundStyle(.secondary)
            if sessions.isEmpty { Text(tr("当前没有已接入的活跃会话")).font(.caption).foregroundStyle(.secondary) }
            else if scrollsInternally {
                ScrollView { rows }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: CGFloat(min(4, sessions.count)) * (sessions.contains { $0.antigravity != nil } ? 52 : 38))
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
                    .accessibilityHint(tr("打开此会话的记录"))
                    if agent.client == .codex {
                        if agent.phase == .waiting {
                            Button { store.acknowledgeCodexWait(agent) } label: {
                                Text(tr("已处理")).font(.caption.weight(.medium)).foregroundStyle(.primary)
                                    .padding(.horizontal, 7).padding(.vertical, 3)
                                    .background(.secondary.opacity(0.14), in: Capsule())
                            }
                                .buttonStyle(.plain)
                                .accessibilityLabel(tr("在 Token Lens 收起这次提醒"))
                                .help(tr("收起这次提醒。该会话的新问题会再次显示。"))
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
                     (agent.agents > 0 ? tr(" · \(agent.agents) 个子代理") : ""))
                    .font(.mono(9)).foregroundStyle(.secondary)
                if let status = agent.antigravity, !status.summary.isEmpty {
                    Text(status.summary).font(.mono(10)).foregroundStyle(.secondary)
                        .help(status.detail)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                Text(agent.phase.label).font(.mono(10)).foregroundStyle(agent.phase == .waiting ? Palette.warning : .secondary)
                if agent.phase == .waiting {
                    Text(agent.since, style: .relative).font(.mono(9)).foregroundStyle(.secondary)
                        .help(tr("从收到等待信号起"))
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
                    Text(waiting.count > 1 ? tr("\(waiting.count) 个会话等你确认") : tr("等你确认")).font(.system(size: 12, weight: .semibold))
                    Text(waiting.first?.displayName ?? "").lineLimit(1).truncationMode(.middle)
                        .font(.mono(10)).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.down").font(.system(size: 8)).foregroundStyle(.secondary)
            }.frame(width: width, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).popover(isPresented: $open) {
            ConsentList(openSession: { destination in
                open = false
                openWindow(value: destination)
            }, visibleSessions: sessions).padding(12).frame(width: 305)
        }
    }
}

/// These bounded intervals have already ended. Live prompts appear in the dashboard.
struct ConsentHistoryCard: View {
    let spans: [ConsentSpan]
    @Environment(\.openWindow) private var openWindow
    @ViewState private var expanded = false
    @ViewState private var limit = 8

    var body: some View {
        GlassCard(padding: 12, spacing: 7) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 7) {
                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(Palette.accent)
                    Text(tr("提问与审批记录")).font(.mono(12, weight: .semibold))
                    Spacer()
                    Text(tr("已结束 \(spans.count) 段")).font(.mono(10)).foregroundStyle(.secondary)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? tr("收起历史记录") : tr("展开历史记录"))
            if expanded {
                let ordered = spans.sorted { $0.end > $1.end }
                ForEach(ordered.prefix(limit)) { span in
                    Divider()
                    Button { openWindow(value: span.signal.destination) } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(span.signal.displayName).font(.mono(11, weight: .semibold))
                                Text(span.signal.client.short + " · " + String(span.signal.session.prefix(8)))
                                    .font(.mono(9)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            ViewThatFits(in: .horizontal) {
                                Text(span.signal.since.formatted(.dateTime.month().day().hour().minute().second())
                                     + " – " + span.end.formatted(.dateTime.hour().minute().second()))
                                Text(span.signal.since.formatted(.dateTime.month().day().hour().minute()))
                            }.font(.mono(10)).foregroundStyle(.secondary)
                            Text(duration(span)).font(.mono(10, weight: .semibold))
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint(tr("打开会话记录"))
                }
                if ordered.count > limit {
                    Button(tr("显示更早记录")) { limit += 8 }.controlSize(.small)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .interactionMotion(value: expanded)
    }

    private func duration(_ span: ConsentSpan) -> String {
        let seconds = span.end.timeIntervalSince(span.signal.since)
        let value = seconds < 60 ? tr("\(Int(seconds.rounded())) 秒") : Fmt.shortDuration(seconds)
        return (span.measured ? tr("等待 ") : tr("至回报 ")) + value
    }
}
