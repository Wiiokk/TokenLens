import SwiftUI
import Charts

// MARK: - Budget

struct BudgetPage: View {
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        let m = store.month
        let budget = settings.monthlyBudget
        let fraction = budget > 0 ? m.spent / budget : 0
        ScrollView {
            VStack(spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    GlassCard(padding: 18) {
                        CardHeader(title: "本月预算", subtitle: "所有来源合计，按 API 单价估算", symbol: "gauge.with.dots.needle.67percent")
                        HStack(spacing: 22) {
                            BudgetRing(fraction: fraction, hasBudget: budget > 0).frame(width: 118, height: 118)
                            VStack(alignment: .leading, spacing: 10) {
                                budgetStat("已用", Fmt.money(m.spent), emphasis: true)
                                budgetStat("月底预计", Fmt.money(m.forecast))
                                budgetStat(budget > 0 ? "剩余" : "预算", budget > 0 ? Fmt.money(max(0, budget - m.spent)) : "未设置")
                                budgetStat("日均", Fmt.money(m.spent / Double(max(1, m.daysElapsed))))
                            }
                            Spacer()
                        }
                        if budget > 0 && m.forecast > budget {
                            Label("按当前节奏，月底将超出预算 \(Fmt.money(m.forecast - budget))", systemImage: "exclamationmark.triangle.fill")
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
                                    Text(Fmt.percent(settings.budgetAlert, digits: 0)).monospacedDigit().foregroundStyle(.secondary)
                                }
                                Slider(value: $settings.budgetAlert, in: 0.5...1, step: 0.05)
                            }
                            Toggle("达到阈值时发送通知", isOn: $settings.budgetNotify)
                                .onChange(of: settings.budgetNotify) { _, on in if on { settings.requestNotificationPermission() } }
                        }
                        .formStyle(.columns)
                        .font(.mono(12))
                        Text("预算以当前显示货币计。切换货币不会自动换算已填写的金额。")
                            .font(.mono(10.5)).foregroundStyle(.secondary)
                    }
                    .frame(width: 300)
                }
                .fixedSize(horizontal: false, vertical: true)
                .reveal(0)

                GlassCard {
                    CardHeader(title: "累计花费", subtitle: budget > 0 ? "蓝线为实际累计，灰线为预算均匀消耗节奏" : "设置预算后显示预算节奏线",
                               symbol: "chart.line.uptrend.xyaxis")
                    BudgetChart(month: m, budget: budget).drawOn(trigger: m.monthKey)
                        .frame(height: 230)
                }
                .reveal(1)
            }
            .padding(16)
        }
    }

    private func budgetStat(_ label: String, _ value: String, emphasis: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.mono(10.5)).foregroundStyle(.secondary)
            Text(value).font(.mono(emphasis ? 22 : 14, weight: .semibold).monospacedDigit())
                .contentTransition(.numericText())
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
            ForEach(month.points) { p in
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
                            TooltipRow(color: Palette.accent, label: "累计", value: Fmt.money(selected.spent))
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
        let unpriced = store.snapshot.models.filter { !$0.priced || $0.priceNote?.contains("估算") == true }
        ScrollView {
            VStack(spacing: 12) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 12, alignment: .top)], spacing: 12) {
                    ForEach(store.sources) { s in SourceCard(source: s) }
                }
                .reveal(0)

                HStack(alignment: .top, spacing: 12) {
                    ReconcileCard()
                    DeepSeekCard()
                    RateCard()
                }
                .fixedSize(horizontal: false, vertical: true)
                .reveal(1)

                GlassCard {
                    CardHeader(title: "计价覆盖", subtitle: "未定价或按同系列估算的模型", symbol: "tag") {
                        SettingsLink { Text("编辑价格表…") }.buttonStyle(.glass).controlSize(.small)
                    }
                    if unpriced.isEmpty {
                        Label("当前区间内所有模型都有官方单价", systemImage: "checkmark.seal.fill")
                            .font(.mono(12)).foregroundStyle(.secondary)
                            .symbolRenderingMode(.multicolor)
                    } else {
                        ForEach(unpriced) { m in
                            HStack {
                                Swatch(color: m.color)
                                Text(m.name).font(.mono(12, weight: .medium))
                                Text(m.model).font(.mono(10.5).monospaced()).foregroundStyle(.secondary)
                                Spacer()
                                Text(m.priced ? (m.priceNote ?? "") : "未定价，不计入费用")
                                    .font(.mono(11)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .reveal(2)

                GlassCard {
                    CardHeader(title: "说明", symbol: "info.circle")
                    VStack(alignment: .leading, spacing: 5) {
                        note("Claude Code：读取 ~/.claude/projects 下每条 API 响应的 usage，按消息 ID 去重。")
                        note("Codex（ChatGPT）：读取 ~/.codex/sessions 中的 token_usage_record，按 response_id 去重；缓存输入从输入中扣除。")
                        note("DeepSeek Harness：解压 ~/.dsh/sessions 下的 session.v4.jsonl.zstd，读取每条 assistant/message 的 usage；子代理计入父会话。联网搜索内部的模型调用不记录用量，只统计次数。")
                        note("DeepSeek：Harness 之外，通过 CC Switch 等工具在 Claude Code 或 Codex 中使用 DeepSeek 模型时也会自动识别。")
                        note("压缩与后台：Claude Code 不把会话压缩、后台调用写成响应记录。Token Lens 用记录里的累计用量（cost-state）减去已记录的响应，把差额补回；还没有下一条累计时，按压缩前上下文估算，并标为「估算」。")
                        note("费用按各家 API 官方单价估算（OpenAI 超过 272K 输入用长上下文价，DeepSeek 区分高峰与闲时），订阅套餐不按此计费。")
                    }
                }
                .reveal(3)
            }
            .padding(16)
        }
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

    var body: some View {
        @Bindable var settings = settings
        let enabled = switch source.client {
        case .claudeCode: $settings.claudeEnabled
        case .codex: $settings.codexEnabled
        case .harness: $settings.harnessEnabled
        }
        let subtitle = switch source.client {
        case .claudeCode: "Anthropic 官方 CLI / 桌面端"
        case .codex: "OpenAI Codex CLI / 桌面端"
        case .harness: "DeepSeek 官方智能体桌面端"
        }
        GlassCard {
            CardHeader(title: source.client.rawValue, subtitle: subtitle, symbol: source.client.symbol) {
                Toggle("启用", isOn: enabled).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            HStack(spacing: 6) {
                Circle().fill(statusColor).frame(width: 7, height: 7)
                Text(statusText).font(.mono(11.5, weight: .medium))
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                GridRow { label("路径"); Text(source.root).font(.mono(11).monospaced()).lineLimit(1).truncationMode(.middle) }
                GridRow { label("记录文件"); value("\(source.files)") }
                GridRow { label("API 响应"); value(Fmt.exact(source.events)) }
                GridRow { label("最近活动"); value(source.latest?.formatted(.relative(presentation: .named)) ?? "—") }
            }
            if let note = source.note {
                Label(note, systemImage: "info.circle").font(.mono(10.5)).foregroundStyle(.secondary)
            }
            HStack {
                Button {
                    NSWorkspace.shared.open(URL(fileURLWithPath: source.root))
                } label: { Label("在访达中打开", systemImage: "folder") }
                SettingsLink { Label("更改路径…", systemImage: "gearshape") }
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
    }

    private var statusColor: Color {
        !source.enabled ? Palette.other : (source.exists && source.events > 0 ? Color(hex: 0x0ca30c) : Palette.warning)
    }

    private var statusText: String {
        if !source.enabled { return "已停用" }
        if !source.exists { return "未找到目录" }
        return source.events > 0 ? "正常读取" : "目录存在，但没有用量记录"
    }

    private func label(_ s: String) -> some View { Text(s).font(.mono(11)).foregroundStyle(.secondary) }
    private func value(_ s: String) -> some View { Text(s).font(.mono(11.5).monospacedDigit()) }
}

/// Two checks against Claude Code's own running totals: do our logs see its tokens, and do our prices give its cost.
struct ReconcileCard: View {
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let r = store.reconciliation
        let reported = settings.priceBook.convert(r.reportedUSD, from: .usd)
        let ours = store.repricedCost
        let diff = reported > 0 ? (ours - reported) / reported : 0
        GlassCard {
            CardHeader(title: "Claude Code 对账", subtitle: "与 Claude Code 自己记录的累计用量核对", symbol: "checklist")
            if r.sessions == 0 {
                Text("记录里还没有 Claude Code 的累计用量（cost-state）。").font(.mono(11.5)).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                    row("核对会话", "\(r.sessions) 个")
                    row("自报 token", Fmt.tokens(r.reportedTokens))
                    GridRow {
                        label("响应记录覆盖")
                        verdict(Fmt.percent(min(r.coverage, 1), digits: 2), ok: r.coverage > 0.97)
                    }
                    row("补回压缩与后台", Fmt.tokens(r.hiddenTokens) + " · \(r.compactions) 次压缩" + (r.estimated > 0 ? "（\(r.estimated) 次估算）" : ""))
                    Divider().gridCellColumns(2)
                    row("Claude Code 自报费用", Fmt.money(reported))
                    row("按 Token Lens 价格表", Fmt.money(ours))
                    GridRow {
                        label("价格差异")
                        verdict((diff >= 0 ? "+" : "") + Fmt.percent(diff, digits: 2), ok: abs(diff) < 0.01)
                    }
                }
                Text("token：响应记录加上补回的压缩与后台用量，与 Claude Code 自己的累计一致。费用：用同一批 token 按价格表重新计价，与 Claude Code 内置价格比较。续接或分叉的会话会复制历史，只算一次。")
                    .font(.mono(10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func verdict(_ text: String, ok: Bool) -> some View {
        Text(text).font(.mono(11.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(ok ? Color(hex: 0x0ca30c) : Palette.warning)
    }

    private func row(_ l: String, _ v: String) -> some View {
        GridRow { label(l); Text(v).font(.mono(11.5).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8) }
    }

    private func label(_ s: String) -> some View { Text(s).font(.mono(11)).foregroundStyle(.secondary).lineLimit(1) }
}

struct DeepSeekCard: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.openSettings) private var openSettings
    @ViewState private var loading = false

    var body: some View {
        GlassCard {
            CardHeader(title: "DeepSeek 余额", subtitle: "通过官方 /user/balance 接口查询", symbol: Vendor.deepseek.symbol) {
                if settings.hasDeepSeekKey {
                    Button {
                        Task { loading = true; await settings.refreshDeepSeekBalance(); loading = false }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .symbolEffect(.rotate, options: .repeat(.continuous), isActive: loading)
                    }
                    .buttonStyle(.glass).controlSize(.small)
                }
            }
            if let b = settings.deepSeekBalance {
                ForEach(b.balance_infos, id: \.currency) { info in
                    HStack(alignment: .firstTextBaseline) {
                        Text((info.currency == "CNY" ? "¥" : "$") + info.total_balance)
                            .font(.mono(24, weight: .semibold).monospacedDigit())
                        Text(info.currency).font(.mono(11)).foregroundStyle(.secondary)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text("充值 \(info.topped_up_balance)").font(.mono(11).monospacedDigit())
                            Text("赠送 \(info.granted_balance)").font(.mono(11).monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                Label(b.is_available ? "余额充足，可正常调用" : "余额不足", systemImage: b.is_available ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .font(.mono(11)).foregroundStyle(.secondary).symbolRenderingMode(.multicolor)
            } else if let err = settings.deepSeekError {
                Label(err, systemImage: "exclamationmark.triangle").font(.mono(11.5)).foregroundStyle(.secondary)
            } else if settings.hasDeepSeekKey {
                ProgressView().controlSize(.small)
            } else {
                Text("在设置 › 数据源中填写 DeepSeek API Key 后可查看账户余额。Key 只保存在本机钥匙串。")
                    .font(.mono(11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("填写 API Key…") {
                    UserDefaults.standard.set(SettingsTab.sources.rawValue, forKey: "settingsTab")
                    openSettings()
                }
                .buttonStyle(.glass).controlSize(.small)
            }
        }
        .task {
            guard settings.hasDeepSeekKey, settings.deepSeekBalance == nil, !loading else { return }
            loading = true
            await settings.refreshDeepSeekBalance()
            loading = false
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
                Text(settings.usdToCny.formatted(.number.precision(.fractionLength(4))))
                    .font(.mono(24, weight: .semibold).monospacedDigit())
                    .contentTransition(.numericText(value: settings.usdToCny))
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
