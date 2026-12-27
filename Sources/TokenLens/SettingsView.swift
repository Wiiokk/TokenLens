import SwiftUI

/// Settings tabs, so other pages can open settings on the right one.
enum SettingsTab: String { case general, sources, prices, appearance, hud, companion, guide }

struct SettingsView: View {
    @Environment(\.companion) private var companion
    @AppStorage("settingsTab", store: AppPreferences.defaults) private var tab: SettingsTab = .general

    var body: some View {
        TabView(selection: $tab) {
            Tab(tr("通用"), systemImage: "gearshape", value: .general) { GeneralSettings() }
            Tab(tr("数据源"), systemImage: "externaldrive.connected.to.line.below", value: .sources) { SourceSettings() }
            Tab(tr("价格"), systemImage: "tag", value: .prices) { PriceSettings() }
            Tab(tr("外观"), systemImage: "paintpalette", value: .appearance) { AppearanceSettings() }
            Tab(tr("桌面浮条"), systemImage: "macwindow", value: .hud) { HUDCustomization() }
            Tab(tr("小绫"), systemImage: "pawprint", value: .companion) {
                if let companion {
                    PetOptionsPage(m: companion.m, p: companion.m.prefs)
                } else {
                    ContentUnavailableView(tr("桌宠未开启"), systemImage: "pawprint")
                }
            }
            Tab(tr("使用说明"), systemImage: "book", value: .guide) { UsageGuide() }
        }
        .buttonStyle(LensActionStyle())
        .scrollContentBackground(.hidden)
        .background(WindowBackdrop())
        .containerBackground(.clear, for: .window)
        .frame(width: 720, height: 520)
    }
}

struct OpenPriceSettingsButton: View {
    var model: String? = nil
    @Environment(AppSettings.self) private var settings
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button {
            settings.requestedPriceModel = model
            AppPreferences.defaults.set(SettingsTab.prices.rawValue, forKey: "settingsTab")
            openSettings()
        } label: { Label(model == nil ? tr("查价与规则…") : tr("查价"), systemImage: "tag") }
        .controlSize(.small)
    }
}

struct GeneralSettings: View {
    @AppStorage(AppLanguage.preference, store: AppPreferences.defaults) private var language = AppLanguage.system.rawValue
    @Environment(UsageStore.self) private var store
    @ViewState private var editingFee = false
    @ViewState private var logError: String?
    @Environment(AppSettings.self) private var settings
    @ViewState private var updating = false

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section(tr("语言")) {
                Picker(tr("界面语言"), selection: $language) {
                    ForEach(AppLanguage.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
                }
                if AppLanguage.resolve(language, preferred: Locale.preferredLanguages) != AppLanguage.current {
                    Label(tr("下次启动时生效"), systemImage: "arrow.clockwise").foregroundStyle(.secondary)
                }
            }
            Section(tr("首页")) {
                Picker(tr("主要显示"), selection: $settings.homeProvider) {
                    ForEach(HomeProvider.allCases) { Text($0.label).tag($0) }
                }
                Picker(tr("额度趋势"), selection: $settings.quotaPaceWindow) {
                    Text(tr("自动 · 短期与长期每分钟切换")).tag(QuotaPaceWindow.automatic)
                    Text(tr("短时 · 近 2 分钟")).tag(QuotaPaceWindow.short)
                    Text(tr("长时 · Codex 每周近 30 分钟")).tag(QuotaPaceWindow.long)
                }
            }
            Section(tr("Claude 套餐")) {
                Picker(tr("套餐"), selection: $settings.planOverride) {
                    ForEach(ClaudePlan.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent(tr("月费（USD）")) {
                    let custom = Binding<Bool>(get: { editingFee || settings.planPriceUSD > 0 }, set: { flag in
                        editingFee = flag
                        if !flag { settings.planPriceUSD = 0 }
                    })
                    HStack(spacing: 8) {
                        if custom.wrappedValue {
                            TextField(tr("输入月费"), value: $settings.planPriceUSD, format: .number.precision(.fractionLength(0...2)))
                                .labelsHidden().frame(width: 96).multilineTextAlignment(.trailing)
                        } else {
                            let list = (settings.planOverride == .auto ? store.plan.plan : settings.planOverride).monthlyUSD
                            Text(list > 0 ? Fmt.money(list, currency: .usd) : tr("价格未知")).foregroundStyle(.secondary).fixedSize()
                        }
                        GlassSegments(tr("月费来源"), selection: custom, values: [false, true]) { $0 ? tr("自定义") : tr("自动") }.fixedSize()
                    }
                }
                ClaudeConnectionRow()
                Picker(tr("账单日"), selection: $settings.planBillingDay) {
                    Text(autoBillingLabel).tag(0)
                    ForEach(1...31, id: \.self) { Text(tr("每月 \($0) 日")).tag($0) }
                }
            }
            ChatArchiveSettings()
            Section(tr("货币与汇率")) {
                Picker(tr("显示货币"), selection: $settings.currency) {
                    ForEach(Currency.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent(tr("美元兑人民币")) {
                    HStack {
                        TextField(tr("汇率"), value: $settings.usdToCny, format: .number.precision(.fractionLength(2...4)))
                            .frame(width: 90)
                            .multilineTextAlignment(.trailing)
                        Button {
                            Task { updating = true; await settings.refreshRate(); updating = false }
                        } label: {
                            if updating { ProgressView().controlSize(.small) } else { Text(tr("立即更新")) }
                        }
                    }
                }
                Toggle(tr("每天自动更新汇率"), isOn: $settings.autoUpdateRate)
                Text(rateCaption).font(.caption).foregroundStyle(.secondary)
            }
            Section(tr("显示")) {
                Picker(tr("数字单位"), selection: $settings.units) {
                    ForEach(UnitStyle.allCases) { Text($0.label).tag($0) }
                }
                Picker(tr("菜单栏显示"), selection: $settings.menuBarMode) {
                    ForEach(MenuBarMode.allCases) { Text($0.label).tag($0) }
                }
            }
            Section(tr("刷新与启动")) {
                Toggle(tr("自动核对 Codex 额度和重置卡"), isOn: $settings.autoRefreshCodexQuota)
                    .help(tr("优先读取新写入的会话额度，必要时通过已登录的 Codex 核对。"))
                ConsentNotificationSetting()
                Picker(tr("自动刷新"), selection: $settings.refreshSeconds) {
                    Text(tr("每 30 秒")).tag(30)
                    Text(tr("每分钟")).tag(60)
                    Text(tr("每 5 分钟")).tag(300)
                    Text(tr("每 15 分钟")).tag(900)
                    Text(tr("仅手动")).tag(0)
                }
                Toggle(tr("登录时自动打开"), isOn: Binding(get: { settings.launchAtLogin }, set: { settings.launchAtLogin = $0 }))
                if let err = settings.loginError {
                    Text(err).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(tr("关于")) {
                if let diagnostics = store.diagnostics {
                    LabeledContent(tr("本机诊断")) {
                        Button(tr("打开诊断日志")) {
                            Task {
                                do {
                                    let url = try await diagnostics.fileForViewing()
                                    logError = NSWorkspace.shared.open(url) ? nil : tr("未能打开日志，可在访达的「资源库/Logs/Token Lens」中查看。")
                                } catch { logError = tr("无法读取诊断日志，请检查资源库的写入权限。") }
                            }
                        }
                    }
                    if let logError { Text(logError).font(.caption).foregroundStyle(.secondary) }
                }
                LabeledContent(tr("版本")) {
                    Text(Self.version).monospacedDigit().foregroundStyle(.secondary)
                    Button(tr("检查更新…")) { SoftwareUpdatePanel.show() }
                }
                LabeledContent(tr("数据")) {
                    Text(tr("用量记录保存在本机，检查更新不会上传账本。")).foregroundStyle(.secondary)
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
        guard let start = ClaudePlan.subscriptionStart() else { return tr("自动（未检测到，按每月 1 日）") }
        return tr("自动（每月 \(Calendar.current.component(.day, from: start)) 日，订阅于 \(start.formatted(date: .numeric, time: .omitted))）")
    }

    private var rateCaption: String {
        let source = tr("汇率来自 open.er-api.com（ExchangeRate-API）")
        guard let t = settings.rateUpdatedAt else { return source + tr("；当前为内置默认值。") }
        return source + tr("；上次更新 ") + t.formatted(date: .abbreviated, time: .shortened) + "。"
    }
}

/// Status of the claude.ai connection, with connect and disconnect.
struct ClaudeConnectionRow: View {
    @Environment(UsageStore.self) private var store
    @ViewState private var connecting = false

    var body: some View {
        LabeledContent(tr("claude.ai 官方用量")) {
            HStack(spacing: 8) {
                Text(statusText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if store.account.isConnected {
                    Button(tr("断开")) { Task { await store.account.disconnect() } }
                } else {
                    Button(tr("连接…")) { connecting = true }
                }
            }
        }
        .lensSheet(isPresented: $connecting) { ConnectClaudeSheet().environment(store) }
    }

    private var statusText: String {
        switch store.account.status {
        case .disconnected: tr("未连接")
        case .checking: tr("正在读取…")
        case .connected: tr("已连接")
        case .needsLogin: tr("登录已过期")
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
                Toggle(tr("读取 Claude Code 记录"), isOn: $settings.claudeEnabled)
                PathRow(title: tr("projects 目录"), path: $settings.claudePath,
                        defaultPath: AppSettings.home + "/.claude/projects")
                ExtraPathsRow(paths: $settings.claudeExtraPaths)
            }
            Section(tr("Claude 对话（网页和 App）")) {
                Toggle(tr("统计 claude.ai 与 App 里的对话"), isOn: $settings.chatEnabled)
                Text(tr("将下载对话在本机估算用量，仅保存标题、标识、时间、模型和用量。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Codex（ChatGPT）") {
                Toggle(tr("读取 Codex 记录"), isOn: $settings.codexEnabled)
                PathRow(title: tr(".codex 目录"), path: $settings.codexPath, defaultPath: AppSettings.home + "/.codex")
                Toggle(tr("读取压缩会话（.zst / .zstd）"), isOn: $settings.codexArchived)
                if settings.codexArchived && Zstd.binary == nil {
                    Text(tr("读取压缩会话需要 zstd（brew install zstd）")).font(.caption).foregroundStyle(.secondary)
                }
            }
            ExtraQuotaSettings()
            Section("Google Antigravity") {
                Toggle(tr("读取 Antigravity 记录"), isOn: $settings.antigravityEnabled)
                PathRow(title: tr("数据目录"), path: $settings.antigravityPath, defaultPath: AppSettings.home + "/.gemini")
            }
            Section("DeepSeek Harness") {
                Toggle(tr("读取 DeepSeek Harness 记录"), isOn: $settings.harnessEnabled)
                PathRow(title: tr("Harness 数据目录"), path: $settings.harnessPath, defaultPath: AppSettings.home + "/.dsh")
                if Zstd.binary == nil && settings.harnessEnabled {
                    Text(tr("读取压缩会话需要 zstd（brew install zstd）")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("DeepSeek") {
                LabeledContent(tr("余额查询 API Key")) {
                    HStack {
                        SecureField(settings.hasDeepSeekKey ? tr("已保存（输入新 Key 以替换）") : "sk-…", text: $apiKey)
                            .frame(width: 260)
                            .onSubmit { save() }
                        Button(tr("保存")) { save() }
                            .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                            .keyboardShortcut(.defaultAction)
                        if settings.hasDeepSeekKey {
                            Button(tr("移除")) { savedNote = settings.saveDeepSeekKey("") }
                        }
                    }
                }
                if let savedNote { Text(savedNote).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
    }

    private func save() {
        guard !apiKey.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        savedNote = settings.saveDeepSeekKey(apiKey)
        if settings.hasDeepSeekKey {
            apiKey = ""
            Task { await settings.refreshDeepSeekBalance(manual: true) }
        }
    }
}

/// Extra folders to scan for Claude Code transcripts (another disk, a synced copy from a second Mac).
struct ExtraPathsRow: View {
    @Binding var paths: [String]

    var body: some View {
        LabeledContent(tr("额外目录")) {
            VStack(alignment: .trailing, spacing: 4) {
                ForEach(paths, id: \.self) { path in
                    HStack {
                        Text(path).font(.system(size: 11).monospaced()).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(FileManager.default.fileExists(atPath: path) ? .primary : .secondary)
                        Button(tr("移除")) { paths.removeAll { $0 == path } }
                    }
                }
                Button(tr("添加目录…")) {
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
                Button(tr("选择…")) {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.showsHiddenFiles = true
                    panel.directoryURL = URL(fileURLWithPath: path)
                    if panel.runModal() == .OK, let url = panel.url { path = url.path }
                }
                if path != defaultPath {
                    Button(tr("默认")) { path = defaultPath }
                }
            }
        }
    }
}

/// Align each price with its heading in both lists. Language is fixed for this launch.
@MainActor private enum PriceColumns {
    static let cacheRead: CGFloat = {
        guard AppLanguage.current != .chinese else { return 64 }
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        let width = (tr("缓存读") as NSString).size(withAttributes: [.font: font]).width
        return min(136, max(64, ceil(width) + 8))
    }()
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
                GlassSegments(tr("价格来源"), selection: $showOnline, values: [true, false]) { $0 ? tr("OpenAI 官方报价") : tr("本地规则") }
                    .frame(width: AppLanguage.current == .chinese ? 250 : nil)
                    .fixedSize()
                Spacer()
                TextField(tr("搜索模型 ID"), text: $query)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 220)
            }
            if showOnline {
                actionRow(onlineChecks, onlineLinks)
                    .onChange(of: settings.autoUpdatePrices) { _, enabled in
                        if enabled { Task { await settings.refreshOnlinePricesIfStale() } }
                    }
                if let error = settings.onlinePricesError {
                    Text(error).font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let updated = settings.onlinePricesUpdatedAt {
                    HStack(spacing: 5) {
                        Image(systemName: settings.onlinePricesError == nil ? "checkmark.seal" : "clock.arrow.circlepath")
                        Text("Standard")
                        Text("· " + String(settings.onlinePrices.count) + tr(" 个型号"))
                        Spacer(minLength: 6)
                        Text(tr("上次成功更新 ") + updated.formatted(date: .abbreviated, time: .shortened))
                    }.font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                OnlinePriceList(query: query)
            } else {
                actionRow(vendorFilter, ruleActions)
                HStack(spacing: 0) {
                    header(tr("模型 ID · 每百万 Token"), width: nil)
                    header(tr("货币"), width: 64)
                    header(tr("输入"), width: 64)
                    header(tr("缓存读"), width: PriceColumns.cacheRead)
                    header(tr("输出"), width: 64)
                    header("", width: 26)
                }.padding(.horizontal, 10)
                List {
                    ForEach($settings.rules) { $rule in
                        if visible(rule) {
                            PriceRuleRow(rule: $rule) { settings.rules.removeAll { $0.id == rule.id } }
                        }
                    }
                }.listStyle(.inset).scrollContentBackground(.hidden)
            }
        }.padding(16)
        .interactionMotion(value: showOnline)
        .confirmationDialog(tr("恢复默认价格表？"), isPresented: $confirmReset) {
            Button(tr("恢复默认"), role: .destructive) { settings.resetRules() }
        } message: {
            Text(tr("你修改或新增的本地价格规则都会被替换。"))
        }
        .lensSheet(isPresented: $showImpact) { OfficialImpactSheet() }
        .onChange(of: settings.requestedPriceModel, initial: true) { _, model in
            guard let model else { return }
            query = settings.displayBook.rule(for: model)?.key ?? model
            vendor = nil
            showOnline = settings.displayBook.onlinePriceIsEffective(for: model)
            settings.requestedPriceModel = nil
        }
    }

    private func actionRow(_ leading: some View, _ trailing: some View) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                leading.fixedSize()
                Spacer()
                trailing.fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                leading.fixedSize()
                trailing
            }
        }
    }

    private var onlineChecks: some View {
        @Bindable var settings = settings
        return HStack {
            Button {
                Task { await settings.refreshOnlinePrices() }
            } label: {
                Label(settings.onlinePricesLoading ? tr("正在查价…") : tr("在线查价"), systemImage: "arrow.clockwise")
            }.disabled(settings.onlinePricesLoading)
            Toggle(tr("自动查价"), isOn: $settings.autoUpdatePrices)
                .help(tr("每天检查一次，遇到新模型时提前检查。仅下载公开价表。"))
                .toggleStyle(.switch).controlSize(.small)
        }
    }

    private var onlineLinks: some View {
        HStack {
            Button(tr("调价影响…")) { showImpact = true }
            Link(tr("官方价格表 ↗"), destination: OnlinePricing.sourceURL.deletingPathExtension())
        }
    }

    private var vendorFilter: some View {
        GlassSegments(tr("厂商"), selection: $vendor, values: [nil] + Vendor.allCases.map(Optional.some)) { $0?.label ?? tr("全部") }
    }

    private var ruleActions: some View {
        HStack {
            Menu {
                ForEach(Vendor.allCases) { v in
                    Button(AppLanguage.current == .chinese ? tr("新增 ") + v.label + tr(" 规则") : v.label) { add(v) }
                }
            } label: { Label(tr("新增"), systemImage: "plus") }
            Button(tr("恢复默认")) { confirmReset = true }.disabled(!settings.hasCustomRules)
        }
    }

    private func header(_ s: String, width: CGFloat?) -> some View {
        Text(s).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
            .multilineTextAlignment(width == nil ? .leading : .trailing)
            .help(s)
            .frame(width: width, alignment: width == nil ? .leading : .trailing)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }

    private func visible(_ r: PriceRule) -> Bool {
        (vendor == nil || r.vendor == vendor) && (query.isEmpty || r.pattern.localizedCaseInsensitiveContains(query))
    }

    private func add(_ v: Vendor) {
        settings.rules.insert(PriceRule(pattern: "new-model", vendor: v, currency: v == .deepseek ? .cny : .usd,
                                        input: 0, output: 0, cacheRead: 0, note: tr("自定义")), at: 0)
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
                Text(tr("模型 · USD / 百万 Token")).frame(maxWidth: .infinity, alignment: .leading)
                Text(tr("输入")).frame(width: 64, alignment: .trailing)
                Text(tr("缓存读")).frame(width: PriceColumns.cacheRead, alignment: .trailing)
                Text(tr("输出")).frame(width: 64, alignment: .trailing)
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 10)
            if rows.isEmpty {
                ContentUnavailableView {
                    Label(settings.onlinePrices.isEmpty ? tr("尚未获取官方报价") : tr("没有匹配的模型"), systemImage: "tag")
                } description: {
                    Text(settings.onlinePrices.isEmpty ? tr("点击「在线查价」获取价格，成功后可离线查看。") : tr("试试完整的模型 ID 或更短的关键词。"))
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
                                .accessibilityLabel(tr("查看 ") + rule.pattern + tr(" 的缓存写入价"))
                                .help(tr("查看缓存写入价"))
                                .popover(isPresented: Binding(get: { writeDetails == rule.id }, set: { if !$0 { writeDetails = nil } })) {
                                    writePrices(rule)
                                }
                            }
                            if let factor = rule.publishedFastFactor {
                                Text("Fast ×" + factor.formatted(.number.precision(.fractionLength(0...3))))
                                    .font(.mono(10)).foregroundStyle(.secondary)
                            }
                            if !book.onlinePriceIsEffective(for: rule.pattern) {
                                Text(book.rule(for: rule.pattern) == nil ? tr("未启用") : tr("本地规则优先"))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            rate(rule.input)
                            rate(rule.cacheReadUnavailable == true ? nil : rule.cacheRead, width: PriceColumns.cacheRead)
                            rate(rule.output)
                        }
                        if let threshold = rule.longThreshold, let input = rule.longInput,
                           let read = rule.longCacheRead, let output = rule.longOutput {
                            HStack {
                                Text(tr("超过 ") + threshold.formatted() + tr(" 输入 Token")).font(.caption)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                rate(input)
                                rate(rule.longCacheReadUnavailable == true ? nil : read, width: PriceColumns.cacheRead)
                                rate(output)
                            }.foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 2)
                    .accessibilityElement(children: .contain)
                }.listStyle(.inset).scrollContentBackground(.hidden)
            }
        }
    }

    private func rate(_ value: Double?, width: CGFloat = 64) -> some View {
        RollingNumber(value?.formatted(.number.precision(.fractionLength(0...8))) ?? "—", value: value)
            .font(.mono(11)).monospacedDigit().frame(width: width, alignment: .trailing)
    }

    private func writePrices(_ rule: PriceRule) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(rule.pattern).font(.headline)
            Text(tr("缓存写入 · 美元 / 百万 Token")).font(.caption).foregroundStyle(.secondary)
            Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 5) {
                GridRow { Text(""); Text(tr("30 分钟")); Text(tr("12 小时")) }.font(.caption)
                GridRow { Text(tr("标准")); rate(rule.cacheWrite); rate(rule.cacheWrite12h) }
                if rule.longThreshold != nil {
                    GridRow { Text(tr("长上下文")); rate(rule.longCacheWrite); rate(rule.longCacheWrite12h) }
                }
            }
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
                    TextField(tr("模型 ID"), text: $rule.pattern)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12).monospaced())
                }
                if !details.isEmpty {
                    Text(details).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Picker("", selection: $rule.currency) {
                ForEach(Currency.allCases) { Text(localizedLabel($0.rawValue)).tag($0) }
            }
            .labelsHidden()
            .frame(width: 64)
            priceField($rule.input)
            priceField($rule.cacheRead, width: PriceColumns.cacheRead)
            priceField($rule.output)
            Button(role: .destructive, action: onDelete) { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
                .frame(width: 26)
        }
    }

    private var details: String {
        var parts: [String] = []
        if rule.match == .contains { parts.append(tr("包含匹配")) }
        if let t = rule.longThreshold, let li = rule.longInput, let lo = rule.longOutput {
            parts.append(">\(t / 1000)K：\(li.formatted()) / \(lo.formatted())")
        }
        if let f = rule.offPeakFactor { parts.append(tr("闲时 \(Int(f * 100))%")) }
        if !rule.note.isEmpty { parts.append(localizedLabel(rule.note)) }
        return parts.joined(separator: " · ")
    }

    private func priceField(_ value: Binding<Double>, width: CGFloat = 64) -> some View {
        TextField("", value: value, format: .number.precision(.fractionLength(0...4)))
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .font(.system(size: 11.5).monospacedDigit())
            .frame(width: width - 4)
            .padding(.leading, 4)
    }
}

struct AppearanceSettings: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {

            Section(tr("主题")) {
                LabeledContent(tr("外观")) {
                    GlassSegments(tr("外观"), selection: $settings.theme, values: ThemeMode.allCases, label: \.label)
                        .fixedSize()
                }
            }
            Section(tr("字体与面板")) {
                Toggle(tr("使用代码字体（SF Mono）"), isOn: $settings.codeFont)
                Picker(tr("界面材质"), selection: $settings.glassPanels) {
                    Text(tr("轻量半透明（省电）")).tag(false)
                    Text("Liquid Glass").tag(true)
                }
                Toggle(tr("背景网格"), isOn: $settings.gridBackdrop)
            }
            Section(tr("玻璃与透明")) {
                LabeledContent(tr("窗口通透度")) {
                    HStack {
                        Slider(value: Binding(get: { 0.6 - settings.tint }, set: { settings.tint = 0.6 - $0 }), in: 0...0.6)
                            .frame(width: 220)
                            .accessibilityLabel(tr("窗口通透度"))
                            .accessibilityValue(Fmt.percent(1 - settings.tint / 0.6, digits: 0))
                        RollingNumber(Fmt.percent(1 - settings.tint / 0.6, digits: 0), value: 1 - settings.tint / 0.6).monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                Toggle(tr("背景光晕"), isOn: $settings.aurora)
            }
        }
        .formStyle(.grouped)
    }
}
