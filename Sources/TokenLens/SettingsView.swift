import SwiftUI

/// Settings tabs, so other pages can open settings on the right one.
enum SettingsTab: String { case general, sources, prices, appearance }

struct SettingsView: View {
    @AppStorage("settingsTab", store: AppPreferences.defaults) private var tab: SettingsTab = .general

    var body: some View {
        TabView(selection: $tab) {
            Tab("通用", systemImage: "gearshape", value: .general) { GeneralSettings() }
            Tab("数据源", systemImage: "externaldrive.connected.to.line.below", value: .sources) { SourceSettings() }
            Tab("价格", systemImage: "tag", value: .prices) { PriceSettings() }
            Tab("外观", systemImage: "paintpalette", value: .appearance) { AppearanceSettings() }
        }
        .frame(width: 720, height: 520)
    }
}

struct OpenPriceSettingsButton: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button {
            AppPreferences.defaults.set(SettingsTab.prices.rawValue, forKey: "settingsTab")
            openSettings()
        } label: { Label("查价与规则…", systemImage: "tag") }
        .controlSize(.small)
    }
}

struct GeneralSettings: View {
    @Environment(AppSettings.self) private var settings
    @ViewState private var updating = false

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section("首页") {
                Picker("主要显示", selection: $settings.homeProvider) {
                    ForEach(HomeProvider.allCases) { Text($0.label).tag($0) }
                }
                Text("选择首页默认服务。Antigravity 按客户端统计，包含它调用的不同厂商模型；其他选项按模型厂商统计。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Claude 套餐") {
                Picker("套餐", selection: $settings.planOverride) {
                    ForEach(ClaudePlan.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent("实际月费（USD）") {
                    TextField("按官方价", value: $settings.planPriceUSD, format: .number.precision(.fractionLength(0...2)))
                        .frame(width: 90).multilineTextAlignment(.trailing)
                }
                ClaudeConnectionRow()
                Picker("账单日", selection: $settings.planBillingDay) {
                    Text(autoBillingLabel).tag(0)
                    ForEach(1...31, id: \.self) { Text("每月 \($0) 日").tag($0) }
                }
                Text("自动检测读取 ~/.claude.json 里的套餐类型（当前：\(ClaudePlan.detect().label)）和订阅开始日期。「本期价值」按账单日到下个账单日计算；月费填 0 时按官方价（Pro $20、Max 5× $100、Max 20× $200），通过 App Store / Google Play 订阅时可填实际价格。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("货币与汇率") {
                Picker("显示货币", selection: $settings.currency) {
                    ForEach(Currency.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent("美元兑人民币") {
                    HStack {
                        TextField("汇率", value: $settings.usdToCny, format: .number.precision(.fractionLength(2...4)))
                            .frame(width: 90)
                            .multilineTextAlignment(.trailing)
                        Button {
                            Task { updating = true; await settings.refreshRate(); updating = false }
                        } label: {
                            if updating { ProgressView().controlSize(.small) } else { Text("立即更新") }
                        }
                    }
                }
                Toggle("每天自动更新汇率", isOn: $settings.autoUpdateRate)
                Text(rateCaption).font(.caption).foregroundStyle(.secondary)
            }
            Section("显示") {
                Picker("数字单位", selection: $settings.units) {
                    ForEach(UnitStyle.allCases) { Text($0.label).tag($0) }
                }
                Picker("菜单栏显示", selection: $settings.menuBarMode) {
                    ForEach(MenuBarMode.allCases) { Text($0.label).tag($0) }
                }
            }
            Section("刷新与启动") {
                Toggle("本机读数过旧时自动核对 Codex 额度", isOn: $settings.autoRefreshCodexQuota)
                    .help("优先读取新写入的会话额度，必要时通过已登录的 Codex 核对。")
                ConsentNotificationSetting()
                Picker("自动刷新", selection: $settings.refreshSeconds) {
                    Text("每 30 秒").tag(30)
                    Text("每分钟").tag(60)
                    Text("每 5 分钟").tag(300)
                    Text("每 15 分钟").tag(900)
                    Text("仅手动").tag(0)
                }
                Toggle("登录时自动打开", isOn: Binding(get: { settings.launchAtLogin }, set: { settings.launchAtLogin = $0 }))
                if let err = settings.loginError {
                    Text(err).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("关于") {
                LabeledContent("版本", value: Self.version)
                LabeledContent("数据") {
                    Text("只读取本机记录，不上传任何内容").foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let build = info?["CFBundleVersion"] as? String
        return "v" + short + (build.map { " (\($0))" } ?? "")
    }

    private var autoBillingLabel: String {
        guard let start = ClaudePlan.subscriptionStart() else { return "自动（未检测到，按每月 1 日）" }
        return "自动（每月 \(Calendar.current.component(.day, from: start)) 日，订阅于 \(start.formatted(date: .numeric, time: .omitted))）"
    }

    private var rateCaption: String {
        let source = "汇率来自 open.er-api.com（ExchangeRate-API）"
        guard let t = settings.rateUpdatedAt else { return source + "；当前为内置默认值。" }
        return source + "；上次更新 " + t.formatted(date: .abbreviated, time: .shortened) + "。"
    }
}

/// Status of the claude.ai connection, with connect and disconnect.
struct ClaudeConnectionRow: View {
    @Environment(UsageStore.self) private var store
    @ViewState private var connecting = false

    var body: some View {
        LabeledContent("claude.ai 官方用量") {
            HStack(spacing: 8) {
                Text(statusText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if store.account.isConnected {
                    Button("断开") { Task { await store.account.disconnect() } }
                } else {
                    Button("连接…") { connecting = true }
                }
            }
        }
        .sheet(isPresented: $connecting) { ConnectClaudeSheet().environment(store) }
    }

    private var statusText: String {
        switch store.account.status {
        case .disconnected: "未连接"
        case .checking: "正在读取…"
        case .connected: "已连接"
        case .needsLogin: "登录已过期"
        case .failed(let why): why
        }
    }
}

struct SourceSettings: View {
    @Environment(AppSettings.self) private var settings
    @ViewState private var apiKey = ""
    @ViewState private var savedNote: String?

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section("Claude Code") {
                Toggle("读取 Claude Code 记录", isOn: $settings.claudeEnabled)
                PathRow(title: "projects 目录", path: $settings.claudePath,
                        defaultPath: AppSettings.home + "/.claude/projects")
                ExtraPathsRow(paths: $settings.claudeExtraPaths)
                Text("默认位置、~/.config/claude、CLAUDE_CONFIG_DIR 和 Cowork 任务会自动扫描，不用添加。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Claude 对话（网页和 App）") {
                Toggle("统计 claude.ai 与 App 里的对话", isOn: $settings.chatEnabled)
                Text("需要先连接 claude.ai。这些对话不在本机留记录，服务器也不提供 token 数，所以按文字长度估算，不含系统提示；只保存数字和标题，不保存对话内容。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Codex（ChatGPT）") {
                Toggle("读取 Codex 记录", isOn: $settings.codexEnabled)
                PathRow(title: ".codex 目录", path: $settings.codexPath, defaultPath: AppSettings.home + "/.codex")
                Toggle("读取压缩会话（.zst / .zstd）", isOn: $settings.codexArchived)
                Text(Zstd.binary.map { "使用 \($0) 读取会话与归档目录的压缩日志。" } ?? "未找到 zstd，可用 Homebrew 安装：brew install zstd")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Google Antigravity") {
                Toggle("读取 Antigravity 记录", isOn: $settings.antigravityEnabled)
                PathRow(title: "数据目录", path: $settings.antigravityPath, defaultPath: AppSettings.home + "/.gemini")
                Text("扫描桌面端、IDE 和 CLI 的本地记录，仅将有明确 Token 读数的请求加入账本。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("DeepSeek Harness") {
                Toggle("读取 DeepSeek Harness 记录", isOn: $settings.harnessEnabled)
                PathRow(title: "Harness 数据目录", path: $settings.harnessPath, defaultPath: AppSettings.home + "/.dsh")
                Text(Zstd.binary == nil ? "可读取明文 JSONL。要读取压缩会话，请先安装 zstd（brew install zstd）。"
                                        : "支持明文及压缩 JSONL，可选择 Harness 根目录或 sessions 目录。默认路径会跟随 DSH_HOME。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("DeepSeek") {
                LabeledContent("API Key") {
                    HStack {
                        SecureField(settings.hasDeepSeekKey ? "已保存（输入新 Key 以替换）" : "sk-…", text: $apiKey)
                            .frame(width: 260)
                            .onSubmit { save() }
                        Button("保存") { save() }
                            .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                            .keyboardShortcut(.defaultAction)
                        if settings.hasDeepSeekKey {
                            Button("移除") { savedNote = settings.saveDeepSeekKey("") }
                        }
                    }
                }
                Text(savedNote ?? "只用于查询账户余额（GET https://api.deepseek.com/user/balance），保存在本机钥匙串，不会写入任何文件。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("本地用量无需 API Key。填写后可查看 DeepSeek 官方返回的账户状态及各币种余额。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func save() {
        guard !apiKey.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        savedNote = settings.saveDeepSeekKey(apiKey)
        if settings.hasDeepSeekKey {
            apiKey = ""
            Task { await settings.refreshDeepSeekBalance() }
        }
    }
}

/// Extra folders to scan for Claude Code transcripts (another disk, a synced copy from a second Mac).
struct ExtraPathsRow: View {
    @Binding var paths: [String]

    var body: some View {
        LabeledContent("额外目录") {
            VStack(alignment: .trailing, spacing: 4) {
                ForEach(paths, id: \.self) { path in
                    HStack {
                        Text(path).font(.system(size: 11).monospaced()).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(FileManager.default.fileExists(atPath: path) ? .primary : .secondary)
                        Button("移除") { paths.removeAll { $0 == path } }
                    }
                }
                Button("添加目录…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.showsHiddenFiles = true
                    if panel.runModal() == .OK, let url = panel.url, !paths.contains(url.path) { paths.append(url.path) }
                }
            }
        }
    }
}

struct PathRow: View {
    let title: String
    @Binding var path: String
    let defaultPath: String

    var body: some View {
        LabeledContent(title) {
            HStack {
                Text(path).font(.system(size: 11).monospaced()).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(FileManager.default.fileExists(atPath: path) ? .primary : .secondary)
                Button("选择…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.showsHiddenFiles = true
                    panel.directoryURL = URL(fileURLWithPath: path)
                    if panel.runModal() == .OK, let url = panel.url { path = url.path }
                }
                if path != defaultPath {
                    Button("默认") { path = defaultPath }
                }
            }
        }
    }
}

struct PriceSettings: View {
    @Environment(AppSettings.self) private var settings
    @ViewState private var vendor: Vendor? = nil
    @ViewState private var query = ""
    @ViewState private var confirmReset = false

    @ViewState private var showOnline = true
    @ViewState private var showImpact = false

    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("价格来源", selection: $showOnline) {
                    Text("OpenAI 官方报价").tag(true)
                    Text("本地规则").tag(false)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 250)
                Spacer()
                TextField("搜索模型 ID", text: $query)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 220)
            }
            if showOnline {
                HStack {
                    Button {
                        Task { await settings.refreshOnlinePrices() }
                    } label: {
                        Label(settings.onlinePricesLoading ? "正在查价…" : "在线查价", systemImage: "arrow.clockwise")
                    }.disabled(settings.onlinePricesLoading)
                    Toggle("每日自动检查", isOn: $settings.autoUpdatePrices)
                        .toggleStyle(.switch).controlSize(.small)
                        .onChange(of: settings.autoUpdatePrices) { _, enabled in
                            if enabled { Task { await settings.refreshOnlinePricesIfStale() } }
                        }
                    Spacer()
                    Button("调价影响…") { showImpact = true }
                    Link("官方价格表 ↗", destination: OnlinePricing.sourceURL.deletingPathExtension())
                }
                if let error = settings.onlinePricesError {
                    Text(error).font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let updated = settings.onlinePricesUpdatedAt {
                    Text("上次成功更新 " + updated.formatted(date: .abbreviated, time: .shortened)
                         + " · " + String(settings.onlinePrices.count) + " 个型号")
                        .font(.caption).foregroundStyle(.secondary)
                }
                OnlinePriceList(query: query)
                Text("美元 / 百万 Token。破折号表示官方未列价。更新后按当前标准 API 价格重算，本地自定义规则优先。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                HStack {
                    Picker("厂商", selection: $vendor) {
                        Text("全部").tag(Vendor?.none)
                        ForEach(Vendor.allCases) { Text($0.label).tag(Vendor?.some($0)) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 320)
                    Spacer()
                    Menu {
                        ForEach(Vendor.allCases) { v in Button("新增 " + v.label + " 规则") { add(v) } }
                    } label: { Label("新增", systemImage: "plus") }.fixedSize()
                    Button("恢复默认") { confirmReset = true }.disabled(!settings.hasCustomRules)
                }
                HStack(spacing: 0) {
                    header("模型 ID", width: nil)
                    header("货币", width: 64)
                    header("输入", width: 64)
                    header("缓存读", width: 64)
                    header("输出", width: 64)
                    header("", width: 26)
                }.padding(.horizontal, 10)
                List {
                    ForEach($settings.rules) { $rule in
                        if visible(rule) {
                            PriceRuleRow(rule: $rule) { settings.rules.removeAll { $0.id == rule.id } }
                        }
                    }
                }.listStyle(.inset).scrollContentBackground(.hidden)
                Text("单价按每百万 Token 计算。OpenAI 长上下文门槛和价格按型号区分。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(16)
        .confirmationDialog("恢复默认价格表？", isPresented: $confirmReset) {
            Button("恢复默认", role: .destructive) { settings.resetRules() }
        } message: {
            Text("你修改或新增的本地价格规则都会被替换。")
        }
        .sheet(isPresented: $showImpact) { OfficialImpactSheet() }
    }

    private func header(_ s: String, width: CGFloat?) -> some View {
        Text(s).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
            .frame(width: width, alignment: width == nil ? .leading : .trailing)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }

    private func visible(_ r: PriceRule) -> Bool {
        (vendor == nil || r.vendor == vendor) && (query.isEmpty || r.pattern.localizedCaseInsensitiveContains(query))
    }

    private func add(_ v: Vendor) {
        settings.rules.insert(PriceRule(pattern: "new-model", vendor: v, currency: v == .deepseek ? .cny : .usd,
                                        input: 0, output: 0, cacheRead: 0, note: "自定义"), at: 0)
        vendor = v
        query = ""
    }
}

private struct OnlinePriceList: View {
    @Environment(AppSettings.self) private var settings
    let query: String
    @ViewState private var writeDetails: UUID?

    var body: some View {
        let book = settings.priceBook
        let rows = settings.onlinePrices.filter { query.isEmpty || $0.pattern.localizedCaseInsensitiveContains(query) }
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("模型").frame(maxWidth: .infinity, alignment: .leading)
                ForEach(["输入", "缓存读", "输出"], id: \.self) { Text($0).frame(width: 64, alignment: .trailing) }
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 10)
            if rows.isEmpty {
                ContentUnavailableView {
                    Label(settings.onlinePrices.isEmpty ? "尚未获取官方报价" : "没有匹配的模型", systemImage: "tag")
                } description: {
                    Text(settings.onlinePrices.isEmpty ? "点击「在线查价」获取价格，成功后可离线查看。" : "试试完整的模型 ID 或更短的关键词。")
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(rows) { rule in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(rule.pattern).font(.mono(11.5, weight: .medium)).textSelection(.enabled)
                            if rule.cacheWrite != nil || rule.cacheWrite12h != nil || rule.longCacheWrite != nil || rule.longCacheWrite12h != nil {
                                Button {
                                    writeDetails = rule.id
                                } label: {
                                    Image(systemName: "info.circle")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("查看 " + rule.pattern + " 的缓存写入价")
                                .help("查看缓存写入价")
                                .popover(isPresented: Binding(get: { writeDetails == rule.id }, set: { if !$0 { writeDetails = nil } })) {
                                    writePrices(rule)
                                }
                            }
                            if !book.onlinePriceIsEffective(for: rule.pattern) {
                                Text(book.rule(for: rule.pattern) == nil ? "未启用" : "本地规则优先")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            rate(rule.input)
                            rate(rule.cacheReadUnavailable == true ? nil : rule.cacheRead)
                            rate(rule.output)
                        }
                        if let threshold = rule.longThreshold, let input = rule.longInput,
                           let read = rule.longCacheRead, let output = rule.longOutput {
                            Text("超过 " + threshold.formatted() + " 输入 Token").font(.caption).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .overlay(alignment: .trailing) {
                                    HStack {
                                        rate(input)
                                        rate(rule.longCacheReadUnavailable == true ? nil : read)
                                        rate(output)
                                    }.foregroundStyle(.secondary)
                                }
                        }
                    }.padding(.vertical, 2)
                    .accessibilityElement(children: .contain)
                }.listStyle(.inset).scrollContentBackground(.hidden)
            }
        }
    }

    private func rate(_ value: Double?) -> some View {
        RollingNumber(value?.formatted(.number.precision(.fractionLength(0...8))) ?? "—", value: value)
            .font(.mono(11)).monospacedDigit().frame(width: 64, alignment: .trailing)
    }

    private func writePrices(_ rule: PriceRule) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(rule.pattern).font(.headline)
            Text("缓存写入 · 美元 / 百万 Token").font(.caption).foregroundStyle(.secondary)
            Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 5) {
                GridRow { Text(""); Text("30 分钟"); Text("12 小时") }.font(.caption)
                GridRow { Text("标准"); rate(rule.cacheWrite); rate(rule.cacheWrite12h) }
                if rule.longThreshold != nil {
                    GridRow { Text("长上下文"); rate(rule.longCacheWrite); rate(rule.longCacheWrite12h) }
                }
            }
            Text("时长未知且两档价格齐全时，请求详情显示金额范围。").font(.caption).foregroundStyle(.secondary)
        }.padding(14)
    }
}

struct PriceRuleRow: View {
    @Binding var rule: PriceRule
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Swatch(color: rule.vendor.color, size: 7)
                    TextField("模型 ID", text: $rule.pattern)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12).monospaced())
                }
                if !details.isEmpty {
                    Text(details).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Picker("", selection: $rule.currency) {
                ForEach(Currency.allCases) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden()
            .frame(width: 64)
            priceField($rule.input)
            priceField($rule.cacheRead)
            priceField($rule.output)
            Button(role: .destructive, action: onDelete) { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
                .frame(width: 26)
        }
    }

    private var details: String {
        var parts: [String] = []
        if rule.match == .contains { parts.append("包含匹配") }
        if let t = rule.longThreshold, let li = rule.longInput, let lo = rule.longOutput {
            parts.append(">\(t / 1000)K：\(li.formatted()) / \(lo.formatted())")
        }
        if let f = rule.offPeakFactor { parts.append("闲时 \(Int(f * 100))%") }
        if !rule.note.isEmpty { parts.append(rule.note) }
        return parts.joined(separator: " · ")
    }

    private func priceField(_ value: Binding<Double>) -> some View {
        TextField("", value: value, format: .number.precision(.fractionLength(0...4)))
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .font(.system(size: 11.5).monospacedDigit())
            .frame(width: 60)
            .padding(.leading, 4)
    }
}

struct AppearanceSettings: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {

            Section("主题") {
                Picker("外观", selection: $settings.theme) {
                    ForEach(ThemeMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section("字体与面板") {
                Toggle("使用代码字体（SF Mono）", isOn: $settings.codeFont)
                Picker("面板材质", selection: $settings.glassPanels) {
                    Text("轻量半透明（省电）").tag(false)
                    Text("Liquid Glass").tag(true)
                }
                Toggle("背景网格", isOn: $settings.gridBackdrop)
                Text("Liquid Glass 面板每块都要实时模糊背后内容，滚动和缩放窗口时 GPU 占用更高。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("玻璃与透明") {
                LabeledContent("窗口通透度") {
                    HStack {
                        Slider(value: Binding(get: { 0.6 - settings.tint }, set: { settings.tint = 0.6 - $0 }), in: 0...0.6)
                            .frame(width: 220)
                        RollingNumber(Fmt.percent(1 - settings.tint / 0.6, digits: 0), value: 1 - settings.tint / 0.6).monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                Toggle("背景光晕", isOn: $settings.aurora)
                Text("窗口背景会模糊显示桌面；通透度越高，背后的内容越明显。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
