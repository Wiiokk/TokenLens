import AppKit
import SwiftUI
import Testing
@testable import TokenLens

struct RequestTableTests {
    private let layoutKey = "requests.table.layout.v1"

    @MainActor @Test func dismantlingOldMountKeepsCurrentBindingsUntilPageCloses() throws {
        _ = NSApplication.shared
        let suite = "local.tokenlens.tests.request-mount." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let position = RequestTable.ScrollPosition()
        let old = RequestTable.Coordinator(defaults: defaults)
        let new = RequestTable.Coordinator(defaults: defaults)
        let first = RequestTable.makeScroll(coordinator: old)
        let current = RequestTable.makeScroll(coordinator: new)
        old.position = position
        new.position = position
        let rows = (0..<100).map { index in
            UsageStore.feedItem(UsageTests().event(input: index), index: index, cost: .unknown, saved: 0)
        }
        let oldTable = try #require(first.documentView as? RequestTable.RowsView)
        let newTable = try #require(current.documentView as? RequestTable.RowsView)
        let style = RequestTable.Style(mono: true, units: .chinese, currency: .cny)
        first.frame.size = CGSize(width: 450, height: 200)
        position.attach(first)
        old.update(oldTable, rows: rows, selected: nil, order: RequestLogQuery.newestOrder, style: style, animate: false)
        oldTable.scrollRowToVisible(35)
        let origin = first.documentVisibleRect.origin
        #expect(origin.y > 0)
        position.attach(current)
        let mounted = NSView()
        mounted.addSubview(current)
        current.frame.size = first.frame.size
        new.update(newTable, rows: rows, selected: nil, order: RequestLogQuery.newestOrder, style: style, animate: false)
        current.layoutSubtreeIfNeeded()
        #expect(current.documentVisibleRect.origin == origin)
        var selection: String?
        var sort: [KeyPathComparator<FeedItem>] = []
        new.setSelection = { selection = $0 }
        new.setOrder = { sort = $0 }
        new.fileForSession = { "/tmp/\($0).jsonl" }

        RequestTable.dismantleNSView(first, coordinator: old)
        new.setSelection?("new-request")
        new.setOrder?(RequestLogQuery.newestOrder)
        #expect(first.documentView !== current.documentView)
        #expect(current.superview === mounted && selection == "new-request")
        #expect(sort == RequestLogQuery.newestOrder && new.fileForSession?("new") == "/tmp/new.jsonl")

        RequestTable.dismantleNSView(current, coordinator: new)
        #expect(new.fileForSession == nil && new.setOrder == nil && new.setSelection == nil)
    }

    @MainActor @Test func arrivalsShiftRetainedRowsWithoutChangingInspectedRequest() throws {
        _ = NSApplication.shared
        let suite = "local.tokenlens.tests.requests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = RequestTable.Coordinator(defaults: defaults)
        let scroll = RequestTable.makeScroll(coordinator: coordinator)
        let table = try #require(scroll.documentView as? RequestTable.RowsView)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let rows = (0..<105).reversed().map { i in
            UsageStore.feedItem(UsageTests().event(at: date.addingTimeInterval(Double(i)), input: i),
                                index: i, cost: .unknown, saved: 0)
        }
        let context = RequestTable.LiveScope(query: RequestLogQuery(), scope: .init(
            interval: .init(start: date, duration: 1000), vendor: nil))
        let style = RequestTable.Style(mono: true, units: .chinese, currency: .cny)
        let older = Array(rows.suffix(100)), newer = Array(rows.prefix(100))
        let chosen = older[3].id
        var changes = 0
        coordinator.setSelection = { _ in changes += 1 }
        func update(_ items: [FeedItem]) {
            coordinator.update(table, rows: items, selected: chosen, order: RequestLogQuery.newestOrder,
                               style: style, animate: false, liveScope: context)
        }
        update(older)
        #expect(table.selectedRow == 3 && table.numberOfRows == 100)
        #expect(RequestTable.Coordinator.leadingArrivals(previous: older, incoming: newer) == 5)
        update(newer)
        #expect(table.selectedRow == 8 && table.numberOfRows == 100 && changes == 0)
        #expect(newer[table.selectedRow].id == chosen)
        let column = try #require(table.tableColumns.first { $0.identifier.rawValue == "input" })
        let first = try #require(coordinator.tableView(table, viewFor: column, row: 0))
        #expect(first.accessibilityValue() as? String == Fmt.tokens(104))
        #expect(RequestTable.Coordinator.leadingArrivals(previous: newer, incoming: older) == nil)
        #expect(RequestTable.Coordinator.leadingArrivals(previous: newer, incoming: newer) == nil)
        var revised = newer
        revised.swapAt(2, 3)
        #expect(RequestTable.Coordinator.leadingArrivals(previous: newer, incoming: revised) == nil)
        #expect(RequestTable.Coordinator.leadingArrivals(previous: [], incoming: [rows[0]]) == 1)
        #expect(RequestTable.Coordinator.leadingArrivals(previous: [rows[1]], incoming: [rows[0], rows[1]]) == 1)
    }

    @MainActor @Test func savedColumnsRestoreFirstOccurrenceAndAppendNewFieldsOnce() throws {
        _ = NSApplication.shared
        let suite = "local.tokenlens.tests.request-columns." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let saved: [NativeTableColumnState] = [
            .init(id: "retired", width: 120, hidden: false),
            .init(id: "cost", width: 143, hidden: false),
            .init(id: "model", width: 153, hidden: true),
            .init(id: "cost", width: 222, hidden: true),
            .init(id: "time", width: 1, hidden: false),
            .init(id: "input", width: nil, hidden: false)
        ]
        defaults.set(try JSONEncoder().encode(saved), forKey: layoutKey)
        let coordinator = RequestTable.Coordinator(defaults: defaults)
        let table = RequestTable.RowsView()
        table.columnAutoresizingStyle = .noColumnAutoresizing
        coordinator.install(table)
        defer { withExtendedLifetime(coordinator) {} }

        let fields = RequestTable.Field.all
        let restored = ["cost", "model", "time", "input"]
        let expected = restored + fields.map(\.id).filter { !restored.contains($0) }
        #expect(table.tableColumns.map { $0.identifier.rawValue } == expected)
        #expect(table.tableColumns[0].width == 143 && !table.tableColumns[0].isHidden)
        #expect(table.tableColumns[1].isHidden)
        #expect(table.tableColumns[2].width == RequestTable.Field.byID["time"]?.minimum)
        #expect(table.tableColumns[3].width == RequestTable.Field.byID["input"]?.width)
        #expect(!table.tableColumns[3].isHidden)
        let menu = try #require(table.headerView?.menu)
        #expect(menu.items.count == fields.count)
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "模型"))
        let data = try #require(defaults.data(forKey: layoutKey))
        let normalized = try JSONDecoder().decode([NativeTableColumnState].self, from: data)
        #expect(normalized.map(\.id) == expected)
        #expect(normalized[1].width == 153 && !normalized[1].hidden)
    }

    @MainActor @Test func allHiddenColumnsRecoverAndCannotHideTheLastVisibleColumn() throws {
        _ = NSApplication.shared
        let suite = "local.tokenlens.tests.request-visibility." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var saved = RequestTable.Field.all.reversed().map {
            NativeTableColumnState(id: $0.id, width: $0.width + 8, hidden: true)
        }
        saved.insert(.init(id: "retired", width: 100, hidden: false), at: 0)
        defaults.set(try JSONEncoder().encode(saved), forKey: layoutKey)
        let coordinator = RequestTable.Coordinator(defaults: defaults)
        let table = RequestTable.RowsView()
        table.columnAutoresizingStyle = .noColumnAutoresizing
        coordinator.install(table)
        defer { withExtendedLifetime(coordinator) {} }

        let menu = try #require(table.headerView?.menu)
        let time = try #require(menu.item(withTitle: "时间"))
        let model = try #require(menu.item(withTitle: "模型"))
        func visible() -> [String] { table.tableColumns.filter { !$0.isHidden }.map { $0.identifier.rawValue } }
        #expect(visible() == ["time"])
        #expect(time.state == .on && model.state == .off)
        #expect(table.tableColumns.map { $0.identifier.rawValue } == Array(RequestTable.Field.all.map(\.id).reversed()))
        #expect(table.tableColumns.last?.width == 126)
        menu.performActionForItem(at: menu.index(of: time))
        #expect(visible() == ["time"] && time.state == .on)
        menu.performActionForItem(at: menu.index(of: model))
        menu.performActionForItem(at: menu.index(of: time))
        #expect(visible() == ["model"] && time.state == .off)
        menu.performActionForItem(at: menu.index(of: model))
        #expect(visible() == ["model"] && model.state == .on)

        let reopened = RequestTable.RowsView()
        RequestTable.Coordinator(defaults: defaults).install(reopened)
        #expect(reopened.tableColumns.filter { !$0.isHidden }.map { $0.identifier.rawValue } == ["model"])
    }

    @MainActor @Test func invalidLayoutFallsBackToFirstDecodableSwiftUIPreference() throws {
        _ = NSApplication.shared
        let suite = "local.tokenlens.tests.request-legacy." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("invalid".utf8), forKey: layoutKey)
        defaults.set(Data("invalid".utf8), forKey: "older")
        var legacy = TableColumnCustomization<FeedItem>()
        legacy[visibility: "model"] = .hidden
        legacy[visibility: "input"] = .visible
        let encoded = try JSONEncoder().encode(legacy)
        defaults.set(encoded, forKey: "columns.requests.v2")
        let columns = NativeTableColumns(defaults: defaults, key: layoutKey)
        let table = RequestTable.RowsView()
        columns.install(in: table, fields: RequestTable.Field.all, row: FeedItem.self, legacyKeys: ["older", "columns.requests.v2"])
        #expect(table.tableColumns.first { $0.identifier.rawValue == "model" }?.isHidden == true)
        #expect(table.tableColumns.first { $0.identifier.rawValue == "input" }?.isHidden == false)
        #expect(defaults.data(forKey: "columns.requests.v2") == encoded)
    }

    @MainActor @Test func nativeSelectionSortAndContextActionsFollowTheRecord() throws {
        _ = NSApplication.shared
        let suite = "local.tokenlens.tests.requests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var oldLayout = TableColumnCustomization<FeedItem>()
        oldLayout[visibility: "model"] = .hidden
        defaults.set(try JSONEncoder().encode(oldLayout), forKey: "columns.requests.v2")
        let coordinate = RequestTable.Coordinator(defaults: defaults)
        let table = RequestTable.RowsView(frame: NSRect(x: 0, y: 0, width: 650, height: 360))
        coordinate.install(table)
        let rows = [13, 51, 17].enumerated().map { index, tokens in
            UsageStore.feedItem(UsageTests().event(input: tokens), index: index, cost: .unknown, saved: 0)
        }
        let style = RequestTable.Style(mono: true, units: .chinese, currency: .cny)
        let id = rows[1].id
        var writes = 0
        coordinate.setSelection = { _ in writes += 1 }
        coordinate.update(table, rows: rows, selected: id, order: RequestLogQuery.newestOrder, style: style, animate: false)
        #expect(writes == 0 && table.selectedRow == 1)
        #expect(table.numberOfColumns == 15 && table.numberOfRows == 3)
        #expect(table.tableColumns.first { $0.identifier.rawValue == "model" }?.isHidden == true)
        let column = try #require(table.tableColumns.first { $0.identifier.rawValue == "input" })
        let cell = try #require(coordinate.tableView(table, viewFor: column, row: 1))
        #expect(cell.accessibilityValue() as? String == Fmt.tokens(51))
        var sort: [KeyPathComparator<FeedItem>] = []
        coordinate.setOrder = { sort = $0 }
        table.sortDescriptors = [NSSortDescriptor(key: "input", ascending: false)]
        #expect(sort == [KeyPathComparator(\FeedItem.input, order: .reverse)])
        coordinate.update(table, rows: rows.sorted(using: sort), selected: id, order: sort, style: style, animate: false)
        #expect(table.selectedRow == 0 && writes == 0)
        coordinate.fileForSession = { _ in "/tmp/example.jsonl" }
        let menu = try #require(table.rowMenu?(0))
        #expect(menu.items.map(\.title) == ["拷贝会话 ID", "在访达中显示记录文件"])
        #expect(menu.items[0].representedObject as? String == rows[1].sessionId)
        let header = try #require(table.headerView?.menu)
        header.performActionForItem(at: header.indexOfItem(withTitle: "新输入"))
        #expect(!column.isHidden && defaults.data(forKey: "requests.table.layout.v1") != nil)
    }
}
