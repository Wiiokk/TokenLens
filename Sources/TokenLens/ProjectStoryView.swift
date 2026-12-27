import SwiftUI
import Charts

struct ProjectManagerSheet: View {
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var source = ""
    @ViewState private var target = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(tr("归并项目")).font(.title3.bold())
                Spacer()
                Button(tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            let groups = store.projectCatalog.groups
            if groups.count >= 2 {
                HStack {
                    picker(tr("来源项目"), $source, groups)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    picker(tr("归入项目"), $target, groups)
                }
                let selected = source == target ? [source] : [source, target]
                ForEach(selected.filter { !$0.isEmpty }, id: \.self) { id in
                    if let path = store.projectCatalog.projects[id]?.directory {
                        Text(path).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(path)
                    }
                }
                Button(tr("确认归并")) {
                    if let a = groups.first(where: { $0.id == source }), let b = groups.first(where: { $0.id == target }) {
                        store.mergeProject(a, into: b)
                        source = ""; target = ""
                    }
                }.disabled(source.isEmpty || target.isEmpty || source == target)
            }
            Divider()
            Text(tr("手动归并")).font(.headline)
            if store.projectJournal.merges.isEmpty { Text(tr("暂无手动归并")).foregroundStyle(.secondary) }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(store.projectJournal.merges) { merge in
                        HStack {
                            Text(merge.source.name).help(merge.source.directory ?? merge.source.name)
                            Image(systemName: "arrow.right").foregroundStyle(.secondary)
                            Text(store.projectCatalog.label(merge.target.id)).lineLimit(1)
                            Spacer()
                            Button(tr("撤销")) { store.undoProjectMerge(merge.source.id) }.controlSize(.small)
                        }
                    }
                }
            }
        }.padding(20).frame(width: 640, height: 360)
    }

    private func picker(_ label: String, _ binding: Binding<String>, _ options: [LocalProject]) -> some View {
        Picker(label, selection: binding) {
            Text(tr("选择项目")).tag("")
            ForEach(options) { ref in Text(store.projectCatalog.label(ref.id)).tag(ref.id) }
        }.frame(maxWidth: .infinity)
            .interactionMotion(value: binding.wrappedValue)
    }
}

struct ProjectStoryView: View {
    let projectID: String
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var days: ProjectDays?
    @ViewState private var tags: [ProjectMilestone] = []
    @ViewState private var factsGeneration = -1
    @ViewState private var picked: Date?
    @ViewState private var selectedDay: Date?
    private var sessions: [String] {
        guard let selectedDay, let days, factsGeneration == store.analysisGeneration else { return [] }
        return (days.rows[projectID]?[selectedDay]?.sessions ?? []).sorted { store.sessionTitle($0) < store.sessionTitle($1) }
    }
    @ViewState private var newTitle = ""
    @ViewState private var newDate = Date.now
    @ViewState private var replay: DayCell?
    @ViewState private var detail: SessionChoice?
    private let cal = Calendar.current
    private struct SessionChoice: Identifiable { let id: String }
    private var label: String { store.projectCatalog.label(projectID) }
    private var manual: [ProjectMilestone] { store.projectJournal.milestones.filter { store.projectCatalog.rootID($0.projectID) == projectID } }
    private var markers: [ProjectMilestone] { (tags + manual).filter { $0.date >= interval.start && $0.date < interval.end }.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date } }
    private var interval: DateInterval { store.snapshot.interval }
    private var dateLimits: ClosedRange<Date> {
        interval.start...max(interval.start, min(.now, interval.end.addingTimeInterval(-1)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(label, systemImage: "flag.checkered").font(.title3.bold()).lineLimit(1).help(label)
                Spacer()
                Button(tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(Fmt.span(interval) + " · " + (store.scope.label)).font(.caption).foregroundStyle(.secondary)
            if let days, factsGeneration == store.analysisGeneration {
                let facts = days.rows[projectID] ?? [:]
                let dates = facts.keys.sorted()
                Chart {
                    ForEach(dates, id: \.self) { date in
                        BarMark(x: .value(tr("日期"), date, unit: .day), y: .value("Token", facts[date]?.tokens ?? 0))
                            .foregroundStyle(Palette.accent.gradient)
                    }
                    ForEach(markers) { mark in
                        RuleMark(x: .value(tr("里程碑"), mark.date, unit: .day))
                            .lineStyle(StrokeStyle(lineWidth: 1.4, dash: [3, 3])).foregroundStyle(Palette.series(6))
                    }
                }.chartXScale(domain: interval.start...interval.end)
                    .chartXSelection(value: $picked).frame(height: 112)
                    .onChange(of: picked) { _, new in if let new { selectedDay = cal.startOfDay(for: new) } }
            } else { LensLoadingStatus(tr("正在整理当天记录…")).frame(maxWidth: .infinity).frame(height: 112) }
            HStack {
                Text(tr("项目里程碑")).font(.headline)
                Spacer()
                DatePicker(tr("日期"), selection: $newDate, in: dateLimits, displayedComponents: .date).labelsHidden()
                TextField(tr("例如：交付初稿"), text: $newTitle).frame(width: 145)
                Button(tr("添加")) {
                    store.addMilestone(projectID: projectID, date: cal.startOfDay(for: newDate), title: newTitle)
                    selectedDay = cal.startOfDay(for: newDate); newTitle = ""
                }.disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack(alignment: .top, spacing: 12) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if markers.isEmpty { Text(tr("暂无版本标签或手动标记")).font(.caption).foregroundStyle(.secondary) }
                        ForEach(markers) { mark in
                            HStack {
                                Button {
                                    selectedDay = cal.startOfDay(for: mark.date)
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(mark.title).fontWeight(.medium).lineLimit(1)
                                        Text(mark.date.formatted(.dateTime.locale(AppLanguage.displayLocale).year().month().day()) + " · " + localizedLabel(mark.origin.rawValue))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                if mark.origin == .manual {
                                    Button { store.deleteMilestone(mark.id) } label: { Image(systemName: "minus.circle") }
                                        .buttonStyle(.borderless).accessibilityLabel(tr("移除 ") + mark.title)
                                }
                            }.padding(5).background(selectedDay == cal.startOfDay(for: mark.date) ? Palette.accent.opacity(0.12) : .clear,
                                                    in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }.frame(maxWidth: .infinity)
                Divider()
                VStack(alignment: .leading) {
                    if let day = selectedDay {
                        HStack {
                            Text(day.formatted(.dateTime.locale(AppLanguage.displayLocale).year().month().day())).font(.headline)
                            Spacer()
                            Button(tr("回放当天")) { replay = DayCell(date: day) }.disabled(day > Date.now)
                        }
                        if days == nil || factsGeneration != store.analysisGeneration { ProgressView().controlSize(.small) }
                        else if sessions.isEmpty { Text(tr("这天没有匹配的会话")).font(.caption).foregroundStyle(.secondary) }
                        ScrollView {
                            LazyVStack(alignment: .leading) {
                                ForEach(sessions, id: \.self) { id in
                                    Button { detail = SessionChoice(id: id) } label: {
                                        Label(store.sessionTitle(id), systemImage: "text.bubble").lineLimit(1)
                                    }.buttonStyle(.link)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else { Text(tr("选择日期或里程碑查看会话")).font(.caption).foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.padding(20).frame(width: 720, height: 440)
        .task(id: "\(store.analysisGeneration)|\(projectID)") {
            newDate = min(max(newDate, dateLimits.lowerBound), dateLimits.upperBound)
            if let day = selectedDay, !dateLimits.contains(day) { selectedDay = nil }
            let repositories = store.projectCatalog.projects.values.filter {
                store.projectCatalog.rootID($0.id) == projectID && $0.gitDirectory != nil
            }
            let git = Task.detached(priority: .utility) {
                repositories.flatMap { Task.isCancelled ? [] : ProjectTags.load(for: $0) }
            }
            let loadStarted = LensWorkClock()
            defer { LensLoadClock.finish(tr("正在整理当天记录…"), since: loadStarted) }
            let result = await store.projectDays(interval, projectID: projectID)
            guard !Task.isCancelled else { git.cancel(); return }
            days = result; factsGeneration = store.analysisGeneration
            let observed = await withTaskCancellationHandler { await git.value } onCancel: { git.cancel() }
            guard !Task.isCancelled else { return }
            tags = observed
            if selectedDay == nil { selectedDay = markers.first.map { cal.startOfDay(for: $0.date) } ?? result.rows[projectID]?.keys.max() }
        }
        .lensSheet(item: $replay) { DayReplayView(day: $0.date, projectID: projectID) }
        .lensSheet(item: $detail) { SessionTimelineView(sessionID: $0.id, title: store.sessionTitle($0.id), fullSession: false) }
    }
}
