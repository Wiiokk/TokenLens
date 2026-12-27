import SwiftUI

/// Visual preferences never change which ledgers are indexed. Saved IDs are
/// checked against the current list so a retired provider cannot empty the HUD.
struct HUDOptions: Codable, Equatable, Sendable {
    static let defaultsKey = "hud.appearance.v1"

    enum Meter: String, Codable, CaseIterable {
        case rings, segments, bars, numbers, logos
        var label: String {
            switch self {
            case .rings: tr("同心环")
            case .segments: tr("分段环")
            case .bars: tr("条形")
            case .numbers: tr("数字")
            case .logos: tr("仅图标")
            }
        }
    }
    enum Rest: String, Codable, CaseIterable {
        case dock, logos, bar, hidden
        var label: String {
            switch self {
            case .dock: tr("保持显示")
            case .logos: tr("仅图标")
            case .bar: tr("细条")
            case .hidden: tr("隐藏")
            }
        }
    }
    enum Filter: String, Codable, CaseIterable {
        case all, active, waiting
        var label: String {
            switch self {
            case .all: tr("全部")
            case .active: tr("活跃")
            case .waiting: tr("等你确认")
            }
        }
    }

    var order = HomeProvider.allCases.map(\.rawValue)
    var hidden = Set<String>()
    var muted = Set<String>()
    var meter = Meter.segments
    var rest = Rest.dock
    var filter = Filter.all
    var numbers = true
    var used = false
    var shortest = false
    var clock = false
    var motion = true
    private var landingEnabled: Bool?
    var elasticLanding: Bool {
        get { landingEnabled ?? true }
        set { landingEnabled = newValue }
    }
    var resetCountdown = true
    var compact = false
    var requireOption = false
    var hideNames = false
    var slots = 6
    var size = 22
    var spacing = 4
    var panelWidth = 540
    var enterMS = 400
    var leaveMS = 200
    var fadeSeconds = 20

    // Optional storage keeps every existing v1 preference readable, including
    // a deliberately manual timer and per-provider visibility / mute choices.
    struct Interaction: Codable, Equatable, Sendable {
        var keepQuestions = true
        var keepFailures = false
        var manual = false
        var customTime = false
        var attachDrop = true
        var recoil = true
        var cadence = 1
        var firstPage = "glance"
        var prepareOnHover = true
        var sidebarImport = true
    }
    private var behavior: Interaction?
    var interaction: Interaction {
        get { behavior ?? Interaction() }
        set { behavior = newValue }
    }
    var automaticDismissal: Bool {
        get { fadeSeconds > 0 && !interaction.manual }
        set {
            interaction.manual = !newValue
            if newValue && fadeSeconds <= 0 { fadeSeconds = 20 }
        }
    }
    func seconds(for kind: HUDNotice.Kind?) -> Int {
        guard automaticDismissal, let kind else { return 0 }
        if kind == .waiting && interaction.keepQuestions { return 0 }
        if kind == .issue && interaction.keepFailures { return 0 }
        return min(600, max(1, fadeSeconds))
    }
    var firstSection: HUDSection {
        let choice = HUDSection(rawValue: interaction.firstPage) ?? .glance
        return HUDSection.sections(options: self).contains(choice) ? choice : .glance
    }

    var warnBelow = 0
    var pinnedSource = ""
    // Optional for existing v1 preferences, without discarding hidden or muted providers.
    private var appearance: HUDChrome?
    var chrome: HUDChrome {
        get { appearance ?? HUDChrome() }
        set { appearance = newValue }
    }

    var ordered: [HomeProvider] {
        var result: [HomeProvider] = []
        for name in order {
            if let provider = HomeProvider(rawValue: name), !result.contains(provider) { result.append(provider) }
        }
        return result + HomeProvider.allCases.filter { !result.contains($0) }
    }
    var providers: [HomeProvider] {
        let list = ordered.filter { !hidden.contains($0.rawValue) }
        return list.isEmpty ? ordered : list
    }
    var preferred: HomeProvider? { providers.first { $0.rawValue == pinnedSource } }
    func accepts(_ source: HomeProvider) -> Bool {
        providers.contains(source) && !muted.contains(source.rawValue)
    }
    mutating func move(_ provider: HomeProvider, by step: Int) {
        var list = ordered
        guard let a = list.firstIndex(of: provider), list.indices.contains(a + step) else { return }
        list.swapAt(a, a + step)
        order = list.map(\.rawValue)
    }
    mutating func show(_ provider: HomeProvider, _ visible: Bool) {
        if visible { hidden.remove(provider.rawValue) }
        else if providers.count > 1 {
            hidden.insert(provider.rawValue)
            if provider.rawValue == pinnedSource { pinnedSource = "" }
        }
    }

    static func decode(_ data: Data?) -> Self {
        guard let data, var value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        value.size = min(36, max(16, value.size))
        value.spacing = min(14, max(2, value.spacing))
        value.panelWidth = min(760, max(460, value.panelWidth))
        value.slots = min(20, max(1, value.slots))
        value.enterMS = min(1500, max(0, value.enterMS))
        value.leaveMS = min(1500, max(0, value.leaveMS))
        value.fadeSeconds = min(600, max(0, value.fadeSeconds))
        if ![1, 2, 5].contains(value.interaction.cadence) { value.interaction.cadence = 1 }
        value.warnBelow = min(50, max(0, value.warnBelow))
        value.hidden = value.hidden.intersection(HomeProvider.allCases.map(\.rawValue))
        if value.hidden.count == HomeProvider.allCases.count { value.hidden = [] }
        if value.preferred == nil { value.pinnedSource = "" }
        if var style = value.appearance {
            style.intensity = min(100, max(0, style.intensity))
            style.seconds = min(60, max(3, style.seconds))
            style.normalizeLights()
            value.chrome = style
        }
        return value
    }

    var writesNumbers: Bool { meter == .numbers || (meter != .logos && numbers) }
    func percent(_ remaining: Double) -> Double { used ? 100 - remaining : remaining }

    /// Both AppKit and SwiftUI use this sizing rule, including the 4 pt hit
    /// area retained when the dock has folded completely into the screen edge.
    func slot(vertical: Bool, folded: Bool) -> CGSize {
        let n = CGFloat(size), bars: CGFloat = meter == .bars ? 22 : 0
        if folded { return CGSize(width: n, height: n) }
        if vertical {
            return CGSize(width: max(n + 10, writesNumbers ? 52 : 0),
                          height: n + 8 + (writesNumbers ? 15 : 0) + (bars > 0 ? 9 : 0))
        }
        return CGSize(width: n + 8 + (writesNumbers ? 36 : 0) + bars, height: n + 6)
    }
    func railSize(vertical: Bool, folded: Bool) -> CGSize {
        if folded && (rest == .bar || rest == .hidden) {
            return vertical ? CGSize(width: 4, height: 64) : CGSize(width: 64, height: 4)
        }
        let item = slot(vertical: vertical, folded: folded)
        let slots = CGFloat(providers.count)
        let gap = (slots - 1) * CGFloat(spacing) + 8
        if vertical {
            return CGSize(width: item.width + 6,
                          height: item.height * slots + gap + (clock && !folded ? 18 + CGFloat(spacing) : 0))
        }
        return CGSize(width: item.width * slots + gap + (clock && !folded ? 60 + CGFloat(spacing) : 0),
                      height: item.height + 6)
    }
    // The travel distance is part of the original camera animation. Keep
    // it independent of the shorter, floating detail used on ordinary screens.
    var notchBodyHeight: CGFloat {
        compact ? 388 : chrome.showUsage && chrome.showSessions ? 628 : 568
    }

    var bodyHeight: CGFloat {
        // Reserve fixed slots for the briefing, not for the number of
        // available readings or visible sessions. Scans never resize it.
        let base: CGFloat = compact ? 406 : 496
        return max(315, base - (chrome.showUsage ? 0 : compact ? 94 : 136)
                          - (chrome.showSessions ? 0 : compact ? 82 : 132))
    }
    var cardHeight: CGFloat { compact ? 80 : 95 }
}

/// Settings is the sole editor for the floating panel.
struct HUDCustomization: View {
    @AppStorage(HUDOptions.defaultsKey, store: AppPreferences.defaults) private var stored = Data()
    @ViewState private var options = HUDOptions.decode(AppPreferences.defaults.data(forKey: HUDOptions.defaultsKey))
    @Environment(UsageStore.self) private var store

    private enum Grouping: CaseIterable {
        case panel, style, glow, alerts, sources
        var label: String {
            switch self {
            case .panel: tr("悬停面板")
            case .style: tr("外观")
            case .glow: tr("光效")
            case .alerts: tr("浮窗提醒")
            case .sources: tr("来源与顺序")
            }
        }
    }
    @ViewState private var grouping = Grouping.panel

    var body: some View {
        VStack(spacing: 0) {
            GlassSegments(tr("桌面浮条"), selection: $grouping, values: Grouping.allCases) { $0.label }
                .fixedSize().padding(.vertical, 9)
            Form {
                switch grouping {
                case .panel:
                    EdgeHUDSettings()
                    panel
                    Section {
                        Button(tr("恢复默认")) {
                            options = HUDOptions()
                            for key in ["hud.displayEmail", "hudWaitBanners", "hudDoneBanners", "hudIssueBanners"] {
                                store.settings.defaults.removeObject(forKey: key)
                            }
                            store.settings.hudEdge = HUDPosition.notch.rawValue
                            store.settings.hudScreen = ""
                        }
                    }
                case .style:
                    HUDChromeEditor(style: $options.chrome)
                    style
                case .glow:
                    HUDGlowEditor(style: $options.chrome, motion: options.motion)
                case .alerts:
                    HUDReminderSettings(options: $options)
                    AgentDecisionSettings()
                case .sources:
                    sources
                }
            }
            .formStyle(.grouped).scrollContentBackground(.hidden).id(grouping)
        }
        .onChange(of: options) { _, new in
            if let data = try? JSONEncoder().encode(new) { stored = data }
        }
        .onChange(of: stored) { _, new in
            let decoded = HUDOptions.decode(new)
            if decoded != options { options = decoded }
        }
    }

    private var sources: some View {
        Section(tr("来源与顺序")) {
            ForEach(options.ordered) { provider in
                let visible = options.providers.contains(provider)
                let muted = options.muted.contains(provider.rawValue)
                HStack(spacing: 10) {
                    if let mark = ProviderMarks.image(for: provider) {
                        Image(nsImage: mark).resizable().frame(width: 20, height: 20).clipShape(Circle())
                    }
                    Text(provider.label).foregroundStyle(visible ? .primary : .secondary)
                    Spacer()
                    Button { options.move(provider, by: -1) } label: { Image(systemName: "arrow.up") }
                        .disabled(options.ordered.first == provider).help(tr("上移"))
                    Button { options.move(provider, by: 1) } label: { Image(systemName: "arrow.down") }
                        .disabled(options.ordered.last == provider).help(tr("下移"))
                    Divider().frame(height: 15)
                    Button {
                        if muted { options.muted.remove(provider.rawValue) }
                        else { options.muted.insert(provider.rawValue) }
                    } label: { Image(systemName: muted ? "bell.slash" : "bell") }
                        .disabled(!visible).help(tr("浮窗提醒"))
                    Toggle(tr("显示"), isOn: Binding(get: { visible }, set: { options.show(provider, $0) }))
                        .toggleStyle(.switch).controlSize(.small).labelsHidden()
                        .disabled(visible && options.providers.count == 1)
                }.buttonStyle(.borderless)
            }
            Picker(tr("默认聚焦"), selection: $options.pinnedSource) {
                Text(tr("上次选择")).tag("")
                ForEach(options.providers) { Text($0.label).tag($0.rawValue) }
            }
        }
    }

    private var style: some View {
        Section(tr("外观")) {
            let now = Date.now
            let signals = store.activeAgents
            HStack(spacing: CGFloat(options.spacing)) {
                Spacer()
                ForEach(options.providers) { provider in
                    let row = HUDItem(provider, store: store, signals: signals, now: now, options: options)
                    HUDMeter(row: row, options: options, vertical: false, folded: false)
                }
                Spacer()
            }.frame(height: 50)
            Picker(tr("额度样式"), selection: $options.meter) {
                ForEach(HUDOptions.Meter.allCases, id: \.self) { Text($0.label).tag($0) }
            }.pickerStyle(.segmented)
            if options.meter != .numbers && options.meter != .logos {
                Toggle(tr("显示百分比"), isOn: $options.numbers)
            }
            if options.meter != .logos {
                Picker(tr("额度"), selection: $options.used) {
                    Text(tr("剩余")).tag(false)
                    Text(tr("已用")).tag(true)
                }
                if options.writesNumbers { Toggle(tr("优先显示短窗口"), isOn: $options.shortest) }
            }
            slider(tr("图标大小"), $options.size, 16...36, unit: "pt")
            slider(tr("图标间距"), $options.spacing, 2...14, unit: "pt")
            Toggle(tr("显示时钟"), isOn: $options.clock)
            Toggle(tr("呼吸与展开动画"), isOn: $options.motion)
            Toggle(tr("增强胶囊面板回弹"), isOn: $options.elasticLanding)
                .disabled(!options.motion)
        }
    }

    private var panel: some View {
        Section(tr("悬停面板")) {
            Picker(tr("展开首页"), selection: Binding(get: { options.firstSection },
                    set: { options.interaction.firstPage = $0.rawValue })) {
                ForEach(HUDSection.sections(options: options)) { section in
                    Label(section.title, systemImage: section.symbol).tag(section)
                }
            }
            if options.chrome.showUsage {
                Picker(tr("速览刷新间隔"), selection: $options.interaction.cadence) {
                    ForEach([1, 2, 5], id: \.self) { n in
                        Text(Duration.seconds(n).formatted(.units(allowed: [.seconds]))).tag(n)
                    }
                }
            }
            Toggle(tr("侧栏显示导入详情"), isOn: $options.interaction.sidebarImport)
            Toggle(tr("悬停时提前准备速览"), isOn: $options.interaction.prepareOnHover)
            Picker(tr("闲置时"), selection: $options.rest) {
                ForEach(HUDOptions.Rest.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Picker(tr("会话"), selection: $options.filter) {
                ForEach(HUDOptions.Filter.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if options.filter == .all {
                Stepper(tr("最近会话") + " · \(options.slots)", value: $options.slots, in: 1...20)
            }
            Toggle(tr("紧凑布局"), isOn: $options.compact)
            Toggle(tr("显示重置倒计时"), isOn: $options.resetCountdown)
            Toggle(tr("按住 ⌥ 悬停展开"), isOn: $options.requireOption)
            slider(tr("面板宽度"), $options.panelWidth, 460...760, unit: "pt", step: 10)
            slider(tr("展开延迟"), $options.enterMS, 0...1500, unit: "ms", step: 50)
            slider(tr("收起延迟"), $options.leaveMS, 0...1500, unit: "ms", step: 50)
        }
    }

    private func slider(_ label: String, _ value: Binding<Int>, _ range: ClosedRange<Int>,
                        unit: String, step: Double = 1) -> some View {
        HUDSettingSlider(label: label, value: value, bounds: range, step: Int(step), unit: unit)
    }
}

private struct HUDReminderSettings: View {
    @Binding var options: HUDOptions
    @AppStorage("hudWaitBanners", store: AppPreferences.defaults) private var waits = true
    @AppStorage("hudDoneBanners", store: AppPreferences.defaults) private var completions = true
    @AppStorage("hudIssueBanners", store: AppPreferences.defaults) private var issues = true
    private let presets = [10, 20, 30]
    private var duration: Binding<Int> {
        Binding {
            options.interaction.customTime || !presets.contains(options.fadeSeconds) ? -1 : options.fadeSeconds
        } set: { value in
            options.interaction.customTime = value == -1
            if value > 0 { options.fadeSeconds = value }
        }
    }

    var body: some View {
        Section(tr("停留时间")) {
            Toggle(tr("自动收起通知"), isOn: $options.automaticDismissal)
            if options.automaticDismissal {
                Picker(tr("停留时间"), selection: duration) {
                    ForEach(presets, id: \.self) { n in
                        Text(Duration.seconds(n).formatted(.units(allowed: [.seconds]))).tag(n)
                    }
                    Text(tr("自定义")).tag(-1)
                }.pickerStyle(.segmented)
                if duration.wrappedValue == -1 {
                    LabeledContent(tr("自定义秒数")) {
                        TextField("", value: Binding(get: { options.fadeSeconds }, set: { options.fadeSeconds = min(600, max(1, $0)) }),
                                  format: .number.grouping(.never))
                            .frame(width: 60).multilineTextAlignment(.trailing)
                            .accessibilityLabel(tr("自定义秒数"))
                        Stepper(tr("自定义秒数"), value: $options.fadeSeconds, in: 1...600).labelsHidden()
                        Text("1–600 s").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if waits { Toggle(tr("确认和提问保持显示"), isOn: $options.interaction.keepQuestions) }
                if issues { Toggle(tr("失败和中断保持显示"), isOn: $options.interaction.keepFailures) }
            } else {
                Label(tr("永不自动收起"), systemImage: "pin").font(.callout).foregroundStyle(.secondary)
            }
            Text(tr("关闭提醒不会处理任务。原客户端有回复时限时，以客户端为准。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Section(tr("浮窗提醒")) {
            Toggle(tr("浮窗提醒 · 等你确认"), isOn: $waits)
            Toggle(tr("浮窗提醒 · 任务完成"), isOn: $completions)
            Toggle(tr("浮窗提醒 · 失败或中断"), isOn: $issues)
            Picker(tr("剩余额度低于"), selection: $options.warnBelow) {
                Text(tr("关闭")).tag(0)
                ForEach([5, 10, 15, 20, 30], id: \.self) { Text("\($0)%").tag($0) }
            }
            Toggle(tr("隐藏项目和会话名称"), isOn: $options.hideNames)
        }
        Section(tr("动画")) {
            Toggle(tr("液滴吸附"), isOn: $options.interaction.attachDrop)
            Toggle(tr("边缘轻弹"), isOn: $options.interaction.recoil)
        }
        .disabled(!options.motion)
    }
}
