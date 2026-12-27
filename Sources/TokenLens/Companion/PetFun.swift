import AppKit
import SwiftUI

extension PetModel {
    var mood: String {
        if !waits.isEmpty { return tr("等你") }
        if focus.isActive { return tr("专注") }
        if fullness >= 90 { return tr("满足") }
        if fullness < 25 { return tr("嘴馋") }
        if count > 0 { return tr("认真") }
        return affection > 15 ? tr("黏人") : tr("好奇")
    }
    var caption: String {
        if pinned != nil { return tr("循环 · \(localizedLabel(atlas[playing].name))") }
        if count > 0 { return tr("陪你工作 · \(localizedLabel(atlas[playing].name))") }
        if playing == "idle" { return tr("小狐狸在等你呀") }
        return tr("小绫正在\(localizedLabel(atlas[playing].name))")
    }
    func bond() {
        affection = min(999999, affection + 1)
        if !test { prefs.d.set(affection, forKey: "bond") }
    }
}

struct PetSnack: Identifiable {
    let id: String
    let label: String
    let points: Int
    let response: String
    static let pantry = [
        PetSnack(id: "bonus2-1", label: tr("包子"), points: 24, response: tr("呼、呼……掰开就不烫啦。")),
        PetSnack(id: "bonus2-2", label: tr("糖葫芦"), points: 14, response: tr("酸得耳朵都竖起来啦！")),
        PetSnack(id: "bonus2-0", label: tr("热茶"), points: 5, response: tr("哈……爪爪也暖和了。")),
        PetSnack(id: "bonus10-0", label: tr("桃花糕"), points: 18, response: tr("花瓣粘到鼻尖了……")),
        PetSnack(id: "bonus10-1", label: tr("西瓜"), points: 13, response: tr("中间那一勺，你先！")),
        PetSnack(id: "bonus10-2", label: tr("奶茶"), points: 15, response: tr("嘬——最后一颗藏哪儿啦？")),
    ]
    static func favorite(hour: Int) -> Self {
        pantry[switchHour(hour)]
    }
    static func switchHour(_ hour: Int) -> Int {
        switch hour {
        case 6..<10: return 0
        case 10..<12: return 1
        case 12..<15: return 4
        case 15..<18: return 5
        case 18..<21: return 3
        default: return 2
        }
    }
    static func satiety(value: Int, elapsed: Double) -> Int {
        max(0, min(100, value) - Int(min(100, max(0, elapsed) / 720)))
    }
}
extension PetModel {
    var favoriteSnack: PetSnack { PetSnack.favorite(hour: Calendar.current.component(.hour, from: Date())) }
    var craving: String { fullness >= 90 ? tr("吃饱啦，想靠着你歇一会儿") : tr("今天想尝尝\(favoriteSnack.label)") }
    func updateHunger() {
        guard let date = prefs.d.object(forKey: "fedAt") as? Date else { return }
        let fresh = PetSnack.satiety(
            value: prefs.d.integer(forKey: "fullness"), elapsed: -date.timeIntervalSinceNow)
        if fresh != fullness { fullness = fresh }
    }
    func snack(_ key: String? = nil) {
        let food = PetSnack.pantry.first { $0.id == key } ?? favoriteSnack
        let full = fullness >= 90
        let favorite = food.id == favoriteSnack.id
        let repeatTreat = food.id == lastTreat
        lastTreat = food.id
        fullness = min(100, fullness + food.points)
        if !test {
            prefs.d.set(fullness, forKey: "fullness")
            prefs.d.set(Date(), forKey: "fedAt")
        }
        collect(.snack)
        play(food.id, manual: true)
        let phrase =
            full
            ? tr("呜，尾巴都要撑圆了……")
            : repeatTreat ? tr("真的最后一口，拉钩！")
            : favorite ? tr("哇！你怎么知道我在想\(food.label)！") : food.response
        say(phrase, seconds: 3.2)
        bond()
        effect("heart.fill")
    }
}
