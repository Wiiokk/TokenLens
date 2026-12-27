import SwiftUI

/// A client-qualified identity keeps identical provider session IDs apart. All
/// clients share the same local ledger, independent of the dashboard's filters.
struct HUDSessionKey: Hashable, Sendable {
    let client: Client
    let session: String
    var archiveOnly = false

    // Independent of encrypted chat retention. Never persist session IDs, names or paths.
    var shelfID: String { archiveOnly ? session : LedgerIndex.key(client.rawValue + "|" + session) }

    var claudeURL: URL? {
        guard !archiveOnly, client == .claudeCode, let uuid = AgentInvocation.identifier(session) else { return nil }
        return URL(string: "claude://resume?session=" + uuid.uuidString.lowercased())
    }
}

struct HUDSession: Identifiable, Sendable {
    let id: HUDSessionKey
    var title = ""
    var project = ""
    var model = ""
    var branch = ""
    var latest = Date.distantPast
    var totals = Totals()
    var live: LiveTaskRow?
    var hasLedger = false
    var archiveID: String?
    var cachedShelfID: String?
    var today: Totals?
    var earliest = Date.distantFuture
    var lastRequest = Date.distantPast
    var trailing: [HUDMiniTurn] = []
    var lastTurn: String?
    var turnCount = 0
    var context: Int?
    var limit: Int?
    var parent: HUDSessionKey?
    var fork: HUDSessionKey?
    var depth = 0
    var log: String?
    var directory: String?
    var projectID: String?
    var name: String {
        if !title.isEmpty { return title }
        let identifier = id.session.split(separator: ":").last ?? id.session[...]
        return id.client.short + " · " + String(identifier.prefix(10))
    }
    var priority: Int { live?.signal.phase == .waiting ? 0 : live == nil ? 2 : 1 }

    mutating func append(_ event: UsageEvent, cost: LedgerCharge, day: DateInterval) {
        earliest = min(earliest, event.date)
        if event.date >= day.start && event.date < day.end {
            if today == nil { today = Totals() }
            today?.add(event, cost: cost)
        }
        hasLedger = true
        totals.add(event, cost: cost)
        if event.date >= latest {
            latest = event.date
            directory = event.projectDirectory ?? directory
            projectID = event.sourceProjectID ?? projectID
            if !event.project.isEmpty { project = event.project }
            if !event.model.isEmpty { model = event.model }
            if let branchName = event.branch { branch = branchName }
        }
        if event.kind == .request {
            if event.date >= lastRequest {
                lastRequest = event.date
                context = event.promptSize
                limit = event.contextWindow
            }
            // Keep a bounded miniature of the latest turns. For sources without
            // turn IDs the miniature shows requests, never fabricated turn counts.
            if event.turnID == nil || event.turnID != lastTurn || trailing.isEmpty {
                if trailing.count == 30 { trailing.removeFirst() }
                trailing.append(HUDMiniTurn())
            }
            lastTurn = event.turnID
            trailing[trailing.count - 1].append(event)
        }
    }
}

enum HUDSessionIndex {
    typealias History = [HUDSessionKey: HUDSession]

    /// Timestamp-only heartbeats do not affect the turn projection. Keep
    /// relative ordering fresh at most once a minute, but never delay a change
    /// in activity, identity, or live task details.
    static func needsProjection(_ signals: [AgentSignal], since previous: [AgentSignal], at now: Date) -> Bool {
        guard signals.count == previous.count else { return true }
        for (next, old) in zip(signals, previous) {
            if next.id != old.id || next.phase != old.phase || next.since != old.since ||
                next.project != old.project || next.agents != old.agents || next.antigravity != old.antigravity ||
                next.claudePromptKey != old.claudePromptKey || next.observed < old.observed ||
                next.observed.timeIntervalSince(old.observed) >= 60 || old.validThrough <= now ||
                next.validThrough <= now || next.observed > now { return true }
        }
        return false
    }

    static func collect(events: [UsageEvent], costs: [LedgerCharge], ledger: ExecutionLedger,
                        signals: [AgentSignal], archives: [ArchiveEntry], metadata: [String: SessionMeta] = [:],
                        cacheShelfIDs: Bool = false, now: Date = .now, calendar: Calendar = .current,
                        counter: LensUnitCounter? = nil) -> [HUDSession] {
        let history = index(events: events, costs: costs, ledger: ledger, now: now, calendar: calendar, counter: counter)
        let live = LiveTaskProjection.build(signals: signals, ledger: ledger, events: events, costs: costs, now: now)
        return merge(history, live: live, ledger: ledger, archives: archives, metadata: metadata, cacheShelfIDs: cacheShelfIDs)
    }

    /// One pass per ledger revision. Agent heartbeats never discard the receipt
    /// aggregates, nor do they keep the first index from reaching the screen.
    static func index(events: [UsageEvent], costs: [LedgerCharge], ledger: ExecutionLedger,
                      now: Date = .now, calendar: Calendar = .current, counter: LensUnitCounter? = nil) -> History {
        guard let day = calendar.dateInterval(of: .day, for: now) else { return [:] }
        var turnIDs: [HUDSessionKey: Set<String>] = [:]
        var rows: [HUDSessionKey: HUDSession] = [:]
        let work = events.count + ledger.turns.count
        for i in events.indices {
            if i.isMultiple(of: 512) {
                if Task.isCancelled { return [:] }
                counter?.report(i, of: work)
            }
            let event = events[i]
            guard event.client != .chat, !event.sessionId.isEmpty else { continue }
            let key = HUDSessionKey(client: event.client, session: event.sessionId)
            rows[key, default: HUDSession(id: key)].append(event, cost: costs.indices.contains(i) ? costs[i] : .unknown, day: day)
            if event.kind == .request, let id = event.turnID, !id.isEmpty {
                turnIDs[key, default: []].insert(id)
            }
        }
        // A session can have task records before its first metered response.
        var completed = events.count
        for turn in ledger.turns.values {
            if completed.isMultiple(of: 256) { counter?.report(completed, of: work) }
            completed += 1
            if Task.isCancelled { return [:] }
            guard let thread = ledger.threads[turn.threadID] else { continue }
            let key = HUDSessionKey(client: thread.client ?? .codex, session: turn.threadID)
            guard key.client != .chat else { continue }
            if !turn.id.isEmpty { turnIDs[key, default: []].insert(turn.id) }
            guard turn.observedAt > (rows[key]?.latest ?? .distantPast) else { continue }
            var row = rows[key] ?? HUDSession(id: key)
            row.latest = turn.observedAt
            if !turn.model.isEmpty { row.model = turn.model }
            rows[key] = row
        }
        for (key, ids) in turnIDs { rows[key]?.turnCount = ids.count }
        return rows
    }

    static func merge(_ history: History, live: [LiveTaskProject], ledger: ExecutionLedger,
                      archives: [ArchiveEntry], metadata: [String: SessionMeta], cacheShelfIDs: Bool) -> [HUDSession] {
        guard !Task.isCancelled else { return [] }
        var rows = history
        for group in live {
            for task in group.rows {
                let key = HUDSessionKey(client: task.signal.client, session: task.thread)
                var row = rows[key] ?? HUDSession(id: key)
                row.live = task
                row.latest = max(row.latest, task.signal.observed)
                if !task.project.isEmpty { row.project = task.project }
                if !task.model.isEmpty { row.model = task.model }
                rows[key] = row
            }
        }
        if !archives.isEmpty {
            var byArchive: [String: HUDSessionKey] = [:]
            for key in Array(rows.keys) {
                if Task.isCancelled { return [] }
                let id = key.shelfID
                rows[key]?.cachedShelfID = id
                byArchive[id] = key
            }
            for entry in archives where entry.client != .chat {
                let key = byArchive[entry.id] ?? HUDSessionKey(client: entry.client, session: entry.id, archiveOnly: true)
                var row = rows[key] ?? HUDSession(id: key)
                row.latest = max(entry.date, row.latest)
                if row.project.isEmpty { row.project = entry.project }
                row.archiveID = entry.id
                rows[key] = row
            }
        }
        // Only explicit same-client links are a relationship. A fork can be
        // opened from its origin but never contributes to the parent's totals.
        for thread in ledger.threads.values {
            if Task.isCancelled { return [] }
            let key = HUDSessionKey(client: thread.client ?? .codex, session: thread.id)
            guard var row = rows[key] else { continue }
            func link(_ id: String?) -> HUDSessionKey? {
                guard let id, !id.isEmpty, id != key.session else { return nil }
                let candidate = HUDSessionKey(client: key.client, session: id)
                return rows[candidate] == nil ? nil : candidate
            }
            row.parent = link(thread.parentID)
            row.fork = link(thread.forkParentID)
            if row.parent != nil, !thread.label.isEmpty, thread.label != tr("子代理") {
                row.title = thread.label
            }
            if row.model.isEmpty { row.model = thread.model }
            rows[key] = row
        }
        for key in Array(rows.keys) where rows[key]?.parent != nil {
            var cursor = rows[key]?.parent
            var ancestry: Set<HUDSessionKey> = [key]
            while let parent = cursor {
                guard ancestry.insert(parent).inserted else {
                    rows[key]?.parent = nil
                    break
                }
                if rows[key]?.project.isEmpty == true, let project = rows[parent]?.project, !project.isEmpty {
                    rows[key]?.project = project
                }
                cursor = rows[parent]?.parent
            }
        }
        // The legacy title cache has no provider dimension. Skip ambiguous IDs.
        var counts: [String: Int] = [:]
        for key in rows.keys { counts[key.session, default: 0] += 1 }
        for key in Array(rows.keys) {
            if Task.isCancelled { return [] }
            if cacheShelfIDs && archives.isEmpty { rows[key]?.cachedShelfID = key.shelfID }
            guard counts[key.session] == 1, rows[key]?.hasLedger == true, let meta = metadata[key.session] else { continue }
            if rows[key]?.title.isEmpty == true { rows[key]?.title = meta.title ?? meta.firstPrompt ?? "" }
            rows[key]?.log = meta.file
        }
        return rows.values.sorted {
            if $0.priority != $1.priority { return $0.priority < $1.priority }
            if $0.latest != $1.latest { return $0.latest > $1.latest }
            return ($0.id.client.rawValue, $0.id.session) < ($1.id.client.rawValue, $1.id.session)
        }
    }

    static func nested(_ rows: [HUDSession]) -> [HUDSession] {
        guard rows.contains(where: { $0.parent != nil }) else { return rows }
        let keys = Set(rows.map(\.id))
        var children: [HUDSessionKey: [HUDSession]] = [:]
        var roots: [HUDSession] = []
        for row in rows {
            if let parent = row.parent, keys.contains(parent) {
                children[parent, default: []].append(row)
            } else { roots.append(row) }
        }
        var arranged: [HUDSession] = []
        var stack = Array(roots.reversed())
        while let row = stack.popLast() {
            arranged.append(row)
            if let linked = children[row.id] {
                for var child in linked.reversed() {
                    child.depth = row.depth + 1
                    stack.append(child)
                }
            }
        }
        return arranged
    }
}

struct HUDWorkbench: View {
    @Environment(UsageStore.self) private var store
    @ViewState private var sessions: [HUDSession] = []
    @ViewState private var collection: LensUnitCounter?
    @ViewState private var signalUpdates: AsyncStream<[AgentSignal]>.Continuation?
    @ViewState private var ready = false
    @ViewState private var scope = HUDSessionScope.active
    @ViewState private var project: String?
    @ViewState private var listing = HUDSessionBrowser()
    @ViewState private var revision = 0
    @ViewState private var day = Calendar.current.startOfDay(for: .now)
    @AppStorage("hud.archivedSessions.v1", store: AppPreferences.defaults) private var archived = Data()
    @ViewState private var query = ""
    @ViewState private var client: Client?
    @ViewState private var selection: HUDSessionKey?
    @ViewState private var folded = Set<Date>()
    private struct Update: Equatable {
        let generation: Int
        let day: Date
        let archives: [ArchiveEntry]
    }

    var body: some View {
        localBrowser.padding(14)
    }

    private var localBrowser: some View {
        let update = Update(generation: store.analysisGeneration, day: day,
                            archives: store.settings.archiveEnabled ? store.archive.entries : [])
        let filter = HUDSessionFilter(scope: scope, query: query, client: client, project: project,
                                      archived: archived, revision: revision)
        let groups = listing.groups
        let selected = groups.lazy.compactMap { $0.sessions.first { $0.id == selection } }.first
        return Group {
            GeometryReader { proxy in
                let compact = proxy.size.width < 730
                let first = groups.first?.sessions.first
                let current = selected ?? (compact || first?.id.archiveOnly == true ? nil : first)
                HStack(spacing: 10) {
                    if !compact || current == nil {
                        browser(current: current?.id)
                            .frame(width: compact ? nil : min(420, max(254, proxy.size.width * 0.377), proxy.size.width - 490))
                    }
                    if let current {
                        HUDSessionDetail(session: current, archives: update.archives, compact: compact,
                                         related: HUDRelationships(current, sessions: sessions),
                                         archived: scope == .archived,
                                         toggleArchive: { toggleArchive(current.id) },
                                         navigate: { next in
                            if !groups.contains(where: { $0.sessions.contains { $0.id == next.id } }) {
                                scope = filter.markers.contains(next.id.shelfID) ? .archived : .date
                                client = nil
                                project = nil
                                query = ""
                            }
                            folded.removeAll()
                            selection = next.id
                        }, back: { selection = nil })
                        .id(current.id)
                    } else if !compact {
                        GlassCard {
                            if !ready {
                                Image(systemName: "bubble.left.and.bubble.right").font(.title).foregroundStyle(.tertiary).frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else if first != nil {
                                ContentUnavailableView(tr("选择会话阅读聊天"), systemImage: "text.bubble")
                            } else {
                                ContentUnavailableView(tr("暂无会话记录"), systemImage: "rectangle.stack")
                            }
                        }
                    }
                }
            }
        }
        .task(id: update, priority: .utility) {
            let counter = ready ? nil : LensUnitCounter()
            if !ready { collection = counter }
            let input = store.liveTaskInput()
            let metadata = store.hudSessionMetadata()
            let cacheShelfIDs = !filter.markers.isEmpty
            let worker = Task.detached(priority: .utility) {
                HUDSessionIndex.index(events: input.events, costs: input.costs, ledger: input.ledger, counter: counter)
            }
            let history = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, store.analysisGeneration == update.generation else { return }
            // Read the latest state after indexing. During a burst, finish a
            // single projection, then consume just the newest queued snapshot.
            let (updates, feed) = AsyncStream<[AgentSignal]>.makeStream(bufferingPolicy: .bufferingNewest(1))
            signalUpdates = feed
            defer { feed.finish() }
            feed.yield(store.activeAgents)
            var projected: [AgentSignal]?
            for await signals in updates {
                guard !Task.isCancelled else { return }
                if let projected, !HUDSessionIndex.needsProjection(signals, since: projected, at: .now) { continue }
                let refresh = Task.detached(priority: .utility) {
                    let live = LiveTaskProjection.build(signals: signals, ledger: input.ledger,
                                                        events: input.events, costs: input.costs, now: .now)
                    return HUDSessionIndex.merge(history, live: live, ledger: input.ledger,
                                                 archives: update.archives, metadata: metadata, cacheShelfIDs: cacheShelfIDs)
                }
                let rows = await withTaskCancellationHandler { await refresh.value } onCancel: { refresh.cancel() }
                guard !Task.isCancelled, store.analysisGeneration == update.generation else { return }
                projected = signals
                sessions = rows
                revision += 1
            }
        }
        .onChange(of: store.activeAgents) { _, signals in _ = signalUpdates?.yield(signals) }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            day = Calendar.current.startOfDay(for: .now)
        }
        .task(id: filter) {
            guard filter.revision > 0 else { return }
            let rows = sessions
            let worker = Task.detached(priority: .userInitiated) { HUDSessionBrowser.build(rows, filter: filter) }
            let next = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            listing = next
            if !ready { collection = nil }
            ready = true
        }
    }

    private func toggleArchive(_ key: HUDSessionKey) {
        archived = HUDSessionFilter(archived: archived).toggling(key)
        selection = nil
    }

    private func browser(current: HUDSessionKey?) -> some View {
        GlassCard(padding: 10, spacing: 9) {
            HStack(spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    GlassSegments(tr("会话"), selection: $scope, values: HUDSessionScope.allCases) { $0.label }
                        .controlSize(.small).fixedSize()
                    Picker(tr("会话"), selection: $scope) {
                        ForEach(HUDSessionScope.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.labelsHidden().controlSize(.small)
                }
                Spacer(minLength: 0)
                Picker(tr("全部来源"), selection: $client) {
                    Text(tr("全部来源")).tag(Client?.none)
                    ForEach(Client.allCases.filter { $0 != .chat }, id: \.self) { source in
                        Text(source.short).tag(Client?.some(source))
                    }
                }.labelsHidden().controlSize(.small).frame(minWidth: 70, maxWidth: 128)
            }
            HStack(spacing: 6) {
                Picker(tr("全部项目"), selection: $project) {
                    Text(tr("全部项目")).tag(String?.none)
                    ForEach(listing.projects, id: \.self) { item in
                        Text(verbatim: item.isEmpty ? tr("无文件夹会话") : item).tag(String?.some(item))
                    }
                }.labelsHidden().controlSize(.small).frame(minWidth: 70, maxWidth: 128)
                PageSearchField(text: $query, prompt: tr("搜索会话标题或路径"))
            }
            if !ready {
                LensLoadingStatus(tr("正在整理会话…"), compact: true, counter: collection)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if listing.groups.isEmpty {
                ContentUnavailableView(tr("暂无会话记录"), systemImage: "magnifyingglass")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        if listing.todayCount > 0 {
                            HUDSessionSummary(browser: listing) { row in
                                folded.removeAll()
                                selection = row.id
                            }
                        }
                        ForEach(listing.groups) { group in
                            Button {
                                if !folded.insert(group.id).inserted { folded.remove(group.id) }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: folded.contains(group.id) ? "chevron.right" : "chevron.down")
                                        .font(.system(size: 9, weight: .semibold)).frame(width: 10)
                                    Text(group.id == .distantPast ? tr("最近 24 小时") :
                                         group.id.formatted(date: .abbreviated, time: .omitted)).lineLimit(1)
                                    Spacer()
                                    Text(String(group.sessions.count)).monospacedDigit().foregroundStyle(.secondary)
                                }
                                .font(.system(size: 12, weight: .semibold)).padding(.horizontal, 6).padding(.vertical, 7)
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            if !folded.contains(group.id) || !query.isEmpty {
                                ForEach(group.sessions) { row in
                                    Button { selection = row.id } label: {
                                        HUDSessionLabel(session: row, selected: current == row.id)
                                    }.buttonStyle(.plain)
                                    .contextMenu {
                                        Button(scope == .archived ? tr("取消归档") : tr("归档")) { toggleArchive(row.id) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct HUDSessionLabel: View {
    let session: HUDSession
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if session.depth > 0 {
                    Image(systemName: "arrow.turn.down.right").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                if let image = ProviderMarks.image(for: .hudProvider(session.id.client)) {
                    Image(nsImage: image).resizable().frame(width: 16, height: 16)
                } else {
                    Image(systemName: session.id.client.symbol).foregroundStyle(Palette.accent)
                }
                Text(verbatim: session.name).lineLimit(1).fontWeight(.medium)
                Spacer(minLength: 2)
                if session.hasLedger { Text(Fmt.tokens(session.totals.total)).font(.mono(11, weight: .semibold)) }
            }
            .font(.system(size: 12))
            if session.hasLedger || !session.model.isEmpty || session.context != nil {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: Pricing.displayName(session.model)).lineLimit(1).truncationMode(.middle)
                        Text(verbatim: session.directory ?? session.project).lineLimit(1).truncationMode(.middle)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if !session.trailing.isEmpty {
                        HUDSessionMiniChart(turns: session.trailing)
                    }
                    VStack(alignment: .trailing, spacing: 4) {
                        if session.hasLedger {
                            Text(Fmt.coveredMoney(session.totals, approximate: true)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        HStack(spacing: 4) {
                            if let used = session.context, let limit = session.limit, limit > 0 {
                                let ratio = Double(used) / Double(limit)
                                ProgressView(value: min(1, max(0, ratio))).progressViewStyle(.linear)
                                    .controlSize(.mini).frame(width: 32)
                                    .tint(ratio >= 0.8 ? Palette.warning : Palette.accent)
                                Text(Fmt.percent(ratio)).monospacedDigit().fixedSize()
                                    .help(tr("上下文 / 上限") + " " + Fmt.exact(used) + " / " + Fmt.exact(limit))
                            } else if let used = session.context {
                                Text(Fmt.tokens(used)).monospacedDigit().help(tr("上下文 Token"))
                            }
                        }
                    }
                }.font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                if let live = session.live {
                    Text(live.signal.phase.label)
                        .foregroundStyle(live.signal.phase == .waiting ? Palette.warning : Palette.accent)
                } else {
                    let sameDay = Calendar.current.isDateInToday(session.latest)
                    Text(verbatim: session.latest.formatted(date: sameDay ? .omitted : .numeric,
                                                           time: sameDay ? .shortened : .omitted))
                        .lineLimit(1).minimumScaleFactor(0.86)
                        .help(session.latest.formatted(date: .abbreviated, time: .standard))
                }
                Spacer(minLength: 0)
                if session.turnCount > 0 {
                    Text(Fmt.exact(session.turnCount) + " " + tr("轮次")).monospacedDigit()
                } else if session.totals.requests > 0 {
                    Text(Fmt.exact(session.totals.requests) + " " + tr("请求")).monospacedDigit()
                }
            }
            .font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
        .padding(.leading, CGFloat(min(3, session.depth)) * 8)
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Palette.accent.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }
}

private struct HUDRelationships {
    let parent: HUDSession?
    let origin: HUDSession?
    let children: [HUDSession]
    let forks: [HUDSession]
    var isEmpty: Bool { parent == nil && origin == nil && children.isEmpty && forks.isEmpty }

    init(_ current: HUDSession, sessions: [HUDSession]) {
        parent = current.parent.flatMap { id in sessions.first { $0.id == id } }
        origin = current.fork.flatMap { id in sessions.first { $0.id == id } }
        children = sessions.filter { $0.parent == current.id }.sorted { $0.totals.total > $1.totals.total }
        forks = sessions.filter { $0.fork == current.id }
    }
}

private struct HUDHistory: Sendable {
    var requests: [AnalysisRecord] = []
    var chart = HUDTurnSeries()
    var primarySession = ""
    var turns: [ExecutionTurnRecord] = []
    var operations: [String: [ExecutionActivity]] = [:]
    var edits: [ExecutionActivity] = []
    var totalsByTurn: [String: Totals] = [:]
    var modelTokens: [String: Int] = [:]
    var indices: [String: Int] = [:]

    static func resolve(_ timeline: SessionTimeline, ledger: ExecutionLedger, key: HUDSessionKey,
                        events: [UsageEvent] = [], costs: [LedgerCharge] = []) -> Self {
        var result = Self()
        result.primarySession = key.session
        result.requests = timeline.requests
        HUDTurnSeries.includeChildren(in: &result.requests, events: events, costs: costs, ledger: ledger)
        result.chart = HUDTurnSeries.build(result.requests, session: key.session, ledger: ledger,
                                           compactions: timeline.compactions)
        for (index, row) in result.requests.enumerated() {
            if index.isMultiple(of: 256), Task.isCancelled { return Self() }
            result.indices[row.id] = index
            result.modelTokens[row.event.model, default: 0] += row.event.total
            if let id = row.event.turnID {
                result.totalsByTurn[id, default: Totals()].add(row.event, cost: row.charge)
            }
        }
        guard !Task.isCancelled, let thread = ledger.threads[key.session],
              (thread.client ?? .codex) == key.client else { return result }
        result.turns = ledger.turns.values.filter { $0.threadID == key.session }.sorted {
            ($0.startedAt ?? $0.observedAt) > ($1.startedAt ?? $1.observedAt)
        }
        for item in ledger.activities.values {
            if Task.isCancelled { return Self() }
            guard item.threadID == key.session else { continue }
            result.operations[item.turnID, default: []].append(item)
            // Count only successful file operations reported by the client.
            // A proposed patch or a failed tool is not a file change.
            if item.kind == .edit, !item.isPartial, item.fileChanges > 0, (item.exitCode ?? 0) == 0,
               ["completed", "complete", "succeeded", "success", "applied"].contains(item.status.lowercased()) {
                result.edits.append(item)
            }
        }
        result.edits.sort { $0.endedAt > $1.endedAt }
        return result
    }
}

private enum HUDTab: Hashable {
    case timeline, tasks, related, changes, chat
    var label: String {
        switch self {
        case .timeline: tr("时间线")
        case .tasks: tr("任务")
        case .related: tr("会话关系")
        case .changes: tr("变更")
        case .chat: tr("聊天")
        }
    }
}

private struct HUDSessionDetail: View {
    let session: HUDSession
    let archives: [ArchiveEntry]
    let compact: Bool
    let related: HUDRelationships
    let archived: Bool
    let toggleArchive: () -> Void
    let navigate: (HUDSession) -> Void
    let back: () -> Void
    @Environment(UsageStore.self) private var store
    @ViewState private var history = HUDHistory()
    @ViewState private var loaded = false
    @ViewState private var selected: HUDTab = .timeline
    @ViewState private var requestID: String?
    @ViewState private var continuation: HUDSession?
    @ViewState private var resumeFailed = false

    private var request: AnalysisRecord? {
        guard let requestID, let index = history.indices[requestID] else { return nil }
        return history.requests[index]
    }

    private var entry: ArchiveEntry? {
        archives.first { $0.client == session.id.client && $0.id == session.archiveID }
    }
    private var tabs: [HUDTab] {
        var result: [HUDTab] = []
        if !history.requests.isEmpty || (!loaded && session.hasLedger) { result.append(.timeline) }
        if !history.turns.isEmpty || session.live != nil { result.append(.tasks) }
        if !related.isEmpty { result.append(.related) }
        if !history.edits.isEmpty { result.append(.changes) }
        if entry != nil { result.append(.chat) }
        return result
    }

    var body: some View {
        GeometryReader { proxy in
            // Never open an archive simply because the window became wider.
            let split = proxy.size.width >= 930 && tabs.first == .timeline &&
                (tabs.contains(.tasks) || tabs.contains(.related) || request != nil)
            HStack(spacing: 10) {
                GlassCard(padding: 13, spacing: 11) {
                    header
                    if session.hasLedger { metrics }
                    if split { timeline }
                    else { inspectorOrRequest(tabs) }
                }
                if split {
                    GlassCard(padding: 12) {
                        inspectorOrRequest(Array(tabs.dropFirst()))
                    }
                    .frame(width: min(410, max(302, proxy.size.width * 0.42)))
                }
            }
        }
        .task(id: store.analysisGeneration) {
            let key = session.id
            guard !key.archiveOnly else { loaded = true; return }
            let source = store.liveTaskInput()
            let loadStarted = LensWorkClock()
            defer { LensLoadClock.finish(tr("正在整理完整会话记录…"), since: loadStarted) }
            let data = await store.timeline(for: key.session, fullSession: true, client: key.client)
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .utility) {
                HUDHistory.resolve(data, ledger: source.ledger, key: key, events: source.events, costs: source.costs)
            }
            let next = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            history = next
            if let requestID, next.indices[requestID] == nil { self.requestID = nil }
            loaded = true
        }
        .sheet(item: $continuation) { target in
            HUDResumeComposer(target: target).id(target.id)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                if compact {
                    Button(action: back) { Image(systemName: "chevron.left") }
                        .buttonStyle(.plain).accessibilityLabel(tr("会话"))
                }
                Text(verbatim: session.name).font(.system(size: 17, weight: .semibold)).lineLimit(2)
                Spacer(minLength: 2)
                Button(action: toggleArchive) {
                    Label(archived ? tr("取消归档") : tr("归档"),
                          systemImage: archived ? "arrow.uturn.backward" : "archivebox")
                }
                .buttonStyle(.borderless).controlSize(.small).fixedSize()
                .help(tr("仅更改本机会话列表，不影响原客户端或聊天记录。"))
                actions
            }
            HStack(spacing: 6) {
                if let image = ProviderMarks.image(for: .hudProvider(session.id.client)) {
                    Image(nsImage: image).resizable().frame(width: 14, height: 14)
                }
                Text(verbatim: [session.id.client.short, Pricing.displayName(session.model),
                                session.directory ?? session.project, session.branch]
                    .filter { !$0.isEmpty }.joined(separator: "  ·  "))
                    .lineLimit(1).truncationMode(.middle).help(session.directory ?? session.project)
                if let signal = session.live?.signal {
                    Text(signal.phase.label).fontWeight(.medium)
                        .foregroundStyle(signal.phase == .waiting ? Palette.warning : Palette.accent)
                }
            }.font(.system(size: 11)).foregroundStyle(.secondary)
            if session.lastRequest >= session.earliest {
                HStack(spacing: 5) {
                    Text(tr("首条记录"))
                    Text(session.earliest.formatted(date: .numeric, time: .shortened))
                    Image(systemName: "arrow.right").imageScale(.small)
                    Text(tr("最新"))
                    Text(session.lastRequest.formatted(date: .numeric, time: .shortened))
                }.font(.system(size: 10.5)).monospacedDigit().foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.76)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if !session.id.archiveOnly {
            if session.id.client == .codex {
                CodexThreadButton(destination: ConsentSession(client: .codex, session: session.id.session))
                    .buttonStyle(.borderless).fixedSize()
            } else if session.live == nil, let url = session.id.claudeURL,
                      let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") {
                Button {
                    NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init()) { _, error in
                        if error != nil { Task { @MainActor in resumeFailed = true } }
                    }
                } label: {
                    Label(tr("回到客户端"), systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(.borderless).controlSize(.small).fixedSize().disabled(store.isDemo)
                .alert(tr("可以从会话详情复制会话 ID，在原客户端继续。"), isPresented: $resumeFailed) {
                    Button(tr("好")) {}
                }
            }
            if canResume {
                Button {
                    // Pin the row so a different session becoming active
                    // cannot replace the editor during a ledger refresh.
                    navigate(session)
                    continuation = session
                } label: {
                    Image(systemName: "bubble.left.and.text.bubble.right")
                }
                .buttonStyle(.glass).controlSize(.small)
                .help(tr("继续会话")).accessibilityLabel(tr("继续会话"))
            }
            Menu {
                Button(tr("拷贝会话 ID")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(session.id.session, forType: .string)
                }
                if let file = session.log {
                    Button(tr("显示记录")) {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)])
                    }
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(tr("会话详情"))
        }
    }

    private var canResume: Bool {
        guard !session.id.session.isEmpty else { return false }
        switch session.id.client {
        case .codex, .claudeCode:
            // A nested Claude agent's ledger key isn't a resumable UUID.
            return AgentInvocation.identifier(session.id.session) != nil
        case .antigravity, .harness: return true // Composer offers copy-only mode.
        case .chat: return false
        }
    }

    private var metrics: some View {
        let family = loaded && history.chart.hasChildren
        let t = family ? history.chart.totals : session.totals
        let turns = loaded ? history.chart.turnCount : session.turnCount
        let used = session.context
        let cap = session.limit.flatMap { $0 > 0 ? $0 : nil }
        let ratio = used.flatMap { n in cap.map { Double(n) / Double($0) } }
        let context = ratio.map { Fmt.percent($0, digits: 0) } ?? used.map(Fmt.tokens) ?? "—"
        return HStack(spacing: 4) {
            metric(family ? "Token + " + tr("子代理") : "Token", Fmt.tokens(t.total),
                   tr("新增") + " " + Fmt.tokens(t.total - t.cacheRead))
            Divider()
            metric(tr("费用"), Fmt.coveredMoney(t, approximate: true), tr("API 等价金额"))
            Divider()
            metric(tr("轮次"), turns > 0 ? Fmt.exact(turns) : "—", Fmt.exact(t.requests) + tr(" 次请求"))
            Divider()
            metric(tr("上下文"), context, cap.map { tr("上限") + " " + Fmt.tokens($0) } ?? tr("Token · 上限未知"))
            Divider()
            metric(tr("缓存命中"), t.input + t.cacheWrite + t.cacheRead > 0 ? Fmt.percent(t.hitRate) : "—",
                   Fmt.tokens(t.cacheRead) + " / " + Fmt.tokens(t.cacheWrite))
                .help(tr("缓存读取") + " / " + tr("缓存写入"))
        }
        .frame(height: 56)
        .padding(8).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        .help(family ? tr("子代理请求") : tr("仅统计当前会话，子代理单独列出。"))
    }

    private func metric(_ title: String, _ value: String, _ detail: String) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.system(size: 10.5)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 16, weight: .semibold)).monospacedDigit()
            Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func inspectorOrRequest(_ available: [HUDTab]) -> some View {
        if let request {
            HStack {
                Text(tr("请求详情")).font(.headline)
                Spacer()
                Button(tr("完成")) { requestID = nil }.buttonStyle(.glass).controlSize(.small)
            }
            let original = request.event.sessionId == session.id.session
            RequestInspector(item: request.feed,
                             sessionTitle: original ? session.name : store.sessionTitle(request.event.sessionId),
                             file: original ? session.log : store.filePath(for: request.event.sessionId))
                .environment(store.settings).id(request.id)
        } else {
            inspector(available)
        }
    }

    @ViewBuilder
    private func inspector(_ available: [HUDTab]) -> some View {
        if let first = available.first {
            let tab = available.contains(selected) ? selected : first
            if available.count > 1 {
                let choice = Binding(get: { tab }, set: { selected = $0 })
                ViewThatFits(in: .horizontal) {
                    GlassSegments(tr("会话详情"), selection: choice, values: available) { $0.label }.fixedSize()
                    Picker(tr("会话详情"), selection: choice) {
                        ForEach(available, id: \.self) { item in Text(item.label).tag(item) }
                    }.labelsHidden().pickerStyle(.menu)
                }
            } else if first != .timeline {
                Text(first.label).font(.headline)
            }
            switch tab {
            case .timeline: timeline
            case .tasks: tasks
            case .related: relatives
            case .changes: HUDChanges(session: session, edits: history.edits)
            case .chat:
                if let entry { HUDChat(entry: entry).id(entry.id) }
            }
        } else if !loaded {
            loading
        } else {
            ContentUnavailableView(tr("暂无会话记录"), systemImage: "clock")
        }
    }

    private var loading: some View {
        LensLoadingStatus(tr("正在整理完整会话记录…"), compact: true).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var timeline: some View {
        if loaded {
            HUDRequestTimeline(history: history, picked: requestID) { id in
                requestID = requestID == id ? nil : id
            }
        } else { loading }
    }

    private var tasks: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if let task = session.live {
                    HStack {
                        Label(task.signal.phase.label, systemImage: "waveform.path.ecg").foregroundStyle(Palette.accent)
                        Spacer()
                        Text(task.signal.since, style: .timer).monospacedDigit().fixedSize()
                    }
                    if let tool = task.lastTool { Text(tr("最近工具") + " · " + tool.label) }
                    if let hint = task.signal.antigravity, !hint.summary.isEmpty { Text(hint.summary) }
                    if task.totals.requests > 0 {
                        Text(tr("本轮请求") + " " + String(task.totals.requests) + "  ·  " + Fmt.tokens(task.totals.total) + " Token")
                    }
                }
                ForEach(history.turns) { turn in
                    let operations = history.operations[turn.id] ?? []
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text((turn.startedAt ?? turn.observedAt).formatted(date: .abbreviated, time: .shortened))
                                .fontWeight(.medium)
                            Spacer()
                            if let duration = turn.durationMs, duration >= 0 { Text(Fmt.duration(duration / 1000)) }
                        }
                        HStack {
                            if !turn.model.isEmpty { Text(Pricing.displayName(turn.model)).lineLimit(1) }
                            Spacer()
                            if turn.status == "completed" { Label(tr("完成"), systemImage: "checkmark.circle") }
                            if turn.status == "interrupted" { Label(tr("已中断"), systemImage: "stop.circle") }
                        }.foregroundStyle(.secondary)
                        if let totals = history.totalsByTurn[turn.id] {
                            HStack {
                                Text(tr("本轮请求") + " " + String(totals.requests))
                                Spacer()
                                Text(Fmt.tokens(totals.total) + " Token")
                                Text(Fmt.coveredMoney(totals)).foregroundStyle(.secondary)
                            }.monospacedDigit()
                        }
                        if let plan = turn.plan, plan.total > 0 {
                            HStack {
                                Label(tr("计划") + " \(plan.completed)/\(plan.total)", systemImage: "checklist")
                                ProgressView(value: Double(plan.completed), total: Double(plan.total))
                                    .progressViewStyle(.linear).controlSize(.small)
                            }
                        }
                        if !operations.isEmpty { HUDOperationBreakdown(operations: operations) }
                        if turn.streamErrorAt != nil || turn.status == "failed" {
                            Label(tr("操作异常"), systemImage: "exclamationmark.triangle").foregroundStyle(Palette.warning)
                        }
                    }
                    .padding(10).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
                }
            }
            .font(.system(size: 11.5))
        }
    }

    private var relatives: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 9) {
                if let parent = related.parent { relation(tr("父会话"), [parent]) }
                if let origin = related.origin { relation(tr("分叉来源"), [origin]) }
                if !related.children.isEmpty { relation(tr("子代理"), related.children) }
                if !related.forks.isEmpty { relation(tr("分叉"), related.forks) }
            }
        }
    }

    @ViewBuilder private func relation(_ label: String, _ rows: [HUDSession]) -> some View {
        let peak = rows.map { $0.totals.total }.max() ?? 0
        Text(label + "  ·  " + String(rows.count)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
        ForEach(rows) { row in
            Button { navigate(row) } label: {
                VStack(spacing: 1) {
                    HUDSessionLabel(session: row, selected: false)
                    if peak > 0, rows.count > 1, row.hasLedger {
                        ProgressView(value: Double(row.totals.total), total: Double(peak))
                            .progressViewStyle(.linear).controlSize(.mini).tint(Palette.accent)
                            .padding(.horizontal, 8).padding(.bottom, 8)
                    }
                }
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
            }.buttonStyle(.plain)
        }
    }
}

private struct HUDResumeComposer: View {
    let target: HUDSession
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var folder: String?

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Text(tr("继续会话")).font(.headline)
                Text(verbatim: target.name).lineLimit(1).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button(tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.glass)
            }
            if let folder {
                AgentComposer(client: target.id.client, session: clientSession, model: target.model, directory: folder)
                    .id(target.id)
            } else {
                LensLoadingStatus(tr("正在查找历史记录"), compact: true).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(16).frame(width: 590, height: 540)
        .task(id: target.id) {
            let root = target.projectID.flatMap { store.projectCatalog.projects[$0]?.directory }
            let recorded = target.directory
            let validated = await Task.detached(priority: .userInitiated) {
                Self.checkedDirectory(recorded, root: root)
            }.value
            guard !Task.isCancelled else { return }
            folder = validated
        }
    }

    private var clientSession: String {
        let id = target.id.session
        if target.id.client == .antigravity, id.hasPrefix("antigravity:") {
            return String(id.dropFirst("antigravity:".count))
        }
        return id
    }

    /// Use the session's own working directory only. A project label, parent
    /// thread or merged alias must never supply the working directory instead.
    nonisolated private static func checkedDirectory(_ recorded: String?, root: String?) -> String {
        guard let recorded, let root, recorded.hasPrefix("/"), root.hasPrefix("/"),
              !recorded.utf8.contains(0), !root.utf8.contains(0) else { return "" }
        let path = URL(fileURLWithPath: recorded).standardizedFileURL.resolvingSymlinksInPath().path
        let project = URL(fileURLWithPath: root).standardizedFileURL.resolvingSymlinksInPath().path
        let fm = FileManager.default
        var directory: ObjCBool = false
        guard project != "/", path == project || path.hasPrefix(project + "/"),
              path != fm.homeDirectoryForCurrentUser.path,
              fm.fileExists(atPath: path, isDirectory: &directory), directory.boolValue,
              fm.isReadableFile(atPath: path), fm.isExecutableFile(atPath: path) else { return "" }
        return path
    }
}

private struct HUDOperationBreakdown: View {
    let operations: [ExecutionActivity]
    var body: some View {
        let counts = Dictionary(grouping: operations, by: \.kind)
        let kinds = ExecutionActivityKind.allCases.filter { counts[$0] != nil }
        VStack(alignment: .leading, spacing: 6) {
            ForEach(kinds) { kind in
                let count = counts[kind]?.count ?? 0
                HStack(spacing: 8) {
                    Text(kind.label).frame(minWidth: 72, alignment: .leading)
                    ProgressView(value: Double(count), total: Double(operations.count))
                        .progressViewStyle(.linear).controlSize(.mini).tint(kind == .model ? .indigo : Palette.accent)
                    Text(String(count)).monospacedDigit()
                }
            }
        }
    }
}

private struct HUDChat: View {
    let entry: ArchiveEntry
    @Environment(UsageStore.self) private var store
    @ViewState private var query = ""
    @ViewState private var transcript: ArchiveTranscript?
    @ViewState private var failed = false

    var body: some View {
        VStack(spacing: 9) {
            if let transcript, transcript.entry == entry {
                PageSearchField(text: $query, prompt: tr("搜索聊天内容或项目"))
                ArchiveMessages(transcript: transcript, query: query, first: nil)
            } else if failed {
                Label(tr("无法读取这篇归档"), systemImage: "exclamationmark.circle")
            } else {
                LensLoadingStatus(tr("正在读取会话记录…"), compact: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: entry) {
            let loadStarted = LensWorkClock()
            defer { LensLoadClock.finish(tr("正在读取会话记录…"), since: loadStarted) }
            failed = false
            do {
                let messages = try await store.archive.read(entry)
                try Task.checkCancellation()
                let worker = Task.detached(priority: .userInitiated) {
                    try ArchiveTranscript(entry: entry, messages: messages)
                }
                let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                guard store.settings.archiveEnabled && store.archive.entries.contains(entry) else { return }
                transcript = result
            } catch {
                guard !Task.isCancelled else { return }
                transcript = nil
                failed = true
            }
        }
    }
}

private struct HUDRequestTimeline: View {
    let history: HUDHistory
    let picked: String?
    let pick: (String) -> Void
    @ViewState private var turnID: String?
    @ViewState private var page = 0

    private func select(_ id: String?) {
        page = 0
        turnID = turnID == id ? nil : id
        if let picked { pick(picked) }
    }

    var body: some View {
        let series = history.chart
        let turn = turnID.flatMap { series.index[$0] }.map { series.points[$0] }
        let pageSize = 100
        let count = turn?.rows.count ?? history.requests.count
        let last = max(0, count - 1) / pageSize
        let current = min(page, last)
        let range = max(0, count - (current + 1) * pageSize)..<(count - current * pageSize)
        let records = range.reversed().map { history.requests[turn?.rows[$0] ?? $0] }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 9) {
                if !series.points.isEmpty {
                    HUDTurnChart(series: series, selection: turn?.id, select: select)
                    Divider()
                }
                if let turn {
                    HStack {
                        Text(turn.label).fontWeight(.semibold).foregroundStyle(Palette.accent)
                        Text(Fmt.exact(count) + " " + tr("次调用"))
                        Spacer()
                        Text(Fmt.tokens(turn.added) + " " + tr("新增 Token")).foregroundStyle(.secondary)
                        Button(tr("全部请求")) { select(nil) }.controlSize(.small)
                    }.monospacedDigit()
                }
                if turn == nil && history.modelTokens.count > 1 {
                    HUDModelBreakdown(tokens: history.modelTokens)
                    Divider()
                }
                HStack(spacing: 8) {
                    Text(tr("时间")).frame(width: 65, alignment: .leading)
                    Text(tr("模型"))
                    Spacer()
                    Text("Token").frame(width: 65, alignment: .trailing)
                    Text(tr("费用")).frame(width: 68, alignment: .trailing)
                }
                .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                if last > 0 {
                    HStack {
                        Spacer()
                        Button(tr("上一页")) { page = current - 1 }.disabled(current == 0)
                        Text("\(current + 1) / \(last + 1)").monospacedDigit()
                        Button(tr("下一页")) { page = current + 1 }.disabled(current == last)
                    }.controlSize(.small)
                }
                ForEach(records) { record in
                    Button { pick(record.id) } label: {
                        HStack(spacing: 8) {
                            Text(record.event.date.formatted(date: .omitted, time: .standard))
                                .frame(width: 65, alignment: .leading)
                                .help(record.event.date.formatted(date: .abbreviated, time: .standard))
                            if record.event.sessionId != history.primarySession {
                                Image(systemName: "square.3.layers.3d").foregroundStyle(.secondary)
                                    .accessibilityLabel(tr("子代理请求")).help(tr("子代理请求"))
                            }
                            Text(Pricing.displayName(record.event.model)).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            Text(Fmt.tokens(record.event.total)).frame(width: 65, alignment: .trailing)
                            Text(price(record.charge)).lineLimit(1).minimumScaleFactor(0.77).frame(width: 68, alignment: .trailing)
                        }
                        .font(.system(size: 11)).monospacedDigit().padding(.vertical, 3)
                        .foregroundStyle(record.id == picked ? Palette.accent : Color.primary)
                        .background(record.id == picked ? Palette.accent.opacity(0.12) : .clear,
                                    in: RoundedRectangle(cornerRadius: 4))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(tr("查看请求详情"))
                }
            }
            .font(.system(size: 12))
            .padding(.trailing, 4)
        }
    }

    private func price(_ charge: LedgerCharge) -> String {
        switch charge {
        case .unknown: tr("未定价")
        case .complete(let value): Fmt.money(value)
        case .partial(let value): tr("已核 ") + Fmt.money(value)
        }
    }

}

private struct HUDModelBreakdown: View {
    let tokens: [String: Int]
    var body: some View {
        let total = max(1, tokens.values.reduce(0, +))
        DisclosureGroup(tr("模型") + " · " + String(tokens.count)) {
            ForEach(tokens.keys.sorted { (tokens[$0] ?? 0) > (tokens[$1] ?? 0) }, id: \.self) { key in
                let value = tokens[key] ?? 0
                HStack(spacing: 8) {
                    Text(key.isEmpty ? tr("未记录模型") : Pricing.displayName(key)).lineLimit(1)
                    Spacer()
                    ProgressView(value: Double(value), total: Double(total))
                        .progressViewStyle(.linear).controlSize(.mini).frame(width: 75)
                    Text(Fmt.tokens(value)).monospacedDigit().frame(width: 68, alignment: .trailing)
                }
                .font(.system(size: 11))
            }
        }
    }
}

/// The execution index intentionally omits tool inputs. Resolve only successful
/// operations from the session log, on explicit request, without retaining patches.
private struct HUDChanges: View {
    let session: HUDSession
    let edits: [ExecutionActivity]
    @ViewState private var lookup = 0
    @ViewState private var reading = false
    @ViewState private var files: [String: [HUDFileChange]] = [:]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if let log = session.log, session.id.client == .codex || session.id.client == .claudeCode {
                    HStack {
                        Button(lookup == 0 ? tr("读取文件名") : tr("刷新")) {
                            reading = true
                            lookup += 1
                        }.buttonStyle(.glass).controlSize(.small).disabled(reading)
                        if reading { ProgressView().controlSize(.small) }
                    }
                    .task(id: lookup) {
                        guard lookup > 0, reading else { return }
                        let key = session.id, receipts = edits
                        let reader = Task.detached(priority: .utility) {
                            HUDFileChange.read(log: log, key: key, edits: receipts)
                        }
                        let result = await withTaskCancellationHandler { await reader.value } onCancel: { reader.cancel() }
                        guard !Task.isCancelled else { return }
                        files = result
                        reading = false
                    }
                    if lookup > 0, !reading, files.isEmpty {
                        Text(tr("记录里没有可显示的内容")).foregroundStyle(.secondary)
                    }
                }
                ForEach(edits) { edit in
                    HStack {
                        Label(tr("\(edit.fileChanges) 个文件操作"), systemImage: "doc.badge.checkmark")
                            .fontWeight(.medium)
                        Spacer(minLength: 3)
                        Text(edit.endedAt.formatted(date: .numeric, time: .standard)).foregroundStyle(.secondary)
                    }
                    if let found = files[edit.id] {
                        ForEach(found.indices, id: \.self) { index in
                            let item = found[index]
                            HStack {
                                Text(verbatim: item.name).lineLimit(1).truncationMode(.middle)
                                    .textSelection(.enabled).help(item.name)
                                Spacer(minLength: 2)
                                if let added = item.added, let removed = item.removed {
                                    Text("+\(added)").foregroundStyle(.teal)
                                    Text("−\(removed)").foregroundStyle(.red)
                                }
                            }.font(.mono(11))
                        }
                    }
                    Divider()
                }
            }.font(.system(size: 11.5))
        }
    }
}

private struct HUDFileChange: Sendable {
    let name: String
    var added: Int?
    var removed: Int?

    init?(_ path: String?, diff: String? = nil) {
        guard let path, !path.isEmpty, !path.contains("\n"), !path.contains("\r") else { return nil }
        let file = (path as NSString).lastPathComponent
        guard !file.isEmpty, file != "/" else { return nil }
        name = String(file.prefix(255))
        // Count only explicit unified-diff hunks, never the patch headers or
        // the requested replacement text. Other receipt formats show names only.
        guard let diff else { return }
        var hunk = false, plus = 0, minus = 0
        for line in diff.split(separator: "\n") {
            if line.hasPrefix("@@ ") { hunk = true; continue }
            guard hunk else { continue }
            if line.first == "+" { plus += 1 }
            if line.first == "-" { minus += 1 }
        }
        if plus + minus > 0 { added = plus; removed = minus }
    }

    static func read(log: String, key: HUDSessionKey, edits: [ExecutionActivity]) -> [String: [Self]] {
        let url = URL(fileURLWithPath: log)
        guard ReplyReceipt.regular(url), let stamp = LedgerFileIdentity(url), stamp.bytes > 0 else { return [:] }
        let approved = Set(edits.map(\.id))
        var matches: [String: [Self]] = [:]
        let marker = Data((key.client == .codex ? "FileChange" : "tool_use").utf8)
        func consume(_ data: Data) {
            for line in data.jsonLines() {
                if Task.isCancelled { return }
                guard line.count <= 8 * 1024 * 1024, line.has(marker),
                      let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                if key.client == .codex {
                    guard row["type"] as? String == "event_msg", let payload = row["payload"] as? [String: Any],
                          payload["type"] as? String == "item_completed",
                          (payload["thread_id"] as? String ?? key.session) == key.session,
                          let turn = payload["turn_id"] as? String, let item = payload["item"] as? [String: Any],
                          item["type"] as? String == "FileChange", let id = item["id"] as? String else { continue }
                    let receipt = key.session + "|" + turn + "|" + id
                    guard approved.contains(receipt) else { continue }
                    var files: [Self] = []
                    if let changes = item["changes"] as? [[String: Any]] {
                        files = changes.compactMap { Self($0["path"] as? String, diff: $0["diff"] as? String) }
                    } else if let changes = item["changes"] as? [String: Any] {
                        for path in changes.keys.sorted() {
                            let change = changes[path] as? [String: Any]
                            if let file = Self(path, diff: change?["unified_diff"] as? String ?? change?["diff"] as? String) {
                                files.append(file)
                            }
                        }
                    }
                    if !files.isEmpty { matches[receipt] = files }
                } else if key.client == .claudeCode {
                    guard row["type"] as? String == "assistant", row["sessionId"] as? String == key.session,
                          row["isSidechain"] as? Bool != true, let message = row["message"] as? [String: Any],
                          let blocks = message["content"] as? [[String: Any]] else { continue }
                    for block in blocks where block["type"] as? String == "tool_use" {
                        guard let id = block["id"] as? String, let input = block["input"] as? [String: Any] else { continue }
                        let receipt = "claude:" + key.session + ":tool:" + id
                        guard approved.contains(receipt),
                              let file = Self(input["file_path"] as? String ?? input["notebook_path"] as? String) else { continue }
                        matches[receipt] = [file]
                    }
                }
            }
        }
        if ["zst", "zstd"].contains(url.pathExtension.lowercased()) {
            guard let binary = Zstd.binary, Zstd.readLines(url, binary: binary, consume: consume) else { return [:] }
        } else {
            do {
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                try JSONLStream.read(handle, consumeFinal: false, byteLimit: Int(stamp.bytes), consume: consume)
            } catch { return [:] }
        }
        guard !Task.isCancelled, let final = LedgerFileIdentity(url), final.device == stamp.device,
              final.inode == stamp.inode, final.bytes >= stamp.bytes else { return [:] }
        return matches
    }
}
