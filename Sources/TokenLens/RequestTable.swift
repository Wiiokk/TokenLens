import AppKit
import SwiftUI

/// The enclosing query owns sorting and pagination. AppKit only mounts the visible cells of that page.
struct RequestTable: NSViewRepresentable {
    let rows: [FeedItem]
    @Binding var selection: String?
    @Binding var sortOrder: [KeyPathComparator<FeedItem>]
    let fileForSession: (String) -> String?
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled

    init(rows: [FeedItem], selection: Binding<String?>, sortOrder: Binding<[KeyPathComparator<FeedItem>]>,
         fileForSession: @escaping (String) -> String?) {
        self.rows = rows
        self._selection = selection
        self._sortOrder = sortOrder
        self.fileForSession = fileForSession
    }

    func makeCoordinator() -> Coordinator { Coordinator(defaults: settings.defaults) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        let table = RowsView()
        table.style = .plain
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.backgroundColor = .clear
        table.rowHeight = 25
        table.intercellSpacing = NSSize(width: 2, height: 1)
        table.allowsEmptySelection = true
        table.setAccessibilityLabel("请求明细")
        context.coordinator.install(table)
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? RowsView else { return }
        let coordinator = context.coordinator
        coordinator.setSelection = { selection = $0 }
        coordinator.setOrder = { sortOrder = $0 }
        coordinator.fileForSession = fileForSession
        coordinator.update(table, rows: rows, selected: selection, order: sortOrder,
                           style: .init(mono: settings.codeFont, units: settings.units, currency: settings.currency),
                           animate: !reduced && !disabled)
    }

    struct Style: Equatable {
        let mono: Bool
        let units: UnitStyle
        let currency: Currency
    }

    struct Field {
        let id: String, title: String
        let minimum: CGFloat, width: CGFloat
        let comparator: KeyPathComparator<FeedItem>
        let hidden: Bool
        let text: (FeedItem) -> String
        let number: ((FeedItem) -> Double?)?

        init(_ id: String, _ title: String, _ minimum: CGFloat, _ width: CGFloat, _ comparator: KeyPathComparator<FeedItem>,
             hidden: Bool = false, number: ((FeedItem) -> Double?)? = nil, text: @escaping (FeedItem) -> String) {
            self.id = id; self.title = title; self.minimum = minimum; self.width = width
            self.comparator = comparator; self.hidden = hidden; self.number = number; self.text = text
        }

        static func tokens(_ id: String, _ title: String, _ minimum: CGFloat, _ width: CGFloat,
                           _ key: KeyPath<FeedItem, Int> & Sendable, hidden: Bool = false) -> Self {
            Self(id, title, minimum, width, .init(key), hidden: hidden, number: { Double($0[keyPath: key]) }) {
                Fmt.tokens($0[keyPath: key])
            }
        }

        static let all = [
            Self("time", "时间", 88, 118, .init(\.date)) { RequestsPage.stamp($0.date) },
            Self("kind", "类型", 40, 56, .init(\.kindName)) { $0.kind.isHidden ? $0.kindName : "—" },
            Self("model", "模型", 90, 108, .init(\.model), text: \.model),
            Self("client", "工具", 70, 96, .init(\.clientName), hidden: true, text: \.clientName),
            Self("project", "项目", 80, 116, .init(\.project), text: \.project),
            tokens("ctx", "上下文", 44, 60, \.prompt),
            tokens("input", "新输入", 40, 56, \.input, hidden: true),
            tokens("read", "缓存读", 44, 60, \.cacheRead),
            tokens("write", "缓存写", 40, 56, \.cacheWrite, hidden: true),
            tokens("output", "输出", 40, 54, \.output),
            tokens("thinking", "思考", 40, 54, \.thinking),
            Self("hit", "命中", 36, 44, .init(\.hitRate), number: { $0.hitRate }) { Fmt.percent($0.hitRate, digits: 0) },
            Self("latency", "耗时", 40, 52, .init(\.latency), number: { $0.latencyMs.map(Double.init) }) {
                $0.latencyMs.map { String(format: "%.1fs", Double($0) / 1000) } ?? "—"
            },
            Self("speed", "速度", 40, 52, .init(\.speed), number: { $0.speed }) { $0.speed > 0 ? "\(Int($0.speed))/s" : "—" },
            Self("cost", "费用", 50, 70, .init(\.costValue), number: { $0.cost }) { RequestsPage.money($0.cost) }
        ]
        static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    }

    final class RowsView: NSTableView {
        var rowMenu: ((Int) -> NSMenu?)?
        override func menu(for event: NSEvent) -> NSMenu? {
            let index = row(at: convert(event.locationInWindow, from: nil))
            return index >= 0 ? rowMenu?(index) : super.menu(for: event)
        }
    }

    @MainActor final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource {
        let defaults: UserDefaults
        private weak var table: NSTableView?
        private var rows: [FeedItem] = []
        private var style: Style?
        private var syncing = false
        private let layoutKey = "requests.table.layout.v1"
        var setSelection: ((String?) -> Void)?
        var setOrder: (([KeyPathComparator<FeedItem>]) -> Void)?
        var fileForSession: ((String) -> String?)?

        init(defaults: UserDefaults) { self.defaults = defaults }

        func install(_ table: RowsView) {
            let saved = defaults.data(forKey: layoutKey).flatMap { try? JSONDecoder().decode([NativeTableColumnState].self, from: $0) }
                ?? NativeTableColumnState.legacy(FeedItem.self, from: defaults, keys: ["columns.requests.v2"],
                                                 fields: Field.all.map { ($0.id, $0.hidden) })
            let order = saved.compactMap { Field.byID[$0.id] } + Field.all.filter { f in !saved.contains { $0.id == f.id } }
            let menu = NSMenu()
            for field in order {
                let column = NSTableColumn(identifier: .init(field.id))
                let state = saved.first { $0.id == field.id }
                column.title = field.title
                column.minWidth = field.minimum
                column.width = max(column.minWidth, state?.width ?? field.width)
                column.isHidden = state?.hidden ?? field.hidden
                column.sortDescriptorPrototype = NSSortDescriptor(key: field.id, ascending: true)
                table.addTableColumn(column)
                let item = menu.addItem(withTitle: field.title, action: #selector(toggleColumn), keyEquivalent: "")
                item.target = self; item.representedObject = column; item.state = column.isHidden ? .off : .on
            }
            table.headerView?.menu = menu
            table.rowMenu = { [weak self] row in self?.menu(forRow: row) }
            self.table = table
            table.delegate = self
            table.dataSource = self
        }

        func update(_ table: NSTableView, rows: [FeedItem], selected: String?, order: [KeyPathComparator<FeedItem>],
                    style: Style, animate: Bool) {
            syncing = true
            defer { syncing = false }
            let descriptors = order.compactMap { original -> NSSortDescriptor? in
                var forward = original
                forward.order = .forward
                guard let field = Field.all.first(where: { $0.comparator == forward }) else { return nil }
                return NSSortDescriptor(key: field.id, ascending: original.order == .forward)
            }
            if descriptors != table.sortDescriptors { table.sortDescriptors = descriptors }
            let sameRows = rows.elementsEqual(self.rows) { $0.id == $1.id }
            let old = self.rows, oldStyle = self.style
            self.rows = rows
            self.style = style
            if !sameRows || oldStyle != style {
                table.reloadData()
            } else {
                let range = table.rows(in: table.visibleRect)
                if range.location != NSNotFound {
                    for index in range.location..<min(NSMaxRange(range), rows.count) where !rows[index].sameTableValues(as: old[index]) {
                        for (number, column) in table.tableColumns.enumerated() where !column.isHidden {
                            if let cell = table.view(atColumn: number, row: index, makeIfNecessary: false) as? ModelTable.ValueCell,
                               let field = Field.byID[column.identifier.rawValue] {
                                show(cell, row: rows[index], field: field, animate: animate)
                            }
                        }
                    }
                }
            }
            let index = selected.flatMap { id in rows.firstIndex { $0.id == id } } ?? -1
            if table.selectedRow != index {
                table.selectRowIndexes(index < 0 ? [] : IndexSet(integer: index), byExtendingSelection: false)
                if index >= 0 { table.scrollRowToVisible(index) }
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableViewSelectionDidChange(_ note: Notification) {
            guard !syncing, let index = table?.selectedRow else { return }
            setSelection?(rows.indices.contains(index) ? rows[index].id : nil)
        }

        func tableView(_ table: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
            guard !syncing else { return }
            let order = table.sortDescriptors.compactMap { d -> KeyPathComparator<FeedItem>? in
                guard let id = d.key, var cmp = Field.byID[id]?.comparator else { return nil }
                cmp.order = d.ascending ? .forward : .reverse
                return cmp
            }
            if !order.isEmpty { setOrder?(order) }
        }

        func tableView(_ table: NSTableView, viewFor column: NSTableColumn?, row index: Int) -> NSView? {
            guard let id = column?.identifier, let field = Field.byID[id.rawValue], rows.indices.contains(index) else { return nil }
            let cell = table.makeView(withIdentifier: id, owner: self) as? ModelTable.ValueCell ?? ModelTable.ValueCell()
            cell.identifier = id
            show(cell, row: rows[index], field: field, animate: false)
            return cell
        }

        private func show(_ cell: ModelTable.ValueCell, row: FeedItem, field: Field, animate: Bool) {
            let text = field.text(row)
            let color: NSColor
            switch field.id {
            case "time", "client": color = .secondaryLabelColor
            case "kind": color = row.kind.isHidden ? NSColor(row.kind == .background ? Palette.other : Palette.series[4]) : .tertiaryLabelColor
            default: color = .labelColor
            }
            cell.showText(id: row.id, text: text, number: field.number?(row), label: field.title,
                          mono: style?.mono ?? true, animate: animate, color: color,
                          dot: field.id == "model" ? NSColor(row.vendor.color) : nil,
                          suffix: field.id == "project" ? row.branch : nil)
        }

        private func menu(forRow index: Int) -> NSMenu? {
            guard rows.indices.contains(index) else { return nil }
            let row = rows[index], menu = NSMenu()
            let copy = menu.addItem(withTitle: "拷贝会话 ID", action: #selector(copyID(_:)), keyEquivalent: "")
            copy.target = self; copy.representedObject = row.sessionId
            if let path = fileForSession?(row.sessionId) {
                let reveal = menu.addItem(withTitle: "在访达中显示记录文件", action: #selector(revealFile(_:)), keyEquivalent: "")
                reveal.target = self; reveal.representedObject = path
            }
            return menu
        }

        @objc private func copyID(_ sender: NSMenuItem) {
            guard let id = sender.representedObject as? String else { return }
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(id, forType: .string)
        }

        @objc private func revealFile(_ sender: NSMenuItem) {
            if let path = sender.representedObject as? String { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
        }

        @objc private func toggleColumn(_ sender: NSMenuItem) {
            guard let column = sender.representedObject as? NSTableColumn, let table,
                  column.isHidden || table.tableColumns.filter({ !$0.isHidden }).count > 1 else { return }
            column.isHidden.toggle()
            sender.state = column.isHidden ? .off : .on
            save()
        }

        func tableViewColumnDidMove(_ notification: Notification) { save() }
        func tableViewColumnDidResize(_ notification: Notification) { save() }
        private func save() {
            guard let table else { return }
            let layout = table.tableColumns.map { NativeTableColumnState(id: $0.identifier.rawValue, width: $0.width, hidden: $0.isHidden) }
            if let data = try? JSONEncoder().encode(layout) { defaults.set(data, forKey: layoutKey) }
        }
    }
}

private extension FeedItem {
    func sameTableValues(as other: Self) -> Bool {
        date == other.date && client == other.client && vendor == other.vendor && model == other.model &&
        project == other.project && branch == other.branch && kind == other.kind && prompt == other.prompt &&
        input == other.input && cacheRead == other.cacheRead && cacheWrite == other.cacheWrite &&
        output == other.output && thinking == other.thinking && latencyMs == other.latencyMs && cost == other.cost
    }
}
