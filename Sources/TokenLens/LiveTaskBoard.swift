import SwiftUI

/// Data work is scoped to this tab's lifetime. Native elapsed-time labels update
/// independently of ledger reads, even with several projects running together.
struct LiveTaskBoard: View {
    let compose: () -> Void
    let browse: () -> Void
    private struct Query: Equatable {
        let generation: Int
        let revision: LiveTaskProjection.Revision
        let currency: Currency
    }

    @Environment(UsageStore.self) private var store
    @ViewState private var details: [LiveTaskProject] = []
    @ViewState private var applied: Query?
    @ViewState private var waitingOnly = false

    var body: some View {
        let signals = store.activeAgents
        let key = Query(generation: store.analysisGeneration, revision: .init(signals),
                        currency: store.settings.displayBook.display)
        let projects = LiveTaskProjection.current(signals: signals,
            reusing: applied?.currency == key.currency ? details : [], now: .now)
        let waiting = projects.reduce(0) { $0 + $1.waiting }
        let filter = waitingOnly && waiting > 0
        let visible = filter ? projects.compactMap { project -> LiveTaskProject? in
            let rows = project.rows.filter { $0.signal.phase == .waiting }
            return rows.isEmpty ? nil : LiveTaskProject(id: project.id, rows: rows)
        } : projects
        ScrollView {
            LazyVStack(spacing: 12) {
                if !projects.isEmpty {
                    HStack(spacing: 12) {
                        Label(tr("运行中的会话") + "  " + String(projects.reduce(0) { $0 + $1.rows.count }), systemImage: "waveform")
                            .font(.headline)
                        Spacer(minLength: 0)
                        if waiting > 0 {
                            Toggle(isOn: $waitingOnly) {
                                Label(tr("等你确认") + "  " + String(waiting), systemImage: "hand.raised.fill")
                            }.toggleStyle(.button).buttonStyle(.glass).tint(Palette.warning)
                        }
                    }
                    .monospacedDigit().padding(.horizontal, 3)
                }
                if !filter { ReplyInbox() }
                if projects.isEmpty {
                    if store.replies.items.isEmpty {
                        Color.clear.frame(height: 44).accessibilityHidden(true)
                        ContentUnavailableView {
                            Label(tr("暂无运行中的会话"), systemImage: "bubble.left.and.bubble.right")
                        } description: {
                            Text(tr("任务开始后，进度和待确认事项会按项目显示在这里。"))
                        } actions: {
                            HStack(spacing: 12) {
                                Button(action: compose) {
                                    Label(tr("发消息"), systemImage: "square.and.pencil")
                                }.buttonStyle(.glassProminent)
                                Button(action: browse) {
                                    Label(tr("最近会话"), systemImage: "clock.arrow.circlepath")
                                }.buttonStyle(.glass)
                            }
                        }.frame(maxWidth: .infinity, minHeight: 260)
                    }
                } else {
                    ForEach(visible) { project in
                        GlassCard(spacing: 12) {
                            CardHeader(title: project.id.isEmpty ? tr("未归属项目") : project.id, symbol: "folder") {
                                if project.waiting > 0 {
                                    Text(tr("等你确认") + " " + String(project.waiting)).foregroundStyle(Palette.warning)
                                }
                                if project.rows.count > 1 {
                                    Text(tr("运行中的会话 · ") + String(project.rows.count)).foregroundStyle(.secondary)
                                }
                            }.font(.mono(11, weight: .medium))
                            ForEach(project.rows) { row in
                                Divider()
                                LiveTaskLine(row: row)
                            }
                        }
                    }
                }
            }
            .padding(1)
        }
        .onChange(of: waiting) { _, n in if n == 0 { waitingOnly = false } }
        .task(id: key) {
            guard !signals.isEmpty else { details = []; applied = nil; return }
            let input = store.liveTaskInput()
            let worker = Task.detached(priority: .utility) {
                LiveTaskProjection.build(signals: signals, ledger: input.ledger, events: input.events,
                                         costs: input.costs, now: .now)
            }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, key.generation == store.analysisGeneration, key.currency == store.settings.displayBook.display,
                  key.revision == LiveTaskProjection.Revision(store.activeAgents) else { return }
            details = result
            applied = key
        }
    }
}

private struct LiveTaskLine: View {
    @Environment(\.openWindow) private var openWindow
    let row: LiveTaskRow
    private var signal: AgentSignal { row.signal }
    private var tint: Color { signal.phase == .waiting ? Palette.warning : Palette.accent }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let parent = row.parentID {
                    Label(tr("子代理") + " · " + String(parent.prefix(8)), systemImage: "arrow.turn.down.right")
                        .foregroundStyle(.secondary)
                }
                HUDMark(provider: .hudProvider(signal.client), size: 18)
                Text(signal.client.short + " · " + String(signal.session.prefix(8)))
                    .font(.mono(12, weight: .semibold)).textSelection(.enabled)
                if signal.agents > 0 {
                    Label(String(signal.agents), systemImage: "person.2").help(tr("子代理"))
                }
                Text(signal.phase.label).fontWeight(.semibold).foregroundStyle(tint)
                    .padding(.horizontal, 7).padding(.vertical, 3).background(tint.opacity(0.11), in: Capsule())
                Text(signal.since, style: .timer).monospacedDigit().foregroundStyle(.secondary)
                    .fixedSize().help(tr("当前状态时长"))
                Spacer(minLength: 4)
                Button { openWindow(value: signal.destination) } label: {
                    Label(tr("会话详情"), systemImage: "text.alignleft")
                }.controlSize(.small).help(tr("打开此会话的记录"))
                if signal.client == .codex { CodexThreadButton(destination: signal.destination, compact: true) }
            }
            if let turn = row.turn {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { model; Spacer(minLength: 0); usage }.fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 6) { model; usage }
                }
                if let start = turn.startedAt, start < signal.since.addingTimeInterval(-2) {
                    HStack(spacing: 6) {
                        Text(tr("本轮耗时"))
                        Text(start, style: .timer).monospacedDigit().fixedSize()
                    }.foregroundStyle(.secondary)
                }
                if turn.plan != nil || row.files > 0 || row.lastTool != nil || row.failures > 0 || row.retries > 0 || turn.streamErrorAt != nil {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) { progress(turn); issues(turn) }.fixedSize()
                        VStack(alignment: .leading, spacing: 6) { progress(turn); issues(turn) }
                    }
                }
            } else if let status = signal.antigravity, !status.summary.isEmpty {
                Text(status.summary).foregroundStyle(.secondary).help(status.detail)
            }
        }
        .font(.mono(11))
        .padding(.leading, row.nested ? 16 : 0)
    }

    private var model: some View {
        HStack(spacing: 8) {
            if !row.model.isEmpty { FittingModelName(name: Pricing.displayName(row.model)) }
            if row.mode.effort != nil || row.mode.thinking != nil || row.mode.speed != nil || row.mode.requestedSpeed != nil {
                Text(row.mode.label).foregroundStyle(.secondary)
            }
        }
    }

    private var usage: some View {
        HStack(spacing: 10) {
            if row.totals.requests > 0 {
                Text(tr("本轮请求") + " " + String(row.totals.requests)).foregroundStyle(.secondary)
                Text(Fmt.tokens(row.totals.total) + " Token")
                Text(Fmt.coveredMoney(row.totals)).fontWeight(.semibold)
            } else {
                Text(tr("等待新请求")).foregroundStyle(.secondary)
            }
        }.fixedSize()
    }

    private func progress(_ turn: ExecutionTurnRecord) -> some View {
        HStack(spacing: 12) {
            if let plan = turn.plan {
                Label(tr("计划") + " " + String(plan.completed) + "/" + String(plan.total), systemImage: "checklist")
                ProgressView(value: Double(plan.completed), total: Double(plan.total))
                    .progressViewStyle(.linear).frame(width: 68)
                    .accessibilityLabel(tr("计划"))
            }
            if row.files > 0 { Label(tr("\(row.files) 个文件操作"), systemImage: "doc.on.doc") }
            if let tool = row.lastTool {
                Text(tr("最近工具") + " · " + tool.label)
            }
        }.foregroundStyle(.secondary)
    }

    private func issues(_ turn: ExecutionTurnRecord) -> some View {
        HStack(spacing: 10) {
            if turn.streamErrorAt != nil { Label(tr("传输异常"), systemImage: "network.slash") }
            if row.retries > 0 { Label(tr("重试次数") + " " + String(row.retries), systemImage: "arrow.clockwise") }
            if row.failures > 0 {
                Label(tr("操作异常") + " " + String(row.failures), systemImage: "exclamationmark.triangle")
            }
        }.foregroundStyle(Palette.warning)
    }
}
