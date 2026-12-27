import SwiftUI
import Charts

/// No timer or client read until a profile is registered. An active settings
/// or popover scene can share this observer with a background dashboard.
struct ExtraQuotaObserver: View {
    @Environment(UsageStore.self) private var store
    @Environment(\.scenePhase) private var phase
    private let monitor = ExtraQuotaMonitor.shared

    private struct Watch: Equatable {
        let homes: [ExtraQuotaHome]
        let scope: ExtraQuotaMonitor.Scope
    }

    var body: some View {
        if !store.isDemo && !monitor.homes.isEmpty && phase == .active {
            let watch = Watch(homes: monitor.homes, scope: .init(store))
            Color.clear.frame(width: 0, height: 0)
                .task(id: watch) {
                    guard watch.homes.contains(where: {
                        watch.scope.enabled($0) && ($0.kind == .claude || watch.scope.automaticCodex)
                    }) else { return }
                    while !Task.isCancelled {
                        await monitor.refresh(store)
                        do { try await Task.sleep(for: .seconds(300), tolerance: .seconds(10)) }
                        catch { break }
                    }
                }
        }
    }
}

struct ExtraQuotaSettings: View {
    @Environment(UsageStore.self) private var store
    @ViewState private var message: String?
    private let monitor = ExtraQuotaMonitor.shared

    var body: some View {
        Section(tr("多账户监控")) {
            HStack {
                Menu {
                    ForEach(ExtraQuotaHome.Kind.allCases, id: \.self) { kind in
                        Button(kind.rawValue) { add(kind) }
                            .disabled(kind == .codex ? !store.settings.codexEnabled : !store.settings.claudeEnabled)
                    }
                } label: {
                    Label(tr("添加目录…"), systemImage: "folder.badge.plus")
                }
                .fixedSize()
                Spacer()
                if !monitor.homes.isEmpty {
                    Button(tr("刷新账户额度")) { Task { await monitor.refresh(store, manual: true) } }
                        .disabled(!monitor.reading.isEmpty)
                }
            }
            .disabled(store.isDemo)
            .background(ExtraQuotaObserver())
            Text(tr("仅添加你信任且已登录的目录。Codex 通过官方客户端读取 CODEX_HOME，Claude Code 仅读取已接入 statusLine 的 CLAUDE_CONFIG_DIR 快照。不会切换登录或合并用量。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let message {
                Text(message).font(.caption).foregroundStyle(.orange)
            }
            ForEach(monitor.homes) { home in
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    ExtraQuotaRow(home: home, now: context.date, editable: true)
                }
            }
        }
    }

    private func add(_ kind: ExtraQuotaHome.Kind) {
        let panel = NSOpenPanel()
        panel.title = kind == .codex ? "CODEX_HOME" : "CLAUDE_CONFIG_DIR"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.canCreateDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let home = ExtraQuotaHome(id: UUID(), kind: kind, root: url.standardizedFileURL.resolvingSymlinksInPath().path)
        guard home.available, ExtraQuotaMonitor.Scope(store).enabled(home), monitor.add(home) else {
            message = tr("请选择其他已登录且未添加的配置目录。")
            return
        }
        message = nil
    }
}

/// Keep this read scoped to Claude. Opening the menu must not start a Codex
/// client or cause a request to claude.ai, even when the dashboard is closed.
struct ExtraClaudeQuotaRows: View {
    let homes: [ExtraQuotaHome]
    @Environment(UsageStore.self) private var store
    private let monitor = ExtraQuotaMonitor.shared

    static func profiles(in store: UsageStore) -> [ExtraQuotaHome] {
        guard !store.isDemo, store.settings.claudeEnabled else { return [] }
        let registered = ExtraQuotaMonitor.shared.homes.filter { $0.kind == .claude }
        guard !registered.isEmpty else { return [] }
        let primary = ClaudeCodeQuota.profile.path
        return registered.filter { $0.root != primary }
    }

    var body: some View {
        HStack(spacing: 6) {
            Text("Claude Code · " + tr("多账户监控")).font(.mono(10, weight: .semibold))
            Spacer(minLength: 0)
            Button {
                Task { await monitor.refresh(store, manual: true, kind: .claude) }
            } label: {
                Image(systemName: "arrow.clockwise").frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .disabled(homes.contains { monitor.reading.contains($0.id) })
            .help(tr("刷新账户额度")).accessibilityLabel(tr("刷新账户额度"))
        }
        TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(alignment: .leading, spacing: 8) {
                ForEach(homes) { home in
                    if home.id != homes.first?.id { Divider() }
                    ExtraQuotaRow(home: home, now: max(context.date, .now))
                }
            }
        }
        .task(id: homes) { await monitor.refresh(store, kind: .claude) }
    }
}

struct ExtraQuotaRow: View {
    let home: ExtraQuotaHome
    let now: Date
    var editable = false
    @Environment(UsageStore.self) private var store
    @ViewState private var expanded = false
    private let monitor = ExtraQuotaMonitor.shared

    private var current: ExtraQuotaReading? {
        switch home.kind {
        case .codex:
            guard !store.verifyingCodexAccount, !store.codexSwitchUnconfirmed,
                  store.accountLimitError == nil else { return nil }
            return store.currentAccountLimits.flatMap(ExtraQuotaReading.init)
        case .claude: return store.account.cliQuota.flatMap(ExtraQuotaReading.init)
        }
    }

    var body: some View {
        let history = monitor.histories[home.id]
        let enabled = ExtraQuotaMonitor.Scope(store).enabled(home)
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "person.crop.circle").foregroundStyle(Palette.accent)
                Text(verbatim: (editable ? home.kind.rawValue + " · " : "") + home.name)
                    .lineLimit(1).truncationMode(.middle).font(.system(size: 12, weight: .semibold))
                    .help(home.root)
                if enabled, let sample = history?.samples.last {
                    Text(verbatim: sample.account.prefix(6).uppercased())
                        .font(.mono(10)).foregroundStyle(.secondary)
                }
                if monitor.reading.contains(home.id) { ProgressView().controlSize(.mini) }
                Spacer(minLength: 0)
                if enabled, let sample = history?.samples.last {
                    Text(LiveStrip.ago(max(0, now.timeIntervalSince(sample.observed))))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if editable {
                    Button(role: .destructive) { monitor.remove(home) } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.plain).help(tr("移除")).accessibilityLabel(tr("移除"))
                }
            }
            if !enabled {
                Text(tr("已停用")).foregroundStyle(.secondary)
            } else if let failure = monitor.failures[home.id] {
                Text(failure == .noSnapshot ? tr("等待此目录的 statusLine 读数") :
                     (failure == .unavailable ? tr("配置目录不可用") : tr("未能确认当前账户")))
                    .foregroundStyle(.secondary)
            } else if let history, let sample = history.samples.last {
                readout(history, sample: sample)
            } else if !monitor.reading.contains(home.id) {
                Text(tr("暂无快照，可刷新账户额度")).foregroundStyle(.secondary)
            }
        }
        .font(.caption).frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func readout(_ history: ExtraQuotaHistory, sample: ExtraQuotaReading) -> some View {
        let fresh = sample.fresh(at: now)
        if !fresh {
            Label(tr("历史读数"), systemImage: "clock").foregroundStyle(.secondary)
        } else if sample.allowed == false {
            Label(tr("常规额度不可用"), systemImage: "exclamationmark.circle").foregroundStyle(.orange)
        } else if let current, current.account == sample.account {
            Text(tr("与当前账户相同")).foregroundStyle(.secondary)
        } else if let current, sample.betterAlternative(to: current, at: now) {
            Label(tr("当前额度偏低，可考虑切换到此账户"), systemImage: "arrow.triangle.swap")
                .fontWeight(.medium).foregroundStyle(Palette.accent)
        }
        if sample.meters.isEmpty { Text(tr("未返回有效窗口")).foregroundStyle(.secondary) }
        ForEach(sample.meters) { meter in
            let window = meter.window
            let expired = window.expired(at: now)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text((meter.pool == "shared" ? tr("共享额度") + " · " : "") + window.label)
                    Spacer(minLength: 4)
                    if !expired, let reset = window.resetsAt {
                        Text(tr("重置 ") + Fmt.quotaResetText(reset)).foregroundStyle(.secondary)
                    }
                    Text(expired ? tr("待更新") : Fmt.quotaPercentage(window.remainingPercent / 100))
                        .fontWeight(.semibold)
                }
                .monospacedDigit()
                if !expired {
                    ProgressView(value: min(1, max(0, window.remainingPercent / 100)))
                        .progressViewStyle(.linear).controlSize(.mini)
                        .tint(fresh ? (window.remainingPercent <= 15 ? .orange : Palette.accent) : .secondary)
                        .accessibilityLabel(tr("剩余 ") + window.label)
                }
                if expanded && history.series(for: meter).count >= 2 {
                    let values = history.series(for: meter)
                    Chart(values, id: \.date) { point in
                        LineMark(x: .value(tr("时间"), point.date), y: .value(tr("剩余 "), 100 - point.used))
                            .interpolationMethod(.stepEnd).foregroundStyle(Palette.accent)
                    }
                    .chartXAxis(.hidden).chartYAxis(.hidden)
                    .chartYScale(domain: (100 - (values.last?.used ?? 0))...(100.1 - (values.first?.used ?? 0)))
                    .frame(height: 32)
                    HStack {
                        if let first = values.first, let last = values.last {
                            Text(Fmt.quotaResetText(first.date) + " – " + Fmt.quotaResetText(last.date))
                        }
                        Spacer()
                        if let rate = history.hourlySpend(for: meter) {
                            Text(tr("每小时") + " −" + Fmt.quotaPercentage(rate / 100))
                        }
                    }.monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        if sample.meters.contains(where: { history.series(for: $0).count >= 2 }) {
            Button { expanded.toggle() } label: {
                Label(tr("用量趋势"), systemImage: expanded ? "chevron.up" : "chevron.down")
            }.buttonStyle(.plain).foregroundStyle(.secondary)
        }
    }
}
