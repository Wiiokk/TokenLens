import AppKit
import Combine
import SwiftUI

enum PetScenario: String, CaseIterable {
    case pounce, thinking, working, done, input, authorization, multi, quota, budget, failed

    static let workday: [Self] = [.thinking, .working, .input, .authorization, .working, .done]
}

/// A cue has no session identifier, deep link or ledger values. Even a mock permission
/// request is just a performance, never an actionable AgentSignal.
struct PetCue: Identifiable, Equatable {
    enum Appetite: String, CaseIterable {
        case regular = "平常"
        case favorite = "最爱"
        case another = "再喂一次"
        case full = "吃饱了"
    }

    let id: String
    let key: String
    let title: String
    let message: String
    let symbol: String
    let duration: Double
    let isAlert: Bool
    let gaze: Int?

    var pointer: Bool { id == "pounce" }

    private init(
        _ id: String, _ key: String, _ title: String, _ message: String, _ symbol: String,
        _ duration: Double, alert: Bool = false, gaze: Int? = nil
    ) {
        self.id = id
        self.key = key
        self.title = title
        self.message = message
        self.symbol = symbol
        self.duration = duration
        isAlert = alert
        self.gaze = gaze
    }

    static func scenario(_ s: PetScenario) -> Self {
        let id = s.rawValue
        switch s {
        case .pounce: return Self(id, "pounce", "抓鼠标", "让我抱一下小箭头！", "cursorarrow.motionlines", 2.5)
        case .thinking: return Self(id, "think", "GPT 思考", "让我想想看……", "lightbulb.fill", 6.6)
        case .working: return Self(id, "memo", "执行任务", "正在敲键盘，马上好", "keyboard.fill", 5.4)
        case .done: return Self(id, "bonus8-2", "任务完成", "这轮忙完啦！", "checkmark.seal.fill", 4.05)
        case .input: return Self(id, "ask", "等待输入", "有个问题想问你", "questionmark.bubble.fill", 7.5, alert: true)
        case .authorization: return Self(id, "permit", "等待授权", "有一步需要你授权", "lock.shield.fill", 8.4, alert: true)
        case .multi:
            return Self(id, "waiting", "多条待回应", "2 个会话等你回应", "bubble.left.and.bubble.right.fill", 7.8, alert: true)
        case .quota:
            return Self(id, "quota", "额度不足", "可用额度还剩 5%", "gauge.with.dots.needle.0percent", 7.8, alert: true)
        case .budget: return Self(id, "bonus3-2", "用量提醒", "到今天的用量提醒线啦", "chart.bar.fill", 6.6, alert: true)
        case .failed:
            return Self(id, "failed", "任务失败", "刚才那一步没成功", "exclamationmark.triangle.fill", 6.39, alert: true)
        }
    }

    static func action(_ dance: PetDance) -> Self {
        if dance.key == "pounce" { return .scenario(.pounce) }
        let duration = dance.span
        return Self(
            "action-" + dance.key, dance.key, dance.name, dance.group + " · " + dance.name, "figure.stand",
            duration)
    }

    static let daily: [Self] = [
        Self("head", "bonus9-0", "摸摸头", "耳朵有点痒啦", "hand.tap.fill", 4.05),
        Self("hug", "bonus9-2", "长按抱抱", "抱紧一点，再抱一会儿", "heart.fill", 4.05),
        Self("flower", "bonus9-1", "送花", "这朵花送给你", "camera.macro", 4.05),
        Self("sleep", "bonus4-2", "抱枕打盹", "我就眯一小会儿", "moon.zzz.fill", 4.5),
        Self("water", "bonus2-0", "喝水提醒", "喝点水，看看远处", "drop.fill", 4.4),
        Self("focus", "bonus3-0", "进入专注", "一起专心一会儿", "timer", 4.4),
        Self("break", "bonus4-1", "专注结束", "专注结束，起来走走吧", "figure.walk", 3.9),
        Self("wake", "waving", "启动问候", "我来陪你啦！", "hand.wave.fill", 4.35),
        Self("drag", "running-right", "拖动", "带我去哪里呀？", "arrow.left.and.right", 3.3),
        Self("land", "jumping", "放下", "我站稳啦", "arrow.down.to.line", 3.54),
    ]

    static func treat(_ food: PetSnack, when appetite: Appetite = .regular) -> Self {
        let span = PetAtlas.shared[food.id].span
        let message: String
        switch appetite {
        case .regular: message = food.response
        case .favorite: message = "你怎么知道我想吃" + food.label + "！"
        case .another: message = "再来一小口就好～"
        case .full: message = "吃饱啦，剩下的给你留着。"
        }
        return Self(
            "snack-" + food.id + appetite.rawValue, food.id, "投喂" + food.label, message, "heart.fill", span)
    }

    static let directions = [
        "正上", "上偏右", "右上", "右偏上", "正右", "右偏下", "右下", "下偏右",
        "正下", "下偏左", "左下", "左偏下", "正左", "左偏上", "左上", "上偏左",
    ]

    static func look(_ direction: Int, duration: Double = 3) -> Self {
        let n = ((direction % 16) + 16) % 16
        return Self(
            "look-\(n)", "look", "追视 · " + directions[n], "往" + directions[n] + "看", "eye.fill", duration, gaze: n)
    }

    static func story(_ s: PetStory, atlas: PetAtlas) -> [Self] {
        s.keys.enumerated().map { index, key in
            let dance = atlas[key]
            let word = s.words.indices.contains(index) ? s.words[index] : dance.name
            return Self(
                "story-\(s.id)-\(index)", key, s.title, word, "theatermasks.fill",
                dance.span * ceil(1.65 / dance.span))
        }
    }
}

/// Driven by the controller's existing display clock. There is no second timer
/// for playback, and changing speed preserves the current pose and playhead.
@MainActor
final class PetDebug: ObservableObject {
    @Published private(set) var current: PetCue?
    @Published var loop = false
    @Published private var playbackRate = 1.0
    var speed: Double {
        get { playbackRate }
        set {
            let next = newValue.isFinite ? min(1.5, max(0.5, newValue)) : 1
            guard next != playbackRate else { return }
            if current != nil {
                let now = clock()
                offset = elapsed(at: now)
                anchor = now
            }
            playbackRate = next
        }
    }
    var rate: Double { current?.pointer == true ? 1 : speed }
    var onChange: (PetCue?) -> Void = { _ in }
    private let clock: () -> Double
    private var anchor = 0.0
    private var offset = 0.0
    private var playlist: [PetCue] = []
    private(set) var index = 0
    var count: Int { playlist.count }
    var canReplay: Bool { !playlist.isEmpty }

    init(clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.clock = clock
    }

    func elapsed(at t: Double) -> Double {
        guard current != nil else { return 0 }
        return offset + max(0, t - anchor) * rate
    }

    func play(_ cue: PetCue) { play([cue]) }

    func play(_ cues: [PetCue]) {
        guard !cues.isEmpty else { return }
        playlist = cues
        select(0, at: clock())
    }

    private func select(_ position: Int, at now: Double) {
        index = position
        anchor = now
        offset = 0
        current = playlist[index]
        onChange(current)
    }

    func replay() {
        guard canReplay else { return }
        select(0, at: clock())
    }

    func stop() {
        guard current != nil else { return }
        current = nil
        onChange(nil)
    }

    func tick(_ now: Double) {
        guard let cue = current, elapsed(at: now) >= cue.duration else { return }
        if index + 1 < count {
            select(index + 1, at: now)
        } else if loop {
            select(0, at: now)
        } else {
            stop()
        }
    }
}

private enum StudioInk {
    static let text = Color.primary
    static let muted = Color.secondary
    static let green = PetInk.accent
    static let mint = PetInk.soft
    static let gold = PetInk.amber
    static let coral = PetInk.coral
    static let paper = PetInk.paper
}

private struct StudioButton: ButtonStyle {
    var active = false
    var radius: CGFloat = 14

    func makeBody(configuration c: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        c.label
            .background(active ? StudioInk.mint : PetInk.card, in: shape)
            .overlay(
                shape.stroke(active ? StudioInk.green : StudioInk.text.opacity(0.10), lineWidth: active ? 1.45 : 1)
            )
            .contentShape(shape)
            .opacity(c.isPressed ? 0.65 : 1)
    }
}

private enum StudioTab: String, CaseIterable {
    case events = "工作情境"
    case motions = "动作库"
    case daily = "日常互动"
    case theater = "小剧场"
}

struct PetStudio: View {
    @ObservedObject var m: PetModel
    @ObservedObject var debug: PetDebug
    @ObservedObject private var prefs: PetPreferences
    @ViewState private var tab = StudioTab.events
    @ViewState private var category = "全部"
    @ViewState private var query = ""
    @ViewState private var appetite = PetCue.Appetite.regular

    init(m: PetModel, debug: PetDebug) {
        self.m = m
        self.debug = debug
        prefs = m.prefs
    }

    var body: some View {
        HStack(spacing: 0) {
            StudioMonitor(m: m, debug: debug)
                .frame(width: 288)
                .background(PetInk.portrait)
            VStack(alignment: .leading, spacing: 22) {
                GlassSegments("动作预览", selection: $tab, values: StudioTab.allCases) { item in
                    item == .motions ? item.rawValue + "  \(m.atlas.items.count)" : item.rawValue
                }.controlSize(.large)
                Group {
                    switch tab {
                    case .events: events
                    case .motions: motions
                    case .daily: daily
                    case .theater: theater
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Label("预览会暂时显示小绫，不会发送消息、授予权限或写入用量记录。", systemImage: "checkmark.shield")
                    .font(.caption).foregroundStyle(StudioInk.muted)
            }.padding(.horizontal, 26).padding(.top, 34).padding(.bottom, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(StudioInk.paper)
        }
        .frame(width: 900, height: 640)
        .foregroundStyle(StudioInk.text)
        .tint(StudioInk.green)
        .environment(m.store.settings)
        .environment(m.store)
        .preferredColorScheme(m.store.settings.theme.scheme)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 17, weight: .bold))
    }

    private func sequence(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: "play.fill")
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 10).frame(height: 26)
                .foregroundStyle(StudioInk.green)
                .background(StudioInk.mint, in: Capsule())
                .contentShape(Capsule())
        }.buttonStyle(.plain)
    }

    private var events: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                debug.play(.scenario(.pounce))
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "cursorarrow.motionlines").font(.title2)
                        .foregroundStyle(StudioInk.green).frame(width: 42, height: 42)
                        .background(StudioInk.mint, in: Circle())
                    VStack(alignment: .leading, spacing: 5) {
                        Text("扑向指针").font(.headline)
                        Text("用虚拟箭头预览小绫的扑跳，鼠标可以照常使用。")
                            .font(.callout).foregroundStyle(StudioInk.muted)
                    }
                    Spacer()
                    Image(systemName: "play.fill").foregroundStyle(StudioInk.green)
                }.padding(16)
            }.buttonStyle(StudioButton(active: debug.current?.id == "pounce"))
            HStack {
                heading("ChatGPT 与用量")
                Spacer()
                sequence("连播一次任务") {
                    debug.play(PetScenario.workday.map(PetCue.scenario))
                }
            }.padding(.top, 25).padding(.bottom, 12)
            LazyVGrid(columns: columns(3, gap: 10), spacing: 10) {
                ForEach(PetScenario.allCases.filter { $0 != .pounce }, id: \.self) { s in
                    scenarioButton(s)
                }
            }
        }
    }

    private func scenarioButton(_ s: PetScenario) -> some View {
        let cue = PetCue.scenario(s)
        let warning = s == .quota || s == .budget || s == .failed
        let color = warning ? StudioInk.coral : cue.isAlert ? StudioInk.gold : StudioInk.green
        return Button {
            debug.play(cue)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 9) {
                    Image(systemName: cue.symbol).font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(color).frame(width: 28, height: 28)
                        .background(color.opacity(0.09), in: Circle())
                    Text(cue.title).font(.system(size: 14, weight: .semibold))
                }
                Text(cue.message).font(.system(size: 12)).foregroundStyle(StudioInk.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }.padding(.horizontal, 15)
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 81)
        }.buttonStyle(StudioButton(active: debug.current?.id == cue.id))
    }

    private func columns(_ count: Int, gap: CGFloat = 8) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: gap), count: count)
    }

    private var actions: [PetDance] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return m.atlas.items.filter {
            (category == "全部" || category == $0.group || (category == "喜欢" && prefs.favorites.contains($0.key)))
                && (term.isEmpty || $0.name.localizedCaseInsensitiveContains(term)
                    || $0.key.localizedCaseInsensitiveContains(term))
        }
    }

    private var motions: some View {
        let choices = actions
        let groups = ["全部", "喜欢"] + Set(m.atlas.items.map(\.group)).sorted()
        return VStack(spacing: 14) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    TextField("搜索动作", text: $query).textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.plain).help("清空搜索")
                    }
                }.foregroundStyle(StudioInk.muted).padding(.horizontal, 10).frame(height: 31)
                    .background(StudioInk.text.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                Picker("分类", selection: $category) {
                    ForEach(groups, id: \.self) { group in Text(group).tag(group) }
                }.labelsHidden().frame(width: 100)
                sequence("连播 \(choices.count) 组") { debug.play(choices.map(PetCue.action)) }.disabled(
                    choices.isEmpty)
            }
            if choices.isEmpty {
                ContentUnavailableView(
                    "没有匹配的动作", systemImage: "magnifyingglass",
                    description: Text("换个分类或清空关键词再试试。"))
            } else {
                ScrollView {
                    LazyVGrid(columns: columns(5), spacing: 9) {
                        ForEach(choices) { dance in
                            thumbnail(.action(dance), name: dance.name)
                        }
                    }.padding(1)
                }.id([query, category])
            }
        }
    }

    private func thumbnail(_ cue: PetCue, name: String, height: CGFloat = 68) -> some View {
        Button {
            debug.play(cue)
        } label: {
            VStack(spacing: 3) {
                Image(nsImage: m.atlas.thumbnail(cue.key)).resizable().scaledToFit().frame(height: height)
                Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }.padding(.vertical, 7).frame(maxWidth: .infinity)
        }.buttonStyle(StudioButton(active: debug.current?.id == cue.id))
    }

    private var daily: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("触碰和陪伴")
            LazyVGrid(columns: columns(5), spacing: 8) {
                ForEach(PetCue.daily) { cue in
                    Button {
                        debug.play(cue)
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: cue.symbol).font(.system(size: 15)).foregroundStyle(StudioInk.green)
                                .frame(height: 18)
                            Text(cue.title).font(.system(size: 12, weight: .medium))
                        }.frame(maxWidth: .infinity).frame(height: 56)
                    }.buttonStyle(StudioButton(active: debug.current?.id == cue.id, radius: 12))
                }
            }
            HStack {
                heading("尝一口")
                Spacer()
                Picker("投喂反应", selection: $appetite) {
                    ForEach(PetCue.Appetite.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 269)
            }.padding(.top, 6)
            HStack(spacing: 8) {
                ForEach(PetSnack.pantry) { food in
                    thumbnail(.treat(food, when: appetite), name: food.label, height: 55)
                }
            }
            HStack {
                heading("16 向追视")
                Spacer()
                sequence("看一圈") {
                    debug.play((0..<16).map { .look($0, duration: 0.45) })
                }
            }.padding(.top, 6)
            LazyVGrid(columns: columns(8), spacing: 8) {
                ForEach(0..<16, id: \.self) { n in
                    Button {
                        debug.play(.look(n))
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "arrow.up").font(.system(size: 15, weight: .semibold))
                                .rotationEffect(.degrees(Double(n) * 22.5)).foregroundStyle(StudioInk.green)
                            Text(PetCue.directions[n]).font(.system(size: 11.5))
                        }.frame(maxWidth: .infinity).frame(height: 53)
                    }.buttonStyle(StudioButton(active: debug.current?.gaze == n, radius: 11))
                }
            }
        }
    }

    private var theater: some View {
        VStack(spacing: 12) {
            HStack {
                heading("剧场连播")
                Spacer()
                sequence("全部演出") {
                    debug.play(PetStory.all.flatMap { PetCue.story($0, atlas: m.atlas) })
                }
            }
            ScrollView {
                LazyVGrid(columns: columns(2, gap: 10), spacing: 10) {
                    ForEach(PetStory.all) { story in
                        Button {
                            debug.play(PetCue.story(story, atlas: m.atlas))
                        } label: {
                            HStack(spacing: 11) {
                                Image(nsImage: m.atlas.thumbnail(story.keys.first ?? "idle"))
                                    .resizable().scaledToFit().frame(width: 60, height: 74)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(story.title).font(.system(size: 15, weight: .bold))
                                    Text(story.words.first ?? "").font(.system(size: 12)).foregroundStyle(
                                        StudioInk.muted
                                    ).lineLimit(1)
                                    Label("\(story.keys.count) 幕", systemImage: "play.fill")
                                        .font(.system(size: 11, weight: .medium)).foregroundStyle(StudioInk.green)
                                }
                                Spacer(minLength: 0)
                            }.padding(.horizontal, 12).frame(maxWidth: .infinity).frame(height: 99)
                        }.buttonStyle(StudioButton(active: debug.current?.title == story.title))
                    }
                }.padding(1)
            }
        }
    }
}

private struct StudioMonitor: View {
    @ObservedObject var m: PetModel
    @ObservedObject var debug: PetDebug
    private var cue: PetCue? { debug.current }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text("动作预览").font(.system(size: 20, weight: .bold))
                Spacer()
                HStack(spacing: 6) {
                    Circle().frame(width: 6, height: 6)
                    Text(cue == nil ? "就绪" : "播放中")
                        .font(.system(size: 12, weight: .semibold))
                }.padding(.horizontal, 10).frame(height: 26).background(PetInk.card.opacity(0.75), in: Capsule())
                    .foregroundStyle(StudioInk.green)
            }
            Spacer(minLength: 6)
            ZStack {
                Circle().fill(PetInk.card.opacity(0.45)).frame(width: 218)
                Circle().stroke(PetInk.card.opacity(0.85), lineWidth: 1.3).frame(width: 236)
                Image(systemName: "sparkle").foregroundStyle(StudioInk.gold).font(.system(size: 18)).offset(
                    x: 93, y: -76)
                Image(systemName: "sparkle").foregroundStyle(.white).font(.system(size: 24)).offset(x: -108, y: 51)
                Ellipse().fill(StudioInk.green.opacity(0.12)).frame(width: 120, height: 10).blur(radius: 3).offset(
                    y: 113)
                PetStudioPreview(m: m).frame(width: 224, height: 270).offset(y: -18)
            }.frame(height: 270)
            Text(cue?.title ?? m.atlas[m.playing].name)
                .font(.system(size: 20, weight: .bold)).lineLimit(1)
            Text(cue?.message ?? "选择右侧任意情境或动作，立即预览。")
                .font(.system(size: 12.5)).foregroundStyle(StudioInk.muted)
                .multilineTextAlignment(.center).frame(height: 40)
            progress
            Spacer(minLength: 10)
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    Text("速度").font(.system(size: 13, weight: .medium))
                    Slider(value: $debug.speed, in: 0.5...1.5, step: 0.25)
                        .disabled(cue?.pointer == true)
                        .accessibilityLabel("预览速度")
                    Button {
                        debug.speed = 1
                    } label: {
                        Text(String(format: "%g×", debug.rate)).font(.system(size: 12, weight: .semibold))
                            .monospacedDigit().frame(width: 48, height: 24)
                            .foregroundStyle(StudioInk.green).background(PetInk.card.opacity(0.7), in: Capsule())
                    }.buttonStyle(.plain).disabled(cue?.pointer == true).help("恢复原速")
                }
                HStack {
                    if cue?.pointer == true {
                        Text("扑跳按原速播放")
                            .foregroundStyle(StudioInk.muted).font(.caption)
                    }
                    Spacer(minLength: 0)
                    Toggle("循环播放", isOn: $debug.loop)
                        .toggleStyle(.switch).controlSize(.small)
                }
            }.padding(14).lensSurface(in: RoundedRectangle(cornerRadius: 16))
            HStack(spacing: 9) {
                Button {
                    debug.replay()
                } label: {
                    Label("重播", systemImage: "arrow.counterclockwise").frame(maxWidth: .infinity)
                }.buttonStyle(LingButton()).disabled(!debug.canReplay)
                Button {
                    debug.stop()
                } label: {
                    Text("恢复自动").frame(maxWidth: .infinity)
                }.buttonStyle(LingButton(primary: true)).disabled(cue == nil)
            }.padding(.top, 16)
        }.padding(.horizontal, 22).padding(.top, 38).padding(.bottom, 24)
            .frame(maxHeight: .infinity)
    }

    @ViewBuilder private var progress: some View {
        if let cue {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let elapsed = debug.elapsed(at: m.now)
                let left = max(0, (cue.duration - elapsed) / debug.rate)
                VStack(spacing: 6) {
                    ProgressView(value: min(1, elapsed / cue.duration))
                        .progressViewStyle(.linear).controlSize(.small)
                    HStack {
                        Text(debug.count > 1 ? "第 \(debug.index + 1) / \(debug.count) 段" : "本次播放")
                        Spacer()
                        Text(String(format: "剩余 %.1f 秒", left))
                    }.font(.caption).monospacedDigit().foregroundStyle(StudioInk.muted)
                }
            }.frame(height: 36)
        } else {
            HStack(spacing: 5) {
                Image(systemName: "waveform")
                Text(m.status).lineLimit(1)
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(StudioInk.green)
                .frame(height: 36)
        }
    }
}
