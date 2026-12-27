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
        case .pounce: return Self(id, "pounce", tr("抓鼠标"), tr("哎嘿，逮到啦！"), "cursorarrow.motionlines", 2.5)
        case .thinking: return Self(id, "think", tr("GPT 思考"), tr("唔……再给我一小会儿。"), "lightbulb.fill", 6.6)
        case .working: return Self(id, "memo", tr("执行任务"), tr("哒哒哒，爪子要冒烟啦。"), "keyboard.fill", 5.4)
        case .done: return Self(id, "bonus8-2", tr("任务完成"), tr("这轮收好啦，击掌！"), "checkmark.seal.fill", 4.05)
        case .input: return Self(id, "ask", tr("等待输入"), tr("有个问题，想听你说。"), "questionmark.bubble.fill", 7.5, alert: true)
        case .authorization: return Self(id, "permit", tr("等待授权"), tr("有一步，得等你来授权。"), "lock.shield.fill", 8.4, alert: true)
        case .multi:
            return Self(id, "waiting", tr("多条待回应"), tr("\(2) 个会话等你回应"), "bubble.left.and.bubble.right.fill", 7.8, alert: true)
        case .quota:
            return Self(id, "quota", tr("额度不足"), tr("可用额度还剩 5%"), "gauge.with.dots.needle.0percent", 7.8, alert: true)
        case .budget: return Self(id, "bonus3-2", tr("用量提醒"), tr("今天的用量到约好的刻度啦。"), "chart.bar.fill", 6.6, alert: true)
        case .failed:
            return Self(id, "failed", tr("任务失败"), tr("这步没走通……我陪你再看看。"), "exclamationmark.triangle.fill", 6.39, alert: true)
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
        case .favorite: message = tr("哇！你怎么知道我在想\(food.label)！")
        case .another: message = tr("真的最后一口，拉钩！")
        case .full: message = tr("呜，尾巴都要撑圆了……")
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

/// Use one glass surface per column. A separate effect per thumbnail would
/// make scrolling a large collection unnecessarily expensive.
private struct StudioButton: ButtonStyle {
    var active: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .contentShape(shape)
            .background(active ? PetInk.soft : PetInk.card, in: shape)
            .overlay(shape.strokeBorder(active ? PetInk.accent : Color.primary.opacity(0.07)))
            .opacity(configuration.isPressed ? 0.68 : 1)
            .accessibilityAddTraits(active ? .isSelected : [])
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
        GeometryReader { area in
            HStack(alignment: .top, spacing: 12) {
                StudioMonitor(m: m, debug: debug)
                    .frame(width: min(292, max(226, area.size.width * 0.32)))
                GlassCard(spacing: 12) {
                    GlassSegments("动作预览", selection: $tab, values: StudioTab.allCases) { $0.rawValue }
                        .frame(maxWidth: .infinity)
                    switch tab {
                    case .events: events
                    case .motions: motions
                    case .daily: daily
                    case .theater: theater
                    }
                }
            }
        }
        .tint(PetInk.accent)
    }

    private func sequence(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: "play.fill") }
            .buttonStyle(LensActionStyle()).controlSize(.small).fixedSize()
    }

    private var events: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    debug.play(.scenario(.pounce))
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "cursorarrow.motionlines").font(.title2)
                            .foregroundStyle(PetInk.accent).frame(width: 34, height: 34)
                            .background(PetInk.soft, in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text("扑向指针").font(.headline)
                            Text("使用虚拟指针，不影响鼠标操作。")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "play.fill").foregroundStyle(PetInk.accent)
                    }.padding(12)
                }.buttonStyle(StudioButton(active: debug.current?.id == "pounce"))
                CardHeader(title: "任务与用量", symbol: "waveform.path.ecg") {
                    sequence("连播一次任务") {
                        debug.play(PetScenario.workday.map(PetCue.scenario))
                    }
                }
                LazyVGrid(columns: [.init(.adaptive(minimum: 148), spacing: 8)], spacing: 8) {
                    ForEach(PetScenario.allCases.filter { $0 != .pounce }, id: \.self) { scenario in
                        scenarioButton(scenario)
                    }
                }
            }.padding(1)
        }.scrollBounceBehavior(.basedOnSize)
    }

    private func scenarioButton(_ scenario: PetScenario) -> some View {
        let cue = PetCue.scenario(scenario)
        let warning = scenario == .quota || scenario == .budget || scenario == .failed
        let color = warning ? PetInk.coral : cue.isAlert ? PetInk.amber : PetInk.accent
        return Button {
            debug.play(cue)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: cue.symbol).font(.headline).foregroundStyle(color)
                        .frame(width: 24, height: 24).background(color.opacity(0.10), in: Circle())
                    Text(cue.title).font(.headline)
                }
                Text(cue.message).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.86)
            }.padding(11).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(StudioButton(active: debug.current?.id == cue.id))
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
        return VStack(spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索动作", text: $query).textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }.buttonStyle(.plain).foregroundStyle(.secondary).help("清空搜索")
                    }
                }.padding(.horizontal, 9).frame(height: 27)
                    .background(Color.primary.opacity(0.055), in: Capsule())
                Picker("分类", selection: $category) {
                    ForEach(groups, id: \.self) { group in Text(group).tag(group) }
                }.labelsHidden().frame(width: 82)
                sequence("连播 \(choices.count) 组") { debug.play(choices.map(PetCue.action)) }
                    .disabled(choices.isEmpty)
            }
            if choices.isEmpty {
                ContentUnavailableView(
                    "没有匹配的动作", systemImage: "magnifyingglass",
                    description: Text("换个分类或清空关键词再试试。"))
            } else {
                ScrollView {
                    LazyVGrid(columns: [.init(.adaptive(minimum: 86), spacing: 8)], spacing: 8) {
                        ForEach(choices) { dance in
                            thumbnail(.action(dance), name: dance.name)
                        }
                    }.padding(1)
                }.scrollBounceBehavior(.basedOnSize).id([query, category])
            }
        }
    }

    private func thumbnail(_ cue: PetCue, name: String, height: CGFloat = 68) -> some View {
        Button {
            debug.play(cue)
        } label: {
            VStack(spacing: 4) {
                Image(nsImage: m.atlas.thumbnail(cue.key)).resizable().scaledToFit()
                    .frame(width: height, height: height).accessibilityHidden(true)
                Text(name).font(.callout.weight(.medium)).lineLimit(1).minimumScaleFactor(0.85)
            }.padding(.vertical, 8).frame(maxWidth: .infinity)
        }.buttonStyle(StudioButton(active: debug.current?.id == cue.id))
    }

    private var daily: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(title: "互动", symbol: "hand.tap")
                LazyVGrid(columns: [.init(.adaptive(minimum: 78), spacing: 8)], spacing: 8) {
                    ForEach(PetCue.daily) { cue in
                        Button {
                            debug.play(cue)
                        } label: {
                            VStack(spacing: 5) {
                                Image(systemName: cue.symbol).font(.title3).foregroundStyle(PetInk.accent)
                                    .frame(height: 18)
                                Text(cue.title).font(.callout.weight(.medium))
                            }.frame(maxWidth: .infinity).frame(height: 56)
                        }.buttonStyle(StudioButton(active: debug.current?.id == cue.id))
                    }
                }
                CardHeader(title: "投喂", symbol: "fork.knife") {
                    GlassSegments("投喂反应", selection: $appetite, values: PetCue.Appetite.allCases) { $0.rawValue }
                        .controlSize(.small).frame(maxWidth: 240)
                }
                LazyVGrid(columns: [.init(.adaptive(minimum: 79), spacing: 8)], spacing: 8) {
                    ForEach(PetSnack.pantry) { food in
                        thumbnail(.treat(food, when: appetite), name: food.label, height: 55)
                    }
                }
                CardHeader(title: "16 向追视", symbol: "eye") {
                    sequence("看一圈") { debug.play((0..<16).map { .look($0, duration: 0.45) }) }
                }
                ViewThatFits(in: .horizontal) {
                    directions(columns: 8).frame(minWidth: 8 * 54 + 7 * 8)
                    directions(columns: 4)
                }
            }.padding(1)
        }.scrollBounceBehavior(.basedOnSize)
    }

    private func directions(columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
            ForEach(0..<16, id: \.self) { n in
                Button {
                    debug.play(.look(n))
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: "arrow.up").font(.headline)
                            .rotationEffect(.degrees(Double(n) * 22.5)).foregroundStyle(PetInk.accent)
                        Text(PetCue.directions[n]).font(.caption)
                    }.frame(maxWidth: .infinity).frame(height: 53)
                }.buttonStyle(StudioButton(active: debug.current?.gaze == n))
            }
        }
    }

    private var theater: some View {
        VStack(spacing: 12) {
            CardHeader(title: "剧场连播", symbol: "theatermasks") {
                sequence("全部演出") {
                    debug.play(PetStory.all.flatMap { PetCue.story($0, atlas: m.atlas) })
                }
            }
            ScrollView {
                LazyVGrid(columns: [.init(.adaptive(minimum: 202), spacing: 8)], spacing: 8) {
                    ForEach(PetStory.all) { story in
                        Button {
                            debug.play(PetCue.story(story, atlas: m.atlas))
                        } label: {
                            HStack(spacing: 10) {
                                Image(nsImage: m.atlas.thumbnail(story.keys.first ?? "idle"))
                                    .resizable().scaledToFit().frame(width: 56, height: 70).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(story.title).font(.headline)
                                    Text(story.words.first ?? "").font(.callout).foregroundStyle(.secondary)
                                        .lineLimit(2)
                                    Label("\(story.keys.count) 幕", systemImage: "play.fill")
                                        .font(.caption).foregroundStyle(PetInk.accent)
                                }
                                Spacer(minLength: 0)
                            }.padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 96)
                        }.buttonStyle(StudioButton(active: debug.current?.title == story.title))
                    }
                }.padding(1)
            }.scrollBounceBehavior(.basedOnSize)
        }
    }
}

private struct StudioMonitor: View {
    @ObservedObject var m: PetModel
    @ObservedObject var debug: PetDebug
    private var cue: PetCue? { debug.current }

    var body: some View {
        GeometryReader { area in
            // Keep the AppKit canvas in its original coordinate space so the
            // virtual pointer stays aligned with the character at every size.
            let compact = area.size.height < 520
            let canvasHeight = max(150, area.size.height - (compact ? 270 : 300))
            let scale = max(0, min(1, canvasHeight / 270, (area.size.width - 28) / 224))
            ScrollView {
                VStack(spacing: compact ? 6 : 10) {
                    CardHeader(title: "预览", symbol: "play.rectangle") {
                        Text(cue == nil ? "就绪" : "播放中")
                            .font(.caption.weight(.semibold)).foregroundStyle(PetInk.accent)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(PetInk.soft, in: Capsule())
                    }
                    Spacer(minLength: 0)
                    ZStack {
                        Circle().fill(PetInk.soft).frame(width: 206, height: 206)
                        PetStudioPreview(m: m).frame(width: 224, height: 270).offset(y: -12)
                    }
                    .scaleEffect(scale)
                    .frame(width: 224 * scale, height: 270 * scale)
                    .accessibilityHidden(true)
                    VStack(spacing: 4) {
                        Text(cue?.title ?? m.atlas[m.playing].name).font(.title3.weight(.semibold))
                        Text(cue?.message ?? "选择动作开始预览")
                            .font(.callout).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
                    }
                    Spacer(minLength: 0)
                    progress
                    Divider()
                    controls
                }.padding(14).frame(maxWidth: .infinity, minHeight: area.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .lensSurface(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Text("速度").font(.callout)
                Slider(value: $debug.speed, in: 0.5...1.5, step: 0.25)
                    .disabled(cue?.pointer == true)
                    .accessibilityLabel("预览速度")
                Button {
                    debug.speed = 1
                } label: {
                    Text(String(format: "%g×", debug.rate)).font(.mono(11, weight: .semibold))
                        .foregroundStyle(PetInk.accent).frame(width: 40, height: 22)
                        .background(PetInk.soft, in: Capsule())
                }.buttonStyle(.plain).disabled(cue?.pointer == true).help("恢复原速")
            }
            HStack(spacing: 6) {
                if cue?.pointer == true {
                    Text("扑跳按原速播放").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Toggle("循环播放", isOn: $debug.loop)
                    .toggleStyle(.switch).controlSize(.small)
            }
            HStack(spacing: 8) {
                Button {
                    debug.replay()
                } label: {
                    Label("重播", systemImage: "arrow.counterclockwise").frame(maxWidth: .infinity)
                }.disabled(!debug.canReplay)
                Button {
                    debug.stop()
                } label: {
                    Text("恢复自动").frame(maxWidth: .infinity)
                }.disabled(cue == nil)
            }.buttonStyle(LensActionStyle())
        }
    }

    @ViewBuilder private var progress: some View {
        if let cue {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let elapsed = debug.elapsed(at: m.now)
                let left = max(0, (cue.duration - elapsed) / debug.rate)
                VStack(spacing: 5) {
                    ProgressView(value: min(1, elapsed / cue.duration))
                        .progressViewStyle(.linear).controlSize(.small)
                    HStack {
                        Text(debug.count > 1 ? "第 \(debug.index + 1) / \(debug.count) 段" : "本次播放")
                        Spacer()
                        Text(String(format: "剩余 %.1f 秒", left))
                    }.font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }.frame(height: 32)
        } else {
            HStack(spacing: 5) {
                Image(systemName: "waveform")
                Text(m.status).lineLimit(1)
            }.font(.callout).foregroundStyle(PetInk.accent).frame(height: 32)
        }
    }
}
