import SwiftUI
import UniformTypeIdentifiers

enum PetInk {
    static let accent = Palette.accent
    static let card = Color.primary.opacity(0.045)
    static let soft = accent.opacity(0.12)
    static let amber = Color.orange
    static let coral = Color.pink
}

/// Follow the host's glass and accessibility settings, including native keyboard focus.
struct LingButton: PrimitiveButtonStyle {
    var primary = false
    @Environment(AppSettings.self) private var settings: AppSettings?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        if !primary {
            Button(configuration).buttonStyle(LensActionStyle())
        } else if !reduceTransparency && contrast != .increased && (settings?.glassPanels ?? true) {
            Button(configuration).buttonStyle(.glassProminent)
        } else {
            Button(configuration).buttonStyle(.borderedProminent)
        }
    }
}

enum PetTab: String, CaseIterable {
    case home = "陪伴"
    case usage = "用量"
    case actions = "动作"
    case daily = "日常"

    var label: String {
        switch self {
        case .home: tr("陪伴")
        case .usage: tr("用量")
        case .actions: tr("动作")
        case .daily: tr("日常")
        }
    }

    var showsPortrait: Bool { self != .usage }
}

struct PetTabs: View {
    @ObservedObject var m: PetModel

    var body: some View {
        GlassSegments(tr("小绫"), selection: Binding(get: { m.tab }, set: m.select),
                      values: PetTab.allCases) { $0.label }
            .controlSize(.large)
            .frame(width: AppLanguage.current.locale.language.languageCode?.identifier == "zh" ? 276 : 350)
    }
}

struct PetControls: View {
    let m: PetModel
    @ObservedObject var p: PetPreferences

    var body: some View {
        HStack(spacing: 10) {
            Text(tr("桌宠")).font(.callout.weight(.medium))
            Toggle(tr("桌宠"), isOn: Binding(get: { p.enabled }, set: { enabled in
                m.hidden = false
                p.enabled = enabled
                m.presentPet()
            }))
            .labelsHidden().toggleStyle(.switch).controlSize(.small).fixedSize()
            Button { m.resetPosition() } label: {
                Image(systemName: "scope").frame(width: 18, height: 24)
            }
            .buttonStyle(LensActionStyle())
            .help(tr("将小绫移回主屏幕，恢复显示和鼠标交互"))
            .accessibilityLabel(tr("恢复桌宠位置和鼠标交互"))
            Button(action: m.showPreferences) {
                Image(systemName: "gearshape").frame(width: 18, height: 24)
            }
            .help(tr("陪伴偏好")).accessibilityLabel(tr("陪伴偏好"))
        }.tint(PetInk.accent)
    }
}

struct PetHeading: View {
    let title: String
    let subtitle: String

    init(_ title: String, _ subtitle: String) {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.title3.weight(.semibold))
            if !subtitle.isEmpty {
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The shell owns the window, navigation, background, typography and motion policy.
struct PetHouse: View {
    @ObservedObject var m: PetModel
    @ObservedObject var p: PetPreferences

    var body: some View {
        VStack(spacing: 10) {
            if !m.error.isEmpty {
                HStack {
                    Label(m.error, systemImage: "exclamationmark.triangle").font(.callout)
                    Spacer()
                    Button(tr("知道了")) { m.error = "" }
                }.padding(12).lensSurface(in: RoundedRectangle(cornerRadius: 12))
            }
            if m.previewing {
                HStack {
                    Button { m.endPreview() } label: {
                        Label(tr("返回动作图鉴"), systemImage: "chevron.left")
                    }
                    Spacer()
                }
                PetStudio(m: m, debug: m.debug)
            } else {
                switch m.tab {
                case .usage: PetLensPage(m: m, p: p)
                case .home, .actions, .daily:
                    GeometryReader { proxy in
                        HStack(alignment: .top, spacing: 12) {
                            PetHero(m: m, p: p)
                                .padding(2)
                                .frame(width: min(338, max(232, proxy.size.width * 0.32)))
                            Group {
                                switch m.tab {
                                case .actions: PetCollectionPage(m: m, p: p)
                                case .daily: PetDailyPage(m: m, p: p)
                                default: PetHomePage(m: m)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .transition(.opacity)
                        }.frame(width: proxy.size.width, height: proxy.size.height)
                    }
                }
            }
        }
        .padding(12)
        .tint(PetInk.accent)
        .interactionMotion(value: m.tab)
        .interactionMotion(value: m.previewing)
        .onAppear { m.refresh() }
    }
}

private struct PetHero: View {
    @ObservedObject var m: PetModel
    @ObservedObject var p: PetPreferences

    private var visible: Bool { p.enabled && !m.hidden }
    private var state: String {
        if !p.enabled { return tr("桌宠未开启") }
        if m.hidden { return tr("桌宠已隐藏") }
        if p.locked { return tr("鼠标穿透中") }
        return m.status
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label(tr("小绫"), systemImage: "pawprint.fill").font(.headline)
                Spacer(minLength: 4)
                Text(state).font(.caption.weight(.medium)).lineLimit(1)
                    .foregroundStyle(visible ? PetInk.accent : Color.secondary)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(visible ? PetInk.soft : PetInk.card, in: Capsule())
            }
            Spacer(minLength: 0)
            ZStack {
                Circle().fill(RadialGradient(colors: [PetInk.accent.opacity(0.16), .clear],
                                              center: .center, startRadius: 8, endRadius: 127))
                Ellipse().fill(.primary.opacity(0.10)).frame(width: 112, height: 9)
                    .blur(radius: 4).offset(y: 108)
            }
            .frame(height: 250)
            .overlay {
                PetPortrait(m: m).frame(width: 222, height: 258).offset(y: -16)
            }
            .contentShape(Rectangle())
            .onTapGesture { if visible { m.tap() } }
            VStack(spacing: 5) {
                Text(m.mood).font(.title2.weight(.semibold))
                Text(m.tip.isEmpty ? m.caption : m.tip)
                    .font(.callout).foregroundStyle(.secondary)
                    .lineLimit(2).multilineTextAlignment(.center).frame(height: 34, alignment: .top)
            }
            Spacer(minLength: 0)
            Divider()
            if visible {
                HStack(spacing: 8) {
                    Button { m.tap() } label: {
                        Label(tr("摸摸"), systemImage: "hand.tap")
                            .frame(maxWidth: .infinity)
                    }
                    Button { m.snack() } label: {
                        Label(tr("投喂"), systemImage: "takeoutbag.and.cup.and.straw")
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(LingButton(primary: true))
                }
            } else {
                Button {
                    m.hidden = false
                    p.enabled = true
                    m.presentPet()
                } label: {
                    Label(p.enabled ? tr("重新显示") : tr("显示在桌面"), systemImage: "macwindow")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(LingButton(primary: true))
            }
        }
        .controlSize(.large)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .lensSurface(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct PetHomePage: View {
    @ObservedObject var m: PetModel
    @ViewState private var choosingFolder = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                PetWaits(m: m)
                if m.prefs.events { ReplyInbox(compact: true, onOpen: m.showSession).environment(m.store) }
                focus
                composer
                GlassCard(spacing: 12) {
                    CardHeader(title: tr("今日用量"), subtitle: m.store.scope.label, symbol: "chart.bar") {
                        Button(tr("查看详情")) { m.select(.usage) }
                    }
                    if m.prefs.lens, m.data.loaded {
                        HStack {
                            Text(Fmt.tokens(m.data.total)).font(.mono(22, weight: .semibold))
                            Text("Token").foregroundStyle(.secondary)
                            Spacer()
                            Text(tr("\(m.data.requests.formatted()) 次请求")).font(.mono(13))
                        }
                        if !m.data.models.isEmpty {
                            Divider()
                            ForEach(m.data.models.prefix(3)) { model in
                                PetUsageRow(row: model, total: m.data.total)
                            }
                        }
                    } else {
                        Text(m.prefs.lens ? tr("正在读取记录") : tr("已隐藏用量和额度"))
                            .foregroundStyle(.secondary)
                    }
                }
            }.padding(2)
        }
        .scrollBounceBehavior(.basedOnSize)
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let directory) = result { m.directory = directory }
        }
    }

    private var focus: some View {
        GlassCard(spacing: 14) {
            CardHeader(title: tr("专注计时"), symbol: "timer") {
                if m.focus.isActive {
                    Text(m.focus.due == nil ? tr("已暂停") : tr("专注中")).font(.caption).foregroundStyle(.secondary)
                } else {
                    Stepper(tr("\(m.focusMinutes) 分钟"), value: $m.focusMinutes, in: 1...120).fixedSize()
                }
            }
            HStack {
                Text(m.focus.isActive ? m.focus.label : String(format: "%02d:00", m.focusMinutes))
                    .font(.mono(36, weight: .semibold)).monospacedDigit()
                Spacer()
                if m.focus.isActive {
                    Button(tr("结束")) { m.focus = PetFocusClock() }
                    Button(m.focus.due == nil ? tr("继续") : tr("暂停")) { m.focus.toggle() }
                        .buttonStyle(LingButton(primary: true))
                } else {
                    Button(tr("开始专注")) { m.runTimer() }.buttonStyle(LingButton(primary: true))
                }
            }.controlSize(.large)
            if m.focus.isActive {
                MeterBar(fraction: 1 - Double(m.focus.remaining) / Double(max(m.focus.total, 1)),
                         color: PetInk.accent).frame(height: 4)
            }
        }
    }

    private var composer: some View {
        GlassCard(spacing: 12) {
            CardHeader(title: tr("问 ChatGPT"), symbol: "bubble.left.and.bubble.right") {
                Button {
                    if let id = m.recentID, let url = PetRoutes.thread(id) { m.route(url) }
                    else { m.launch(m.classic && !m.connected ? "com.openai.chat" : "com.openai.codex") }
                } label: {
                    Label(m.recentID == nil ? tr("打开 ChatGPT") : tr("最近任务"), systemImage: "arrow.up.right")
                }
            }
            TextField(tr("写下问题，带到 ChatGPT 后再发送"), text: $m.composer, axis: .vertical)
                .lineLimit(2...4).textFieldStyle(.plain).padding(10)
                .background(PetInk.card, in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Button { choosingFolder = true } label: {
                    Label(tr("目录"), systemImage: "folder.badge.plus")
                }.help(tr("选择会话工作目录"))
                if let directory = m.directory {
                    Button { m.directory = nil } label: {
                        Label(directory.lastPathComponent, systemImage: "xmark.circle")
                            .lineLimit(1).truncationMode(.middle)
                    }.buttonStyle(.plain).help(tr("移除工作目录"))
                }
                Spacer(minLength: 0)
                Button {
                    m.route(PetRoutes.compose(m.composer, folder: m.directory?.path))
                } label: {
                    Label(m.composer.isEmpty ? tr("新对话") : tr("带到 ChatGPT"), systemImage: "arrow.up.right")
                }
                .buttonStyle(LingButton(primary: true)).disabled(m.composer.utf8.count > 6000)
                .fixedSize()
            }
            if m.composer.utf8.count > 6000 {
                Text(tr("内容过长，请缩短问题或在 ChatGPT 中粘贴。")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct PetCollectionPage: View {
    @ObservedObject var m: PetModel
    @ObservedObject var p: PetPreferences
    var group: String { m.group }
    private var canPlay: Bool { p.enabled && !m.hidden }
    var items: [PetDance] {
        m.atlas.items.filter {
            group == "全部" || $0.group == group || group == "喜欢" && p.favorites.contains($0.key)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                PetHeading(
                    tr("动作图鉴"),
                    canPlay ? (m.theater.map { tr("正在演出 · \($0.title)") } ?? tr("\(m.atlas.items.count) 组动作 · 16 个追视方向")) : tr("开启桌宠后可播放，也可以先预览。")
                )
                Spacer()
                Button { m.previewing = true } label: {
                    Label(tr("动作预览"), systemImage: "play.rectangle")
                }.buttonStyle(LensActionStyle()).fixedSize()
                Picker(tr("分类"), selection: $m.group) {
                    ForEach(["全部", "喜欢", "日常", "工作", "互动", "茶歇", "雅趣", "武艺", "节日"], id: \.self) { Text(localizedLabel($0)) }
                }.labelsHidden().frame(width: 104)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 86, maximum: 135), spacing: 8)], spacing: 9) {
                    ForEach(items) { dance in
                        Button {
                            m.play(dance.key, manual: true)
                        } label: {
                            VStack(spacing: 3) {
                                Image(nsImage: m.atlas.thumbnail(dance.key))
                                    .resizable().interpolation(.high).scaledToFit().frame(width: 70, height: 74)
                                Text(localizedLabel(dance.name)).font(.system(size: 12, weight: .medium))
                            }.frame(maxWidth: .infinity).padding(.vertical, 7)
                                .background(
                                    m.selection == dance.key ? PetInk.soft : PetInk.card,
                                    in: RoundedRectangle(cornerRadius: 13)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13).stroke(
                                        m.selection == dance.key ? PetInk.accent : .primary.opacity(0.07))
                                )
                                .overlay(alignment: .topTrailing) {
                                    if p.favorites.contains(dance.key) {
                                        Image(systemName: "heart.fill").font(.caption2).foregroundStyle(PetInk.coral)
                                            .padding(5)
                                    }
                                }
                        }.buttonStyle(.plain).contextMenu {
                            Button(tr("循环播放")) {
                                m.play(dance.key, manual: true)
                                m.pinned = dance.key
                            }
                            Button(tr("切换喜欢")) { m.favorite(dance.key) }
                        }
                    }
                }.padding(2)
                if items.isEmpty { Text(tr("选择动作后，点爱心加入收藏。")).foregroundStyle(.secondary).padding(.top, 60) }
            }.id(group).disabled(!canPlay)
                .padding(10)
                .lensSurface(in: RoundedRectangle(cornerRadius: 12))
            HStack {
                Text(localizedLabel(m.atlas[m.selection].name)).font(.headline).lineLimit(1)
                Button {
                    m.favorite(m.selection)
                } label: {
                    Image(systemName: p.favorites.contains(m.selection) ? "heart.fill" : "heart").foregroundStyle(
                        PetInk.coral)
                }.buttonStyle(.plain)
                Spacer()
                PetTheaterMenu(m: m, choices: items).disabled(!canPlay)
                Button(tr("随机")) { if let k = items.randomElement() { m.play(k.key, manual: true) } }
                    .buttonStyle(LingButton()).disabled(!canPlay || items.isEmpty)
                Button(m.pinned == nil ? tr("循环") : tr("恢复自动")) {
                    if m.pinned == nil {
                        m.play(m.selection, manual: true)
                        m.pinned = m.selection
                    } else {
                        m.pinned = nil
                        m.activeUntil = 0
                    }
                }.buttonStyle(LingButton(primary: true)).disabled(!canPlay)
            }
        }
    }
}
private struct PetDailyPage: View {
    @ObservedObject var m: PetModel
    @ObservedObject var p: PetPreferences

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                PetHeading(tr("日常互动"), p.enabled && !m.hidden ? m.craving : tr("显示桌宠后即可投喂和互动。"))
                PetPantry(m: m).disabled(!p.enabled || m.hidden)
                if p.keepsakes { PetPocketCard(m: m) }
                GlassCard {
                    CardHeader(title: tr("陪小绫玩"), symbol: "hand.tap") { EmptyView() }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)]) {
                        ForEach(["bonus9-0", "bonus9-2", "bonus9-1", "bonus4-2"], id: \.self) { key in
                            Button {
                                m.play(key, manual: true)
                                m.bond()
                                m.collect(.paw)
                                m.effect("heart.fill")
                            } label: {
                                Text(localizedLabel(m.atlas[key].name)).frame(maxWidth: .infinity)
                            }
                        }
                    }.disabled(!p.enabled || m.hidden)
                }
                Button(action: m.showPreferences) {
                    Label(tr("陪伴偏好"), systemImage: "gearshape")
                }.buttonStyle(.link)
            }.padding(2)
        }.scrollBounceBehavior(.basedOnSize)
    }
}
