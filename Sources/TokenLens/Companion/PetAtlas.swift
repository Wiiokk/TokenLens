import AppKit
import Combine
import ImageIO
import SwiftUI

struct PetSprite: Decodable {
    let file: String
    var centerOffset: Double? = nil
    let w: CGFloat, h: CGFloat, dy: CGFloat
    let sourceWidth: Int, sourceHeight: Int, ms: Int
}
struct PetDance: Decodable, Identifiable {
    var id: String { key }
    let key: String, name: String, group: String
    let frames: [PetSprite]
    var thumbnail: PetSprite { frames[min(2, frames.count - 1)] }
    var span: Double { Double(frames.reduce(0) { $0 + $1.ms }) / 1000 }

    func sample(at seconds: Double) -> (index: Int, progress: Double) {
        let elapsed = seconds.isFinite ? max(0, seconds) : 0
        var ms = elapsed.truncatingRemainder(dividingBy: span) * 1000
        for (i, frame) in frames.enumerated() {
            if ms < Double(frame.ms) { return (i, ms / Double(frame.ms)) }
            ms -= Double(frame.ms)
        }
        return (0, 0)
    }
    func frame(at seconds: Double) -> PetSprite { frames[sample(at: seconds).index] }
}

final class PetAtlas {
    static let shared = PetAtlas()
    let root: URL, items: [PetDance], all: [String: PetDance]
    private let originalIndex: [String: PetDance]
    private let classic: [String: PetDance]
    func clip(_ key: String, plain: Bool) -> PetDance {
        if plain, let drawing = classic[key] { return drawing }
        return self[key]
    }
    private let images = NSCache<NSString, NSImage>()

    func original(_ key: String) -> PetDance? { originalIndex[key] }

    init() {
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        let folder = bundle.resourceURL!.appendingPathComponent("PetArt")
        root = folder
        // The atlas reuses frames across clips. Two directory listings replace
        // hundreds of synchronous file probes on the main thread at launch.
        func names(in directory: URL) -> [String] {
            (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        }
        let available = Set(names(in: folder) +
            names(in: folder.appending(path: "Inbetweens")).map { "Inbetweens/" + $0 })
        func dances(_ file: String) -> [PetDance] {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(file)),
                let decoded = try? JSONDecoder().decode([PetDance].self, from: data)
            else { return [] }
            return decoded.filter { dance in
                !dance.frames.isEmpty && dance.frames.allSatisfy {
                    $0.ms > 0 && $0.w > 0 && $0.h > 0 && $0.sourceWidth > 0 && $0.sourceHeight > 0
                        && available.contains($0.file)
                }
            }
        }
        var originals = dances("index.json")
        if !originals.contains(where: { $0.key == "idle" }) {
            originals.append(PetDance(key: "idle", name: "待机", group: "日常", frames: [
                PetSprite(file: "portrait-0.png", w: 0.63, h: 1, dy: 0, sourceWidth: 810, sourceHeight: 1281, ms: 3000)
            ]))
        }
        let base = Dictionary(originals.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        originalIndex = base
        // Alternate arrangements keep whole drawings. A missing or incomplete
        // replacement clip always falls back to the original performance.
        var sequence = originals
        func arrange(_ key: String, _ name: String, _ group: String, _ ms: Int, _ source: String, _ order: [Int]) {
            guard let art = base[source]?.frames, order.allSatisfy({ art.indices.contains($0) }) else { return }
            let weight = order.reduce(0) { $0 + art[$1].ms }
            var cumulative = 0, previous = 0
            let frames = order.map { index -> PetSprite in
                let f = art[index]
                cumulative += f.ms
                let end = cumulative * ms / weight
                defer { previous = end }
                return PetSprite(file: f.file, w: f.w, h: f.h, dy: f.dy, sourceWidth: f.sourceWidth,
                                 sourceHeight: f.sourceHeight, ms: end - previous)
            }
            sequence.append(PetDance(key: key, name: name, group: group, frames: frames))
        }
        arrange("think", "灵感闪现", "工作", 3300, "review", [0, 1, 2, 3, 4, 3, 2, 1, 0])
        arrange("ask", "等你输入", "工作", 2500, "waiting", [0, 1, 2, 3, 4, 3, 2, 1, 2, 3])
        arrange("permit", "等待授权", "工作", 2800, "bonus17-2", [0, 1, 2, 1, 2, 3, 2, 1])
        arrange("quota", "额度告急", "工作", 2600, "failed", [0, 1, 2, 3, 4, 5, 6, 5, 4, 3, 2, 1])
        arrange("coffee", "细品香茶", "茶歇", 3000, "bonus2-0", [0, 1, 2, 1, 2, 1, 2, 3])
        arrange("fish", "摇摇小兔", "雅趣", 2200, "bonus9-2", [0, 1, 2, 3, 2, 1, 2, 3])
        arrange("cake", "小口尝糕", "茶歇", 2300, "bonus10-0", [0, 1, 2, 1, 2, 3])
        arrange("memo", "写完啦", "工作", 2200, "bonus16-1", [0, 1, 2, 1, 2, 1, 2, 3])
        arrange("birthday", "纸鹤许愿", "节日", 3100, "bonus11-1", [0, 1, 2, 3, 2, 3])
        arrange("moon", "月夜远眺", "节日", 3400, "bonus11-2", [0, 1, 2, 3, 2, 1])
        arrange("carrot", "咬一颗糖", "茶歇", 2500, "bonus2-2", [0, 1, 2, 1, 2, 1, 2, 3])
        arrange("mail", "红封报喜", "工作", 2600, "bonus14-0", [0, 1, 2, 3, 2, 3])
        arrange("wink", "眨眼示意", "互动", 1900, "bonus12-1", [0, 1, 2, 1, 2, 1, 2, 3])
        arrange("sneeze", "打喷嚏", "日常", 2900, "bonus4-0", [0, 1, 0, 1, 2, 3])
        arrange("peek", "仔细端详", "互动", 2600, "bonus17-2", [0, 1, 2, 3, 2, 1])
        arrange("nod", "点头应允", "互动", 1700, "bonus1-2", [0, 1, 2, 1, 2, 1])
        arrange("shake", "扭头拒绝", "互动", 1750, "bonus5-1", [0, 1, 2, 3, 2, 1])
        arrange("twirl", "旋步摆裙", "雅趣", 2100, "bonus8-0", [0, 1, 2, 3, 2, 1, 2, 3])
        arrange("wiggle", "云手摇摆", "日常", 2200, "bonus7-0", [0, 1, 2, 3, 2, 1])
        arrange("curtsey", "作揖谢幕", "雅趣", 2500, "bonus1-2", [0, 1, 2, 3, 2])
        arrange("breathe", "深呼吸", "日常", 4600, "bonus4-1", [0, 1, 2, 3, 2, 1])
        arrange("tiptoe", "踮脚平衡", "日常", 3200, "bonus7-1", [0, 1, 2, 3, 2, 1])
        arrange("shy", "掩袖害羞", "互动", 2800, "bonus5-0", [0, 1, 2, 1, 2, 1, 2, 3])
        arrange("kiss", "送你两颗心", "互动", 2300, "bonus1-0", [0, 1, 2, 1, 2, 3])
        arrange("rub", "困得眯眼", "日常", 3100, "bonus4-0", [0, 1, 2, 3, 2, 1, 2, 3])
        arrange("clap", "拍拍手", "互动", 1600, "bonus8-0", [0, 1, 0, 1, 0, 1])
        arrange("leap", "侧身跃起", "武艺", 1600, "jumping", [0, 1, 2, 3, 4])
        arrange("stretch", "压肩舒展", "日常", 3200, "bonus4-1", [0, 1, 2, 1, 2, 3])
        arrange("listen", "松松耳尖", "日常", 3100, "bonus12-0", [0, 1, 2, 3, 2, 1])
        arrange("catchsnow", "哄小雪人", "节日", 3400, "bonus15-1", [0, 1, 2, 3, 2, 3, 2, 1])
        arrange("salute", "敬礼", "互动", 2200, "bonus17-0", [0, 1, 2, 3, 2, 1])
        arrange("skip", "原地踏步", "日常", 1550, "running-right", [0, 1, 2, 3, 4, 5, 6, 7])
        arrange("drift", "乘凉", "日常", 3400, "bonus6-0", [0, 1, 2, 1, 2, 1, 2, 3])
        arrange("flutter", "蝴蝶步", "雅趣", 2450, "bonus13-1", [0, 1, 2, 3, 2, 1, 2, 3])
        arrange("bow", "鞠躬道谢", "互动", 2200, "bonus1-2", [0, 1, 2, 3, 2, 1])

        classic = Dictionary(sequence.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let bridges = Dictionary(dances("bridges.json").map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        let resolved = sequence.map { bridges[$0.key] ?? $0 }
        all = Dictionary(resolved.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        items = resolved.filter { !["look", "portrait"].contains($0.key) }
        images.totalCostLimit = 32 * 1024 * 1024
    }

    @MainActor func thumbnail(_ key: String) -> NSImage {
        let dance = self[key]
        let file = key == "face" ? "face.png" : dance.frame(at: dance.span * 0.51).file
        // The sidebar and action grid do not need full-size desktop frames.
        let cacheKey = ("thumb:" + file) as NSString
        if let cached = images.object(forKey: cacheKey) { return cached }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 160,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithURL(root.appending(path: file) as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return image(file) }
        let thumb = NSImage(cgImage: cg, size: .zero)
        images.setObject(thumb, forKey: cacheKey, cost: cg.bytesPerRow * cg.height)
        return thumb
    }
    func image(_ name: String) -> NSImage {
        if let im = images.object(forKey: name as NSString) { return im }
        let file = root.appendingPathComponent(name)
        guard let im = NSImage(contentsOf: file) else { return NSImage(size: NSSize(width: 1, height: 1)) }
        images.setObject(im, forKey: name as NSString, cost: Int(im.size.width * im.size.height * 4))
        return im
    }
    subscript(_ key: String) -> PetDance { all[key] ?? all["idle"]! }
}
final class PetPreferences: ObservableObject {
    let d: UserDefaults
    @Published var tempo: Int { didSet { d.set(tempo, forKey: "tempo") } }
    @Published var inbetweens: Bool { didSet { d.set(inbetweens, forKey: "inbetweens") } }
    @Published var curious: Bool { didSet { d.set(curious, forKey: "curious") } }
    @Published var tug: Bool { didSet { d.set(tug, forKey: "tug") } }
    @Published var fx: Bool { didSet { d.set(fx, forKey: "fx") } }
    @Published var eco: Bool { didSet { d.set(eco, forKey: "eco") } }
    @Published var follow: Bool { didSet { d.set(follow, forKey: "follow") } }
    @Published var chatter: Bool { didSet { d.set(chatter, forKey: "chatter") } }
    @Published var keepsakes: Bool { didSet { d.set(keepsakes, forKey: "keepsakes") } }
    @Published var events: Bool { didSet { d.set(events, forKey: "events") } }
    @Published var lens: Bool { didSet { d.set(lens, forKey: "lens") } }
    @Published var wander: Bool { didSet { d.set(wander, forKey: "wander") } }
    @Published var bubbles: Bool { didSet { d.set(bubbles, forKey: "bubbles") } }
    @Published var onlyFront: Bool { didSet { d.set(onlyFront, forKey: "onlyFront") } }
    @Published var locked: Bool { didSet { d.set(locked, forKey: "locked") } }
    @Published var prompts: Bool { didSet { d.set(prompts, forKey: "prompts") } }
    @Published var enabled: Bool { didSet { d.set(enabled, forKey: "enabled") } }
    @Published var scale: Double { didSet { d.set(scale, forKey: "scale") } }
    @Published var alpha: Double { didSet { d.set(alpha, forKey: "alpha") } }
    @Published var remind: Int { didSet { d.set(remind, forKey: "remind") } }
    @Published var low: Int { didSet { d.set(low, forKey: "low") } }
    @Published var budget: Int { didSet { d.set(budget, forKey: "budget") } }
    @Published var speed: Double { didSet { d.set(speed, forKey: "speed") } }
    @Published var favorites: [String] { didSet { d.set(favorites, forKey: "favorites") } }
    init(test: Bool = false) {
        let p = UserDefaults(suiteName: test ? "local.tokenlens.pet.demo" : "local.tokenlens.pet")!
        p.register(defaults: [
            "fx": true, "eco": false, "follow": true, "events": true, "lens": true, "wander": true,
            "bubbles": true, "chatter": true, "keepsakes": true,
            "onlyFront": false, "locked": false, "enabled": test || PetLogin.enabled, "prompts": true,
            "scale": 158.0, "alpha": 1.0, "remind": 0,
            "low": 15, "budget": 0, "speed": 1.0,
        ])
        d = p
        tempo = min(2, max(0, p.object(forKey: "tempo") as? Int ?? 1))
        inbetweens = p.object(forKey: "inbetweens") as? Bool ?? true
        curious = p.object(forKey: "curious") as? Bool ?? true
        tug = p.bool(forKey: "tug")
        fx = p.bool(forKey: "fx")
        eco = p.bool(forKey: "eco")
        follow = p.bool(forKey: "follow")
        chatter = p.bool(forKey: "chatter")
        keepsakes = p.bool(forKey: "keepsakes")
        events = p.bool(forKey: "events")
        lens = p.bool(forKey: "lens")
        wander = p.bool(forKey: "wander")
        bubbles = p.bool(forKey: "bubbles")
        onlyFront = p.bool(forKey: "onlyFront")
        locked = p.bool(forKey: "locked")
        enabled = p.bool(forKey: "enabled")
        prompts = p.bool(forKey: "prompts")
        scale = min(360, max(90, p.double(forKey: "scale")))
        alpha = max(0.35, min(1, p.double(forKey: "alpha")))
        remind = p.integer(forKey: "remind")
        low = p.integer(forKey: "low")
        budget = p.integer(forKey: "budget")
        speed = min(1.6, max(0.6, p.double(forKey: "speed")))
        favorites = p.stringArray(forKey: "favorites") ?? []
    }
}
struct PetFocusClock {
    var due: Date?
    var suspended = 0
    var total = 0
    var isActive: Bool { due != nil || suspended > 0 }
    var remaining: Int {
        if let due = due { return max(0, Int(ceil(due.timeIntervalSinceNow))) }
        return suspended
    }
    var label: String { String(format: "%02d:%02d", remaining / 60, remaining % 60) }
    mutating func start(_ seconds: Int) {
        due = Date().addingTimeInterval(TimeInterval(seconds))
        total = seconds
        suspended = 0
    }
    mutating func toggle() {
        if due == nil && suspended > 0 {
            due = Date().addingTimeInterval(TimeInterval(suspended))
            suspended = 0
        } else {
            suspended = remaining
            due = nil
        }
    }
}
