import SwiftUI

enum AgentSection: String, CaseIterable {
    case sessions, inbox, compose, library, metrics, appearance

    var title: String {
        switch self {
        case .sessions: tr("会话")
        case .inbox: WorkspaceModes.Agent.tasks.title
        case .compose: WorkspaceModes.Agent.compose.title
        case .library: WorkspaceModes.Source.library.title
        case .metrics: tr("活跃时段")
        case .appearance: tr("桌面浮条")
        }
    }
}

/// Each ledger or tool has one home, even for old HUD shortcuts.
/// Keep the navigation state local to this window, independent of ledger scope.
@MainActor @Observable final class WorkspaceModes {
    enum Agent: CaseIterable {
        case tasks, compose
        var title: String { self == .tasks ? tr("任务动态") : tr("发消息") }
    }
    enum Session: CaseIterable {
        case timeline, history, archive
        var title: String {
            switch self {
            case .timeline: tr("时间线")
            case .history: tr("用量表")
            case .archive: tr("聊天归档")
            }
        }
    }
    enum Source: CaseIterable {
        case connected, library
        var title: String { self == .connected ? tr("用量来源") : tr("更多来源") }
    }
    var agent = Agent.tasks
    var session = Session.timeline
    var source = Source.connected
    var byProject = false

    func usesRange(on page: Page) -> Bool {
        switch page {
        case .sessions: session == .history
        case .sources: source == .connected
        case .hud, .companion: false
        case .activity: !byProject
        default: true
        }
    }
}

struct WorkspacePicker: View {
    let page: Page
    @Bindable var modes: WorkspaceModes

    var body: some View {
        Group {
            switch page {
            case .hud:
                GlassSegments(page.title, selection: $modes.agent, values: WorkspaceModes.Agent.allCases) { $0.title }
            case .sessions:
                GlassSegments(page.title, selection: $modes.session, values: WorkspaceModes.Session.allCases) { $0.title }
            case .sources:
                GlassSegments(page.title, selection: $modes.source, values: WorkspaceModes.Source.allCases) { $0.title }
            default: EmptyView()
            }
        }
        .controlSize(.large)
        .fixedSize()
    }
}

struct AgentWorkspace: View {
    let navigation: PageNavigation
    var body: some View {
        Group {
            switch navigation.modes.agent {
            case .tasks:
                LiveTaskBoard(compose: { navigation.modes.agent = .compose },
                              browse: { navigation.openWorkspace(.sessions, settings: {}) })
            case .compose: AgentComposer()
            }
        }.padding(14)
    }
}

/// Discover directories first. Do not index a single transcript until its
/// provider has been selected explicitly. A changed selection gets a new index.
struct AgentLibrary: View {
    @Environment(UsageStore.self) private var store
    @AppStorage("hud.library.clients", store: AppPreferences.defaults) private var selected = ""
    @ViewState private var inventory = [SessionCore.Source]()
    @ViewState private var draft = Set<String>()
    @ViewState private var editing = false
    @ViewState private var refresh = 0
    @ViewState private var confirmClear = false
    @ViewState private var shouldClear = false
    @ViewState private var ready = false
    @ViewState private var failed = false
    @ViewState private var progress: SessionCore.Progress?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !failed && !inventory.isEmpty && (editing || selected.isEmpty) {
                chooser
            } else if failed {
                ContentUnavailableView {
                    Label(tr("暂时无法读取记录，请刷新或检查数据源。"), systemImage: "folder.badge.questionmark")
                } actions: {
                    Button(tr("刷新")) { refresh += 1 }
                    if !inventory.isEmpty { Button(tr("数据源")) { failed = false; editing = true } }
                }
            } else if ready {
                HStack(spacing: 8) {
                    Button { editing = true } label: {
                        Label(tr("数据源") + " · " + String(draft.count), systemImage: "square.stack")
                    }.buttonStyle(.glass)
                    Spacer()
                }
                HUDLinkedSessions(onRefresh: { refresh += 1 }).id(refresh)
            } else {
                VStack(spacing: 10) {
                    Text(tr("正在查找历史记录")).font(.callout)
                    HUDReadProgressCard(store: store).frame(maxWidth: 460)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: refresh, priority: .utility) { await load() }
        .onDisappear { Task { await SessionCore.shared.close() } }
    }

    private var chooser: some View {
        GlassCard(spacing: 12) {
            HStack {
                Label(tr("本机会话索引"), systemImage: "folder.badge.gearshape").font(.headline)
                Spacer()
                Button { confirmClear = true } label: { Image(systemName: "trash") }
                    .help(tr("清除索引并取消选择"))
                    .confirmationDialog(tr("清除索引并取消选择"), isPresented: $confirmClear, titleVisibility: .visible) {
                        Button(tr("清除"), role: .destructive) {
                            shouldClear = true
                            refresh += 1
                        }
                    }
                Button(tr("刷新")) { refresh += 1 }
                if !selected.isEmpty {
                    Button(tr("取消")) {
                        draft = Set(selected.split(separator: ",").map(String.init))
                        editing = false
                    }
                }
                Button(tr("应用")) {
                    selected = draft.sorted().joined(separator: ",")
                    editing = false
                    refresh += 1
                }.buttonStyle(.glassProminent).disabled(draft.isEmpty && selected.isEmpty)
            }
            Text(tr("仅索引勾选的本地目录，缓存包含会话信息，不重复计费。"))
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 195), spacing: 10)], spacing: 10) {
                    ForEach(inventory) { entry in
                        Toggle(isOn: Binding(get: { draft.contains(entry.id) }, set: { enabled in
                            if enabled { draft.insert(entry.id) } else { draft.remove(entry.id) }
                        })) {
                            Text(verbatim: entry.name).lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(.checkbox).padding(10)
                        .disabled(entry.found == 0 && !draft.contains(entry.id))
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
                    }
                }.padding(2)
            }
        }
    }

    private func load() async {
        ready = false
        failed = false
        progress = nil
        do {
            try Task.checkCancellation()
            if shouldClear {
                shouldClear = false
                selected = ""
                try await SessionCore.shared.clearIndexes()
            }
            let sources = try await SessionCore.shared.sources()
            try Task.checkCancellation()
            inventory = sources
            draft = Set(selected.split(separator: ",").map(String.init)).intersection(sources.map(\.id))
            let ids = sources.filter { draft.contains($0.id) && $0.found > 0 }.map(\.id)
            guard !ids.isEmpty else {
                if selected.isEmpty { await SessionCore.shared.close() }
                editing = true
                return
            }
            let reading = HUDReadProgress()
            store.readMonitor.library = reading
            defer {
                if store.readMonitor.library === reading { store.readMonitor.library = nil }
            }
            var stalled = 0
            repeat {
                let next = try await SessionCore.shared.scan(ids)
                try Task.checkCancellation()
                stalled = progress == next ? stalled + 1 : 0
                if next.complete { break }
                if stalled == 0 {
                    reading.indexing(next)
                    progress = next
                }
                if stalled >= 60 { throw HUDLink.Failure.unavailable }
                try await Task.sleep(for: .milliseconds(250))
            } while !Task.isCancelled
            try Task.checkCancellation()
            ready = true
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
