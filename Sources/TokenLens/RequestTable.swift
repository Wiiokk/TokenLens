import AppKit
import SwiftUI

/// The enclosing query owns sorting and pagination. AppKit only mounts the visible cells of that page.
struct RequestTable: NSViewRepresentable {
    let rows: [FeedItem]
    @Binding var selection: String?
    @Binding var sortOrder: [KeyPathComparator<FeedItem>]
    let fileForSession: (String) -> String?
    let scrollPosition: ScrollPosition
    let liveScope: LiveScope?
    let activate: (String) -> Void

    struct LiveScope: Equatable {
        let query: RequestLogQuery
        let scope: RequestLogScope
    }
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled

    init(rows: [FeedItem], selection: Binding<String?>, sortOrder: Binding<[KeyPathComparator<FeedItem>]>,
         scrollPosition: ScrollPosition, liveScope: LiveScope?, activate: @escaping (String) -> Void,
         fileForSession: @escaping (String) -> String?) {
        self.liveScope = liveScope
        self.activate = activate
        self.scrollPosition = scrollPosition
        self.rows = rows
        self._selection = selection
        self._sortOrder = sortOrder
        self.fileForSession = fileForSession
    }

    /// Only the offset crosses a real remount. Two overlapping SwiftUI lifetimes
    /// must never take an NSScrollView or a delegate away from one another.
    @MainActor final class ScrollPosition {
        private weak var current: Scroll?
        private var origin = CGPoint.zero

        func attach(_ scroll: Scroll) {
            if let current { origin = current.savedOrigin }
            current = scroll
            if origin != .zero { scroll.pendingOrigin = origin }
        }

        func detach(_ scroll: Scroll) {
            guard current === scroll else { return }
            origin = scroll.savedOrigin
            current = nil
        }
    }

    final class Scroll: NSScrollView {
        fileprivate var pendingOrigin: CGPoint?
        fileprivate var savedOrigin: CGPoint { pendingOrigin ?? contentView.bounds.origin }

        override func layout() {
            super.layout()
            guard let pendingOrigin, !contentView.bounds.isEmpty,
                  let table = documentView as? NSTableView, table.numberOfRows > 0,
                  !table.bounds.isEmpty else { return }
            self.pendingOrigin = nil
            var proposed = contentView.bounds
            proposed.origin = pendingOrigin
            contentView.scroll(to: contentView.constrainBoundsRect(proposed).origin)
            reflectScrolledClipView(contentView)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(defaults: settings.defaults) }

    func makeNSView(context: Context) -> Scroll {
        let scroll = Self.makeScroll(coordinator: context.coordinator)
        context.coordinator.position = scrollPosition
        scrollPosition.attach(scroll)
        return scroll
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Scroll, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    static func makeScroll(coordinator: Coordinator) -> Scroll {
        let scroll = Scroll()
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
        table.setAccessibilityLabel(tr("请求明细"))
        coordinator.install(table)
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ scroll: Scroll, context: Context) {
        guard let table = scroll.documentView as? RowsView else { return }
        let coordinator = context.coordinator
        coordinator.setSelection = { [_selection] in _selection.wrappedValue = $0 }
        coordinator.activate = activate
        coordinator.setOrder = { [_sortOrder] in _sortOrder.wrappedValue = $0 }
        coordinator.fileForSession = fileForSession
        coordinator.update(table, rows: rows, selected: selection, order: sortOrder,
                           style: .init(mono: settings.codeFont, units: settings.units, currency: settings.displayBook.display),
                           animate: !reduced && !disabled, liveScope: liveScope)
    }

    static func dismantleNSView(_ scroll: Scroll, coordinator: Coordinator) {
        coordinator.position?.detach(scroll)
        coordinator.activate = nil
        coordinator.setSelection = nil
        coordinator.setOrder = nil
        coordinator.fileForSession = nil
    }

    struct Style: Equatable {
        let mono: Bool
        let units: UnitStyle
        let currency: Currency
    }

    struct Field: NativeTableField {
        var sortable: Bool { true }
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
            Self("time", tr("时间"), 88, 118, .init(\.date)) { RequestsPage.stamp($0.date) },
            Self("kind", tr("类型 / 档位"), 52, 75, .init(\.kindName)) {
                if $0.kind.isHidden { return $0.kindName }
                guard let mode = $0.event?.mode else { return "—" }
                let effort = mode.effort.map(RequestMode.effortLabel)
                let fast = mode.speed.flatMap { ["fast", "priority", "ultrafast"].contains($0) ? RequestMode.speedLabel($0) : nil }
                let label = [effort, fast].compactMap { $0 }.joined(separator: " · ")
                return label.isEmpty ? "—" : label
            },
            Self("model", tr("模型"), 90, 108, .init(\.model), text: \.model),
            Self("client", tr("工具"), 70, 96, .init(\.clientName), hidden: true, text: \.clientName),
            Self("project", tr("项目"), 80, 116, .init(\.project), text: \.project),
            tokens("ctx", tr("上下文"), 44, 60, \.prompt),
            tokens("input", tr("新输入"), 40, 56, \.input, hidden: true),
            tokens("read", tr("缓存读"), 44, 60, \.cacheRead),
            tokens("write", tr("缓存写"), 40, 56, \.cacheWrite, hidden: true),
            tokens("output", tr("输出"), 40, 54, \.output),
            tokens("thinking", tr("思考"), 40, 54, \.thinking),
            Self("hit", tr("命中"), 36, 44, .init(\.hitRate), number: { $0.hitRate }) { Fmt.percent($0.hitRate, digits: 0) },
            Self("latency", tr("耗时"), 40, 52, .init(\.latency), number: { $0.latencyMs.map(Double.init) }) {
                $0.latencyMs.map { String(format: "%.1fs", Double($0) / 1000) } ?? "—"
            },
            Self("speed", tr("速度"), 40, 52, .init(\.speed), number: { $0.speed }) { $0.speed > 0 ? "\(Int($0.speed))/s" : "—" },
            Self("cost", tr("费用"), 50, 70, .init(\.costValue), number: { $0.cost }) { RequestsPage.money($0.charge) }
        ]
        static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    }

    final class RowsView: NSTableView {
        var rowMenu: ((Int) -> NSMenu?)?
        private(set) var handlingClick = false

        override func mouseDown(with event: NSEvent) {
            // NSTableView sends both a selection notification and an action for one click.
            // Only its action can distinguish clicking an already-selected row.
            handlingClick = true
            defer { handlingClick = false }
            super.mouseDown(with: event)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let index = row(at: convert(event.locationInWindow, from: nil))
            return index >= 0 ? rowMenu?(index) : super.menu(for: event)
        }
    }

    @MainActor final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource {
        private let columns: NativeTableColumns
        private var rows: [FeedItem] = []
        private var previousScope: LiveScope?
        private var style: Style?
        private var appliedOrder: [KeyPathComparator<FeedItem>]?
        weak var position: ScrollPosition?
        private var syncing = false
        var setSelection: ((String?) -> Void)?
        var activate: ((String) -> Void)?
        var setOrder: (([KeyPathComparator<FeedItem>]) -> Void)?
        var fileForSession: ((String) -> String?)?

        init(defaults: UserDefaults) {
            columns = NativeTableColumns(defaults: defaults, key: "requests.table.layout.v1")
        }

        func install(_ table: RowsView) {
            columns.install(in: table, fields: Field.all, row: FeedItem.self, legacyKeys: ["columns.requests.v2"])
            table.rowMenu = { [weak self] row in self?.menu(forRow: row) }
            table.delegate = self
            table.dataSource = self
            table.target = self
            table.action = #selector(activateRow(_:))
        }

        func update(_ table: NSTableView, rows: [FeedItem], selected: String?, order: [KeyPathComparator<FeedItem>],
                    style: Style, animate: Bool, liveScope: LiveScope? = nil) {
            // The default first page is prepared once per ledger revision. SwiftUI
            // can ask for it again while the surrounding toolbar or inspector changes.
            let nativeSelection = self.rows.indices.contains(table.selectedRow) ? self.rows[table.selectedRow].id : nil
            let sameStream = liveScope != nil && liveScope == previousScope
            previousScope = liveScope
            if self.style == style, appliedOrder == order, nativeSelection == selected,
               self.rows.count == rows.count, table.numberOfRows == rows.count,
               rows.withUnsafeBufferPointer({ incoming in
                   self.rows.withUnsafeBufferPointer { $0.baseAddress == incoming.baseAddress }
               }) { return }
            syncing = true
            defer { syncing = false }
            let descriptors = order.compactMap { original -> NSSortDescriptor? in
                var forward = original
                forward.order = .forward
                guard let field = Field.all.first(where: { $0.comparator == forward }) else { return nil }
                return NSSortDescriptor(key: field.id, ascending: original.order == .forward)
            }
            if descriptors != table.sortDescriptors { table.sortDescriptors = descriptors }
            appliedOrder = order
            let sameRows = rows.elementsEqual(self.rows) { $0.id == $1.id }
            let old = self.rows, oldStyle = self.style
            self.rows = rows
            self.style = style
            let arrivals = !sameRows && sameStream && oldStyle == style
                ? Self.leadingArrivals(previous: old, incoming: rows) : nil
            if let arrivals {
                // The first page is capped. Removing its old tail and inserting its new
                // head together lets AppKit move retained rows and their selection by ID.
                let kept = rows.count - arrivals
                let motion = animate && !table.isHiddenOrHasHiddenAncestor &&
                    table.window?.occlusionState.contains(.visible) == true
                NSAnimationContext.runAnimationGroup { animation in
                    animation.duration = motion ? 0.22 : 0
                    table.beginUpdates()
                    if kept < old.count {
                        table.removeRows(at: IndexSet(integersIn: kept..<old.count), withAnimation: [])
                    }
                    table.insertRows(at: IndexSet(integersIn: 0..<arrivals), withAnimation: motion ? .slideLeft : [])
                    table.endUpdates()
                }
            } else if !sameRows || oldStyle != style {
                table.reloadData()
            }
            if oldStyle == style && (sameRows || arrivals != nil) {
                let offset = arrivals ?? 0
                let range = table.rows(in: table.visibleRect)
                if range.location != NSNotFound {
                    let visible = range.location..<min(NSMaxRange(range), rows.count)
                    for index in visible where index >= offset && !rows[index].sameTableValues(as: old[index - offset]) {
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

        /// Same stream, newest first: [A, B, C] → [D, A, B]. A sort, historical
        /// insertion or rewrite falls back to the regular reload.
        static func leadingArrivals(previous: [FeedItem], incoming: [FeedItem]) -> Int? {
            guard !incoming.isEmpty, incoming.count >= previous.count else { return nil }
            guard let head = previous.first else { return incoming.count }
            let count = incoming.firstIndex { $0.id == head.id } ?? incoming.count
            guard count > 0, incoming.count - count <= previous.count,
                  incoming[count - 1].date >= head.date,
                  incoming.dropFirst(count).elementsEqual(previous.prefix(incoming.count - count), by: { $0.id == $1.id })
            else { return nil }
            let oldIDs = Set(previous.map(\.id))
            return incoming.prefix(count).contains(where: { oldIDs.contains($0.id) }) ? nil : count
        }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        // Selection notifications omit another click on the same row after its inspector closed.
        @objc private func activateRow(_ table: NSTableView) {
            let index = table.clickedRow
            guard rows.indices.contains(index), table.selectedRow == index else { return }
            activate?(rows[index].id)
        }

        func tableViewSelectionDidChange(_ note: Notification) {
            guard !syncing, let table = columns.table else { return }
            let index = table.selectedRow
            if (table as? RowsView)?.handlingClick == true && index >= 0 { return }
            setSelection?(rows.indices.contains(index) ? rows[index].id : nil)
        }

        func tableView(_ table: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
            guard !syncing else { return }
            appliedOrder = nil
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
            case "kind": color = row.kind.isHidden ? NSColor(row.kind == .background ? Palette.other : Palette.series[4]) : (text == "—" ? .tertiaryLabelColor : .secondaryLabelColor)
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
            let copy = menu.addItem(withTitle: tr("拷贝会话 ID"), action: #selector(copyID(_:)), keyEquivalent: "")
            copy.target = self; copy.representedObject = row.sessionId
            if let path = fileForSession?(row.sessionId) {
                let reveal = menu.addItem(withTitle: tr("在访达中显示记录文件"), action: #selector(revealFile(_:)), keyEquivalent: "")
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

        func tableViewColumnDidMove(_ notification: Notification) { columns.save() }
        func tableViewColumnDidResize(_ notification: Notification) { columns.save() }
    }
}

private extension FeedItem {
    func sameTableValues(as other: Self) -> Bool {
        date == other.date && client == other.client && vendor == other.vendor && model == other.model &&
        event?.mode == other.event?.mode && project == other.project && branch == other.branch && kind == other.kind && prompt == other.prompt &&
        input == other.input && cacheRead == other.cacheRead && cacheWrite == other.cacheWrite &&
        output == other.output && thinking == other.thinking && latencyMs == other.latencyMs && charge == other.charge
    }
}
