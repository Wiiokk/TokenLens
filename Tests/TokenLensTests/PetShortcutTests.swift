import SwiftUI
import Testing
@testable import TokenLens

@MainActor
struct PetShortcutTests {
    @Test func shortcutUsesOneActionAndDoesNotPublishAnimationFrames() {
        let shortcut = PetShortcut()
        var count = 0
        #expect(!shortcut.available)
        shortcut.open()
        #expect(count == 0)
        shortcut.connect { count += 1 }
        #expect(shortcut.available)
        shortcut.open()
        #expect(count == 1)
        func update(_ enabled: Bool = true, _ visible: Bool = true, locked: Bool = false,
                    waiting: Bool = false, focused: Bool = false, working: Bool = false) -> PetShortcut.Status {
            shortcut.update(enabled: enabled, visible: visible, locked: locked, waiting: waiting,
                            focused: focused, working: working)
            return shortcut.status
        }
        #expect(update(false, true, waiting: true) == .off)
        #expect(update(true, false, waiting: true) == .hidden)
        #expect(update(locked: true) == .locked)
        #expect(update(locked: true, waiting: true, focused: true) == .waiting)
        #expect(update(focused: true, working: true) == .focused)
        #expect(update(working: true) == .working)
        #expect(update() == .available)
        #expect(count == 1)
    }

    @Test func sidebarAndPickerUseBoundedThumbnails() throws {
        let atlas = PetAtlas.shared
        for key in ["face", "pounce", "idle"] {
            let image = atlas.thumbnail(key)
            #expect(image === atlas.thumbnail(key))
            let bitmap = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            #expect((2...160).contains(bitmap.width))
            #expect((2...160).contains(bitmap.height))
        }
    }

    @Test func cachedTotalsTrackNewScopeDayAndThread() async throws {
        let domain = "local.tokenlens.tests.companion." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = UsageStore(settings: AppSettings(defaults: defaults), demo: true)
        let cache = PetStats.Cache()
        for scope in [UsageScope.all, .antigravity, .vendor(.openai)] {
            store.selectScope(scope)
            let deadline = ContinuousClock.now.advanced(by: .seconds(12))
            while store.analysisGeneration == 0 || store.appliedRevision != store.revision {
                try #require(ContinuousClock.now < deadline)
                try await Task.sleep(for: .milliseconds(10))
            }
            let now = Date()
            let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: now))
            for time in [now, now, tomorrow, now] {
                let live = PetStats.read(from: store, now: time)
                let cached = PetStats.read(from: store, now: time, cache: cache)
                #expect(live == cached)
            }
            if case .range(let events, _, _, _) = store.rangeExport(),
               let id = events.last(where: { $0.client == .codex })?.sessionId {
                let thread = PetStats.read(from: store, threadID: id, now: now, cache: cache)
                #expect(thread == PetStats.read(from: store, threadID: id, now: now))
                #expect(PetStats.read(from: store, now: now, cache: cache).threadTokens == nil)
            }
        }
    }
}
