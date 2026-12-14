import AppKit
import SwiftUI
import Testing
@testable import TokenLens

struct RequestTableTests {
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
            UsageStore.feedItem(UsageTests().event(input: tokens), index: index, cost: nil, saved: 0)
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
