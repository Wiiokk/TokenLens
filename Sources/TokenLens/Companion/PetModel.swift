import AppKit
import Combine
import SwiftUI

@MainActor
final class PetModel: ObservableObject {
    let prefs: PetPreferences
    let test: Bool
    lazy var atlas = PetAtlas.shared
    @Published var theater: PetStory?
    var cue = 0
    @Published private(set) var tab: PetTab = .home
    @Published var previewing = false

    func select(_ next: PetTab) {
        endPreview()
        if tab != next { tab = next }
        if next == .usage { refresh() }
    }

    func endPreview() {
        if previewing { previewing = false }
        debug.stop()
    }

    @Published var group = "全部"
    @Published var hidden = false
    @Published var connected = false
    @Published var classic = false
    @Published private(set) var autoStart = PetLogin.enabled
    @Published private(set) var updatingLogin = false
    @Published var data = PetStats()
    let statsCache = PetStats.Cache()

    @Published var focus = PetFocusClock()
    @Published var selection = "idle"
    @Published var playing = "idle"
    @Published var pinned: String?
    @Published var tip = ""
    @Published var error = ""
    @Published var loading = false
    @Published var composer = ""
    @Published var directory: URL?
    let debug = PetDebug()
    weak var studioPortrait: PetPortraitView?
    weak var portrait: PetPortraitView?
    @Published var focusMinutes = 25
    @Published var affection = 0
    var effect: (String) -> Void = { _ in }
    var resetPosition: () -> Void = {}
    var presentPet: () -> Void = {}
    var beginWalk: (Int, Double) -> Void = { _, _ in }
    var stopWalk: () -> Void = {}
    var activeUntil = 0.0, started = 0.0, bubbleUntil = 0.0, lastRandom = 0.0
    var action = "idle", loopFrame = 0

    let store: UsageStore
    @Published var waits: [AgentSignal] = []
    @Published var count = 0
    @Published var recentID: String?
    @Published var fullness = 64
    @Published var lastTreat = ""
    var phase: AgentSignal.Phase = .idle
    var showPreferences: () -> Void = {}
    var showDashboard: () -> Void = {}
    var showSession: (ConsentSession) -> Void = { _ in }
    var refreshRequested: () -> Void = {}
    var lastReminder = Date()
    var lastTick = Date.distantPast
    var lastRefresh = Date.distantPast
    var rhythm = PetWorkRhythm()
    var moments = PetMoments()
    @Published var pocket: PetPocket
    private var roll = Double.random(in: 0...1)
    private(set) var resting = false
    var gazeClock = 0.0
    var now: Double { ProcessInfo.processInfo.systemUptime }
    var status: String {
        if !waits.isEmpty { return waits.count == 1 ? tr("等你回应") : tr("\(waits.count) 个会话等你回应") }
        if focus.isActive { return tr("专注") + " " + focus.label }
        if count > 0 { return count == 1 ? tr("陪你工作") : tr("\(count) 个任务进行中") }
        if connected || classic { return tr("ChatGPT 已打开") }
        return tr("自在陪伴")
    }
    init(store: UsageStore, test: Bool = false) {
        self.store = store
        self.test = test
        let preferences = PetPreferences(test: test)
        prefs = preferences
        pocket = .read(test || !preferences.keepsakes ? nil : preferences.d.data(forKey: PetPocket.key),
                       on: Calendar.current.startOfDay(for: Date()))
        lastRandom = now
        affection = prefs.d.integer(forKey: "bond")
        updateHunger()
    }
    func refresh() {
        lastRefresh = Date()
        let next = prefs.lens ? PetStats.read(from: store, threadID: recentID, cache: statsCache) : PetStats()
        if data != next { data = next }
        if !test && prefs.enabled && prefs.lens { alertIfNeeded() }
    }
    func openAnswer(_ wait: AgentSignal) {
        let dest = wait.destination
        guard !test else { return }
        guard let url = dest.codexURL,
            let host = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex")
        else {
            showSession(dest)
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: host, configuration: .init()) { [weak self] _, err in
            if err != nil { Task { @MainActor in self?.showSession(dest) } }
        }
    }
    private var lastOutcome: Date = .now
    func updateActivity(_ agents: [AgentSignal], visible: Bool = true) {
        let asked = prefs.prompts ? agents.filter { $0.phase == .waiting } : []
        let real = prefs.events ? agents.filter { $0.phase != .waiting && $0.phase != .idle } : []
        let latest = real.max { $0.observed < $1.observed }
        if waits != asked { waits = asked }
        if count != real.count { count = real.count }
        if phase != (latest?.phase ?? .idle) { phase = latest?.phase ?? .idle }
        _ = rhythm.observe(asked.isEmpty ? phase : .waiting, at: now)
        // A timeout, hidden source or switch of account is not a successful turn.
        guard let reply = store.replies.items.first, reply.date > lastOutcome else { return }
        lastOutcome = reply.date
        guard visible, prefs.events, prefs.enabled, !hidden,
              (0..<90).contains(Date.now.timeIntervalSince(reply.date)), reply.outcome != .running else { return }
        if reply.outcome == .completed { collect(.paper) }
        guard asked.isEmpty, now >= activeUntil, now >= bubbleUntil, !focus.isActive, debug.current == nil,
              theater == nil, pinned == nil, !previewing, moments.reply(at: now) else { return }
        let cue: PetMoments.Cue
        switch reply.outcome {
        case .completed: play("bonus8-2"); cue = .finished
        case .failed: play("failed"); cue = .retry
        case .interrupted: play("bonus5-0"); cue = .paused
        case .running: return
        }
        if prefs.chatter { say(moments.line(cue), seconds: 4) }
    }
    func alertIfNeeded() {
        let today = String(Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970))
        let d = prefs.d
        if let low = data.remainingPercent, prefs.low > 0, low <= Double(prefs.low) {
            let k = today + "-" + String(prefs.low)
            if d.string(forKey: "lowAlert") != k {
                d.set(k, forKey: "lowAlert")
                if waits.isEmpty && theater == nil && pinned == nil { play("quota") }
                say(tr("小声提醒，额度还剩 ") + String(format: "%.1f%%", low), seconds: 5)
            }
        }
        if prefs.budget > 0 && data.total >= prefs.budget * 10000 {
            let k = today + "-" + String(prefs.budget)
            if d.string(forKey: "budgetAlert") != k {
                d.set(k, forKey: "budgetAlert")
                say(tr("今天的用量到约好的刻度啦。"), seconds: 5)
            }
        }
    }
    func say(_ msg: String, seconds: Double = 3, force: Bool = false) {
        guard prefs.bubbles || force else { return }
        tip = msg
        bubbleUntil = now + seconds
    }
    func play(_ key: String, cycles: Int = 1, manual: Bool = false) {
        if manual { debug.stop() }
        if manual && theater != nil { endStory() }
        if manual { tip = "" }
        if manual && key == "jumping" { effect("sparkle") }
        if manual {
            if !prefs.enabled { prefs.enabled = true }
            hidden = false
            selection = key
            pinned = nil
            presentPet()
        }
        stopWalk()
        action = key
        started = now
        let span = Double(cycles) * atlas[key].span / prefs.speed
        activeUntil = now + span
        lastRandom = now
    }
    func tap() {
        bond()
        effect("heart.fill")
        collect(.paw)
        let keys = ["bonus9-0", "bonus9-2", "bonus1-1", "bonus1-0", "bonus9-1", "bonus12-1", "bonus12-2", "bonus17-1"]
        let (index, line) = moments.pat()
        play(keys[index], manual: true)
        say(line)
    }
    func favorite(_ key: String) {
        if prefs.favorites.contains(key) {
            prefs.favorites.removeAll { $0 == key }
        } else {
            prefs.favorites.append(key)
        }
    }
    func oneSecond() {
        if Date().timeIntervalSince(lastTick) < 0.94 { return }
        lastTick = Date()
        if focus.due != nil {
            if focus.remaining == 0 {
                focus = PetFocusClock()
                play("bonus8-2")
                collect(.tea)
                say(moments.line(.rest), seconds: 8, force: true)
            } else {
                objectWillChange.send()
            }
        }
        if prefs.remind > 0 && !focus.isActive && waits.isEmpty && theater == nil && now >= bubbleUntil
            && Date().timeIntervalSince(lastReminder) > Double(prefs.remind * 60) {
            lastReminder = Date()
            play("bonus2-0")
            say(moments.line(.tea), seconds: 5, force: true)
        }
        updateHunger()
    }
    func choose(_ gaze: Int?) {
        let t = now
        if !tip.isEmpty && t > bubbleUntil { tip = "" }
        if t >= activeUntil && theater != nil { nextCue() }
        var key = "idle"
        if now < activeUntil {
            key = action
        } else if let k = pinned {
            key = k
        } else if !waits.isEmpty {
            key = waits.count == 1 ? "ask" : "waiting"
        } else if prefs.events && rhythm.busy {
            key = rhythm.action
        } else if let gaze {
            key = "look"
            if playing != "look" {
                loopFrame = gaze
                gazeClock = t
            }
            if t - gazeClock >= 0.085 {
                let delta = (gaze - loopFrame + 24) % 16 - 8
                if delta != 0 {
                    loopFrame = (loopFrame + (delta > 0 ? 1 : -1) + 16) % 16
                    gazeClock = t
                }
            }
        } else if focus.due != nil {
            key = "bonus3-0"
        } else if !hidden && prefs.enabled && t - lastRandom >= PetPacing.delay(prefs.tempo, roll: roll)
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        {
            lastRandom = t
            roll = Double.random(in: 0...1)
            let hour = Calendar.current.component(.hour, from: Date())
            let night = hour < 7 || hour >= 23
            let doWalk = prefs.wander && !night && Int.random(in: 0..<4) == 0
            if doWalk {
                let direction = Bool.random() ? 1 : -1
                key = direction == 1 ? "running-right" : "running-left"
                play(key, cycles: 2)
                beginWalk(direction, activeUntil - t)
            } else {
                let opts = night
                    ? ["bonus4-2", "bonus4-0", "bonus6-2", "bonus2-0"]
                    : ["bonus2-0", "bonus4-1", "bonus5-0", "bonus6-0", "bonus11-2", "bonus3-0", "bonus9-2"]
                key = opts.randomElement() ?? "bonus2-0"
                play(key)
            }
        }
        resting = t >= activeUntil && pinned == nil && theater == nil
        if key != "idle" && key != "look" { lastRandom = t }
        if key != playing {
            playing = key
            started = t
        }
    }
    func runTimer() {
        focus.start(focusMinutes * 60)
        say(moments.line(.focus))
    }
    func launch(_ id: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            error = "找不到对应应用，请检查安装位置。"
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) {
            [weak self] _, err in
            if let err = err { DispatchQueue.main.async { self?.error = err.localizedDescription } }
        }
    }
    func route(_ url: URL) {
        guard let host = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex") else {
            error = "没有找到支持此操作的 ChatGPT 桌面版。"
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: host, configuration: NSWorkspace.OpenConfiguration()) {
            [weak self] _, err in
            DispatchQueue.main.async {
                if let err = err { self?.error = err.localizedDescription } else { self?.say(tr("来啦，一起写点什么？")) }
            }
        }
    }
    func changeLogin(_ enable: Bool) {
        guard !test, !updatingLogin, autoStart != enable else { return }
        updatingLogin = true
        autoStart = enable
        Task { [weak self] in
            let result = await PetLogin.changeFromUI(enable)
            guard let self else { return }
            self.updatingLogin = false
            if !result.success {
                self.autoStart = result.enabled
                self.error = "未能修改自动启动。可在系统设置的登录项中查看 Token Lens。"
            }
        }
    }
}
