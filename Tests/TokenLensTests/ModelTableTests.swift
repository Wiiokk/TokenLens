import AppKit
import SwiftUI
import Testing
@testable import TokenLens

struct ModelTableTests {
    @Test func narrowModelLabelsKeepVersionsAndVariantsDistinct() {
        let names = ["GPT-6.2 Astra", "GPT-6.2 Sol", "GPT-6.1 Sol", "GPT-6.1 Terra",
                     "Gemini 3.1 Flash", "Gemini 3.1 Flash Lite", "Gemini 3.1 Pro Preview",
                     "DeepSeek V4 Pro", "DeepSeek V4 Flash", "Codex 自动审查"]
        let labels = names.map(Fmt.compactModelName)
        #expect(Set(labels).count == names.count)
        #expect(labels[0].contains("6.2") && labels[0].hasSuffix("Astra"))
        #expect(labels[5].hasSuffix("Lite"))
        #expect(Fmt.compactModelName("experimental-Q7-special") == "experimental-Q7-special")
    }

    @MainActor @Test func nativeModelTablePreservesValuesSortAndColumnPreferences() throws {
        let _ = NSApplication.shared
        let key = "local.tokenlens.tests.model-table." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        var oldLayout = TableColumnCustomization<ModelRow>()
        oldLayout[visibility: "latency"] = .hidden
        let oldData = try JSONEncoder().encode(oldLayout)
        var legacy = try #require(JSONSerialization.jsonObject(with: oldData) as? [String: Any])
        let tokensKey = ["base": ["explicit": ["_0": "tokens"]]]
        let nameKey = ["base": ["explicit": ["_0": "name"]]]
        legacy["columnOrder"] = [tokensKey, nameKey]
        legacy["perColumnState"] = (legacy["perColumnState"] as? [Any] ?? []) +
            [tokensKey, ["currentWidth": 111.0, "visibility": ["automatic": [:]]]]
        defaults.set(try JSONSerialization.data(withJSONObject: legacy), forKey: "columns.models")
        let coordinator = ModelTable.Coordinator(defaults: defaults)
        let table = NSTableView(frame: NSRect(x: 0, y: 0, width: 920, height: 380))
        coordinator.install(table)
        let rows = [("Gamma", 300), ("Alpha", 200), ("Beta", 50)].map { name, tokens in
            var totals = Totals()
            totals.input = tokens
            return ModelRow(model: name, name: name, vendor: .openai, colorIndex: 0, totals: totals, priceNote: nil)
        }
        let style = ModelTable.Style(mono: true, units: .chinese, currency: .cny)
        coordinator.update(table, rows: rows, style: style, motion: false)
        #expect(table.numberOfRows == 3 && table.numberOfColumns == 15)
        #expect(table.tableColumns.first?.identifier.rawValue == "tokens" && table.tableColumns.first?.width == 111)
        #expect(coordinator.sorted.map(\.tokens) == [300, 200, 50])
        #expect(table.tableColumns.first { $0.identifier.rawValue == "latency" }?.isHidden == true)
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        table.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]
        #expect(coordinator.sorted.map(\.name) == ["Alpha", "Beta", "Gamma"])
        #expect(table.selectedRow == 2 && coordinator.sorted[table.selectedRow].name == "Gamma")
        table.sortDescriptors = [NSSortDescriptor(key: "tokens", ascending: true)]
        #expect(coordinator.sorted.map(\.tokens) == [50, 200, 300])
        let field = try #require(table.tableColumns.first { $0.identifier.rawValue == "tokens" })
        let cell = try #require(coordinator.tableView(table, viewFor: field, row: 0) as? ModelTable.ValueCell)
        #expect((cell.accessibilityValue() as? String) == Fmt.tokens(50))
        let contextMenu = try #require(table.headerView?.menu)
        contextMenu.performActionForItem(at: contextMenu.indexOfItem(withTitle: "总 Token"))
        #expect(field.isHidden && defaults.data(forKey: "modelTable.layout.v1") != nil)
        let reopened = NSTableView()
        let restored = ModelTable.Coordinator(defaults: defaults)
        restored.install(reopened)
        #expect(reopened.tableColumns.first { $0.identifier.rawValue == "tokens" }?.isHidden == true)
    }
}
