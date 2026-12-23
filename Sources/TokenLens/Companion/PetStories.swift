import SwiftUI

struct PetStory: Identifiable {
    let title: String
    let keys: [String]
    let words: [String]
    var id: String { title }
    init(_ name: String, _ line: String, _ script: String = "") {
        title = name
        keys = line.components(separatedBy: " ")
        words = script.isEmpty ? [] : script.components(separatedBy: "|")
    }
    static let all: [PetStory] = [
        PetStory(
            "小狐狸报到", "bonus17-0 bonus9-0 bonus12-0 bonus12-1 bonus12-2 bonus17-1",
            "今日份小狐狸，报到！|耳朵给你摸一下|诶，收不回来了！|猜猜我在哪|略略略|好啦，抱一下"),
        PetStory(
            "长安灯会", "bonus6-2 bonus8-1 bonus14-1 bonus13-2 bonus13-1 bonus14-0 bonus14-2",
            "灯市开张啦|咚咚锵！|小狮子来拜年|看我的空竹|再跳一支舞|接住这个福袋|新的一年，盆满钵满"),
        PetStory(
            "夜半偷吃", "bonus4-0 bonus17-2 bonus2-1 bonus10-2 bonus5-0 bonus9-2 bonus4-2",
            "困了，真的困了|等等，谁藏的包子？|就咬一小口|配一小口奶茶|不许告诉别人哦|小兔子也要睡了|呼……"),
        PetStory(
            "江湖切磋", "bonus1-2 bonus7-0 bonus7-1 bonus7-2 jumping bonus1-1", "在下小绫，请赐教|慢慢运气|看我的平衡术|出拳！|躲开啦|不分胜负，击个掌"
        ),
        PetStory(
            "花间小曲", "bonus9-1 bonus6-1 bonus13-0 bonus16-0 bonus8-0 bonus1-2",
            "一朵花换一首曲子|先来一段竹笛|再拨两下琵琶|戴上耳机，跟着节拍|轮到你一起跳啦|谢谢捧场"),
        PetStory(
            "夏日出游", "bonus15-0 bonus6-0 bonus10-1 bonus15-2 bonus16-2 bonus9-1",
            "撑起小伞，出发！|今天好热呀|西瓜最中间的给你|风来了，呼——|看镜头，三、二、一|带一朵花回家"),
        PetStory(
            "灵感失踪案", "bonus3-1 bonus5-2 bonus17-2 bonus16-1 bonus11-1 bonus8-2",
            "刚才写到哪儿了|灵感跑掉了！|桌子底下也没有|让我敲敲键盘|原来变成纸鹤了|抓到啦！"),
        PetStory(
            "写给星星", "bonus11-2 bonus3-0 bonus3-1 bonus11-1 bonus9-2 bonus1-0",
            "最亮那颗看见了吗|我查过书啦|把愿望悄悄写下来|折成一只纸鹤|和小兔一起等|星星说，收到啦"),
    ]
}
extension PetModel {
    func perform(_ s: PetStory) {
        guard !s.keys.isEmpty else { return }
        pinned = nil
        hidden = false
        presentPet()
        theater = s
        cue = 0
        nextCue()
    }
    func nextCue() {
        guard let s = theater else { return }
        guard cue < s.keys.count else {
            endStory()
            return
        }
        let key = s.keys[cue]
        selection = key
        let n = Int(ceil(1.62 / atlas[key].span))
        play(key, cycles: n)
        if cue < s.words.count { say(s.words[cue], seconds: activeUntil - now) }
        cue += 1
    }
    func endStory() {
        theater = nil
        activeUntil = 0
        tip = ""
        lastRandom = now
    }
}
struct PetTheaterMenu: View {
    @ObservedObject var m: PetModel
    let choices: [PetDance]
    var body: some View {
        if m.theater != nil {
            Button("停演") { m.endStory() }.buttonStyle(LingButton())
        } else {
            Menu("小剧场") {
                ForEach(PetStory.all) { s in Button(s.title) { m.perform(s) } }
                Divider()
                Button("连播当前分类") { m.perform(PetStory(m.group, choices.map { $0.key }.joined(separator: " "))) }
                    .disabled(choices.isEmpty)
            }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(PetInk.accent)
        }
    }
}
