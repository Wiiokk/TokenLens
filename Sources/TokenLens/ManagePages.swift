import SwiftUI

// MARK: - Sources

struct SourcesPage: View {
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let flagged = store.snapshot.models.filter { $0.totals.unpriced > 0 || estimateNote($0) != nil }
        ScrollView {
            VStack(spacing: 12) {
                ScanStatusCard()
                HUDReadProgressCard(store: store, preferLedger: true)
                if store.executionGeneration >= 0 {
                    ExecutionCoverageCard(snapshot: store.execution)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 12, alignment: .top)], spacing: 12) {
                    ForEach(store.sources) { s in SourceCard(source: s) }
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12, alignment: .top)], spacing: 12) {
                    ReconcileCard()
                    DeepSeekCard()
                    RateCard()
                }
                .fixedSize(horizontal: false, vertical: true)

                GlassCard {
                    CardHeader(title: tr("计价覆盖"), symbol: "tag") {
                        RangePicker()
                        OpenPriceSettingsButton()
                    }
                    if store.snapshot.models.isEmpty {
                        Text(tr("当前筛选内暂无用量记录")).font(.mono(12)).foregroundStyle(.secondary)
                    } else if flagged.isEmpty {
                        Label(tr("当前筛选内所有记录均已计价"), systemImage: "checkmark.seal.fill")
                            .font(.mono(12)).foregroundStyle(.secondary)
                            .symbolRenderingMode(.multicolor)
                    } else {
                        ForEach(flagged) { m in
                            HStack {
                                Swatch(color: m.color)
                                Text(m.name).font(.mono(12, weight: .medium))
                                Text(m.model).font(.mono(10.5).monospaced()).foregroundStyle(.secondary)
                                Spacer()
                                if m.totals.unpriced > 0 { OpenPriceSettingsButton(model: m.model) }
                                Text(m.totals.unpriced > 0 ? Fmt.coveredMoney(m.totals) : (estimateNote(m) ?? ""))
                                    .font(.mono(11)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

            }
            .padding(16)
        }
    }

    private func estimateNote(_ model: ModelRow) -> String? {
        guard let note = model.priceNote, note.contains("估算") else { return nil }
        if note.contains("缓存写") && model.totals.cacheWrite == 0 { return nil }
        return note
    }

}

struct SourceCard: View {
    let source: SourceStatus
    @ViewState private var showsCaptureSetup = false
    @Environment(AppSettings.self) private var settings
    @Environment(UsageStore.self) private var store

    var body: some View {
        @Bindable var settings = settings
        let enabled = switch source.client {
        case .claudeCode: $settings.claudeEnabled
        case .codex: $settings.codexEnabled
        case .antigravity: $settings.antigravityEnabled
        case .harness: $settings.harnessEnabled
        case .chat: $settings.chatEnabled
        }
        let subtitle = switch source.client {
        case .claudeCode: tr("Anthropic CLI / 桌面端 / Cowork")
        case .codex: tr("OpenAI Codex CLI / 桌面端")
        case .antigravity: tr("Google Antigravity · 桌面端 / IDE / CLI")
        case .harness: tr("DeepSeek 官方智能体桌面端")
        case .chat: tr("claude.ai 网页与 App · 按长度估算")
        }
        GlassCard {
            CardHeader(title: localizedLabel(source.client.rawValue), subtitle: subtitle, symbol: source.client.symbol) {
                Toggle(tr("启用"), isOn: enabled).toggleStyle(.switch).labelsHidden().controlSize(.small)
                    .interactionMotion(value: enabled.wrappedValue)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if source.failed > 0 {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Palette.warning)
                } else {
                    Circle().fill(statusColor).frame(width: 7, height: 7)
                }
                Text(statusText).font(.callout.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                GridRow { label(source.client == .chat ? tr("回复数") : tr("API 响应")); value(Fmt.exact(source.events), Double(source.events)) }
                GridRow { label(tr("今天")); value(source.today > 0 ? tr("\(source.today) 次") : tr("暂无"), Double(source.today)) }
                GridRow { label(tr("最近活动")); Text(source.latest?.formatted(.relative(presentation: .named)) ?? "—").font(.mono(11.5)) }
            }
            if source.client == .codex, source.enabled {
                CodexPermissionSetupRow(settings: store.settings)
                if store.verifyingCodexAccount || store.codexSwitchUnconfirmed {
                    CodexAccountStatus(showsRetry: true)
                } else if store.reportedQuotas.isEmpty {
                    Text(tr("额度快照暂无，使用 Codex 后自动读取")).font(.mono(10.5)).foregroundStyle(.secondary)
                } else {
                    CodexAccountButton(now: .now)
                    ForEach(store.reportedQuotas) { report in
                        Text(report.title + " · " + report.snapshot.planLabel + " · " + report.note(at: .now))
                            .font(.mono(10.5)).foregroundStyle(.secondary)
                    }
                }
            }
            if source.enabled && !source.locations.isEmpty {
                SourceScanDiagnostics(source: source)
            }
            if source.client == .claudeCode && source.enabled {
                if store.isDemo {
                    Label(tr("缓存回放与等待确认 · 合成演示"), systemImage: "waveform.path")
                        .font(.mono(10)).foregroundStyle(.secondary)
                } else {
                    ClaudeCacheSetupRow()
                    ConsentHookSetup(settings: settings)
                }
            }
            if source.client == .antigravity && source.enabled {
                Divider()
                AntigravityAllowance()
                DisclosureGroup(tr("记录 Antigravity CLI 用量"), isExpanded: $showsCaptureSetup) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tr("将示例任务替换为你的任务，在终端运行。"))
                        Text(tr("agy -p '你的任务' --output-format stream-json | '/Applications/Token Lens.app/Contents/MacOS/TokenLens' --capture-antigravity"))
                            .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        Text(tr("要跟踪 CLI 的运行与待确认状态，可将下方命令接入 statusLine。已有状态栏脚本可以转发同一份 JSON。"))
                        let command = "'/Applications/Token Lens.app/Contents/MacOS/TokenLens' --antigravity-statusline"
                        HStack(spacing: 7) {
                            Text(command).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(command, forType: .string)
                            } label: { Image(systemName: "doc.on.doc") }
                                .controlSize(.mini).help(tr("复制状态栏命令")).accessibilityLabel(tr("复制状态栏命令"))
                        }
                        Link(tr("Google 状态栏配置"), destination: URL(string: "https://antigravity.google/docs/cli/statusline/")!)
                        Link(tr("Google CLI 文档"), destination: URL(string: "https://antigravity.google/docs/cli/")!)
                    }.font(.caption).foregroundStyle(.secondary)
                }
                .font(.mono(11))
                .disclosureGroupStyle(CaptureSetupDisclosureStyle())
            }
            if source.enabled, source.failed == 0, let note = source.note {
                Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if source.client == .chat {
                    Button {
                        Task { await store.account.syncChats(manual: true) }
                    } label: { Label(tr("立即同步"), systemImage: "arrow.triangle.2.circlepath") }
                    .disabled(!settings.chatEnabled || !store.account.isConnected || store.account.chatSync == .syncing)
                    .help(tr("将下载对话在本机估算用量，仅保存标题、标识、时间、模型和用量。"))
                } else {
                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: source.locations.first { $0.exists }?.path ?? source.root))
                    } label: { Label(tr("在访达中打开"), systemImage: "folder") }
                    SettingsLink { Label(tr("更改路径…"), systemImage: "gearshape") }
                }
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
    }

    private var statusColor: Color {
        if !source.enabled { return Palette.other }
        if source.client == .chat, !store.account.isConnected { return Palette.warning }
        return source.exists && source.events > 0 ? Color(hex: 0x0ca30c) : Palette.warning
    }

    private var statusText: String {
        if !source.enabled { return tr("已停用") }
        if source.failed > 0 { return source.note ?? tr("部分文件读取失败，已保留上次可读记录") }
        if source.client == .chat {
            guard store.account.isConnected else { return tr("未连接 claude.ai，无法读取对话") }
            guard store.account.chatScope != nil else { return tr("正在核对 claude.ai 账户") }
            switch store.account.chatSync {
            case .syncing: return tr("正在同步…")
            case .failed(let why): return tr("同步失败：") + why
            case .done(let at, let remaining):
                let ago = LiveStrip.ago(Date().timeIntervalSince(at))
                return remaining > 0 ? tr("已同步 \(ago)，还剩 \(remaining) 个对话") : tr("已同步 \(ago) · 共 \(store.account.chatCount) 个对话")
            case .idle: break
            }
            return source.events > 0 ? tr("已读取上次同步的结果") : tr("等待第一次同步")
        }
        if !source.exists { return tr("未找到目录") }
        return source.events > 0 ? tr("正常读取") : tr("目录存在，但没有用量记录")
    }

    private func label(_ s: String) -> some View { Text(s).font(.mono(11)).foregroundStyle(.secondary) }
    private func value(_ s: String, _ numeric: Double?) -> some View { RollingNumber(s, value: numeric).font(.mono(11.5)) }
}

private struct SourceScanDiagnostics: View {
    let source: SourceStatus
    @ViewState private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(source.locations) { place in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(place.label).font(.caption.weight(.medium))
                            Spacer(minLength: 4)
                            Text(place.exists ? tr("读取 \(place.files) / \(place.discovered) 个文件") : tr("未发现"))
                                .foregroundStyle(.secondary)
                        }
                        Text(short(place.path)).font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true).help(place.path)
                        if place.compressed + place.skipped + place.failed + place.duplicates > 0 {
                            FlowLayout(spacing: 6) {
                                if place.compressed > 0 { Text(tr("压缩 \(place.compressed)")) }
                                if place.skipped > 0 { Text(tr("跳过 \(place.skipped)")) }
                                if place.failed > 0 { Text(tr("读取失败 \(place.failed)")).foregroundStyle(Palette.warning) }
                                if place.duplicates > 0 { Text(tr("重复记录 \(place.duplicates)")) }
                            }
                            .foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption.monospacedDigit())
                }
            }
        } label: {
            Text(tr("扫描详情 · \(source.files) 个文件")).font(.callout)
        }
        .disclosureGroupStyle(CaptureSetupDisclosureStyle())
    }

    private func short(_ path: String) -> String {
        path.hasPrefix(SourceLocator.home + "/") ? "~" + path.dropFirst(SourceLocator.home.count) : path
    }
}

/// What was scanned and when, and any quota the official meter counted that no record here explains.
struct ScanStatusCard: View {
    @Environment(UsageStore.self) private var store

    var body: some View {
        let active = store.sources.filter(\.enabled)
        let places = active.flatMap(\.locations)
        GlassCard {
            CardHeader(title: tr("扫描与监控"), subtitle: subtitle(places: places), symbol: "dot.radiowaves.left.and.right") {
                Button {
                    Task { await store.rescan() }
                } label: {
                    if store.isRescanning { ProgressView().controlSize(.small) } else { Label(tr("重新扫描"), systemImage: "arrow.clockwise") }
                }
                .buttonStyle(.glass).controlSize(.small).disabled(store.isRescanning)
            }
            FlowLayout(spacing: 14) {
                ForEach(active) { s in
                    HStack(spacing: 5) {
                        Image(systemName: s.client.symbol).font(.system(size: 10)).foregroundStyle(.secondary)
                        Text(s.client.short).font(.mono(11))
                        RollingNumber(s.today > 0 ? tr("今天 \(s.today) 次") : tr("今天无记录"), value: Double(s.today)).font(.mono(11).monospacedDigit())
                            .foregroundStyle(s.today > 0 ? .primary : .secondary)
                    }
                    .fixedSize()
                }
            }
            if !store.untracked.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label(tr("Claude 额度增长在已扫描的记录里找不到来源"), systemImage: "exclamationmark.triangle.fill")
                        .font(.mono(11.5, weight: .medium)).symbolRenderingMode(.multicolor)
                    ForEach(store.untracked) { u in
                        HStack(spacing: 10) {
                            Text(Fmt.stamp(u.from) + " → " + Fmt.stamp(u.to)).font(.mono(11).monospacedDigit()).foregroundStyle(.secondary)
                            Spacer(minLength: 6)
                            RollingNumber(tr("周额度 +\(Int(u.rise.rounded()))%"), value: u.rise).font(.mono(11).monospacedDigit())
                            RollingNumber(tr("未归因约 \(Int(u.unexplained.rounded()))%"), value: u.unexplained).font(.mono(11, weight: .medium).monospacedDigit())
                        }
                        .lineLimit(1)
                    }
                }
            }
        }
    }

    private func subtitle(places: [ScanLocation]) -> String {
        let found = places.filter(\.exists).count
        let ago = store.lastUpdated.map { LiveStrip.ago(Date().timeIntervalSince($0)) } ?? "—"
        return tr("最近扫描 \(ago) · \(store.scanMillis) ms · 找到 \(found) / \(places.count) 个位置 · 监控 \(store.watchedPaths.count) 个目录")
    }
}

/// Two checks against Claude Code's own running totals: do our logs see its tokens, and do our prices give its cost.
struct ReconcileCard: View {
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let r = store.reconciliation
        let reported = settings.displayBook.convert(r.reportedUSD, from: .usd)
        let ours = store.repricedCost
        let diff = reported > 0 ? (ours - reported) / reported : 0
        GlassCard {
            CardHeader(title: tr("Claude Code 对账"), symbol: "checklist")
            if r.sessions == 0 {
                Text(tr("记录里还没有 Claude Code 的累计用量（cost-state）。")).font(.mono(11.5)).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                    row(tr("核对会话"), tr("\(r.sessions) 个"), Double(r.sessions))
                    row(tr("自报 token"), Fmt.tokens(r.reportedTokens), Double(r.reportedTokens))
                    GridRow {
                        label(tr("响应记录覆盖"))
                        verdict(Fmt.percent(min(r.coverage, 1), digits: 2), value: r.coverage, ok: r.coverage > 0.97)
                    }
                    row(tr("补回压缩与后台"), Fmt.tokens(r.hiddenTokens) + tr(" · \(r.compactions) 次压缩") + (r.estimated > 0 ? tr("（\(r.estimated) 次估算）") : ""), Double(r.hiddenTokens))
                    Divider().gridCellColumns(2)
                    row(tr("Claude Code 自报费用"), Fmt.money(reported), reported)
                    row(tr("按 Token Lens 价格表"), Fmt.money(ours), ours)
                    GridRow {
                        label(tr("价格差异"))
                        verdict((diff >= 0 ? "+" : "") + Fmt.percent(diff, digits: 2), value: diff, ok: abs(diff) < 0.01)
                    }
                }
            }
        }
    }

    private func verdict(_ text: String, value: Double, ok: Bool) -> some View {
        RollingNumber(text, value: value).font(.mono(11.5, weight: .semibold))
            .foregroundStyle(ok ? Color(hex: 0x0ca30c) : Palette.warning)
    }

    private func row(_ l: String, _ v: String, _ numeric: Double?) -> some View {
        GridRow { label(l); RollingNumber(v, value: numeric).font(.mono(11.5).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8) }
    }

    private func label(_ s: String) -> some View { Text(s).font(.mono(11)).foregroundStyle(.secondary).lineLimit(1) }
}

struct DeepSeekCard: View {
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        GlassCard {
            CardHeader(title: tr("DeepSeek · API 钱包"), subtitle: settings.hasDeepSeekKey ? tr("API Key 账户") : tr("未连接"), symbol: Vendor.deepseek.symbol) {
                if !settings.hasDeepSeekKey {
                    Button(tr("连接 API Key…")) {
                        AppPreferences.defaults.set(SettingsTab.sources.rawValue, forKey: "settingsTab")
                        openSettings()
                    }.controlSize(.small)
                } else {
                    Button {
                        Task { await settings.refreshDeepSeekBalance(manual: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .symbolEffect(.rotate, options: .repeat(.continuous), isActive: settings.refreshingDeepSeekBalance)
                    }
                    .buttonStyle(.glass).controlSize(.small)
                    .disabled(settings.refreshingDeepSeekBalance).accessibilityLabel(tr("刷新 DeepSeek 余额"))
                }
            }
            if let b = settings.deepSeekBalance {
                ForEach(b.balance_infos, id: \.currency) { info in
                    HStack(alignment: .firstTextBaseline) {
                        RollingNumber(info.currencySymbol + info.total_balance, value: Double(info.total_balance))
                            .font(.mono(24, weight: .semibold).monospacedDigit())
                        Text(info.currency).font(.mono(11)).foregroundStyle(.secondary)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            RollingNumber(tr("充值 \(info.topped_up_balance)"), value: Double(info.topped_up_balance)).font(.mono(11).monospacedDigit())
                            RollingNumber(tr("赠送 \(info.granted_balance)"), value: Double(info.granted_balance)).font(.mono(11).monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                Label(b.is_available ? tr("账户可用") : tr("账户当前不可用"), systemImage: b.is_available ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .font(.mono(11)).foregroundStyle(.secondary).symbolRenderingMode(.multicolor)
                if let time = settings.deepSeekBalanceAt {
                    Text(tr("更新于 ") + time.formatted(date: .abbreviated, time: .shortened)).font(.mono(10)).foregroundStyle(.secondary)
                }
            } else if settings.refreshingDeepSeekBalance {
                ProgressView().controlSize(.small)
            } else if settings.hasDeepSeekKey && settings.deepSeekError == nil {
                Text(tr("点击刷新以读取余额")).font(.callout).foregroundStyle(.secondary)
            }
            if let error = settings.deepSeekError {
                Label(error, systemImage: "exclamationmark.triangle").font(.mono(11.5)).foregroundStyle(.secondary)
            }
        }
        .task(id: settings.deepSeekAccountRevision) { await settings.refreshDeepSeekBalance(manual: false) }
        .onChange(of: store.lastUpdated) { Task { await settings.refreshDeepSeekBalance(manual: false) } }
    }
}

struct RateCard: View {
    @Environment(AppSettings.self) private var settings
    @ViewState private var loading = false

    var body: some View {
        GlassCard {
            CardHeader(title: tr("汇率"), symbol: "arrow.left.arrow.right.circle") {
                Button {
                    Task { loading = true; await settings.refreshRate(); loading = false }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .symbolEffect(.rotate, options: .repeat(.continuous), isActive: loading)
                }
                .buttonStyle(.glass).controlSize(.small)
                .help(tr("立即从 open.er-api.com 更新"))
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("1 USD =").font(.mono(12)).foregroundStyle(.secondary)
                RollingNumber(settings.usdToCny.formatted(.number.precision(.fractionLength(4))), value: settings.usdToCny)
                    .font(.mono(24, weight: .semibold).monospacedDigit())
                Text("CNY").font(.mono(12)).foregroundStyle(.secondary)
            }
            Text(settings.rateUpdatedAt.map { tr("更新于 ") + $0.formatted(date: .abbreviated, time: .shortened) } ?? tr("使用内置默认汇率（2026-10-26）"))
                .font(.mono(11)).foregroundStyle(.secondary)
            if let err = settings.rateError {
                Label(err, systemImage: "exclamationmark.triangle").font(.mono(11)).foregroundStyle(.secondary)
            }
        }
    }
}
