import SwiftUI
import Charts

struct RequestLogQuery: Equatable {
    static let newestOrder = [KeyPathComparator(\FeedItem.date, order: .reverse)]
    var search = ""
    var client: Client?
    var sort = Self.newestOrder
}

struct RequestLogScope: Equatable {
    var interval: DateInterval
    var vendor: Vendor?
    var client: Client? = nil
    var currency: Currency = .cny
}

struct RequestLogResult {
    var query = RequestLogQuery()
    var generation = -1
    var scope: RequestLogScope?
    private var prepared: [FeedItem] = []
    private var chronological: [AnalysisRecord]?
    private var book: PriceBook?
    var tokens = 0
    var amount = PricedAmount()
    static let pageSize = 100

    var count: Int { chronological?.count ?? prepared.count }
    var rows: [FeedItem] { chronologicalRows(offset: 0, limit: count) ?? prepared }

    /// Reuse the immutable, date-ordered ledger and prepare the first screen during the existing background build.
    static func newestFirst(records: [AnalysisRecord], tokens: Int, amount: PricedAmount,
                            book: PriceBook, scope: RequestLogScope) -> Self {
        var result = Self(scope: scope, chronological: records, book: book, tokens: tokens, amount: amount)
        result.prepared = result.chronologicalRows(offset: 0, limit: pageSize) ?? []
        return result
    }

    private func chronologicalRows(offset: Int, limit: Int) -> [FeedItem]? {
        guard let chronological, let book else { return nil }
        let end = chronological.count - min(offset, chronological.count)
        return chronological[max(0, end - limit)..<end].reversed().map { $0.feed(saved: book.savings($0.event)) }
    }

    static func build(records: [AnalysisRecord], book: PriceBook, query: RequestLogQuery,
                      generation: Int, scope: RequestLogScope? = nil) -> Self {
        var result = Self(query: query, generation: generation, scope: scope)
        let term = query.search.trimmingCharacters(in: .whitespacesAndNewlines)
        for record in records {
            if Task.isCancelled { break }
            let e = record.event
            if let client = query.client, e.client != client { continue }
            if !term.isEmpty {
                let fields = [e.model, Pricing.displayName(e.model), e.project, e.branch ?? "", e.kind.label,
                              e.mode.label, e.mode.effort ?? "", e.mode.speed ?? "",
                              e.sessionId, record.title]
                guard fields.contains(where: { $0.localizedCaseInsensitiveContains(term) }) else { continue }
            }
            let row = record.feed(saved: book.savings(e))
            result.prepared.append(row)
            result.tokens += row.total
            result.amount.add(row.charge)
        }
        if !Task.isCancelled {
            if query.sort == RequestLogQuery.newestOrder { result.prepared.reverse() }
            else { result.prepared.sort(using: query.sort) }
        }
        return result
    }

    func matches(_ query: RequestLogQuery, generation: Int) -> Bool {
        self.generation == generation && self.query == query
    }

    func page(containing id: String, preferring previousPage: Int? = nil) -> Int? {
        // A returning selection usually stays on the same page. Check its IDs
        // directly so reopening the inspector neither prices rows nor walks the ledger.
        if let previousPage, previousPage >= 0, previousPage < pageCount {
            let start = previousPage * Self.pageSize
            let end = min(count, start + Self.pageSize)
            if let chronological {
                if chronological[(count - end)..<(count - start)].contains(where: { $0.id == id }) {
                    return previousPage
                }
            } else if prepared[start..<end].contains(where: { $0.id == id }) {
                return previousPage
            }
        }
        if let chronological {
            return chronological.lastIndex(where: { $0.id == id }).map { (count - 1 - $0) / Self.pageSize }
        }
        return prepared.firstIndex(where: { $0.id == id }).map { $0 / Self.pageSize }
    }

    var pageCount: Int { max(1, (count + Self.pageSize - 1) / Self.pageSize) }
    func page(_ number: Int) -> [FeedItem] {
        let start = min(max(0, number), pageCount - 1) * Self.pageSize
        if chronological != nil, start == 0 { return prepared }
        return chronologicalRows(offset: start, limit: Self.pageSize) ??
            Array(prepared[start..<min(start + Self.pageSize, prepared.count)])
    }
}

/// Kept by the window so a sidebar round trip restores the same page, row and inspector.
struct RequestBrowserState: Equatable {
    var page = 0
    var selection: FeedItem.ID?
    var showInspector = false

    mutating func select(_ id: FeedItem.ID?) {
        selection = id
        showInspector = id != nil
    }

    mutating func activate(_ id: FeedItem.ID) {
        if selection == id && showInspector { select(nil) }
        else { select(id) }
    }

    mutating func reconcile(_ result: RequestLogResult, target: String?) -> Bool {
        if let target, let found = result.page(containing: target) {
            page = found
            select(target)
            return true
        }
        if let selection, let found = result.page(containing: selection, preferring: page) {
            page = found
        } else {
            selection = nil
            showInspector = false
            page = min(page, result.pageCount - 1)
        }
        return false
    }
}

struct RequestsPage: View {
    @Environment(UsageStore.self) private var store
    @Binding var query: RequestLogQuery
    @Binding var result: RequestLogResult
    @Environment(VisibleDocument.self) private var document: VisibleDocument?
    @Binding var pendingRequest: FeedItem?
    @Binding var browser: RequestBrowserState
    let scrollPosition: RequestTable.ScrollPosition

    @ViewBuilder var body: some View {
        // The attached table keeps its scroll position while a different page
        // is frontmost. Pause filtering on that page until it becomes visible.
        // The default page already has a prepared slice. Observe navigation
        // only when a search, sort or deep link needs reconciliation.
        let active = (query == RequestLogQuery() && pendingRequest == nil && browser.selection == nil)
            || document?.page == nil || document?.page == .requests
        requestTable(active: active)
    }

    private func requestTable(active: Bool) -> some View {
        let isDefault = query == RequestLogQuery()
        let visible = isDefault ? store.exploration.newestRequests : result
        let ready = isDefault || result.matches(query, generation: store.recordsGeneration)
        let sameScope = visible.query == query && visible.scope == store.exploration.newestRequests.scope
        let rowSelection = Binding<String?>(get: { browser.selection }, set: { id in
            pendingRequest = nil
            browser.select(id)
        })
        let currentPage = min(browser.page, visible.pageCount - 1)
        let rows = sameScope ? visible.page(currentPage) : []
        let liveScope = sameScope && currentPage == 0 && query.sort == RequestLogQuery.newestOrder
            ? visible.scope.map { RequestTable.LiveScope(query: query, scope: $0) } : nil
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                ClientFilterPicker(client: $query.client)
                Spacer()
                RollingNumber(ready ? summary(visible) : tr("正在筛选…"))
                    .font(.mono(10.5)).foregroundStyle(.secondary).lineLimit(1)
                    .help(ready ? summary(visible) : tr("正在筛选…"))
            }

            GlassCard(padding: 8) {
                // The table reports all its column widths as its minimum; cap that so the inspector fits (it scrolls sideways).
                RequestTable(rows: rows, selection: rowSelection, sortOrder: $query.sort,
                             scrollPosition: scrollPosition, liveScope: liveScope, activate: { id in
                                 pendingRequest = nil
                                 browser.activate(id)
                             }, fileForSession: { [store] in store.filePath(for: $0) })
                    .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
            }

            HStack(spacing: 10) {
                PageSearchField(text: $query.search, prompt: tr("搜索模型、项目或会话"))
                    .frame(minWidth: 100, idealWidth: 205, maxWidth: 240)
                if query.client != nil || !query.search.isEmpty {
                    Button(tr("清除筛选")) { query.search = ""; query.client = nil }.buttonStyle(.link)
                }
                Spacer()
                Button { changePage(currentPage - 1) } label: { Image(systemName: "chevron.left") }
                    .disabled(!ready || currentPage == 0).accessibilityLabel(tr("上一页"))
                RollingNumber("\(currentPage + 1) / \(visible.pageCount)", value: Double(currentPage + 1)).font(.mono(11)).monospacedDigit()
                Button { changePage(currentPage + 1) } label: { Image(systemName: "chevron.right") }
                    .disabled(!ready || currentPage + 1 >= visible.pageCount).accessibilityLabel(tr("下一页"))
            }
            .controlSize(.small)
        }
        .padding(14)
        .onChange(of: query) { old, new in
            if old.search != new.search || old.client != new.client {
                browser = RequestBrowserState()
                if new != RequestLogQuery() { pendingRequest = nil }
            }
        }
        .task(id: active ? SearchKey(query: query, generation: store.recordsGeneration) : nil) {
            guard active else { return }
            // The shell owns the last result and the export uses the same rows.
            if result.matches(query, generation: store.recordsGeneration) {
                reconcile(result)
                return
            }
            if query == RequestLogQuery() {
                var current = store.exploration.newestRequests
                current.generation = store.recordsGeneration
                result = current
                reconcile(current)
                return
            }
            if !query.search.isEmpty {
                do { try await Task.sleep(for: .milliseconds(125)) } catch { return }
            }
            let input = (store.exploration.records, store.settings.displayBook, query, store.recordsGeneration,
                         store.exploration.newestRequests.scope)
            let worker = Task.detached(priority: .userInitiated) {
                RequestLogResult.build(records: input.0, book: input.1, query: input.2, generation: input.3, scope: input.4)
            }
            let output = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, output.query == query, output.generation == store.recordsGeneration else { return }
            result = output
            reconcile(output)
        }
        .onChange(of: pendingRequest?.id) { _, target in
            if active && target != nil && ready { reconcile(visible) }
        }
    }

    private func reconcile(_ result: RequestLogResult) {
        // An all-time deep link may arrive one generation before the expanded range is built.
        var next = browser
        let consumedTarget = next.reconcile(result, target: pendingRequest?.id)
        if next != browser { browser = next }
        if consumedTarget { pendingRequest = nil }
    }

    private func changePage(_ page: Int) {
        pendingRequest = nil
        browser = RequestBrowserState(page: page)
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        return f
    }()

    static func stamp(_ date: Date) -> String { stampFormatter.string(from: date) }

    static func money(_ charge: LedgerCharge) -> String {
        if case let .partial(value) = charge { return tr("已核 ") + money(value) }
        return money(charge.known)
    }

    static func money(_ cost: Double?) -> String {
        guard let cost else { return tr("未定价") }
        return Fmt.money(cost, digits: cost < 0.1 ? 4 : (cost < 10 ? 3 : 2))
    }

    private struct SearchKey: Equatable {
        let query: RequestLogQuery
        let generation: Int
    }

    private func summary(_ result: RequestLogResult) -> String {
        let missing = result.amount.unpriced > 0 ? tr(" · \(result.amount.unpriced) 条金额待核") : ""
        return tr("\(result.count) 条 · \(Fmt.tokens(result.tokens)) tok · \(Fmt.coveredMoney(result.amount))") + missing
    }
}

/// The selected response: token and cost split, then a terminal-style log of what it did.
struct RequestInspector: View {
    let item: FeedItem
    let sessionTitle: String
    let file: String?
    @Environment(AppSettings.self) private var settings

    @ViewState private var original: EventDetail?
    @ViewState private var detailNote: String?
    @ViewState private var loadedID: String?

    var body: some View {
        let book = settings.displayBook
        let e = item.event
        let detailKey = item.id + "|" + String(describing: e?.indexedDetailIdentity)
        let d = (loadedID == detailKey ? original : nil) ?? e?.detail
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle().fill(item.vendor.color).frame(width: 8, height: 8)
                        Text(item.model).font(.mono(14, weight: .semibold))
                        if item.kind.isHidden { KindTag(kind: item.kind) }
                        TagLabel(text: item.client.short)
                        if item.client == .chat { TagLabel(text: tr("估算")) }
                    }
                    Text(sessionTitle).font(.mono(11.5)).foregroundStyle(.secondary).lineLimit(2)
                    Text(item.date.formatted(.dateTime.year().month().day().hour().minute().second()) + " · " + item.project)
                        .font(.mono(10.5)).foregroundStyle(.tertiary)
                }

                section("Token") {
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            ForEach(TokenKind.allCases) { k in
                                let v = value(k)
                                if v > 0 {
                                    RoundedRectangle(cornerRadius: 2).fill(k.color)
                                        .frame(width: max(2, (geo.size.width - 6) * Double(v) / Double(max(1, item.total))))
                                }
                            }
                        }
                    }
                    .frame(height: 8)
                    ForEach(TokenKind.allCases) { k in
                        row(k.label, Fmt.exact(value(k)), numeric: Double(value(k)), color: k.color)
                    }
                    if item.thinking > 0 { row(tr("其中思考"), Fmt.exact(item.thinking), numeric: Double(item.thinking)) }
                    if let l = item.latencyMs {
                        row(tr("耗时"), String(format: "%.1fs · %d tok/s", Double(l) / 1000, Int(item.speed)))
                    }
                }

                if let mode = e?.mode, mode != .unknown {
                    section(tr("运行模式")) {
                        if let effort = mode.effort { row(tr("推理强度"), RequestMode.effortLabel(effort)) }
                        if let thinking = mode.thinking { row(tr("思考"), thinking == "disabled" ? tr("未启用") : thinking == "adaptive" ? tr("自适应") : tr("开启")) }
                        if let ms = mode.thinkingMs { row(tr("思考耗时"), "\(ms) ms") }
                        if let speed = mode.speed { row(tr("响应档位"), RequestMode.speedLabel(speed)) }
                        if let requested = mode.requestedSpeed { row(tr("请求档位"), RequestMode.speedLabel(requested)) }
                        if let collaboration = mode.collaboration { row(tr("协作"), collaboration) }
                        if let purpose = mode.purpose { row(tr("用途"), purpose) }
                        if let issue = mode.cacheIssue { row(tr("缓存诊断"), RequestMode.cacheLabel(issue)) }
                        if let n = mode.cacheMissedTokens { row(tr("估计漏读"), Fmt.exact(n)) }
                        if let n = mode.unattributedTokens { row(tr("未归因"), Fmt.exact(n)) }
                        if let evidence = mode.evidence { Text(evidence).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                section(tr("费用")) {
                    if let e {
                        let charge = book.charge(e)
                        if let parts = book.breakdown(e) {
                            ForEach(parts.filter { $0.amount > 0 }, id: \.label) { p in
                                row(p.label, Fmt.money(p.amount, digits: 4), numeric: p.amount)
                            }
                            Divider().opacity(0.4)
                            row(tr("合计"), charge.exact.map { Fmt.money($0, digits: 4) } ?? tr("未定价"), numeric: charge.exact)
                            let saved = book.savings(e)
                            row(tr("缓存节省"), Fmt.money(saved, digits: 4), numeric: saved)
                        } else {
                            if case let .partial(known) = charge {
                                ForEach(book.knownComponents(e, charge: charge), id: \.category) { part in
                                    row(part.category.label, Fmt.billingMoney(part.amount), numeric: part.amount)
                                }
                                Divider().opacity(0.4)
                                row(tr("已核小计"), Fmt.billingMoney(known), numeric: known)
                            }
                            if let range = book.costRange(e) {
                                row(tr("可核对范围"), Fmt.billingMoney(range.lowerBound) + " – " + Fmt.billingMoney(range.upperBound))
                            }
                        }
                        if let writes = e.openAIWrites, writes.thirtyMinutes + writes.twelveHours > 0 {
                            row(tr("写入 · 30 分钟 / 12 小时"), Fmt.exact(writes.thirtyMinutes) + " / " + Fmt.exact(writes.twelveHours))
                        }
                        if let web = e.deepSeekWeb {
                            if web.blocked > 0 { row(tr("本地拦截"), tr("\(web.blocked) 次")) }
                            if web.modelCalls > 0 {
                                let fee = e.date >= PriceBook.deepSeekSearchChange ? tr(" · 调用费 ¥0") : ""
                                row(tr("模型内搜索 / 抓取"), "\(web.modelSearches) / \(web.modelFetches)" + fee)
                            }
                            if web.modelAttempts > 0 { row(tr("搜索模型请求"), tr("\(web.modelAttempts) 次")) }
                            if web.directCalls > 0 {
                                row(tr("独立搜索 / 抓取"), "\(web.directSearches) / \(web.directFetches)")
                                row(tr("已核对调用费"), Fmt.billingMoney(Double(web.directCalls) * PriceBook.deepSeekSearchRate, currency: .cny))
                            }
                        }
                        let notes = book.conditions(e)
                        if !notes.isEmpty { Text(notes.joined(separator: " · ")).font(.mono(10.5)).foregroundStyle(.secondary) }
                        if !AppPreferences.isDemo, e.kind == .request, !e.recordID.isEmpty,
                           e.vendor == .deepseek || e.client == .codex || e.deepSeekWeb?.hasEvidence == true {
                            SearchReceiptPicker(event: e).id(e.recordID)
                        }
                    } else {
                        Text(tr("缺少原始费用记录")).font(.mono(11)).foregroundStyle(.secondary)
                    }
                }

                section(tr("日志")) {
                    VStack(alignment: .leading, spacing: 3) {
                        logLine("stop", d?.stopReason.map(Self.stopLabel) ?? "—")
                        if let id = d?.requestId { logLine("id", id) }
                        if let tier = d?.serviceTier { logLine("tier", tier) }
                        if let e, e.webCalls > 0 && e.deepSeekWeb == nil {
                            let description = e.client == .harness ? tr("\(e.webCalls) 次搜索模型请求") : tr("\(e.searches) 次搜索 · \(e.webCalls - e.searches) 次抓取")
                            logLine("web", description, numeric: Double(e.webCalls))
                        }
                        if let chars = d?.reasoningChars, chars > 0 { logLine("reasoning", tr("\(chars) 字"), numeric: Double(chars)) }
                        if let tools = d?.tools, !tools.isEmpty {
                            RollingNumber("tools (\(tools.count))", value: Double(tools.count)).foregroundStyle(.tertiary).padding(.top, 4)
                            ForEach(Array(tools.enumerated()), id: \.offset) { _, t in
                                Text("→ " + t).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if let text = d?.text {
                            Text("reply").foregroundStyle(.tertiary).padding(.top, 4)
                            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        if e?.indexedDetailFile != nil && (loadedID != detailKey || original == nil) {
                            Text(loadedID == detailKey ? (detailNote ?? tr("正在读取原始记录…")) : tr("正在读取原始记录…")).foregroundStyle(.secondary)
                        } else if d == nil || (d?.tools.isEmpty == true && d?.text == nil) {
                            Text(item.kind.isHidden ? tr("由 Claude Code 的累计用量推算，没有单独的响应记录") : tr("记录里没有可显示的内容"))
                                .foregroundStyle(.tertiary).padding(.top, 4)
                        }
                    }
                    .font(.mono(10.5))
                    .textSelection(.enabled)
                }

                HStack {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.sessionId, forType: .string)
                    } label: { Label(tr("拷贝会话 ID"), systemImage: "doc.on.doc") }
                    if let file {
                        Button {
                            NSWorkspace.shared.selectFile(file, inFileViewerRootedAtPath: "")
                        } label: { Label(tr("显示记录"), systemImage: "folder") }
                    }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
            .padding(16)
        }
        .task(id: detailKey) {
            original = nil; detailNote = nil; loadedID = detailKey
            guard let event = item.event, event.indexedDetailFile != nil else { return }
            let reader = Task.detached(priority: .userInitiated) { UsageLoader.originalDetail(for: event) }
            let result = await withTaskCancellationHandler { await reader.value } onCancel: { reader.cancel() }
            guard !Task.isCancelled else { return }
            original = result
            if result == nil { detailNote = tr("原始记录已变化或不可读，请刷新后重试。") }
        }
    }

    @ViewBuilder
    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.mono(12, weight: .semibold))
            content()
        }
    }

    private func row(_ label: String, _ value: String, numeric: Double? = nil, color: Color? = nil) -> some View {
        HStack(spacing: 6) {
            if let color { Swatch(color: color, size: 7) }
            Text(label).foregroundStyle(.secondary)
            Spacer()
            RollingNumber(value, value: numeric).monospacedDigit()
        }
        .font(.mono(11))
    }

    private func logLine(_ key: String, _ value: String, numeric: Double? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(key + "=").foregroundStyle(.tertiary)
            Group {
                if let numeric { RollingNumber(value, value: numeric) }
                else { Text(value) }
            }.fontWeight(.medium).lineLimit(1).truncationMode(.middle)
        }
    }

    private func value(_ k: TokenKind) -> Int {
        switch k {
        case .cacheRead: item.cacheRead
        case .cacheWrite: item.cacheWrite
        case .output: item.output
        case .input: item.input
        }
    }

    static func stopLabel(_ s: String) -> String {
        switch s {
        case "end_turn": tr("end_turn（完成）")
        case "tool_use": tr("tool_use（调用工具）")
        case "max_tokens": tr("max_tokens（达到上限）")
        case "pause_turn": tr("pause_turn（暂停）")
        case "refusal": tr("refusal（拒绝）")
        default: s
        }
    }
}
