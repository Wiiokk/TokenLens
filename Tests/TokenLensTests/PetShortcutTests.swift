import SwiftUI
import Testing
@testable import TokenLens

@MainActor
struct PetShortcutTests {
    @Test func companionUsesMainNavigationWithoutReplacingTheSavedPage() throws {
        let domain = "local.tokenlens.tests.routing." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let route = PageNavigation(defaults: defaults)
        route.select(.requests, at: 1)
        route.select(.companion, at: 1.01)
        #expect(route.displayed == .companion)
        #expect(route.selected == .companion)
        #expect(PageNavigation(defaults: defaults).displayed == .requests)
        let load = NavigationAnalysisLoad(page: .companion, generation: 1, recordsGeneration: -1)
        #expect(load.records == nil && load.detail == nil)
        route.select(.overview, at: 1.02)
        #expect(route.displayed == .overview)
    }

    @Test func leavingPreviewStopsRehearsalWithoutEnablingTheDesktopOrClearingDrafts() throws {
        let domain = "local.tokenlens.tests.preview." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = PetModel(store: UsageStore(settings: AppSettings(defaults: defaults), demo: true), test: true)
        let enabled = model.prefs.enabled
        defer { model.prefs.enabled = enabled }
        model.prefs.enabled = false
        model.composer = "Keep this draft"
        model.select(.actions)
        model.previewing = true
        model.debug.play(.scenario(.pounce))
        #expect(model.debug.current?.pointer == true)
        model.select(.usage)
        #expect(!model.previewing && model.debug.current == nil)
        #expect(model.tab == .usage && !model.prefs.enabled)
        #expect(model.composer == "Keep this draft")
    }

    @Test func allCompanionTabsFitTheMainWindow() throws {
        _ = NSApplication.shared
        let domain = "local.tokenlens.tests.tabs." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let settings = AppSettings(defaults: defaults)
        let model = PetModel(store: UsageStore(settings: settings, demo: true), test: true)
        let host = NSHostingController(rootView: PetHouse(m: model, p: model.prefs)
            .environment(settings).environment(model.store).environment(\.motionDisabled, true))
        for tab in PetTab.allCases {
            model.select(tab)
            for preview in tab == .actions ? [false, true] : [false] {
                model.previewing = preview
                for bounds in [CGSize(width: 714, height: 552), CGSize(width: 1240, height: 790)] {
                    let size = host.sizeThatFits(in: bounds)
                    #expect(size.width <= bounds.width + 1, "Width of \(tab), preview \(preview)")
                    #expect(size.height <= bounds.height + 1, "Height of \(tab), preview \(preview)")
                }
            }
        }
    }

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
