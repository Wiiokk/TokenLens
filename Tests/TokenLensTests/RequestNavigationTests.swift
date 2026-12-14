import AppKit
import Testing
@testable import TokenLens

struct RequestNavigationTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let book = PriceBook(rules: Pricing.defaults, usdToCny: 7, display: .cny)

    private func ledger() -> [UsageEvent] {
        (0..<3210).map { i in
            UsageTests().event(at: now.addingTimeInterval(Double(i / 2) - 4000))
        }
    }

    @Test func firstScreenAndFiltersUseTheSameLedgerIdentitiesAndCoverage() throws {
        let events = ledger()
        let costs = events.indices.map { i -> LedgerCharge in i.isMultiple(of: 7) ? .unknown : .complete(Double(i) / 100) }
        let interval = DateInterval(start: events[50].date, end: now)
        let snapshot = ExplorationSnapshot.build(events: events, costs: costs, metas: [:], interval: interval,
                                                 vendor: nil, book: book, now: now)
        let result = snapshot.newestRequests
        let searched = RequestLogResult.build(records: snapshot.records, book: book,
                                              query: .init(client: events[0].client), generation: 1)
        #expect(result.count > 3000)
        #expect(result.count == snapshot.records.count)
        #expect(result.tokens == searched.tokens && result.amount == searched.amount)
        #expect(result.rows.map(\.id) == searched.rows.map(\.id))
        #expect(Set(result.rows.map(\.id)).count == result.count)
        #expect(result.page(0).map(\.id) == Array(searched.rows.prefix(100)).map(\.id))
        let last = try #require(events.last)
        let live = UsageStore.feedItem(last, index: events.count - 1, cost: costs.last!, saved: 0)
        #expect(result.page(0).first?.id == live.id)
        #expect(snapshot.records.last?.feed.id == live.id)
        let oldest = try #require(snapshot.records.first)
        #expect(result.page(containing: oldest.id) == result.pageCount - 1)
        #expect(result.page(Int.max).last?.id == oldest.id)
        #expect(result.scope?.interval == interval)
        #expect(UsageStore.requestCSV(rows: result.rows, currency: .cny) == UsageStore.requestCSV(rows: searched.rows, currency: .cny))
    }

    @Test func returningSelectionRespectsPageBoundariesAfterSortingOrRefresh() throws {
        let events = ledger()
        let records = events.enumerated().map {
            ExplorationSnapshot.record($0.element, index: $0.offset, cost: .unknown, metas: [:], book: book)
        }
        let chronological = RequestLogResult.newestFirst(records: records, tokens: 0, amount: .init(), book: book,
                                                         scope: .init(interval: .init(start: events[0].date, end: now), vendor: nil))
        let filtered = RequestLogResult.build(records: records, book: book,
                                              query: .init(client: events[0].client), generation: 1)
        for result in [chronological, filtered] {
            for page in [0, 1, result.pageCount - 1] {
                let rows = result.page(page)
                for id in [try #require(rows.first?.id), try #require(rows.last?.id)] {
                    #expect(result.page(containing: id, preferring: page) == page)
                    #expect(result.page(containing: id, preferring: page + 1) == page)
                }
            }
            #expect(result.page(containing: "removed", preferring: 1) == nil)
            #expect(result.page(containing: "removed", preferring: Int.max) == nil)
        }
    }

    @Test func clickingTheInspectedRowTogglesWhileSelectingAnotherOpensIt() {
        var browser = RequestBrowserState()
        browser.activate("first")
        #expect(browser.selection == "first" && browser.showInspector)
        browser.activate("second")
        #expect(browser.selection == "second" && browser.showInspector)
        browser.activate("second")
        #expect(browser.selection == nil && !browser.showInspector)
        browser.activate("second")
        #expect(browser.selection == "second" && browser.showInspector)
        browser.select("second")
        #expect(browser.showInspector)
    }

    @Test func cancelledInspectorSkipsReadingThePreviousFile() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("fixture\n".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(UsageLoader.originalFile(url.path, kind: .codex) != nil)
        let read = await Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return UsageLoader.originalFile(url.path, kind: .codex)
        }.value
        #expect(read == nil)
    }

    @Test func lateDeepLinkReconcilesAfterRangeExpansionAndRefresh() throws {
        let events = ledger()
        let costs = events.map { _ in LedgerCharge.unknown }
        func result(_ end: Date) -> RequestLogResult {
            let records = events.enumerated().compactMap { index, event in
                event.date < end ? ExplorationSnapshot.record(event, index: index, cost: costs[index], metas: [:], book: book) : nil
            }
            return .newestFirst(records: records, tokens: 0, amount: .init(), book: book,
                                scope: .init(interval: .init(start: events[0].date, end: end), vendor: nil))
        }
        let narrow = result(events[10].date)
        let full = result(now)
        let target = try #require(full.page(8).first?.id)
        var state = RequestBrowserState()
        let pending = state.reconcile(narrow, target: target)
        #expect(!pending)
        let revealed = state.reconcile(full, target: target)
        #expect(revealed)
        #expect(state.page == 8 && state.selection == target && state.showInspector)
        state.showInspector = false
        let refreshed = state.reconcile(full, target: nil)
        #expect(!refreshed)
        #expect(state.selection == target && state.page == 8 && !state.showInspector)
        state.select(target)
        #expect(state.selection == target && state.page == 8 && state.showInspector)
        let removed = state.reconcile(narrow, target: nil)
        #expect(!removed)
        #expect(state.selection == nil && state.page == 0 && !state.showInspector)
    }
}
