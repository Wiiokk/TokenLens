import AppKit
import SwiftUI

/// The companion shares the application's appearance, including forced light or dark mode.
/// Only the portrait uses a tinted backdrop. Small controls keep native foreground contrast.
enum PetInk {
    static let paper = Color(light: 0xF7F9F8, dark: 0x1D2023)
    static let card = Color(light: 0xFFFFFF, dark: 0x2D3235)
    static let soft = Color(light: 0xE2F4EE, dark: 0x233F3C)
    static let accent = Color(light: 0x0A6759, dark: 0x7DE4C6)
    static let jade = Color(light: 0x0B7D67, dark: 0x58D7B8)
    static let amber = Color(light: 0x9D550D, dark: 0xFFC27A)
    static let coral = Color(light: 0xB44348, dark: 0xFF978D)
    static let portrait = LinearGradient(
        colors: [Color(light: 0xE7F1F6, dark: 0x243544), Color(light: 0xCCECE3, dark: 0x22403D),
                 Color(light: 0xF8F4EC, dark: 0x312E33)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
}

private let tea = PetInk.accent
private let jade = PetInk.jade
private let pine = Color.primary
private let ash = Color.secondary
private let pearl = PetInk.soft
private let gold = PetInk.amber
private let coral = PetInk.coral

struct LingButton: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 13).frame(height: 34)
            .foregroundStyle(primary ? PetInk.card : tea)
            .background(primary ? tea : tea.opacity(0.095), in: Capsule())
            .opacity(isEnabled ? (c.isPressed ? 0.63 : 1) : 0.45).contentShape(Rectangle())
    }
}
extension View {
    fileprivate func tile(_ color: Color = .clear) -> some View {
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        return padding(15).background(color.opacity(0.4), in: shape).lensSurface(in: shape)
    }
}
struct PetHero: View {
    @ObservedObject var m: PetModel
    @ObservedObject var p: PetPreferences
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(!p.enabled || m.hidden ? ash : m.waits.isEmpty ? jade : gold).frame(width: 7, height: 7)
                Text(!p.enabled ? "桌宠已关闭" : m.hidden ? "已暂时隐藏" : m.status).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }.padding(.horizontal, 12).frame(height: 27).background(PetInk.card.opacity(0.74), in: Capsule())
                .padding(.top, 48)
            Spacer()
            ZStack {
                Circle().fill(PetInk.card.opacity(0.45)).frame(width: 204, height: 204)
                Circle().stroke(PetInk.card.opacity(0.85), lineWidth: 1).frame(width: 222, height: 222)
                Image(systemName: "sparkle").foregroundStyle(gold).font(.system(size: 19)).offset(x: 96, y: -62)
                Image(systemName: "sparkle").foregroundStyle(.white).font(.system(size: 22)).offset(x: -96, y: 58)
                Ellipse().fill(tea.opacity(0.11)).frame(width: 108, height: 10).blur(radius: 3).offset(y: 117)
                PetPortrait(m: m).frame(width: 222, height: 262).offset(y: -13)
            }.contentShape(Rectangle()).onTapGesture { if p.enabled && !m.hidden { m.tap() } }
            Spacer().frame(height: 18)
            HStack(spacing: 9) {
                Text("小绫").font(.system(size: 25, weight: .bold, design: .rounded))
                Text(m.mood).font(.system(size: 11, weight: .bold, design: .rounded)).padding(
                    .horizontal, 8
                ).padding(.vertical, 3).background(PetInk.card.opacity(0.8), in: Capsule()).foregroundStyle(tea)
            }
            Text(m.tip.isEmpty ? m.caption : m.tip).font(.system(size: 13)).foregroundStyle(tea).lineLimit(1)
                .minimumScaleFactor(0.7).padding(.top, 7)
            Spacer()
            if p.enabled && !m.hidden {
                HStack(spacing: 8) {
                    Button { m.tap() } label: {
                        Label("摸摸", systemImage: "hand.tap.fill")
                    }.buttonStyle(LingButton())
                    Button { m.snack() } label: {
                        Label("投喂", systemImage: "takeoutbag.and.cup.and.straw.fill")
                    }.buttonStyle(LingButton(primary: true))
                }
            } else {
                Button {
                    m.hidden = false
                    p.enabled = true
                    m.presentPet()
                } label: {
                    Label(p.enabled ? "重新显示小绫" : "在桌面显示小绫", systemImage: "pawprint.fill")
                }.buttonStyle(LingButton(primary: true))
            }
            Text(p.enabled && !m.hidden ? "单击看用量  ·  长按抱一抱" : "可随时在这里关闭桌宠")
                .font(.caption).foregroundStyle(ash).padding(.top, 15).padding(.bottom, 21)
        }.padding(.horizontal, 14).frame(width: 260)
            .background(PetInk.portrait)
    }
}
struct PetHeading: View {
    let title: String, subtitle: String
    init(_ a: String, _ b: String) {
        title = a
        subtitle = b
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 22, weight: .bold))
            Text(subtitle).font(.system(size: 12)).foregroundStyle(ash).lineLimit(2).fixedSize(
                horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
struct PetHouse: View {
    @ObservedObject var m: PetModel
    @ObservedObject var p: PetPreferences
    let tabs = ["陪伴", "用量", "动作", "日常", "设置"]
    var body: some View {
        HStack(spacing: 0) {
            PetHero(m: m, p: p)
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    GlassSegments("小绫", selection: $m.tab, values: Array(tabs.indices)) { tabs[$0] }
                        .frame(maxWidth: .infinity)
                        .onChange(of: m.tab) { _, index in
                            if index == 1 { m.refresh() }
                        }
                    Toggle("桌宠", isOn: Binding(get: { p.enabled }, set: { enabled in
                        if !enabled { m.debug.stop() }
                        m.hidden = false
                        p.enabled = enabled
                        m.presentPet()
                    }))
                    .toggleStyle(.switch).controlSize(.small).fixedSize()
                    Button {
                        m.resetPosition()
                    } label: {
                        Image(systemName: "scope").frame(width: 20, height: 24)
                    }
                    .buttonStyle(LensActionStyle())
                    .help("将小绫移回主屏幕，恢复显示和鼠标交互")
                    .accessibilityLabel("恢复桌宠位置和鼠标交互")
                }
                Group {
                    switch m.tab {
                    case 1: PetLensPage(m: m, p: p)
                    case 2: PetCollectionPage(m: m, p: p)
                    case 3: PetDailyPage(m: m, p: p)
                    case 4: PetOptionsPage(m: m, p: p)
                    default: PetHomePage(m: m, p: p)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }.padding(.horizontal, 24).padding(.top, 27).padding(.bottom, 20).frame(width: 502)
                .background(PetInk.paper)
        }.frame(width: 762, height: 544).foregroundStyle(pine).tint(tea)
            .environment(m.store.settings)
            .environment(m.store)
            .preferredColorScheme(m.store.settings.theme.scheme)
            .alert("小绫", isPresented: Binding(get: { !m.error.isEmpty }, set: { if !$0 { m.error = "" } })) {
                Button("知道了") { m.error = "" }
            } message: {
                Text(m.error)
            }
    }
}
struct PetHomePage: View {
    @ObservedObject var m: PetModel
    @ObservedObject var p: PetPreferences
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PetHeading(
                "今天想一起做什么？", m.count > 0 ? "有 \(m.count) 个本地任务在进行，小绫帮你留意进度。" : "写下想法，交给 ChatGPT。也可以和小绫专注一会儿。")
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "bubble.left.and.bubble.right.fill").foregroundStyle(tea)
                    Text("问 ChatGPT").font(.headline)
                    Spacer()
                    if let u = m.directory {
                        Button {
                            m.directory = nil
                        } label: {
                            Label(u.lastPathComponent, systemImage: "xmark.circle.fill").lineLimit(1).frame(
                                maxWidth: 150)
                        }.buttonStyle(.plain).help("移除工作目录")
                    }
                }
                TextField("想聊什么？", text: $m.composer, axis: .vertical).lineLimit(2...3).textFieldStyle(.plain)
                    .font(
                        .system(size: 14)
                    ).frame(minHeight: 42, alignment: .topLeading)
                HStack(spacing: 8) {
                    Button {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        panel.allowsMultipleSelection = false
                        panel.begin { if $0 == .OK { m.directory = panel.url } }
                    } label: {
                        Image(systemName: "folder.badge.plus").font(.system(size: 16))
                    }.buttonStyle(.plain).help("选择会话工作目录")
                    Text("只预填，由你发送").font(.caption).foregroundStyle(ash)
                    Spacer()
                    Button {
                        m.route(PetRoutes.compose(m.composer, folder: m.directory?.path))
                    } label: {
                        Label(m.composer.isEmpty ? "开新对话" : "带到 ChatGPT", systemImage: "arrow.up.right")
                    }.buttonStyle(LingButton(primary: true)).disabled(m.composer.utf8.count > 6000)
                }
                if m.composer.utf8.count > 6000 {
                    Text("内容过长，请缩短问题或在 ChatGPT 中粘贴。").font(.caption).foregroundStyle(coral)
                }
            }.tile()
            HStack(spacing: 10) {
                Button {
                    if let id = m.recentID, let u = PetRoutes.thread(id) {
                        m.route(u)
                    } else {
                        m.launch(m.classic && !m.connected ? "com.openai.chat" : "com.openai.codex")
                    }
                } label: {
                    Label(m.recentID != nil ? "回到最近任务" : "打开 ChatGPT", systemImage: "arrowshape.turn.up.backward")
                }.buttonStyle(LingButton())
                Button {
                    m.showDashboard()
                } label: {
                    Label("Token Lens", systemImage: "chart.bar.xaxis")
                }.buttonStyle(LingButton())
                Spacer()
                Button {
                    m.tab = 1
                } label: {
                    Text("查看用量").font(
                        .system(size: 12, weight: .medium)
                    ).foregroundStyle(tea)
                }.buttonStyle(.plain)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("专注陪伴", systemImage: "timer").font(.headline)
                    Spacer()
                    if !m.focus.isActive {
                        Stepper("\(m.focusMinutes) 分钟", value: $m.focusMinutes, in: 1...120).fixedSize()
                    } else {
                        Text(m.focus.due == nil ? "已暂停" : "专注中").font(.caption).foregroundStyle(tea)
                    }
                }
                HStack {
                    Text(m.focus.isActive ? m.focus.label : String(format: "%02d:00", m.focusMinutes)).font(
                        .system(size: 32, weight: .semibold, design: .rounded)
                    ).monospacedDigit()
                    Spacer()
                    if m.focus.isActive {
                        Button("结束") { m.focus = PetFocusClock() }.buttonStyle(LingButton())
                        Button(m.focus.due == nil ? "继续" : "暂停") { m.focus.toggle() }.buttonStyle(
                            LingButton(primary: true))
                    } else {
                        Button("开始专注") { m.runTimer() }.buttonStyle(LingButton(primary: true))
                    }
                }
                if m.focus.isActive {
                    ProgressView(value: 1 - Double(m.focus.remaining) / Double(max(m.focus.total, 1)))
                        .progressViewStyle(.linear)
                }
            }.tile(pearl)
            Spacer(minLength: 0)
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
                    "动作图鉴",
                    canPlay ? (m.theater.map { "正在演出 · " + $0.title } ?? "\(m.atlas.items.count) 组动作 · 16 个追视方向") : "开启桌宠后可播放，也可以先预览。"
                )
                Spacer()
                Button { m.showStudio() } label: {
                    Label("动作预览", systemImage: "play.rectangle")
                }.buttonStyle(LensActionStyle()).fixedSize()
                Picker("分类", selection: $m.group) {
                    ForEach(["全部", "喜欢", "日常", "工作", "互动", "茶歇", "雅趣", "武艺", "节日"], id: \.self) { Text($0) }
                }.labelsHidden().frame(width: 104)
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 9) {
                    ForEach(items) { dance in
                        Button {
                            m.play(dance.key, manual: true)
                        } label: {
                            VStack(spacing: 3) {
                                Image(nsImage: m.atlas.thumbnail(dance.key))
                                    .resizable().interpolation(.high).scaledToFit().frame(width: 70, height: 74)
                                Text(dance.name).font(.system(size: 12, weight: .medium))
                            }.frame(maxWidth: .infinity).padding(.vertical, 7)
                                .background(
                                    m.selection == dance.key ? jade.opacity(0.16) : PetInk.card,
                                    in: RoundedRectangle(cornerRadius: 13)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13).stroke(
                                        m.selection == dance.key ? jade : tea.opacity(0.09))
                                )
                                .overlay(alignment: .topTrailing) {
                                    if p.favorites.contains(dance.key) {
                                        Image(systemName: "heart.fill").font(.caption2).foregroundStyle(coral)
                                            .padding(5)
                                    }
                                }
                        }.buttonStyle(.plain).contextMenu {
                            Button("循环播放") {
                                m.play(dance.key, manual: true)
                                m.pinned = dance.key
                            }
                            Button("切换喜欢") { m.favorite(dance.key) }
                        }
                    }
                }.padding(2)
                if items.isEmpty { Text("选中动作，点一下爱心收藏。").foregroundStyle(ash).padding(.top, 60) }
            }.id(group).disabled(!canPlay)
            HStack {
                Text(m.atlas[m.selection].name).bold()
                Button {
                    m.favorite(m.selection)
                } label: {
                    Image(systemName: p.favorites.contains(m.selection) ? "heart.fill" : "heart").foregroundStyle(
                        coral)
                }.buttonStyle(.plain)
                Spacer()
                PetTheaterMenu(m: m, choices: items).disabled(!canPlay)
                Button("随机") { if let k = items.randomElement() { m.play(k.key, manual: true) } }
                    .buttonStyle(LingButton()).disabled(!canPlay || items.isEmpty)
                Button(m.pinned == nil ? "循环播放" : "恢复自动") {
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
struct PetDailyPage: View {
    @ObservedObject var m: PetModel
    @ObservedObject var p: PetPreferences
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                PetHeading("小绫的日常", p.enabled && !m.hidden ? "饱腹 \(m.fullness)% · " + m.craving : "在桌面显示小绫后即可投喂和互动。")
            }
            HStack(spacing: 6) {
                ForEach(PetSnack.pantry) { item in
                    Button {
                        m.snack(item.id)
                    } label: {
                        VStack(spacing: 5) {
                            Image(nsImage: m.atlas.thumbnail(item.id)).resizable()
                                .scaledToFit().frame(height: 68)
                            Text(item.label).font(.system(size: 11.5, weight: .medium))
                        }.padding(.vertical, 9).frame(maxWidth: .infinity)
                            .background(
                                item.id == m.lastTreat ? pearl : PetInk.card, in: RoundedRectangle(cornerRadius: 14)
                            )
                            .overlay(alignment: .topTrailing) {
                                if item.id == m.favoriteSnack.id {
                                    Image(systemName: "heart.fill").foregroundStyle(coral).font(.caption)
                                        .padding(5)
                                }
                            }
                    }.buttonStyle(.plain)
                }
            }.disabled(!p.enabled || m.hidden)
            HStack(spacing: 7) {
                ForEach(["bonus9-0", "bonus9-2", "bonus9-1", "bonus4-2"], id: \.self) { key in
                    Button {
                        m.play(key, manual: true)
                        m.bond()
                        m.effect("heart.fill")
                    } label: {
                        Text(m.atlas[key].name).frame(maxWidth: .infinity)
                    }.buttonStyle(LingButton())
                }
            }.disabled(!p.enabled || m.hidden)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("好奇的小狐狸", systemImage: "cursorarrow.motionlines").font(.headline)
                    Spacer()
                    Toggle("扑指针", isOn: $p.curious).toggleStyle(.switch).controlSize(.small)
                }
                HStack(spacing: 15) {
                    Image(nsImage: m.atlas.thumbnail("pounce")).resizable().scaledToFit().frame(
                        width: 75, height: 100)
                    VStack(alignment: .leading, spacing: 9) {
                        Text("把指针停在我身边，我就会悄悄靠近。你动一下，我就松手。").font(.system(size: 13)).lineSpacing(2).fixedSize(
                            horizontal: false, vertical: true)
                        Toggle("允许轻牵系统指针", isOn: $p.tug).toggleStyle(.switch).controlSize(.small).disabled(
                            !p.curious)
                        Text("最多轻移 15 点，专注和鼠标穿透时暂停。").font(.caption).foregroundStyle(ash)
                    }
                }
            }.tile(pearl)
        }
    }
}
struct PetOptionsPage: View {
    @ObservedObject var m: PetModel
    @ObservedObject var p: PetPreferences
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PetHeading("陪伴偏好", "设置自动保存在这台 Mac 上。")
                VStack(spacing: 12) {
                    setting("随 ChatGPT 启动 Token Lens", Binding(get: { m.autoStart }, set: { m.changeLogin($0) }))
                        .disabled(m.test || m.updatingLogin)
                    setting("使用平滑过渡帧", $p.inbetweens)
                    setting("有问题或授权待处理时提醒我", $p.prompts)
                    setting("仅在 ChatGPT 位于前台时显示", $p.onlyFront)
                    setting("根据本地任务切换动作", $p.events)
                    setting("在桌宠中显示用量和额度", $p.lens)
                    Text("共享 Token Lens 已启用的数据源。待回应气泡只显示状态，不展示问题正文。关闭桌宠不影响主程序。").font(.caption)
                        .foregroundStyle(ash).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }.tile()
                VStack(spacing: 12) {
                    slider("身高", $p.scale, 90...360, "\(Int(p.scale)) pt")
                    slider("不透明度", $p.alpha, 0.35...1, "\(Int(p.alpha*100))%")
                    HStack {
                        Text("空闲动作")
                        Spacer()
                        Picker("空闲动作", selection: $p.tempo) {
                            Text("仅微动").tag(0)
                            Text("舒缓").tag(1)
                            Text("活泼").tag(2)
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 215)
                    }
                    Text(["只保留轻微呼吸、眨眼和主动互动。", "约每 90～180 秒做一次小动作。", "约每 45～90 秒做一次小动作。"][p.tempo])
                        .font(.caption).foregroundStyle(ash).frame(maxWidth: .infinity, alignment: .leading)
                    slider("动作速度", $p.speed, 0.6...1.6, String(format: "%.1f×", p.speed))
                    setting("爱心、音符与星光特效", $p.fx)
                    setting("省电模式", $p.eco)
                    Text("空闲时自动降低刷新率。开启省电模式后，动作播放最高 30 帧/秒。").font(.caption).foregroundStyle(ash).fixedSize(
                        horizontal: false, vertical: true)
                    setting("跟随鼠标看向 16 个方向", $p.follow)
                    setting("指针停在身边时，试着扑一下", $p.curious)
                    setting("抓住后轻轻牵动系统指针", $p.tug).disabled(!p.curious)
                    Text("只在指针停稳后靠近。轻牵最多移动 15 点，移动鼠标、按键或点击即松手。专注、鼠标穿透或减弱动态效果时暂停。").font(.caption).foregroundStyle(
                        ash
                    ).fixedSize(horizontal: false, vertical: true)
                    setting("空闲时小步散步", $p.wander)
                    setting("显示心情气泡", $p.bubbles)
                    setting("鼠标穿透", $p.locked)
                    if p.locked {
                        Text("点击面板右上角的定位按钮，可恢复鼠标交互并将小绫移回主屏幕。")
                            .font(.caption).foregroundStyle(ash).fixedSize(horizontal: false, vertical: true)
                    }
                }.tile()
                VStack(spacing: 13) {
                    choice("喝水提醒", $p.remind, [0, 20, 30, 45, 60, 90], " 分钟")
                    choice("低额度提醒", $p.low, [0, 5, 10, 15, 20, 30], "%")
                    choice("今日用量提醒", $p.budget, [0, 10, 50, 100, 500, 1000, 2500, 5000], " 万 Token")
                    Text("用量与额度提醒每天各提示一次，只显示在桌面。").font(.caption).foregroundStyle(ash)
                }.tile()
            }.padding(1)
        }
    }
    func slider(_ label: String, _ data: Binding<Double>, _ limits: ClosedRange<Double>, _ caption: String)
        -> some View
    {
        HStack {
            Text(label).frame(width: 75, alignment: .leading)
            Slider(value: data, in: limits).accessibilityLabel(label)
            Text(caption).font(.caption).monospacedDigit().frame(width: 53, alignment: .trailing)
        }
    }
    func setting(_ title: String, _ toggle: Binding<Bool>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Toggle(title, isOn: toggle).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
    func choice(_ name: String, _ value: Binding<Int>, _ options: [Int], _ unit: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            Picker(name, selection: value) {
                ForEach(options, id: \.self) { n in Text(n == 0 ? "关闭" : "\(n)" + unit).tag(n) }
            }.labelsHidden().frame(width: 143)
        }
    }
}
