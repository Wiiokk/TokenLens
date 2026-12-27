import SwiftUI

/// No account, project or message in this interaction layer. It only sees
/// changes between live samples. Restoring an old ledger is not a milestone.
struct PetMoments {
    enum Cue: Hashable {
        case catchMouse, missMouse, tea, rest, focus, finished, retry, paused
        case morning, midday, evening, night, duet, sprint, boost, back, pet
    }
    struct Sample {
        let tasks: Int
        let requests: Int?
        let scope: UsageScope
        let boosted: Bool
    }
    private var previous: Sample?
    private var lastSeen = -Double.infinity
    private var groupStart: Double = 0
    private var recentCount = 0
    private var quietSince: Double?
    private var nextLine = -Double.infinity
    private var nextIdle = -Double.infinity
    private var lastReply = -Double.infinity
    private var decks = [Cue: [Int]]()
    private var prior = [Cue: Int]()

    /// One shuffled bag per situation. Don't repeat at a bag boundary either.
    mutating func pick(_ key: Cue, count: Int) -> Int {
        guard count > 1 else { return 0 }
        if decks[key]?.isEmpty != false {
            var deck = Array(0..<count).shuffled()
            if deck.last == prior[key] { deck.swapAt(0, count - 1) }
            decks[key] = deck
        }
        let index = decks[key]?.popLast() ?? 0
        prior[key] = index
        return index
    }

    mutating func pat() -> (Int, String) {
        let lines: [InterfaceText] = ["轻一点嘛，耳朵会痒。", "小兔说，也给它一下。", "啪！这回拍得好响。", "嘘，悄悄塞给你的。",
                     "这朵开得最好看，归你。", "猜猜我藏哪儿啦？", "嘿嘿，又上当啦。", "再靠一小会儿嘛。"]
        let index = pick(.pet, count: lines.count)
        return (index, tr(lines[index]))
    }

    mutating func line(_ cue: Cue) -> String {
        let lines: [InterfaceText]
        switch cue {
        case .catchMouse: lines = ["哎嘿，逮到啦！", "不许动，给我贴一下。", "这回是我赢，哼哼♪", "抓住啦！……那，再玩一次？"]
        case .missMouse: lines = ["咦？刚才明明在这儿……", "哎呀，扑了个空。", "这、这局不算！"]
        case .tea: lines = ["碰个杯？我喝一小口。", "茶刚好不烫啦，你也尝尝？", "咕嘟。到你啦！"]
        case .rest: lines = ["叮——下课！陪我伸个懒腰？", "时间到啦，去窗边透透气吧。", "这段收好啦。来，击个掌！"]
        case .focus: lines = ["我也把书翻好啦。开始吧！", "嘘——我在这儿陪你。", "好，尾巴也乖乖收起来。"]
        case .finished: lines = ["叮咚！有回音啦。", "这轮收好啦，击掌！", "写完啦，快来瞧瞧。", "等到啦！给你递过来。"]
        case .retry: lines = ["这步没走通……我陪你再看看。", "咦，卡住了。咱们一起瞧瞧？"]
        case .paused: lines = ["这轮停下啦。我先在这儿等你。", "先歇一歇也好呀。"]
        case .morning: lines = ["早呀。窗边那块阳光，分你一半。", "哈啊……你比我早醒一点点。", "今天第一口热茶，给你。"]
        case .midday: lines = ["云好像一只包子……有点馋了。", "刚刚打了个盹。你没看见吧？", "挪一点点，借我靠一会儿。"]
        case .evening: lines = ["今天的晚霞，要是桃子味就好了。", "要不要陪我数一会儿星星？", "我把灯留着，你慢慢来。"]
        case .night: lines = ["嘘，月亮都快睡着啦。", "我守着这儿。困了就歇会儿嘛。", "唔……尾巴借你盖一会儿。"]
        case .duet: lines = ["左耳听这边，右耳听那边！", "欸，两边都忙起来啦。", "一起开工？那我也挽袖子！"]
        case .sprint: lines = ["哒哒哒哒……耳朵都跟上拍子了！", "好快！我得用两只爪子记啦。"]
        case .boost: lines = ["坐稳啦，咻——！", "耳朵收好，起飞！", "跟上我呀，三、二、一！"]
        case .back: lines = ["回来啦？位置给你留着呢。", "你来啦。刚好，茶还热着。", "我才没等很久呢。"]
        case .pet: return pat().1
        }
        return tr(lines[pick(cue, count: lines.count)])
    }

    mutating func reply(at now: Double) -> Bool {
        guard now - lastReply >= 45 else { return false }
        lastReply = now
        nextLine = now + 90
        return true
    }

    mutating func observe(_ s: Sample, at now: Double, hour: @autoclosure () -> Int, allowed: Bool) -> Cue? {
        defer { previous = s; lastSeen = now }
        guard let old = previous, now >= lastSeen, now - lastSeen < 90, old.scope == s.scope else {
            groupStart = now
            recentCount = 0
            quietSince = s.tasks == 0 ? now : nil
            nextIdle = now + 12 * 60
            return nil
        }
        let idle = quietSince.map { now - $0 } ?? 0
        if s.tasks > 0 { quietSince = nil }
        else if old.tasks != 0 { quietSince = now }
        if now - groupStart > 90 || s.tasks == 0 {
            recentCount = 0
            groupStart = now
        }
        if let count = s.requests, let was = old.requests, s.tasks > 0, old.tasks > 0 {
            let delta = count - was
            if (0...20).contains(delta) { recentCount += delta }
            else { recentCount = 0; groupStart = now }
        }
        let sprint = recentCount >= 12
        if sprint { recentCount = 0; groupStart = now }
        guard allowed, now >= nextLine else { return nil }
        let cue: Cue
        if !old.boosted && s.boosted { cue = .boost }
        else if old.tasks < 2 && s.tasks >= 2 { cue = .duet }
        else if idle >= 8 * 60 && s.tasks > 0 { cue = .back }
        else if sprint { cue = .sprint }
        else if idle >= 12 * 60 && now >= nextIdle {
            switch hour() {
            case 6..<11: cue = .morning
            case 11..<17: cue = .midday
            case 17..<22: cue = .evening
            default: cue = .night
            }
            nextIdle = now + 25 * 60
        } else { return nil }
        nextLine = now + 6 * 60
        return cue
    }
}

enum PetSticker: Int, CaseIterable, Codable {
    case paper, tea, twin, snack, paw
    var title: String {
        switch self {
        case .paper: tr("纸鹤")
        case .tea: tr("热茶")
        case .twin: tr("双子星")
        case .snack: tr("桃花糕")
        case .paw: tr("爪印")
        }
    }
    var hint: String {
        switch self {
        case .paper: tr("陪你等到一条完成的回复")
        case .tea: tr("一起完成一次专注")
        case .twin: tr("同时陪伴两个运行中的任务")
        case .snack: tr("喂小绫一份点心")
        case .paw: tr("陪小绫玩一次")
        }
    }
    var action: String {
        switch self {
        case .paper: "bonus11-1"
        case .tea: "bonus2-0"
        case .twin: "bonus8-2"
        case .snack: "bonus10-0"
        case .paw: "bonus9-0"
        }
    }
}

struct PetPocket: Codable, Equatable {
    static let key = "ling.pocket.v1"
    let day: Date
    private(set) var stamps: Set<PetSticker> = []

    static func read(_ data: Data?, on day: Date) -> Self {
        if let data, let saved = try? JSONDecoder().decode(Self.self, from: data), saved.day == day {
            return saved
        }
        return Self(day: day)
    }

    mutating func receive(_ stamp: PetSticker) -> Bool {
        stamps.insert(stamp).inserted
    }
}

extension PetModel {
    func turnPage(_ date: Date = .now) {
        let today = Calendar.current.startOfDay(for: date)
        if pocket.day != today { pocket = PetPocket(day: today) }
    }
    func collect(_ stamp: PetSticker) {
        guard prefs.keepsakes, prefs.enabled, !hidden else { return }
        turnPage()
        guard !pocket.stamps.contains(stamp) else { return }
        var next = pocket
        guard next.receive(stamp) else { return }
        pocket = next
        if !test, let data = try? JSONEncoder().encode(next) { prefs.d.set(data, forKey: PetPocket.key) }
    }

    func noticeMoment(visible: Bool) {
        let t = now
        let attentive = visible && prefs.enabled && !hidden && prefs.events
        if prefs.keepsakes, attentive, count >= 2, !pocket.stamps.contains(.twin) { collect(.twin) }
        guard prefs.chatter && prefs.bubbles else { return }
        let quiet = !attentive || focus.isActive || !waits.isEmpty ||
            pinned != nil || theater != nil || debug.current != nil || t < activeUntil || t < bubbleUntil || previewing
        let sample = PetMoments.Sample(tasks: count, requests: prefs.lens && data.loaded ? data.requests : nil,
                                       scope: data.scope, boosted: store.boost.enabled)
        guard let cue = moments.observe(sample, at: t, hour: Calendar.current.component(.hour, from: Date()),
                                        allowed: !quiet) else { return }
        switch cue {
        case .boost: play("jumping"); effect("sparkle")
        case .duet: play("bonus1-2")
        case .sprint: play("bonus16-1")
        case .back: play("waving")
        case .morning: play("bonus2-0")
        case .midday: play("bonus5-0")
        case .evening: play("bonus11-2")
        case .night: play("bonus4-0")
        default: return
        }
        say(moments.line(cue), seconds: 4.5)
    }
}

/// The five miniature illustrations use the resident thumbnail cache.
struct PetPocketCard: View {
    @ObservedObject var m: PetModel
    @ViewState private var selected: PetSticker?
    var body: some View {
        let stamps = m.pocket.stamps
        GlassCard(spacing: 12) {
            CardHeader(title: tr("今日贴纸"), symbol: "sparkles") {
                Text("\(stamps.count) / \(PetSticker.allCases.count)").monospacedDigit().foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                ForEach(PetSticker.allCases, id: \.self) { stamp in
                    let earned = stamps.contains(stamp)
                    Button {
                        selected = stamp
                        if earned && m.prefs.enabled && !m.hidden && m.waits.isEmpty && !m.focus.isActive {
                            m.play(stamp.action, manual: true)
                            m.effect("sparkle")
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Image(nsImage: m.atlas.thumbnail(stamp.action))
                                .resizable().scaledToFit().frame(width: 44, height: 44)
                                .saturation(earned ? 1 : 0)
                                .opacity(earned ? 1 : 0.42)
                            Text(stamp.title).lineLimit(1).minimumScaleFactor(0.76).font(.caption)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .background(.primary.opacity(selected == stamp ? 0.095 : 0.035),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(alignment: .topTrailing) {
                            if earned {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.accent)
                                    .font(.caption).padding(4)
                            }
                        }
                    }.buttonStyle(.plain).help(stamp.hint)
                    .accessibilityLabel(stamp.title + " · " + stamp.hint)
                    .accessibilityValue(earned ? tr("已获得") : tr("未获得"))
                }
            }
            Text(selected?.hint ?? tr("点一下看收集方法，点亮后可以重播动作。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { m.turnPage() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in m.turnPage() }
    }
}
