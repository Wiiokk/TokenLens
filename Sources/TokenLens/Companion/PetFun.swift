import AppKit
import SwiftUI

extension PetModel {
    var mood: String {
        if !waits.isEmpty { return "等你" }
        if focus.isActive { return "专注" }
        if fullness >= 90 { return "满足" }
        if fullness < 25 { return "嘴馋" }
        if count > 0 { return "认真" }
        return affection > 15 ? "黏人" : "好奇"
    }
    var caption: String {
        if pinned != nil { return "循环 · " + atlas[playing].name }
        if count > 0 { return "陪你工作 · " + atlas[playing].name }
        if playing == "idle" { return "小狐狸在等你呀" }
        return "小绫正在" + atlas[playing].name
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
        PetSnack(id: "bonus2-1", label: "包子", points: 24, response: "小心烫！分你半个。"),
        PetSnack(id: "bonus2-2", label: "糖葫芦", points: 14, response: "酸得耳朵都竖起来啦！"),
        PetSnack(id: "bonus2-0", label: "热茶", points: 5, response: "你也记得喝口水呀。"),
        PetSnack(id: "bonus10-0", label: "桃花糕", points: 18, response: "花瓣粘到鼻尖了……"),
        PetSnack(id: "bonus10-1", label: "西瓜", points: 13, response: "最甜的那一口，留给你。"),
        PetSnack(id: "bonus10-2", label: "奶茶", points: 15, response: "咦？还有一颗珍珠。"),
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
    var craving: String { fullness >= 90 ? "吃饱啦，想靠着你歇一会儿" : "今天想尝尝" + favoriteSnack.label }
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
        play(food.id, manual: true)
        let phrase =
            full
            ? "吃饱啦，剩下的给你留着。" : repeatTreat ? "再来一小口就好～" : favorite ? "你怎么知道我想吃" + food.label + "！" : food.response
        say(phrase, seconds: 3.2)
        bond()
        effect("heart.fill")
    }
}
