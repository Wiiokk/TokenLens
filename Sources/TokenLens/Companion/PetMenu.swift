import AppKit
import SwiftUI

extension PetController {
    func open(_ index: Int) {
        guard installed else { return }
        dismissCard()
        m.tab = index
        if index == 1 { m.refresh() }
        if hub == nil {
            let w = NSWindow(
                contentRect: NSMakeRect(0, 0, 762, 544),
                styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered,
                defer: false)
            w.title = "小绫 · 桌面伙伴"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.isMovableByWindowBackground = true
            w.isExcludedFromWindowsMenu = true
            w.center()
            w.delegate = self
            hub = w
        }
        if let hub, !(hub.contentView is NSHostingView<PetHouse>) {
            hub.contentView = NSHostingView(rootView: PetHouse(m: m, p: m.prefs))
        }
        if hub?.isMiniaturized == true { hub?.deminiaturize(nil) }
        NSApp.activate()
        hub?.makeKeyAndOrderFront(nil)
        visibility()
    }
    func menu() -> NSMenu {
        let menu = NSMenu()
        actions.removeAll()
        func add(_ title: String, _ symbol: String, _ block: @escaping () -> Void) {
            let b = NSMenuItem(title: title, action: #selector(invoke(_:)), keyEquivalent: "")
            b.target = self
            b.tag = actions.count
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            actions.append(block)
            menu.addItem(b)
        }
        let header = NSMenuItem(title: "小绫  ·  " + m.status, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        add("用量与投喂", "chart.bar") { [weak self] in self?.toggleCard() }
        menu.addItem(.separator())
        add("打开陪伴面板", "house") { [weak self] in self?.open(0) }
        add("动作图鉴", "square.grid.3x3") { [weak self] in self?.open(2) }
        let shows = NSMenuItem(title: "小剧场", action: nil, keyEquivalent: "")
        shows.image = NSImage(systemSymbolName: "theatermasks", accessibilityDescription: nil)
        let list = NSMenu()
        for story in PetStory.all {
            let b = NSMenuItem(title: story.title, action: #selector(invoke(_:)), keyEquivalent: "")
            b.target = self
            b.tag = actions.count
            actions.append { [weak self] in self?.m.perform(story) }
            list.addItem(b)
        }
        shows.submenu = list
        menu.addItem(shows)
        if m.theater != nil { add("结束演出", "stop.circle") { [weak self] in self?.m.endStory() } }
        add("日常陪伴", "sparkles") { [weak self] in self?.open(3) }
        add("给小绫投喂", "cup.and.saucer") { [weak self] in self?.m.snack() }
        add("新建 ChatGPT 对话", "square.and.pencil") { [weak self] in self?.m.route(PetRoutes.compose("")) }
        if let id = m.recentID, let u = PetRoutes.thread(id) {
            add("回到最近任务", "arrow.uturn.backward") { [weak self] in self?.m.route(u) }
        }
        add("打开 Token Lens", "chart.bar.xaxis") { [weak self] in self?.m.showDashboard() }
        menu.addItem(.separator())
        if m.pinned != nil { add("停止循环", "repeat") { [weak self] in self?.m.pinned = nil } }
        add(m.prefs.locked ? "恢复鼠标交互" : "鼠标穿透", "cursorarrow") { [weak self] in self?.m.prefs.locked.toggle() }
        add(m.hidden ? "显示小绫" : "暂时隐藏", "eye") { [weak self] in self?.m.hidden.toggle() }
        add("陪伴偏好", "gearshape") { [weak self] in self?.open(4) }
        add("关闭桌宠", "power") { [weak self] in self?.m.prefs.enabled = false }
        return menu
    }
    @objc func invoke(_ sender: NSMenuItem) {
        if sender.tag >= 0 && sender.tag < actions.count { actions[sender.tag]() }
    }
}
