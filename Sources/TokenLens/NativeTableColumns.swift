import SwiftUI

/// A SwiftUI mount owns its container; the window keeps only the passive AppKit table.
@MainActor final class NativeTableCache<Delegate: AnyObject> {
    private var delegate: Delegate?
    private var scroll: NSScrollView?

    func coordinator(_ make: () -> Delegate) -> Delegate {
        if let delegate { return delegate }
        let result = make()
        delegate = result
        return result
    }

    func mount(_ make: () -> NSScrollView) -> NSView {
        let view = scroll ?? make()
        // Preserve the last viewport until SwiftUI supplies the new size. An intermediate
        // zero-sized clip view can reset the scroll offset and rebuild visible cells.
        let container = NSView(frame: CGRect(origin: .zero, size: view.frame.size))
        scroll = view
        view.removeFromSuperview()
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
        return container
    }
}

protocol NativeTableField {
    var id: String { get }
    var title: String { get }
    var minimum: CGFloat { get }
    var width: CGFloat { get }
    var hidden: Bool { get }
    var sortable: Bool { get }
}

/// The model and request tables share presentation, but keep separate defaults
/// keys, row types, comparators and legacy SwiftUI column preferences.
@MainActor final class NativeTableColumns: NSObject {
    private let defaults: UserDefaults
    private let key: String
    private var automaticWidths: [String: CGFloat] = [:]
    private(set) weak var table: NSTableView?

    init(defaults: UserDefaults, key: String) {
        self.defaults = defaults
        self.key = key
    }

    func install<Field: NativeTableField, Row: Identifiable>(
        in table: NSTableView, fields: [Field], row: Row.Type, legacyKeys: [String]
    ) {
        let saved = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([NativeTableColumnState].self, from: $0) }
            ?? NativeTableColumnState.legacy(row, from: defaults, keys: legacyKeys, fields: fields.map { ($0.id, $0.hidden) })
        let states = Dictionary(saved.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A removed column may have been the only visible one. Restore the
        // table's primary column without resetting the user's order or widths.
        let hasVisible = fields.contains { !(states[$0.id]?.hidden ?? $0.hidden) }
        let fallback = hasVisible ? nil : (fields.first { !$0.hidden } ?? fields.first)?.id
        var remaining = Dictionary(uniqueKeysWithValues: fields.map { ($0.id, $0) })
        let menu = NSMenu()
        automaticWidths.removeAll(keepingCapacity: true)
        // Old layouts may contain retired or duplicate IDs. Restore valid fields once,
        // then append new fields in their declared order.
        for id in saved.map(\.id) + fields.map(\.id) {
            guard let field = remaining.removeValue(forKey: id) else { continue }
            let column = NSTableColumn(identifier: .init(id))
            let state = states[id]
            column.title = field.title
            column.headerToolTip = field.title
            column.minWidth = field.minimum
            if let width = state?.width {
                column.width = max(field.minimum, width)
            } else {
                // Measure once on installation. The original Chinese widths already
                // include space for sorting in the compact layout.
                let headerWidth = AppLanguage.current == .chinese ? 0
                    : ceil(column.headerCell.cellSize.width) + (field.sortable ? 16 : 0)
                column.width = max(field.minimum, field.width, headerWidth)
                automaticWidths[id] = column.width
            }
            column.isHidden = id != fallback && (state?.hidden ?? field.hidden)
            if field.sortable { column.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true) }
            table.addTableColumn(column)
            let item = menu.addItem(withTitle: field.title, action: #selector(toggleColumn), keyEquivalent: "")
            item.target = self
            item.representedObject = column
            item.state = column.isHidden ? .off : .on
        }
        table.headerView?.menu = menu
        self.table = table
    }

    @objc private func toggleColumn(_ item: NSMenuItem) {
        guard let column = item.representedObject as? NSTableColumn, let table,
              column.isHidden || table.tableColumns.contains(where: { $0 !== column && !$0.isHidden }) else { return }
        column.isHidden.toggle()
        item.state = column.isHidden ? .off : .on
        save()
    }

    func save() {
        guard let table else { return }
        let layout = table.tableColumns.map { column in
            let id = column.identifier.rawValue
            // Reordering or hiding a column must not pin every default width to this language.
            let width = automaticWidths[id] == column.width ? nil : column.width
            return NativeTableColumnState(id: id, width: width, hidden: column.isHidden)
        }
        if let data = try? JSONEncoder().encode(layout) { defaults.set(data, forKey: key) }
    }
}

struct NativeTableColumnState: Codable {
    let id: String
    let width: CGFloat?
    let hidden: Bool

    static func legacy<Row: Identifiable>(_ row: Row.Type, from defaults: UserDefaults,
                                          keys: [String], fields: [(String, Bool)]) -> [Self] {
        let candidates = keys.lazy.compactMap { key -> (Data, TableColumnCustomization<Row>)? in
            guard let data = defaults.data(forKey: key),
                  let layout = try? JSONDecoder().decode(TableColumnCustomization<Row>.self, from: data) else { return nil }
            return (data, layout)
        }
        guard let (data, layout) = candidates.first else { return [] }
        // SwiftUI exposes visibility publicly. Read saved widths/order when the old encoded document supplies them.
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        func columnID(_ entry: Any) -> String? {
            if let id = entry as? String { return id }
            let key = (entry as? [String: Any])?["base"] as? [String: Any]
            return (key?["explicit"] as? [String: Any])?["_0"] as? String
        }
        var widths: [String: CGFloat] = [:]
        if let pairs = json["perColumnState"] as? [Any] {
            for i in stride(from: 0, to: pairs.count - pairs.count % 2, by: 2) {
                if let id = columnID(pairs[i]), let value = pairs[i+1] as? [String: Any],
                   let w = value["currentWidth"] as? NSNumber, w.doubleValue.isFinite { widths[id] = CGFloat(w.doubleValue) }
            }
        }
        let order = ((json["columnOrder"] ?? json["order"]) as? [Any] ?? []).compactMap(columnID)
        return (order + fields.map { $0.0 }.filter { !order.contains($0) }).compactMap { id in
            guard let (_, initiallyHidden) = fields.first(where: { $0.0 == id }) else { return nil }
            let visibility = layout[visibility: id]
            return Self(id: id, width: widths[id], hidden: visibility == .hidden || (visibility == .automatic && initiallyHidden))
        }
    }
}
