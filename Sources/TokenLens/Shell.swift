import SwiftUI
import Combine
import UniformTypeIdentifiers
import Charts

enum Page: String, CaseIterable, Identifiable, Hashable {
    case overview, requests, trends, models, projects, sessions, activity, sources, flow, execution, companion, hud

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: tr("控制台")
        case .requests: tr("请求流")
        case .trends: tr("趋势")
        case .execution: tr("执行分析")
        case .flow: tr("用量流向")
        case .models: AppLanguage.current == .english ? "Models" : tr("模型")
        case .projects: AppLanguage.current == .english ? "Projects" : tr("项目")
        case .sessions: AppLanguage.current == .english ? "Sessions" : tr("会话")
        case .activity: tr("活跃时段")
        case .sources: tr("数据源")
        case .hud: tr("智能体")
        case .companion: tr("小绫")
        }
    }

    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.33percent"
        case .requests: "text.line.last.and.arrowtriangle.forward"
        case .trends: "chart.bar.xaxis"
        case .execution: "chart.bar.doc.horizontal"
        case .flow: "arrow.triangle.branch"
        case .models: "cpu"
        case .projects: "folder"
        case .sessions: "bubble.left.and.text.bubble.right"
        case .activity: "calendar.day.timeline.left"
        case .sources: "externaldrive.connected.to.line.below"
        case .hud: "rectangle.3.group"
        case .companion: "pawprint"
        }
    }

    static let monitor: [Page] = [.overview, .requests]
    static let workspace: [Page] = [.hud, .sessions, .projects]
    static let analysis: [Page] = [.trends, .flow, .execution, .models, .activity]
    static let manage: [Page] = [.sources]
}

struct RangePicker: View {
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings: AppSettings?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewState private var editing = false

    var body: some View {
        let glass = !reduceTransparency && (settings?.glassPanels ?? true)
        RangeSegments(range: store.range, glass: glass) { range in
            if range == .custom { editing = true }
            else { store.select(range) }
        }
        // Keep SwiftUI and the native tabs at the same size on first attachment and selection.
        .controlSize(.extraLarge)
        .fixedSize()
        .background {
            if !glass { Color.clear.lensSurface(in: Capsule()) }
        }
        .popover(isPresented: $editing, arrowEdge: .bottom) { CustomPeriodEditor(period: store.customPeriod) }
    }
}

/// A target/action control also reports clicks on the already-selected custom range.
private struct RangeSegments: NSViewRepresentable {
    let range: TimeRange
    let glass: Bool
    let activate: (TimeRange) -> Void

    func makeNSView(context: Context) -> ToolbarRangeView {
        ToolbarRangeView()
    }

    func updateNSView(_ bar: ToolbarRangeView, context: Context) {
        bar.setGlassEnabled(glass)
        bar.control.apply(range, activate: activate)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ToolbarRangeView, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }
}

/// AppKit places the entire capsule as one toolbar view. The glass surface and
/// native labels share a coordinate space throughout a window toolbar update.
final class ToolbarRangeView: NSView {
    let control: NativeRangeSegments
    let glass = NSGlassEffectView()
    private let labels = NSView()

    init() {
        let segments = NativeRangeSegments.make()
        control = segments
        let nativeSize = segments.intrinsicContentSize
        super.init(frame: NSRect(x: 0, y: 0, width: nativeSize.width + 3, height: nativeSize.height))
        glass.frame = bounds
        glass.cornerRadius = bounds.height / 2
        addSubview(glass)
        labels.frame = bounds
        labels.autoresizingMask = [.width, .height]
        segments.frame = bounds.insetBy(dx: 1.5, dy: 0)
        labels.addSubview(segments)
        // AppKit composites its contentView above the glass sampling layer.
        glass.contentView = labels
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let size = control.intrinsicContentSize
        return NSSize(width: size.width + 3, height: size.height)
    }

    func setGlassEnabled(_ enabled: Bool) {
        guard enabled != (glass.contentView === labels) else { return }
        let wasFocused = window?.firstResponder === control
        if enabled {
            labels.removeFromSuperview()
            glass.contentView = labels
            glass.isHidden = false
        } else {
            glass.contentView = nil
            glass.isHidden = true
            addSubview(labels)
        }
        layoutRange()
        if wasFocused { window?.makeFirstResponder(control) }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        layoutRange()
    }

    private func layoutRange() {
        // A toolbar can probe a zero-width view before assigning its final size.
        // Compute both frames from the new bounds; autoresizing the collapsed
        // control would accumulate the two 1.5 pt end insets on the next pass.
        glass.frame = bounds
        if glass.isHidden { labels.frame = bounds } else { labels.setFrameSize(bounds.size) }
        control.frame = NSRect(x: labels.bounds.minX + 1.5, y: labels.bounds.minY,
                               width: max(0, labels.bounds.width - 3), height: labels.bounds.height)
    }
}

final class NativeRangeSegments: NSSegmentedControl {
    private var applied: TimeRange = .month
    private var keyboardRange: TimeRange?
    private let motion = SelectionMotion()
    private var activate: ((TimeRange) -> Void)?

    static func make() -> NativeRangeSegments {
        let control = NativeRangeSegments(labels: TimeRange.allCases.map(\.label), trackingMode: .selectOne,
                                          target: nil, action: nil)
        control.target = control
        control.action = #selector(pressed)
        control.segmentStyle = .automatic
        control.borderShape = .capsule
        #if compiler(>=6.4)
        if #available(macOS 27, *) { control.role = .tabs }
        #endif
        control.setAccessibilityLabel(tr("时间范围"))
        control.controlSize = .extraLarge
        let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .medium)
        control.font = font
        // Preserve the original capsule width unless a localized title needs more space.
        for (index, range) in TimeRange.allCases.enumerated() {
            let title = (range.label as NSString).size(withAttributes: [.font: font]).width
            control.setWidth(max(55, ceil(title) + 2), forSegment: index)
            control.setToolTip(range == .custom ? tr("选择或修改日期范围") : range.longLabel, forSegment: index)
        }
        return control
    }

    func apply(_ range: TimeRange, activate: @escaping (TimeRange) -> Void) {
        self.activate = activate
        if applied != range { keyboardRange = nil }
        applied = range
        if let index = TimeRange.allCases.firstIndex(of: range), selectedSegment != index { selectedSegment = index }
    }

    @objc private func pressed() {
        let options = TimeRange.allCases
        guard options.indices.contains(selectedSegment) else { return }
        let choice = options[selectedSegment]
        keyboardRange = nil
        // The custom editor commits only on Apply. Cancelling preserves the applied selection.
        if choice == .custom, let index = options.firstIndex(of: applied) { selectedSegment = index }
        motion.perform { activate?(choice) }
    }

    override func keyDown(with event: NSEvent) {
        let current = keyboardRange ?? applied
        let plain = event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        guard plain else { super.keyDown(with: event); return }
        let direction: MoveCommandDirection
        switch event.specialKey {
        case .leftArrow: direction = .left
        case .rightArrow: direction = .right
        default:
            if [" ", "\r"].contains(event.characters) { motion.perform { activate?(current) } }
            else { super.keyDown(with: event) }
            return
        }
        guard let next = current.neighbor(direction) else { return }
        keyboardRange = next
        let segments = cell as? NSSegmentedCell
        if direction == .right { segments?.makeNextSegmentKey() }
        else { segments?.makePreviousSegmentKey() }
        if next != .custom { activate?(next) }
    }

    override func resignFirstResponder() -> Bool {
        keyboardRange = nil
        return super.resignFirstResponder()
    }
}

extension TimeRange {
    func neighbor(_ direction: MoveCommandDirection) -> TimeRange? {
        guard direction == .left || direction == .right, let index = Self.allCases.firstIndex(of: self) else { return nil }
        let next = index + (direction == .right ? 1 : -1)
        return Self.allCases.indices.contains(next) ? Self.allCases[next] : nil
    }
}

/// The request list and flow graph use the same record index. A sidebar round
/// trip between them must not cancel a large index that is already being built.
struct NavigationAnalysisLoad {
    struct Detail: Equatable {
        let page: Page
        let generation: Int
    }

    let records: Int?
    let detail: Detail?

    init(page: Page, generation: Int, recordsGeneration: Int, sourceCoverage: Bool = true) {
        let needsRecords = page == .requests || page == .flow
        records = needsRecords && recordsGeneration != generation ? generation : nil
        switch page {
        case .flow where recordsGeneration == generation:
            detail = Detail(page: .flow, generation: generation)
        case .execution, .sources:
            detail = (page == .execution || sourceCoverage) ? Detail(page: .execution, generation: generation) : nil
        default:
            detail = nil
        }
    }
}

struct RootView: View {
    @Environment(\.companion) private var companion
    let navigation: PageNavigation

    var body: some View {
        // The range is global to this window. Changing sidebar selections, showing
        // a detail pane or refreshing the export menu need not replace its toolbar item.
        DashboardDocument(navigation: navigation)
            .toolbar {
                ToolbarItem(id: "tokenlens.range", placement: .principal) {
                    if navigation.displayed == .companion, let companion {
                        PetTabs(m: companion.m)
                    } else if [.hud, .sessions, .sources].contains(navigation.displayed) {
                        WorkspacePicker(page: navigation.displayed, modes: navigation.modes)
                    } else if navigation.displayed == .activity && navigation.modes.byProject {
                        Button { navigation.modes.byProject = false } label: {
                            Label(tr("活跃时段"), systemImage: "chevron.backward")
                        }.buttonStyle(.glass)
                    } else {
                        RangePicker()
                    }
                }.sharedBackgroundVisibility(.hidden)
            }
    }
}

private struct DashboardDocument: View {
    @Environment(\.companion) private var companion
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionDisabled) private var motionDisabled
    let navigation: PageNavigation
    private var page: Page { navigation.displayed }
    private var pageBinding: Binding<Page> {
        Binding(get: { navigation.selected }, set: { navigation.select($0) })
    }
    @ViewState private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @ViewState private var refreshPulse = 0
    @ViewState private var showWeeklyReport = false
    @ViewState private var showReview = false
    @ViewState private var usesShortSubtitle = true
    @ViewState private var exportTask: Task<Void, Never>?
    @ViewState private var pendingRequest: FeedItem?
    @ViewState private var requestQuery = RequestLogQuery()
    @ViewState private var requestResult = RequestLogResult()
    @ViewState private var requestBrowser = RequestBrowserState()
    @ViewState private var requestScroll = RequestTable.ScrollPosition()
    @ViewState private var modelTable = NativeTableCache<ModelTable.Coordinator>()
    @ViewState private var sessionFilter = SessionLogFilter()
    @ViewState private var savedClients: [UsageScope: (requests: Client?, sessions: Client?)] = [:]
    @ViewState private var sessionBrowser = SessionBrowserState()

    private var suspendMotion: Bool { motionDisabled || lowPower || WindowKeeper.shared.dashboardOccluded }
    private var suppressMotion: Bool { suspendMotion || reduceMotion }

    var body: some View {
        let visit = navigation.visit
        let extraClients = page == .sources && navigation.modes.source == .library
        let load = NavigationAnalysisLoad(page: page, generation: store.analysisGeneration,
                                          recordsGeneration: page == .requests || page == .flow ? store.recordsGeneration : -1,
                                          sourceCoverage: !extraClients)
        NavigationSplitView {
            Sidebar(page: pageBinding)
                .navigationSplitViewColumnWidth(min: 176, ideal: 196, max: 240)
        } detail: {
            // Bound the request/session split to the document. Opening details can resize
            // the list but must never renegotiate the sidebar, toolbar or window frame.
            GeometryReader { bounds in
                NavigationInputGate(navigation: navigation, content:
                    HSplitView {
                        NavigationSurface(selection: page, visit: visit, ready: destinationReady, fillsViewport: true,
                                          nativeEntrance: page.usesResidentHost) {
                            detail
                        }
                        .frame(minWidth: min(360, bounds.size.width), maxWidth: .infinity, maxHeight: .infinity)
                        .layoutPriority(1)
                        if showsDetailPanel {
                            detailPanel
                        }
                    }
                )
                .frame(width: bounds.size.width, height: bounds.size.height)
                .onExitCommand(perform: page == .requests && showsDetailPanel ? closeDetailPanel : nil)
            }
            // Never sample an incoming table or chart through the title bar.
            .scrollEdgeEffectHidden(true, for: .top)
            .navigationTitle(page.title)
            .navigationSubtitle(documentSubtitle)
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.size.width < 900
            } action: { usesShortSubtitle = $0 }
        }
        .task(id: load.records) {
            if load.records != nil {
                let started = LensWorkClock()
                await store.prepareAnalysis(for: .requests)
                LensLoadClock.finish(tr("正在整理请求…"), since: started)
            }
        }
        .task(id: load.detail) {
            if let detail = load.detail {
                let started = LensWorkClock()
                await store.prepareAnalysis(for: detail.page)
                LensLoadClock.finish(detail.page == .flow ? tr("正在整理用量流向…") : tr("正在整理执行记录…"), since: started)
            }
        }
        .buttonStyle(LensActionStyle())
        .toolbar {
            if page == .companion, let companion {
                ToolbarItem(id: "tokenlens.companion", placement: .primaryAction) {
                    PetControls(m: companion.m, p: companion.m.prefs)
                }.sharedBackgroundVisibility(.hidden)
            } else {
                toolbar
            }
        }
        .transaction(value: page) { $0.animation = nil }
        .environment(\.pageVisit, visit)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .frame(minWidth: 960, minHeight: 620)
        .background(WindowBackdrop(boosted: store.boost.enabled))
        .background(WindowAccessor())
        .fontDesign(settings.codeFont ? .monospaced : .default)
        .id(settings.codeFont)
        .preferredColorScheme(settings.theme.scheme)
        .onChange(of: navigation.modes.session) { _, mode in
            if mode != .history { sessionBrowser.showInspector = false }
        }
        .onChange(of: store.scope) { old, new in
            pendingRequest = nil
            // Preserve each scope's own filters, without carrying a different
            // provider's tool into a new request list or session export.
            savedClients[old] = (requestQuery.client, sessionFilter.client)
            requestQuery.client = savedClients[new]?.requests
            sessionFilter.client = savedClients[new]?.sessions
            requestBrowser.select(nil)
            requestBrowser.page = 0
            sessionBrowser.selection = nil
            sessionBrowser.showInspector = false
        }
        .onChange(of: pendingRequest != nil && navigation.selected != .requests) { _, cancelled in
            if cancelled { pendingRequest = nil }
        }
        .lensSheet(isPresented: $showReview) { UsageReviewSheet() }
        .lensSheet(isPresented: $showWeeklyReport) { WeeklyReportSheet() }
        .environment(\.motionDisabled, suspendMotion)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: RunLoop.main)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        .transaction { transaction in
            if suppressMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }

    private var showsDetailPanel: Bool {
        switch page {
        case .requests: pendingRequest != nil || requestBrowser.showInspector
        case .sessions: navigation.modes.session == .history && sessionBrowser.showInspector
        default: false
        }
    }

    private func closeDetailPanel() {
        switch page {
        case .requests:
            pendingRequest = nil
            requestBrowser.showInspector = false
        case .sessions: sessionBrowser.showInspector = false
        default: break
        }
    }

    private var detailPanel: some View {
        let isRequest = page == .requests
        let title = isRequest ? tr("请求详情") : tr("会话详情")
        return VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                if !isRequest {
                    Button(action: closeDetailPanel) {
                        Image(systemName: "sidebar.trailing")
                    }
                    .accessibilityLabel(tr("收起") + title)
                    .help(tr("收起") + title)
                    .keyboardShortcut(.cancelAction)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            inspectorContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .frame(minWidth: isRequest ? 240 : 280, idealWidth: isRequest ? 290 : 320,
               maxWidth: isRequest ? 460 : 420)
    }

    @ViewBuilder private var inspectorContent: some View {
        if page == .requests {
            let visible = requestQuery == RequestLogQuery() ? store.exploration.newestRequests : requestResult
            let currentScope = visible.query == requestQuery && visible.scope == store.exploration.newestRequests.scope
            Group {
                let selection = currentScope ? visible.page(requestBrowser.page).first { $0.id == requestBrowser.selection } : nil
                if let row = pendingRequest ?? selection {
                    RequestInspector(item: row, sessionTitle: store.sessionTitle(row.sessionId),
                                     file: store.filePath(for: row.sessionId))
                } else {
                    ContentUnavailableView(tr("选择一条请求"), systemImage: "sidebar.right",
                                           description: Text(tr("选中后可查看这次响应调用了哪些工具、为何停止、费用如何构成。")))
                }
            }
        } else if page == .sessions {
            let scope = SessionListQuery(filter: sessionFilter, interval: store.snapshot.interval,
                                         vendor: store.snapshot.vendor, client: store.snapshot.client,
                                         currency: settings.displayBook.display, generation: store.analysisGeneration)
            Group {
                if sessionBrowser.applied?.sharesScope(with: scope) == true, let id = sessionBrowser.selection,
                   let index = sessionBrowser.result.indices[id] {
                    SessionInspector(row: sessionBrowser.result.rows[index]).id(id)
                } else {
                    ContentUnavailableView(tr("选择一个会话"), systemImage: "sidebar.right",
                                           description: Text(tr("在列表中选中会话即可查看请求明细。")))
                }
            }
        }
    }

    private var destinationReady: Bool {
        guard store.hasLoaded || page == .sources || page == .companion else { return false }
        switch page {
        case .requests: return store.recordsGeneration >= 0
        case .flow: return store.flowsGeneration >= 0
        case .execution: return store.executionGeneration >= 0
        default: return true
        }
    }

    @ViewBuilder private var detail: some View {
        if !store.hasLoaded && page != .sources && page != .companion {
            VStack(alignment: .center, spacing: 10) {
                if page == .overview, store.hasScopedWait {
                    ConsentLiveButton(sessions: store.scopedActiveAgents, width: 180)
                }
                Text(tr("正在读取本机用量")).font(.headline)
                HUDReadProgressCard(store: store, preferLedger: true).frame(maxWidth: 460)
                Text(tr("首次读取压缩会话可能需要一些时间。")).font(.caption).foregroundStyle(.secondary)
                Button(tr("查看数据源")) { navigation.select(.sources) }.controlSize(.small)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            pageContent
        }
    }

    @ViewBuilder private var pageContent: some View {
        switch page {
        case .sessions where navigation.modes.session != .history:
            if navigation.modes.session == .archive { ChatArchiveView().padding(14) }
            else { HUDWorkbench() }
        case .overview, .requests, .trends, .sessions:
            let route = page
            FrequentPageHost(page: route) { frequentPage(route) }
        case .flow:
            if store.flowsGeneration < 0 { LensLoadingStatus(tr("正在整理用量流向…")) }
            else { FlowPage() }
        case .execution:
            if store.executionGeneration < 0 { LensLoadingStatus(tr("正在整理执行记录…")) }
            else { ExecutionPage() }
        case .models: ModelsPage(tableCache: modelTable)
        case .projects: ProjectsPage()
        case .activity:
            if navigation.modes.byProject { AgentMetrics().padding(14) }
            else { ActivityPage { navigation.modes.byProject = true } }
        case .sources:
            if navigation.modes.source == .library { AgentLibrary().padding(14) }
            else { SourcesPage() }
        case .hud: AgentWorkspace(navigation: navigation)
        case .companion:
            if let companion {
                PetHouse(m: companion.m, p: companion.m.prefs)
                    .background(PetPageHost(controller: companion))
            }
        }
    }

    @ViewBuilder private func frequentPage(_ route: Page) -> some View {
        switch route {
        case .overview:
            OverviewPage(page: pageBinding, showWeeklyReport: $showWeeklyReport) { row in
                let range = store.snapshot.interval
                if row.date < range.start || row.date >= range.end { store.select(.all) }
                requestQuery = RequestLogQuery()
                pendingRequest = row
                navigation.select(.requests)
            }
        case .requests:
            if store.recordsGeneration < 0 { LensLoadingStatus(tr("正在整理请求…")) }
            else { RequestsPage(query: $requestQuery, result: $requestResult, pendingRequest: $pendingRequest, browser: $requestBrowser, scrollPosition: requestScroll) }
        case .trends: TrendsPage()
        case .sessions: SessionsPage(filter: $sessionFilter, browser: sessionBrowser)
        default: EmptyView()
        }
    }

    private var documentSubtitle: String {
        if navigation.modes.usesRange(on: page) { return usesShortSubtitle ? compactSubtitle : subtitle }
        switch page {
        case .companion: return tr("桌面伙伴")
        case .sessions: return navigation.modes.session == .archive ? tr("本机") : tr("按会话查看")
        case .activity: return tr("近 52 周")
        case .sources: return tr("本机")
        default: return tr("全部来源")
        }
    }

    private var compactSubtitle: String {
        guard store.lastUpdated != nil else { return tr("正在读取记录") }
        if store.isCheckingCachedLedger { return tr("缓存账本 · 正在核对") }
        return (AppPreferences.isDemo ? tr("演示 · ") : "") + store.scope.label + " · " + Fmt.span(store.snapshot.interval)
    }

    private var subtitle: String {
        guard let t = store.lastUpdated else { return tr("正在读取会话记录…") }
        if store.isCheckingCachedLedger { return tr("缓存账本 · 上次扫描 ") + t.formatted(date: .abbreviated, time: .shortened) + tr(" · 正在核对") }
        let scope = store.scope.label
        return (AppPreferences.isDemo ? tr("合成预览 · ") : "") + tr("\(scope) · \(Fmt.span(store.snapshot.interval)) · 更新于 \(t.formatted(date: .omitted, time: .shortened))")
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if navigation.modes.usesRange(on: page) {
            ToolbarItem(id: "tokenlens.source", placement: .primaryAction) {
                Menu {
                    Picker(tr("来源"), selection: Binding(
                        get: { store.scope },
                        set: { store.selectScope($0) }
                    )) {
                        Label(tr("全部来源"), systemImage: "square.stack.3d.up").tag(UsageScope.all)
                        Divider()
                        ForEach(Vendor.allCases) { v in
                            Label(v.label, systemImage: v.symbol).tag(UsageScope.vendor(v))
                        }
                        Divider()
                        Label(tr("Antigravity · 客户端"), systemImage: Client.antigravity.symbol).tag(UsageScope.antigravity)
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label(store.scope.label,
                          systemImage: store.scope == .all ? "line.3.horizontal.decrease.circle"
                                                                 : "line.3.horizontal.decrease.circle.fill")
                }
                .help(tr("按来源筛选 · ") + store.scope.label)
            }

            ToolbarItem(id: "tokenlens.export", placement: .primaryAction) {
                Menu {
                    Button(tr("费用、档位与年度复盘…")) { showReview = true }
                        .disabled(store.appliedRevision != store.revision)
                    Button(tr("生成用量周报…")) { showWeeklyReport = true }
                    Divider()
                    if exportTask != nil {
                        Button(tr("取消导出"), role: .destructive) { exportTask?.cancel() }
                    } else {
                        Group {
                            if page == .requests {
                                let isDefault = requestQuery == RequestLogQuery()
                                let visible = isDefault ? store.exploration.newestRequests : requestResult
                                let ready = store.recordsGeneration == store.analysisGeneration &&
                                    (isDefault || visible.matches(requestQuery, generation: store.recordsGeneration))
                                Button(ready ? tr("导出筛选结果（\(visible.count) 条）…") : tr("正在筛选…")) {
                                    export(.filtered(visible), name: tr("TokenLens-请求"))
                                }.disabled(!ready || visible.count == 0)
                            } else {
                                Button(tr("导出范围内请求 (CSV)…")) { export(store.rangeExport(), name: tr("TokenLens-请求")) }
                            }
                            Button(page == .sessions ? tr("导出筛选后的会话 (CSV)…") : tr("导出范围内会话 (CSV)…")) {
                                export(.sessions(store.snapshot.sessions, page == .sessions ? sessionFilter : SessionLogFilter()), name: tr("TokenLens-会话"))
                            }
                            Button(tr("导出按\(store.snapshot.unit == .hour ? tr("小时") : tr("天"))明细 (CSV)…")) {
                                export(.daily(store.snapshot.buckets, store.snapshot.unit), name: tr("TokenLens-明细"))
                            }
                        }.disabled(store.appliedRevision != store.revision || !store.pricingIsCurrent)
                    }
                } label: {
                    Label(exportTask == nil ? tr("导出") : tr("正在导出"), systemImage: exportTask == nil ? "square.and.arrow.up" : "hourglass")
                }
                .disabled(exportTask == nil && !store.pricingIsCurrent)
                .help(store.pricingIsCurrent ? tr("导出 CSV") : tr("正在更新费用"))
            }

        }
        ToolbarItem(id: "tokenlens.refresh", placement: .primaryAction) {
            Button {
                if !suppressMotion { refreshPulse &+= 1 }
                Task { await store.reload() }
            } label: {
                Label(tr("刷新"), systemImage: "arrow.clockwise")
                    .symbolEffect(.rotate, options: .speed(1.5), value: refreshPulse)
            }
            .keyboardShortcut("r")
            .help(tr("刷新（⌘R）\n") + subtitle)
        }
    }

    private func export(_ source: LedgerExport, name: String) {
        guard exportTask == nil else { return }
        let currency = settings.currency
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.message = source.columns(currency: currency).replacingOccurrences(of: ",", with: " · ")
        panel.nameFieldStringValue = "\(name)-\(store.range.label).csv"
        let checkbox = NSButton(checkboxWithTitle: tr("包含真实会话、项目、分支（可能含首条提示词）"), target: nil, action: nil)
        checkbox.sizeToFit()
        if case .daily = source {} else { panel.accessoryView = checkbox }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let includeNames = checkbox.state == .on
        exportTask = Task { @MainActor in
            defer { exportTask = nil }
            let worker = Task.detached(priority: .utility) {
                try source.save(to: url, currency: currency, includeNames: includeNames)
            }
            do { try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() } }
            catch is CancellationError { return }
            catch { NSAlert(error: error).runModal() }
        }
    }
}

struct Sidebar: View {
    @Binding var page: Page
    @Environment(UsageStore.self) private var store
    @Environment(\.companion) private var companion

    var body: some View {
        List(selection: Binding(get: { page }, set: { if let p = $0 { page = p } })) {
            Section(tr("监控")) {
                ForEach(Page.monitor) { p in
                    SidebarPageLabel(destination: p, selected: p == page).tag(p)
                }
            }
            Section(tr("工作区")) {
                ForEach(Page.workspace) { p in
                    if p == .hud {
                        AgentSidebarLabel(selected: p == page).tag(p)
                    } else {
                        SidebarPageLabel(destination: p, selected: p == page).tag(p)
                    }
                }
            }
            Section(tr("分析")) {
                ForEach(Page.analysis) { p in
                    SidebarPageLabel(destination: p, selected: p == page).tag(p)
                }
            }
            Section(tr("管理")) {
                ForEach(Page.manage) { p in
                    SidebarPageLabel(destination: p, selected: p == page).tag(p)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                if let shortcut = companion?.shortcut, shortcut.available {
                    PetSidebarButton(shortcut: shortcut)
                }
                SidebarReadingSummary()
            }
            .padding(10)
        }
    }
}

/// Observe waiting work independently of the rest of the sidebar.
private struct AgentSidebarLabel: View {
    @Environment(UsageStore.self) private var store
    let selected: Bool
    var body: some View {
        let waiting = store.waitingAgents.count
        SidebarPageLabel(destination: .hud, selected: selected)
            .badge(waiting)
            .accessibilityValue(waiting > 0 ? tr("等你确认") + " \(waiting)" : "")
    }
}

/// Play the sidebar symbol once, independently of the destination’s entrance.
private struct SidebarPageLabel: View {
    let destination: Page
    let selected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled
    @Environment(\.pageVisit) private var visit
    @ViewState private var pulse = 0

    var body: some View {
        Label {
            Text(destination.title)
        } icon: {
            Image(systemName: destination.symbol)
                .symbolEffect(.bounce.byLayer, options: .speed(1.8), value: pulse)
        }
        .onChange(of: selected) { _, selected in
            if selected && visit.animated && !reduced && !disabled { pulse &+= 1 }
        }
    }
}

/// Totals for the range picked in the toolbar, so switching ranges visibly changes it.
struct SidebarSummary: View {
    @Environment(UsageStore.self) private var store

    var body: some View {
        let t = store.snapshot.totals
        VStack(alignment: .leading, spacing: 6) {
            let range = Text(store.snapshot.rangeTitle).font(.system(size: 12, weight: .semibold))
            let dates = Text(Fmt.span(store.snapshot.interval)).font(.mono(10.5)).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                AppIconView().frame(width: 18, height: 18)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) { range; Spacer(minLength: 0); dates }
                    VStack(alignment: .leading, spacing: 2) { range; dates }
                }
            }
            RollingNumber(Fmt.tokens(t.total), value: Double(t.total), counting: Fmt.compact)
                .font(.mono(20, weight: .semibold))
            HStack {
                RollingNumber(Fmt.coveredMoney(t, approximate: true), value: t.cost,
                              counting: { Fmt.coveredMoney(t, value: $0, approximate: true) })
                Spacer()
                RollingNumber(tr("\(t.requests) 次"), value: Double(t.requests), counting: { String(Int($0.rounded())) + tr(" 次") })
            }
            .font(.mono(11).monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(11)
        .lensSurface(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Shared chart pieces

/// What a trend chart stacks by.
enum StackMode: String, CaseIterable, Identifiable {
    case kind, vendor, model
    var id: String { rawValue }
    var label: String {
        switch self {
        case .kind: tr("按类型")
        case .vendor: tr("按来源")
        case .model: tr("按模型")
        }
    }
}

enum TrendMetric: String, CaseIterable, Identifiable {
    case tokens, cost, output, requests
    var id: String { rawValue }
    var label: String {
        switch self {
        case .tokens: "Token"
        case .cost: tr("费用")
        case .output: tr("输出")
        case .requests: tr("请求")
        }
    }

    /// Axis labels: whole currency units, so the baseline reads "¥0", not "¥0.00".
    func axis(_ v: Double) -> String {
        self == .cost ? Fmt.money(v, digits: v == 0 || v >= 10 ? 0 : 2) : format(v)
    }

    func format(_ v: Double) -> String {
        switch self {
        case .cost: Fmt.money(v, digits: v >= 100 ? 0 : 2)
        case .requests: Int(v).formatted()
        default: Fmt.compact(v)
        }
    }
}

private struct TrendPoint {
    let start, end: Double
    let series: String
    let base, top: Double
}

struct SeriesKey: Hashable {
    let name: String
    let color: Color
    var modelID: String? = nil
    var chartKey: String { modelID ?? name }
}

/// Stacked bar chart over the snapshot's buckets with a hover tooltip.
struct StackedTrendChart: View {
    let snapshot: Snapshot
    let metric: TrendMetric
    let stack: StackMode
    var height: CGFloat = 260
    var fillHeight = false
    var showLegend = true
    var sharedCursor: TrendCursor? = nil
    @ViewState private var localCursor = TrendCursor()
    @Environment(UsageStore.self) private var store

    private var unit: Calendar.Component { snapshot.unit }

    /// Series in fixed order; colour follows the entity.
    var series: [SeriesKey] {
        switch (metric, stack) {
        case (.tokens, .kind): return TokenKind.allCases.map { SeriesKey(name: $0.label, color: $0.color) }
        case (_, .vendor): return snapshot.vendors.map { SeriesKey(name: $0.vendor.label, color: $0.vendor.color) }
        case (_, .model):
            let models = snapshot.models.prefix(7)
            let byLabel = Dictionary(grouping: models, by: \.name)
            return models.map { model in
                let label = byLabel[model.name]?.count == 1 ? model.name : model.model
                return SeriesKey(name: label, color: model.color, modelID: model.model)
            }
                + (snapshot.models.count > 7 ? [SeriesKey(name: tr("其他模型"), color: Palette.other)] : [])
        default: return [SeriesKey(name: metric.label, color: Palette.accent)]
        }
    }

    private func value(_ b: Bucket, _ key: SeriesKey, topModels: Set<String>) -> Double {
        switch (metric, stack) {
        case (.tokens, .kind):
            let kind = TokenKind.allCases.first { $0.label == key.name }!
            return Double(b.totals.value(kind))
        case (.tokens, .vendor):
            return Double(b.tokensByVendor[vendor(key)] ?? 0)
        case (.cost, .vendor):
            return b.costByVendor[vendor(key)]?.value ?? 0
        case (.tokens, .model), (.cost, .model):
            if let model = key.modelID {
                return metric == .cost ? b.costByModel[model, default: 0] : Double(b.tokensByModel[model, default: 0])
            }
            if metric == .cost {
                return b.costByModel.filter { !topModels.contains($0.key) }.values.reduce(0, +)
            }
            return Double(b.tokensByModel.filter { !topModels.contains($0.key) }.values.reduce(0, +))
        default:
            return scalar(b)
        }
    }

    private func vendor(_ key: SeriesKey) -> Vendor { Vendor.allCases.first { $0.label == key.name } ?? .other }

    private func scalar(_ b: Bucket) -> Double {
        switch metric {
        case .tokens: Double(b.tokens)
        case .cost: b.cost
        case .output: Double(b.output)
        case .requests: Double(b.requests)
        }
    }

    /// Model stacking only has per-model cost; token/request metrics fall back to a single series there.
    private var effectiveSeries: [SeriesKey] {
        if stack == .model && (metric == .output || metric == .requests) {
            return [SeriesKey(name: metric.label, color: Palette.accent)]
        }
        if stack == .kind && metric != .tokens { return [SeriesKey(name: metric.label, color: Palette.accent)] }
        if stack == .vendor && (metric == .output || metric == .requests) {
            return [SeriesKey(name: metric.label, color: Palette.accent)]
        }
        return series
    }

    var body: some View {
        let keys = effectiveSeries
        let data = TrendSeries(snapshot.buckets, metric: metric)
        let count = max(1, snapshot.buckets.count)
        let step = max(1, Int(ceil(Double(count) / 8)))
        let ticks = stride(from: 0, to: data.count, by: step).map { Double($0) + 0.5 }
        let topModels = stack == .model ? Set(snapshot.models.prefix(7).map(\.model)) : []
        var points: [TrendPoint] = []
        points.reserveCapacity(snapshot.buckets.count * keys.count)
        var highest = 0.0001
        for (index, bucket) in snapshot.buckets.enumerated() where data.gaps[index] == nil {
            var total = 0.0
            let slot = data.cumulative.points[index]
            for key in keys {
                let amount = keys.count == 1 ? scalar(bucket) : value(bucket, key, topModels: topModels)
                guard amount > 0 else { continue }
                points.append(TrendPoint(start: slot.barStart, end: slot.barEnd, series: key.chartKey, base: total, top: total + amount))
                total += amount
            }
            highest = max(highest, total)
        }
        return VStack(alignment: .leading, spacing: 8) {
            if showLegend && keys.count > 1 {
                LegendRow(items: keys.map { ($0.name, $0.color) })
            }
            chart(points: points, keys: keys, data: data, top: highest * 1.06, ticks: ticks, topModels: topModels)
                .drawOn(trigger: "\(store.appliedRevision)-\(metric.rawValue)-\(stack.rawValue)")
                .frame(minHeight: height, idealHeight: height, maxHeight: fillHeight ? .infinity : height)
                .onChange(of: snapshot.interval) { localCursor.reset() }
                .onChange(of: snapshot.vendor) { localCursor.reset() }
                .onChange(of: snapshot.client) { localCursor.reset() }
                .onDisappear { localCursor.reset() }
        }
    }

    private func chart(points: [TrendPoint], keys: [SeriesKey], data: TrendSeries, top: Double, ticks: [Double],
                       topModels: Set<String>) -> some View {
        return Chart {
            RectanglePlot(points, xStart: .value(tr("时段"), \.start), xEnd: .value(tr("时段"), \.end),
                          yStart: .value(tr("用量"), \.base), yEnd: .value(tr("用量"), \.top))
                .foregroundStyle(by: .value(tr("系列"), \.series))
                .cornerRadius(2.5)
        }
        .chartForegroundStyleScale(domain: keys.map(\.chartKey), range: keys.map(\.color))
        .chartLegend(.hidden)
        .chartXScale(domain: 0...Double(max(1, data.count)), range: .plotDimension(padding: 0))
        .chartOverlay { proxy in
            TrendGuide(cursor: sharedCursor ?? localCursor, source: .bars, series: data, proxy: proxy, color: Palette.accent) { index in
                tooltip(snapshot.buckets[index], keys: keys, topModels: topModels, gap: data.gaps[index])
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.65, dash: [3, 4])).foregroundStyle(Color.primary.opacity(0.16))
                AxisValueLabel {
                    if let d = v.as(Double.self) { Text(metric.axis(d)).font(.mono(9.5)).monospacedDigit() }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: ticks) { tick in
                if let x = tick.as(Double.self), snapshot.buckets.indices.contains(Int(x)) {
                    let anchor: UnitPoint = x == ticks.first ? .topLeading : x == ticks.last ? .topTrailing : .top
                    AxisValueLabel(centered: false, anchor: anchor) {
                        Text(snapshot.buckets[Int(x)].date, format: unit == .hour ? .dateTime.hour() : .dateTime.month(.defaultDigits).day())
                            .font(.mono(9.5))
                    }
                }
            }
        }
        .chartYScale(domain: 0...top)
        .transaction(value: store.appliedRevision) { $0.animation = nil }
    }

    private func tooltip(_ b: Bucket, keys: [SeriesKey], topModels: Set<String>, gap: TrendSeries.Gap?) -> some View {
        TooltipSurface {
            Text(b.date.formatted(unit == .hour ? .dateTime.month().day().hour()
                                                : .dateTime.month().day().weekday(.abbreviated)))
                .font(.mono(11, weight: .semibold))
            if let gap {
                Text(localizedLabel(gap.rawValue)).font(.caption).foregroundStyle(.secondary)
            } else {
                if keys.count > 1 {
                    ForEach(keys, id: \.chartKey) { k in
                        let v = value(b, k, topModels: topModels)
                        if v > 0 { TooltipRow(color: k.color, label: k.name, value: metric.format(v)) }
                    }
                    Divider()
                }
                TooltipRow(color: nil, label: tr("合计"), value: metric == .cost ? Fmt.coveredMoney(b.totals) : metric.format(scalar(b)))
                if metric != .cost { TooltipRow(color: nil, label: tr("费用"), value: Fmt.coveredMoney(b.totals)) }
                if metric != .requests { TooltipRow(color: nil, label: tr("请求"), value: "\(b.requests)") }
            }
        }
    }
}
