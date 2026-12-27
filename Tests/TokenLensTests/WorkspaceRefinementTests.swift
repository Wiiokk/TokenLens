import AppKit
import SwiftUI
import Testing
@testable import TokenLens

@Suite(.serialized)
struct WorkspaceRefinementTests {
    @MainActor @Test func shortcutDestinationsHaveOneHomeAndNoImplicitComposer() throws {
        _ = NSApplication.shared
        let name = "lens.routes.tests." + UUID().uuidString
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        let pages = Page.monitor + Page.workspace + Page.analysis + Page.manage
        #expect(Set(pages).count == pages.count)
        #expect(Set(pages) == Set(Page.allCases.filter { $0 != .companion }))
        d.set("hud", forKey: "page")
        d.set("sessions", forKey: "hud.workspaceSection")
        let nav = PageNavigation(defaults: d)
        #expect(nav.displayed == .sessions && nav.modes.session == .timeline)
        #expect(d.object(forKey: "hud.workspaceSection") == nil)
        nav.modes.session = .history
        #expect(nav.modes.usesRange(on: .sessions))
        var calls = 0
        for item in AgentSection.allCases {
            let previous = nav.selected
            nav.openWorkspace(item) { calls += 1 }
            switch item {
            case .appearance:
                #expect(nav.displayed == previous && d.string(forKey: "settingsTab") == "hud")
            case .sessions:
                #expect(nav.displayed == .sessions && nav.modes.session == .timeline)
                #expect(!nav.modes.usesRange(on: .sessions))
            case .compose: #expect(nav.displayed == .hud && nav.modes.agent == .compose)
            case .inbox: #expect(nav.displayed == .hud && nav.modes.agent == .tasks)
            case .metrics: #expect(nav.displayed == .activity && nav.modes.byProject)
            case .library: #expect(nav.displayed == .sources && nav.modes.source == .library)
            }
        }
        #expect(calls == 1)
        for old in ["compose", "appearance", "inbox"] {
            d.set("hud", forKey: "page")
            d.set(old, forKey: "hud.workspaceSection")
            let renewed = PageNavigation(defaults: d)
            #expect(renewed.displayed == .hud && renewed.modes.agent == .tasks)
        }
        #expect(PetTab.allCases.count == 4)
        #expect(PetTab(rawValue: "设置") == nil)
    }

    @Test func shortReactionsDoNotRepeatAtBagBoundaries() {
        var voice = PetMoments()
        var last: String?
        for _ in 0..<25 {
            var current = Set<String>()
            for _ in 0..<4 {
                let phrase = voice.line(.catchMouse)
                #expect(phrase != last && !phrase.isEmpty)
                #expect(current.insert(phrase).inserted)
                last = phrase
            }
        }
        var picked = Set<Int>()
        for _ in 0..<8 { picked.insert(voice.pat().0) }
        #expect(picked == Set(0..<8))
    }

    @Test func momentsRequireLiveEvidenceAndRespectQuietPeriods() {
        var voice = PetMoments()
        func sample(_ time: Double, count: Int = 1, requests: Int = 10, boost: Bool = false,
                    scope: UsageScope = .all, allowed: Bool = true, hour: Int = 12) -> PetMoments.Cue? {
            voice.observe(.init(tasks: count, requests: requests, scope: scope, boosted: boost),
                          at: time, hour: hour, allowed: allowed)
        }
        let first = sample(0, count: 3, requests: 2000, boost: true)
        #expect(first == nil)
        let reset = sample(1, requests: 2)
        #expect(reset == nil)
        let restored = sample(2, requests: 502)
        #expect(restored == nil)
        let newScope = sample(3, requests: 515, scope: .antigravity)
        #expect(newScope == nil)
        let quiet = sample(4, requests: 515, scope: .antigravity, allowed: false)
        #expect(quiet == nil)
        let rapid = sample(6, requests: 527, scope: .antigravity)
        #expect(rapid == .sprint)
        let cool = sample(10, count: 2, requests: 528, boost: true, scope: .antigravity)
        #expect(cool == nil)
        let afterSleep = sample(400, count: 1)
        #expect(afterSleep == nil)
        let duet = sample(401, count: 2)
        #expect(duet == .duet)
        let wake = sample(900, count: 0)
        #expect(wake == nil)
        for t in stride(from: 960, to: 1620, by: 60) {
            let idle = sample(Double(t), count: 0, hour: 23)
            #expect(idle == nil)
        }
        let night = sample(1620, count: 0, hour: 23)
        #expect(night == .night)
        let noRepeat = sample(1621, count: 0, hour: 23)
        #expect(noRepeat == nil)
        let reply = voice.reply(at: 1700)
        let simultaneous = voice.reply(at: 1701)
        #expect(reply && !simultaneous)
    }

    @Test func silentMomentsAreNotReplayedAfterFocus() {
        var voice = PetMoments()
        let start = PetMoments.Sample(tasks: 0, requests: 0, scope: .all, boosted: false)
        let busy = PetMoments.Sample(tasks: 2, requests: 60, scope: .all, boosted: true)
        _ = voice.observe(start, at: 0, hour: 12, allowed: true)
        let muted = voice.observe(busy, at: 10, hour: 12, allowed: false)
        let after = voice.observe(busy, at: 11, hour: 12, allowed: true)
        #expect(muted == nil && after == nil)
        _ = voice.observe(start, at: 12, hour: 12, allowed: true)
        let hint = voice.observe(busy, at: 13, hour: 12, allowed: true)
        #expect(hint == .boost)
    }

    @Test func stickersAreDailyIdempotentAndStoreOnlyGlyphIDs() throws {
        let today = Calendar.current.startOfDay(for: Date())
        var pocket = PetPocket(day: today)
        let earned = pocket.receive(.paper)
        let repeated = pocket.receive(.paper)
        #expect(earned && !repeated)
        let data = try JSONEncoder().encode(pocket)
        let fields = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(fields.keys) == Set(["day", "stamps"]))
        #expect(fields["stamps"] as? [Int] == [PetSticker.paper.rawValue])
        #expect(PetPocket.read(data, on: today) == pocket)
        let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: today))
        #expect(PetPocket.read(data, on: tomorrow).stamps.isEmpty)
        #expect(PetPocket.read(Data(), on: today).stamps.isEmpty)
    }

    @MainActor @Test func allStickerActionsAreRealSmallCachedSprites() {
        for stamp in PetSticker.allCases {
            #expect(PetAtlas.shared[stamp.action].key == stamp.action)
            #expect(PetAtlas.shared.thumbnail(stamp.action) === PetAtlas.shared.thumbnail(stamp.action))
        }
    }
}
