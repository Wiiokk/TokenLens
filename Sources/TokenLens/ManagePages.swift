import SwiftUI
import Charts

// MARK: - Budget

struct BudgetPage: View {
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings

    var body: some View {
        if store.pricingIsCurrent {
            budgetContent
        } else {
            ProgressView("正在更新预算与费用").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var budgetContent: some View {
        @Bindable var settings = settings
        let m = store.month
        let budget = settings.monthlyBudget
        let fraction = budget > 0 ? m.spent / budget : 0
        return ScrollView {
            VStack(spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    GlassCard(padding: 18) {
                        CardHeader(title: "本月预算", subtitle: "所有来源合计，按 API 单价估算", symbol: "gauge.with.dots.needle.67percent")
                        HStack(spacing: 22) {
                            BudgetRing(fraction: fraction, hasBudget: budget > 0, incomplete: m.amount.unpriced > 0).frame(width: 118, height: 118)
                            VStack(alignment: .leading, spacing: 10) {
                                budgetStat("已用", Fmt.coveredMoney(m.amount), numeric: m.amount.entirelyUnpriced ? nil : m.spent, emphasis: true)
                                budgetStat("月底预计", m.forecast.map { Fmt.money($0) } ?? "—", numeric: m.forecast)
                                budgetStat(budget > 0 ? "剩余" : "预算", m.remaining(budget: budget).map { Fmt.money($0) } ?? (budget > 0 ? "—" : "未设置"), numeric: m.remaining(budget: budget))
                                budgetStat("日均", m.amount.unpriced == 0 ? Fmt.money(m.spent / Double(max(1, m.daysElapsed))) : "—", numeric: m.amount.unpriced == 0 ? m.spent / Double(max(1, m.daysElapsed)) : nil)
                            }
                            Spacer()
                        }
                        if m.amount.unpriced > 0 {
                            RollingNumber("本月有 \(m.amount.unpriced) 条记录的金额待核，已知分项已计入本月支出。")
                                .font(.mono(10.5)).foregroundStyle(.secondary)
                        }
                        if budget > 0, let forecast = m.forecast, forecast > budget {
                            Label {
                                RollingNumber("按当前节奏，月底将超出预算 " + Fmt.money(forecast - budget), value: forecast - budget)
                            } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                                .font(.mono(11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .symbolRenderingMode(.multicolor)
                        }
                    }

                    GlassCard(padding: 18) {
                        CardHeader(title: "预算设置", symbol: "slider.horizontal.3")
                        Form {
                            TextField("月度预算（\(settings.currency.symbol)）", value: $settings.monthlyBudget,
                                      format: .number.precision(.fractionLength(0...2)))
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("提醒阈值")
                                    Spacer()
                                    RollingNumber(Fmt.percent(settings.budgetAlert, digits: 0), value: settings.budgetAlert).monospacedDigit().foregroundStyle(.secondary)
                                }
                                Slider(value: $settings.budgetAlert, in: 0.5...1, step: 0.05)
                            }
                            Toggle("达到阈值时发送通知", isOn: $settings.budgetNotify)
                                .onChange(of: settings.budgetNotify) { _, on in if on { settings.requestNotificationPermission() } }
                        }
                        .formStyle(.columns)
                        .font(.mono(12))
                        Text("预算保留录入币种，切换显示币种时按设置汇率换算。")
                            .font(.mono(10.5)).foregroundStyle(.secondary)
                    }
                    .frame(width: 300)
                }
                .fixedSize(horizontal: false, vertical: true)

                GlassCard {
                    CardHeader(title: "累计花费", subtitle: budget > 0 ? "蓝线为已计金额，灰线为预算均匀消耗节奏" : "蓝线为已计金额",
                               symbol: "chart.line.uptrend.xyaxis")
                    BudgetChart(month: m, budget: budget).drawOn(trigger: m.monthKey)
                        .frame(height: 230)
                }
            }
            .padding(16)
        }
    }

    private func budgetStat(_ label: String, _ value: String, numeric: Double?, emphasis: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.mono(10.5)).foregroundStyle(.secondary)
            RollingNumber(value, value: numeric).font(.mono(emphasis ? 22 : 14, weight: .semibold).monospacedDigit())
        }
    }
}

struct BudgetChart: View {
    let month: MonthBudget
    let budget: Double
    @ViewState private var selection: Date?

    var body: some View {
        let cal = Calendar.current
        let start = month.points.first?.date ?? cal.startOfDay(for: .now)
        let end = cal.date(byAdding: .day, value: month.daysInMonth - 1, to: start)!
        let selected = selection.flatMap { s in month.points.first { cal.isDate($0.date, inSameDayAs: s) } }
        Chart {
            ForEach(month.points.filter { !$0.amount.entirelyUnpriced }) { p in
                AreaMark(x: .value("日期", p.date, unit: .day), y: .value("累计", p.spent))
                    .foregroundStyle(LinearGradient(colors: [Palette.accent.opacity(0.22), Palette.accent.opacity(0.02)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("日期", p.date, unit: .day), y: .value("累计", p.spent), series: .value("线", "实际"))
                    .foregroundStyle(Palette.accent)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            if budget > 0 {
                LineMark(x: .value("日期", start, unit: .day), y: .value("累计", budget / Double(month.daysInMonth)),
                         series: .value("线", "节奏"))
                    .foregroundStyle(Palette.other)
                LineMark(x: .value("日期", end, unit: .day), y: .value("累计", budget), series: .value("线", "节奏"))
                    .foregroundStyle(Palette.other)
                RuleMark(y: .value("预算", budget))
                    .foregroundStyle(Palette.other.opacity(0.5))
                    .annotation(position: .top, alignment: .leading) {
                        Text("预算 \(Fmt.money(budget, digits: 0))").font(.mono(10)).foregroundStyle(.secondary)
                    }
            }
            if let selected {
                RuleMark(x: .value("日期", selected.date, unit: .day))
                    .foregroundStyle(Color.primary.opacity(0.12))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        TooltipSurface {
                            Text(selected.date.formatted(.dateTime.month().day())).font(.mono(11, weight: .semibold))
                            TooltipRow(color: Palette.accent, label: "累计", value: Fmt.coveredMoney(selected.amount))
                        }
                    }
            }
        }
        .chartXScale(domain: start...end)
        .chartXSelection(value: $selection)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                AxisGridLine().foregroundStyle(Color.primary.opacity(0.07))
                AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.money(d, digits: 0)).font(.mono(9.5)) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: 5)) { _ in
                AxisValueLabel(format: .dateTime.month(.defaultDigits).day()).font(.mono(9.5))
            }
        }
    }
}

// MARK: - Sources

struct SourcesPage: View {
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let flagged = store.snapshot.models.filter { $0.totals.unpriced > 0 || estimateNote($0) != nil }
        ScrollView {
            VStack(spacing: 12) {
                ScanStatusCard()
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
                    CardHeader(title: "计价覆盖", subtitle: "当前筛选内的价格缺口与估算项", symbol: "tag") {
                        OpenPriceSettingsButton()
                    }
                    if store.snapshot.models.isEmpty {
                        Text("当前筛选内暂无用量记录").font(.mono(12)).foregroundStyle(.secondary)
                    } else if flagged.isEmpty {
                        Label("当前筛选内所有记录均已计价", systemImage: "checkmark.seal.fill")
                            .font(.mono(12)).foregroundStyle(.secondary)
                            .symbolRenderingMode(.multicolor)
                    } else {
                        ForEach(flagged) { m in
                            HStack {
                                Swatch(color: m.color)
                                Text(m.name).font(.mono(12, weight: .medium))
                                Text(m.model).font(.mono(10.5).monospaced()).foregroundStyle(.secondary)
                                Spacer()
                                RollingNumber(m.totals.unpriced > 0 ? "待核 \(m.totals.unpriced) 条" : (estimateNote(m) ?? ""), value: m.totals.unpriced > 0 ? Double(m.totals.unpriced) : nil)
                                    .font(.mono(11)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                GlassCard {
                    CardHeader(title: "说明", symbol: "info.circle")
                    VStack(alignment: .leading, spacing: 5) {
                        note("Claude Code：读取 ~/.claude/projects（以及 ~/.config/claude、CLAUDE_CONFIG_DIR、Cowork 任务和你添加的目录）下每条 API 响应的 usage，按消息 ID 去重。")
                        note("Claude 对话：网页和 App 的对话不在本机留记录，服务器也不返回 token 数。连接 claude.ai 后，Token Lens 按文字长度估算每条回复（不含系统提示），标为「估算」，不计入套餐价值和额度估算；只保存数字和标题。")
                        note("Codex（ChatGPT）：读取 ~/.codex/sessions 中的 token_usage_record，按 response_id 去重；缓存输入从输入中扣除，思考已包含在输出中。额度按账户返回的池与窗口分列，可在首页点刷新直读。单个 Codex 读数不足以判断与聊天的共用范围。普通 ChatGPT 网页对话不计入本机 Token。")
                        note("Google Antigravity：按客户端归集，模型按实际标识归属厂商；只有带 Token 计数的步骤进入用量账本。")
                        note("DeepSeek Harness 读取各会话最新一代日志。子代理用量归入父会话，分支继承的历史不重复计算。搜索模型请求单列次数，缺少 Token 读数时不估算。")
                        note("Claude Code、Codex 和 Harness 中的 DeepSeek 请求按实际模型归类。已知型号按峰谷价换算 API 金额，未知型号标记为未定价。")
                        note("压缩与后台：Claude Code 不把会话压缩、后台调用写成响应记录。Token Lens 用记录里的累计用量（cost-state）减去已记录的响应，把差额补回；还没有下一条累计时，按压缩前上下文估算，并标为「估算」。")
                        note("费用按各家 API 官方单价估算（OpenAI 按型号和上下文长度计价，DeepSeek 区分高峰与闲时），订阅套餐不按此计费。")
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

    private func note(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•").foregroundStyle(.secondary)
            Text(text).font(.mono(11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SourceCard: View {
    let source: SourceStatus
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
        case .claudeCode: "Anthropic CLI / 桌面端 / Cowork"
        case .codex: "OpenAI Codex CLI / 桌面端"
        case .antigravity: "Google Antigravity · 桌面端 / IDE / CLI"
        case .harness: "DeepSeek 官方智能体桌面端"
        case .chat: "claude.ai 网页与 App · 按长度估算"
        }
        GlassCard {
            CardHeader(title: source.client.rawValue, subtitle: subtitle, symbol: source.client.symbol) {
                Toggle("启用", isOn: enabled).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            HStack(spacing: 6) {
                Circle().fill(statusColor).frame(width: 7, height: 7)
                Text(statusText).font(.mono(11.5, weight: .medium)).lineLimit(2)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                GridRow { label("记录文件"); value("\(source.files)", Double(source.files)) }
                GridRow { label(source.client == .chat ? "回复数" : "API 响应"); value(Fmt.exact(source.events), Double(source.events)) }
                GridRow { label("今天"); value(source.today > 0 ? "\(source.today) 次" : "暂无", Double(source.today)) }
                GridRow { label("最近活动"); Text(source.latest?.formatted(.relative(presentation: .named)) ?? "—").font(.mono(11.5)) }
            }
            if source.client == .codex, source.enabled {
                CodexPermissionSetupRow(settings: store.settings)
                if store.reportedQuotas.isEmpty {
                    Text("额度快照暂无，使用 Codex 后自动读取").font(.mono(10.5)).foregroundStyle(.secondary)
                }
                ForEach(store.reportedQuotas) { report in
                    Text(report.id + " · " + report.snapshot.planLabel + " · " + report.note(at: .now))
                        .font(.mono(10.5)).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("扫描位置").font(.mono(10.5)).foregroundStyle(.secondary)
                ForEach(source.locations) { place in
                    HStack(spacing: 5) {
                        Circle().fill(place.files > 0 ? Color(hex: 0x0ca30c) : Palette.other)
                            .frame(width: 5, height: 5)
                        Text(place.label).font(.mono(10.5, weight: .medium)).lineLimit(1).fixedSize()
                        RollingNumber(place.exists ? "\(place.files) 文件" : "未发现", value: place.exists ? Double(place.files) : nil).font(.mono(10.5).monospacedDigit())
                            .foregroundStyle(.secondary).lineLimit(1).fixedSize()
                        Spacer(minLength: 4)
                        Text(Self.short(place.path)).font(.mono(10).monospaced()).foregroundStyle(.tertiary)
                            .lineLimit(1).truncationMode(.head)
                    }
                    .help(place.path)
                }
            }
            if source.client == .antigravity || source.client == .harness || source.client == .codex || source.failed > 0 {
                let found = source.locations.reduce(0) { $0 + $1.discovered }
                let packed = source.locations.reduce(0) { $0 + $1.compressed }
                let skipped = source.locations.reduce(0) { $0 + $1.skipped }
                let duplicates = source.locations.reduce(0) { $0 + $1.duplicates }
                RollingNumber("发现 \(found) 个文件，含 \(packed) 个压缩文件 · 跳过 \(skipped) · 读取失败 \(source.failed) · 重复记录 \(duplicates)")
                    .font(.mono(10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if source.client == .claudeCode && source.enabled {
                if store.isDemo {
                    Label("缓存回放与等待确认 · 合成演示", systemImage: "waveform.path")
                        .font(.mono(10)).foregroundStyle(.secondary)
                } else {
                    ClaudeCacheSetupRow()
                    ConsentHookSetup(settings: settings)
                }
            }
            if source.client == .antigravity && source.enabled {
                DisclosureGroup("记录 Antigravity CLI 用量") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("在终端运行命令，将示例任务替换为你的任务。原始输出继续显示在终端，Token Lens 只保存用量记录。")
                        Text("agy -p '你的任务' --output-format stream-json | '/Applications/Token Lens.app/Contents/MacOS/TokenLens' --capture-antigravity")
                            .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        Text("如需显示官方额度和待确认会话，可在 Antigravity CLI 的 statusLine 配置中使用以下命令。已有自定义状态栏时，可从自己的脚本将同一份 JSON 传给它。")
                        let command = "'/Applications/Token Lens.app/Contents/MacOS/TokenLens' --antigravity-statusline"
                        HStack(spacing: 7) {
                            Text(command).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(command, forType: .string)
                            } label: { Image(systemName: "doc.on.doc") }
                                .controlSize(.mini).help("复制状态栏命令").accessibilityLabel("复制状态栏命令")
                        }
                        Link("Google 状态栏配置", destination: URL(string: "https://antigravity.google/docs/cli/statusline/")!)
                        Link("Google CLI 文档", destination: URL(string: "https://antigravity.google/docs/cli/")!)
                    }.font(.caption).foregroundStyle(.secondary)
                }.font(.mono(11))
            }
            if let note = source.note {
                Label(note, systemImage: "info.circle").font(.mono(10.5)).foregroundStyle(.secondary)
            }
            HStack {
                if source.client == .chat {
                    Button {
                        Task { await store.account.syncChats(manual: true) }
                    } label: { Label("立即同步", systemImage: "arrow.triangle.2.circlepath") }
                    .disabled(!store.account.isConnected || store.account.chatSync == .syncing)
                } else {
                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: source.locations.first { $0.exists }?.path ?? source.root))
                    } label: { Label("在访达中打开", systemImage: "folder") }
                    SettingsLink { Label("更改路径…", systemImage: "gearshape") }
                }
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
    }

    private static func short(_ path: String) -> String {
        path.hasPrefix(SourceLocator.home) ? "~" + path.dropFirst(SourceLocator.home.count) : path
    }

    private var statusColor: Color {
        if source.failed > 0 { return Palette.warning }
        if source.client == .chat, !store.account.isConnected { return Palette.warning }
        return !source.enabled ? Palette.other : (source.exists && source.events > 0 ? Color(hex: 0x0ca30c) : Palette.warning)
    }

    private var statusText: String {
        if !source.enabled { return "已停用" }
        if source.failed > 0 { return "部分文件读取失败（已有记录保留上次结果）" }
        if source.client == .chat {
            guard store.account.isConnected else { return "未连接 claude.ai，无法读取对话" }
            switch store.account.chatSync {
            case .syncing: return "正在同步…"
            case .failed(let why): return "同步失败：" + why
            case .done(let at, let remaining):
                let ago = LiveStrip.ago(Date().timeIntervalSince(at))
                return remaining > 0 ? "已同步 \(ago)，还剩 \(remaining) 个对话" : "已同步 \(ago) · 共 \(store.account.chatCount) 个对话"
            case .idle: break
            }
            return source.events > 0 ? "已读取上次同步的结果" : "等待第一次同步"
        }
        if !source.exists { return "未找到目录" }
        return source.events > 0 ? "正常读取" : "目录存在，但没有用量记录"
    }

    private func label(_ s: String) -> some View { Text(s).font(.mono(11)).foregroundStyle(.secondary) }
    private func value(_ s: String, _ numeric: Double?) -> some View { RollingNumber(s, value: numeric).font(.mono(11.5)) }
}

/// What was scanned and when, and any quota the official meter counted that no record here explains.
struct ScanStatusCard: View {
    @Environment(UsageStore.self) private var store

    var body: some View {
        let active = store.sources.filter(\.enabled)
        let places = active.flatMap(\.locations)
        GlassCard {
            CardHeader(title: "扫描与监控", subtitle: subtitle(places: places), symbol: "dot.radiowaves.left.and.right") {
                Button {
                    Task { await store.rescan() }
                } label: {
                    if store.isRescanning { ProgressView().controlSize(.small) } else { Label("重新扫描", systemImage: "arrow.clockwise") }
                }
                .buttonStyle(.glass).controlSize(.small).disabled(store.isRescanning)
            }
            FlowLayout(spacing: 14) {
                ForEach(active) { s in
                    HStack(spacing: 5) {
                        Image(systemName: s.client.symbol).font(.system(size: 10)).foregroundStyle(.secondary)
                        Text(s.client.short).font(.mono(11))
                        RollingNumber(s.today > 0 ? "今天 \(s.today) 次" : "今天无记录", value: Double(s.today)).font(.mono(11).monospacedDigit())
                            .foregroundStyle(s.today > 0 ? .primary : .secondary)
                    }
                    .fixedSize()
                }
            }
            if store.untracked.isEmpty {
                Label("Claude 额度对账：最近两周未发现明显未归因增长（取决于可用样本）", systemImage: "checkmark.seal.fill")
                    .font(.mono(11)).foregroundStyle(.secondary).symbolRenderingMode(.multicolor)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Claude 额度增长在已扫描的记录里找不到来源", systemImage: "exclamationmark.triangle.fill")
                        .font(.mono(11.5, weight: .medium)).symbolRenderingMode(.multicolor)
                    ForEach(store.untracked) { u in
                        HStack(spacing: 10) {
                            Text(Fmt.stamp(u.from) + " → " + Fmt.stamp(u.to)).font(.mono(11).monospacedDigit()).foregroundStyle(.secondary)
                            Spacer(minLength: 6)
                            RollingNumber("周额度 +\(Int(u.rise.rounded()))%", value: u.rise).font(.mono(11).monospacedDigit())
                            RollingNumber("未归因约 \(Int(u.unexplained.rounded()))%", value: u.unexplained).font(.mono(11, weight: .medium).monospacedDigit())
                        }
                        .lineLimit(1)
                    }
                    Text("可能来自临时对话、已删除的对话、其它设备上的 Claude Code，或其它不留记录的 Claude 产品。")
                        .font(.mono(10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func subtitle(places: [ScanLocation]) -> String {
        let found = places.filter(\.exists).count
        let ago = store.lastUpdated.map { LiveStrip.ago(Date().timeIntervalSince($0)) } ?? "—"
        return "\(places.count) 个位置，\(found) 个存在 · 实时监控 \(store.watchedPaths.count) 个目录 · 扫描于 \(ago)，耗时 \(store.scanMillis) ms"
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
            CardHeader(title: "Claude Code 对账", subtitle: "与 Claude Code 自己记录的累计用量核对", symbol: "checklist")
            if r.sessions == 0 {
                Text("记录里还没有 Claude Code 的累计用量（cost-state）。").font(.mono(11.5)).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                    row("核对会话", "\(r.sessions) 个", Double(r.sessions))
                    row("自报 token", Fmt.tokens(r.reportedTokens), Double(r.reportedTokens))
                    GridRow {
                        label("响应记录覆盖")
                        verdict(Fmt.percent(min(r.coverage, 1), digits: 2), value: r.coverage, ok: r.coverage > 0.97)
                    }
                    row("补回压缩与后台", Fmt.tokens(r.hiddenTokens) + " · \(r.compactions) 次压缩" + (r.estimated > 0 ? "（\(r.estimated) 次估算）" : ""), Double(r.hiddenTokens))
                    Divider().gridCellColumns(2)
                    row("Claude Code 自报费用", Fmt.money(reported), reported)
                    row("按 Token Lens 价格表", Fmt.money(ours), ours)
                    GridRow {
                        label("价格差异")
                        verdict((diff >= 0 ? "+" : "") + Fmt.percent(diff, digits: 2), value: diff, ok: abs(diff) < 0.01)
                    }
                }
                Text("token：响应记录加上补回的压缩与后台用量，与 Claude Code 自己的累计一致。费用：用同一批 token 按价格表重新计价，与 Claude Code 内置价格比较。续接或分叉的会话会复制历史，只算一次。")
                    .font(.mono(10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
    @Environment(AppSettings.self) private var settings
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        GlassCard {
            CardHeader(title: "DeepSeek 余额", subtitle: "通过官方 /user/balance 接口查询", symbol: Vendor.deepseek.symbol) {
                if settings.hasDeepSeekKey {
                    Button {
                        Task { await settings.refreshDeepSeekBalance() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .symbolEffect(.rotate, options: .repeat(.continuous), isActive: settings.refreshingDeepSeekBalance)
                    }
                    .buttonStyle(.glass).controlSize(.small)
                    .disabled(settings.refreshingDeepSeekBalance).accessibilityLabel("刷新 DeepSeek 余额")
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
                            RollingNumber("充值 \(info.topped_up_balance)", value: Double(info.topped_up_balance)).font(.mono(11).monospacedDigit())
                            RollingNumber("赠送 \(info.granted_balance)", value: Double(info.granted_balance)).font(.mono(11).monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                Label(b.is_available ? "账户可用" : "账户当前不可用", systemImage: b.is_available ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .font(.mono(11)).foregroundStyle(.secondary).symbolRenderingMode(.multicolor)
                if let time = settings.deepSeekBalanceAt {
                    Text("更新于 " + time.formatted(date: .abbreviated, time: .shortened)).font(.mono(10)).foregroundStyle(.secondary)
                }
            } else if settings.refreshingDeepSeekBalance {
                ProgressView().controlSize(.small)
            } else if !settings.hasDeepSeekKey {
                Text("在设置 › 数据源中填写 DeepSeek API Key 后可查看账户余额。Key 只保存在本机钥匙串。")
                    .font(.mono(11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("填写 API Key…") {
                    UserDefaults.standard.set(SettingsTab.sources.rawValue, forKey: "settingsTab")
                    openSettings()
                }
                .buttonStyle(.glass).controlSize(.small)
            }
            if let error = settings.deepSeekError {
                Label(error, systemImage: "exclamationmark.triangle").font(.mono(11.5)).foregroundStyle(.secondary)
            }
        }
        .task(id: settings.deepSeekAccountRevision) {
            guard settings.deepSeekBalance == nil else { return }
            await settings.refreshDeepSeekBalance()
        }
    }
}

struct RateCard: View {
    @Environment(AppSettings.self) private var settings
    @ViewState private var loading = false

    var body: some View {
        GlassCard {
            CardHeader(title: "汇率", subtitle: "用于美元价格与人民币互换", symbol: "arrow.left.arrow.right.circle") {
                Button {
                    Task { loading = true; await settings.refreshRate(); loading = false }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .symbolEffect(.rotate, options: .repeat(.continuous), isActive: loading)
                }
                .buttonStyle(.glass).controlSize(.small)
                .help("立即从 open.er-api.com 更新")
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("1 USD =").font(.mono(12)).foregroundStyle(.secondary)
                RollingNumber(settings.usdToCny.formatted(.number.precision(.fractionLength(4))), value: settings.usdToCny)
                    .font(.mono(24, weight: .semibold).monospacedDigit())
                Text("CNY").font(.mono(12)).foregroundStyle(.secondary)
            }
            Text(settings.rateUpdatedAt.map { "更新于 " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "使用内置默认汇率（2026-10-26）")
                .font(.mono(11)).foregroundStyle(.secondary)
            if let err = settings.rateError {
                Label(err, systemImage: "exclamationmark.triangle").font(.mono(11)).foregroundStyle(.secondary)
            }
        }
    }
}
