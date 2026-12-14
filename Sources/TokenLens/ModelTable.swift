import AppKit
import SwiftUI

/// Use the native table's reusable labels. Only changing visible amounts and Token counts need a SwiftUI digit transition.
struct ModelTable: NSViewRepresentable {
    let rows: [ModelRow]
    let cache: NativeTableCache<Coordinator>
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled

    func makeCoordinator() -> Coordinator { cache.coordinator { Coordinator(defaults: settings.defaults) } }

    func makeNSView(context: Context) -> NSView {
        cache.mount { Self.makeScroll(coordinator: context.coordinator) }
    }

    static func makeScroll(coordinator: Coordinator) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        let table = NSTableView()
        table.style = .plain
        table.backgroundColor = .clear
        table.rowHeight = 32
        table.intercellSpacing = NSSize(width: 2, height: 2)
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.allowsEmptySelection = true
        table.setAccessibilityLabel(tr("模型明细"))
        coordinator.install(table)
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ container: NSView, context: Context) {
        guard let scroll = container.subviews.first as? NSScrollView, let table = scroll.documentView as? NSTableView else { return }
        context.coordinator.update(table, rows: rows, style: Style(mono: settings.codeFont, units: settings.units,
                                                                  currency: settings.displayBook.display),
                                   motion: !reduced && !disabled)
    }

    struct Style: Equatable { let mono: Bool; let units: UnitStyle; let currency: Currency }

    @MainActor final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource {
        private var source: [ModelRow] = []
        private(set) var sorted: [ModelRow] = []
        private var style: Style?
        private let columns: NativeTableColumns

        init(defaults: UserDefaults) {
            columns = NativeTableColumns(defaults: defaults, key: "modelTable.layout.v1")
        }

        func install(_ table: NSTableView) {
            columns.install(in: table, fields: Field.all, row: ModelRow.self,
                            legacyKeys: ["columns.models", "columns.models.v2"])
            table.sortDescriptors = [NSSortDescriptor(key: "tokens", ascending: false)]
            table.delegate = self
            table.dataSource = self
        }

        func update(_ table: NSTableView, rows: [ModelRow], style: Style, motion: Bool) {
            let sameSource = source.withUnsafeBufferPointer { old in rows.withUnsafeBufferPointer {
                $0.count == old.count && $0.baseAddress == old.baseAddress
            } }
            guard !sameSource || self.style != style else { return }
            let old = sorted
            let sameStyle = self.style == style
            self.style = style
            source = rows
            sorted = order(rows, by: table.sortDescriptors)
            guard sameStyle, old.map(\.id) == sorted.map(\.id) else {
                reload(table, preservingSelectionFrom: old)
                return
            }
            let visible = table.rows(in: table.visibleRect)
            guard visible.location != NSNotFound else { return }
            for row in visible.location..<min(NSMaxRange(visible), sorted.count) where old[row].totals != sorted[row].totals ||
                    old[row].name != sorted[row].name || old[row].priceNote != sorted[row].priceNote ||
                    old[row].colorIndex != sorted[row].colorIndex || old[row].vendor != sorted[row].vendor {
                for (column, item) in table.tableColumns.enumerated() where !item.isHidden {
                    guard let field = Field.byID[item.identifier.rawValue],
                          let cell = table.view(atColumn: column, row: row, makeIfNecessary: false) as? ValueCell else { continue }
                    cell.show(sorted[row], field: field, mono: style.mono, animate: motion)
                }
            }
        }

        private func order(_ rows: [ModelRow], by descriptors: [NSSortDescriptor]) -> [ModelRow] {
            let comparators = descriptors.compactMap { descriptor -> KeyPathComparator<ModelRow>? in
                guard let id = descriptor.key, var cmp = Field.byID[id]?.comparator else { return nil }
                cmp.order = descriptor.ascending ? .forward : .reverse
                return cmp
            }
            // The ledger already ranks the initial table by descending Token count.
            if descriptors.count == 1, descriptors.first?.key == "tokens", descriptors.first?.ascending == false { return rows }
            return comparators.isEmpty ? rows : rows.sorted(using: comparators)
        }

        func numberOfRows(in tableView: NSTableView) -> Int { sorted.count }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            let old = sorted
            sorted = order(source, by: tableView.sortDescriptors)
            reload(tableView, preservingSelectionFrom: old)
        }

        private func reload(_ table: NSTableView, preservingSelectionFrom old: [ModelRow]) {
            let selected = Set(table.selectedRowIndexes.compactMap { old.indices.contains($0) ? old[$0].id : nil })
            table.reloadData()
            if !selected.isEmpty {
                let indexes = IndexSet(sorted.indices.filter { selected.contains(sorted[$0].id) })
                table.selectRowIndexes(indexes, byExtendingSelection: false)
            }
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let id = tableColumn?.identifier, let field = Field.byID[id.rawValue],
                  sorted.indices.contains(row), let style else { return nil }
            let cell = tableView.makeView(withIdentifier: id, owner: self) as? ValueCell ?? ValueCell()
            cell.identifier = id
            cell.show(sorted[row], field: field, mono: style.mono, animate: false)
            return cell
        }

        func tableViewColumnDidMove(_ notification: Notification) { columns.save() }
        func tableViewColumnDidResize(_ notification: Notification) { columns.save() }
    }
}

extension ModelTable {
    struct Field: NativeTableField {
        let id: String, title: String
        let minimum: CGFloat, width: CGFloat
        let comparator: KeyPathComparator<ModelRow>?
        let hidden: Bool
        let text: (ModelRow) -> String

        init(_ id: String, _ title: String, _ minimum: CGFloat, _ width: CGFloat, _ comparator: KeyPathComparator<ModelRow>?,
             hidden: Bool = false, text: @escaping (ModelRow) -> String) {
            self.id = id; self.title = title; self.minimum = minimum; self.width = width
            self.comparator = comparator; self.hidden = hidden; self.text = text
        }
        static let all = [
            Self("name", tr("模型"), 130, 160, .init(\.name), text: \.name),
            Self("vendor", tr("来源"), 46, 62, .init(\.vendorName), text: \.vendorName),
            Self("tokens", tr("总 Token"), 60, 78, .init(\.tokens)) { Fmt.tokens($0.tokens) },
            Self("output", tr("输出"), 46, 58, .init(\.output)) { Fmt.tokens($0.output) },
            Self("hit", tr("命中率"), 46, 56, .init(\.hitRate)) { Fmt.percent($0.hitRate) },
            Self("thinking", tr("思考"), 40, 54, .init(\.thinking)) { $0.thinking > 0 ? Fmt.tokens($0.thinking) : "—" },
            Self("latency", tr("耗时"), 38, 48, .init(\.latency)) { $0.latency > 0 ? String(format: "%.1fs", $0.latency) : "—" },
            Self("speed", tr("速度"), 38, 50, .init(\.speed)) { $0.speed > 0 ? String(Int($0.speed)) + "/s" : "—" },
            Self("ctx", tr("平均上下文"), 50, 66, .init(\.avgPrompt)) { Fmt.tokens($0.avgPrompt) },
            Self("req", tr("请求"), 36, 48, .init(\.requests)) { String($0.requests) },
            Self("perReq", tr("每次"), 46, 56, .init(\.perRequest)) { Fmt.unitCost($0.totals, per: $0.requests, unit: "") },
            Self("blended", tr("单价/M"), 46, 58, .init(\.blended), hidden: true) { Fmt.unitCost($0.totals, per: $0.tokens, scale: 1_000_000, unit: "") },
            Self("hidden", tr("隐藏用量"), 46, 60, .init(\.hidden), hidden: true) { $0.hidden > 0 ? Fmt.tokens($0.hidden) : "—" },
            Self("cost", tr("费用"), 56, 76, .init(\.cost)) { Fmt.coveredMoney($0.totals) },
            Self("note", tr("计价说明"), 50, 96, nil, hidden: true) { $0.priceNote ?? ($0.totals.unpriced > 0 ? tr("查看价格设置") : tr("已计价")) }
        ]
        static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        var sortable: Bool { comparator != nil }
    }

    final class ValueCell: NSView {
        private var title = NSAttributedString()
        private var compactTitle: NSAttributedString?
        private var fullModelWidth: CGFloat = 0
        private var subtitle: NSAttributedString?
        private var model: String?
        private var value = ""
        private var number: Double?
        private var overlay: NSHostingView<CellNumber>?
        private static let paragraph: NSParagraphStyle = {
            let p = NSMutableParagraphStyle()
            p.lineBreakMode = .byTruncatingTail
            return p
        }()
        private static let modelParagraph: NSParagraphStyle = {
            let p = NSMutableParagraphStyle()
            p.lineBreakMode = .byTruncatingMiddle
            return p
        }()

        // Both native tables share this cell. Measure at configuration time,
        // then choose the appropriate line as the user resizes the column.
        private func prepareCompactTitle(_ name: String, dot: NSColor, mono: Bool, weight: NSFont.Weight) {
            fullModelWidth = ceil(title.size().width)
            let font = mono ? NSFont.monospacedSystemFont(ofSize: 9.5, weight: weight)
                            : NSFont.systemFont(ofSize: 9.5, weight: weight)
            let line = NSMutableAttributedString(string: "● " + Fmt.compactModelName(name),
                attributes: [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: Self.modelParagraph])
            line.addAttribute(.foregroundColor, value: dot, range: NSRange(location: 0, length: 1))
            compactTitle = line
        }

        override var isFlipped: Bool { true }
        private var textRect: NSRect {
            NSRect(x: 3, y: floor((bounds.height - 16) / 2), width: max(0, bounds.width - 6), height: 16)
        }
        override func layout() { super.layout(); overlay?.frame = textRect }
        override func draw(_ dirtyRect: NSRect) {
            guard overlay == nil else { return }
            var rect = textRect
            let line = rect.width < fullModelWidth ? (compactTitle ?? title) : title
            if let subtitle {
                rect.origin.y = floor((bounds.height - 27) / 2)
                line.draw(in: rect)
                rect.origin.y += 14
                subtitle.draw(in: rect)
            } else {
                line.draw(in: rect)
            }
        }

        func show(_ row: ModelRow, field: Field, mono: Bool, animate: Bool) {
            let text = field.text(row)
            let number = field.id == "tokens" ? Double(row.tokens) : field.id == "cost" ? row.cost : nil
            let bold = field.id == "tokens" || field.id == "cost" || field.id == "name"
            let weight: NSFont.Weight = bold ? .semibold : .regular
            let font = mono ? NSFont.monospacedSystemFont(ofSize: 11, weight: weight) : .systemFont(ofSize: 11, weight: weight)
            if field.id == "name" {
                let name = NSMutableAttributedString(string: "● ", attributes: [.font: font, .foregroundColor: NSColor(row.color),
                                                                                .paragraphStyle: Self.paragraph])
                name.append(NSAttributedString(string: row.name, attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
                title = name
                prepareCompactTitle(row.name, dot: NSColor(row.color), mono: mono, weight: weight)
                let small = mono ? NSFont.monospacedSystemFont(ofSize: 9.5, weight: .regular) : .systemFont(ofSize: 9.5)
                subtitle = NSAttributedString(string: row.model, attributes: [.font: small, .foregroundColor: NSColor.secondaryLabelColor,
                                                                             .paragraphStyle: Self.modelParagraph])
            } else {
                compactTitle = nil
                let color: NSColor = text == "—" || field.id == "note" ? .tertiaryLabelColor :
                    (field.id == "vendor" || field.id == "latency" || field.id == "speed" ? .secondaryLabelColor : .labelColor)
                title = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: Self.paragraph])
                subtitle = nil
            }
            toolTip = field.id == "thinking" ? (row.thinking > 0 ? tr("占输出 ") + Fmt.percent(row.thinkingShare) : tr("记录中没有思考 token"))
                : (field.id == "name" ? row.name + "\n" + row.model : nil)
            finish(id: row.id, text: text, number: number, label: field.title, mono: mono, animate: animate)
        }

        func showText(id: String, text: String, number: Double?, label: String, mono: Bool, animate: Bool,
                      color: NSColor, dot: NSColor? = nil, suffix: String? = nil) {
            let font = mono ? NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
                            : NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            let line = NSMutableAttributedString()
            if let dot {
                line.append(NSAttributedString(string: "● ", attributes: [.foregroundColor: dot, .font: font]))
            }
            line.append(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]))
            if let suffix {
                line.append(NSAttributedString(string: "  " + suffix, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]))
            }
            line.addAttribute(.paragraphStyle, value: Self.paragraph, range: NSRange(location: 0, length: line.length))
            title = line
            if let dot { prepareCompactTitle(text, dot: dot, mono: mono, weight: .regular) }
            else { compactTitle = nil }
            subtitle = nil
            toolTip = suffix.map { text + " · " + $0 } ?? text
            finish(id: id, text: text, number: number, label: label, mono: mono, animate: animate)
            if let suffix { setAccessibilityValue(text + " " + suffix) }
        }

        private func finish(id: String, text: String, number: Double?, label: String, mono: Bool, animate: Bool) {
            let oldText = value, oldNumber = self.number
            let sameRow = model == id
            model = id
            value = text
            self.number = number
            overlay?.removeFromSuperview(); overlay = nil
            setAccessibilityElement(true)
            setAccessibilityRole(.staticText)
            setAccessibilityLabel(label)
            setAccessibilityValue(subtitle.map { text + " " + $0.string } ?? text)
            needsDisplay = true
            guard animate, sameRow, let number, let oldNumber, oldText != text, NSApp.isActive, let window,
                  window.occlusionState.contains(.visible) else { return }
            let host = NSHostingView(rootView: CellNumber(text: oldText, value: oldNumber, mono: mono))
            overlay = host
            host.frame = textRect
            addSubview(host)
            host.layoutSubtreeIfNeeded()
            host.rootView = CellNumber(text: text, value: number, mono: mono)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self, weak host] in
                guard let self, let host, overlay === host else { return }
                host.removeFromSuperview(); overlay = nil; needsDisplay = true
            }
        }
    }

    private struct CellNumber: View {
        let text: String
        let value: Double
        let mono: Bool
        var body: some View {
            RollingNumber(text, value: value)
                .font(.system(size: 11, weight: .semibold, design: mono ? .monospaced : .default))
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
