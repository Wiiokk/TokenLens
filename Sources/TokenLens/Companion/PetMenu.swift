import AppKit
import SwiftUI

extension PetController {
    func open(_ tab: PetTab) {
        guard installed else { return }
        stopPounce()
        walking = nil
        m.lastRandom = m.now
        m.select(tab)
        shortcut.open()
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
        add("今日用量", "chart.bar") { [weak self] in self?.open(.usage) }
        menu.addItem(.separator())
        add("在 Token Lens 中打开", "house") { [weak self] in self?.open(.home) }
        add("动作图鉴", "square.grid.3x3") { [weak self] in self?.open(.actions) }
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
        add("日常陪伴", "sparkles") { [weak self] in self?.open(.daily) }
        add("给小绫投喂", "cup.and.saucer") { [weak self] in self?.m.snack() }
        add("新建 ChatGPT 对话", "square.and.pencil") { [weak self] in self?.m.route(PetRoutes.compose("")) }
        if let id = m.recentID, let u = PetRoutes.thread(id) {
            add("回到最近任务", "arrow.uturn.backward") { [weak self] in self?.m.route(u) }
        }
        add("返回控制台", "chart.bar.xaxis") { [weak self] in self?.m.showDashboard() }
        menu.addItem(.separator())
        if m.pinned != nil { add("停止循环", "repeat") { [weak self] in self?.m.pinned = nil } }
        add(m.prefs.locked ? "恢复鼠标交互" : "鼠标穿透", "cursorarrow") { [weak self] in self?.m.prefs.locked.toggle() }
        add(m.hidden ? "显示小绫" : "暂时隐藏", "eye") { [weak self] in self?.m.hidden.toggle() }
        add("陪伴偏好", "gearshape") { [weak self] in self?.m.showPreferences() }
        add("关闭桌宠", "power") { [weak self] in self?.m.prefs.enabled = false }
        return menu
    }
    @objc func invoke(_ sender: NSMenuItem) {
        if sender.tag >= 0 && sender.tag < actions.count { actions[sender.tag]() }
    }
}
