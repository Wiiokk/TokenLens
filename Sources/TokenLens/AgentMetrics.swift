import SwiftUI

/// The workspace counts the same metered sessions as HUDSessionIndex. The
/// global dashboard date, project and source filters never limit this view.
private struct AgentMetricQuery: Equatable, Sendable {
    let generation: Int
    let client: Client?
    let project: String?
    let selectedDay: Date?
    let today: Date
}

private struct AgentMetricYear: Sendable {
    struct Count: Sendable {
        var tokens = 0
        var requests = 0
        mutating func add(_ event: UsageEvent) {
            tokens += event.total
            if event.kind == .request { requests += 1 }
        }
        func value(_ metric: HeatMetric) -> Double { Double(metric == .tokens ? tokens : requests) }
    }
    struct Project: Identifiable, Sendable {
        let id: String
        let count: Count
    }
    var days: [DayCell] = []
    var weekdays = Array(repeating: Count(), count: 7)
    var projectsByTokens: [Project] = []
    var projectsByRequests: [Project] = []
    var totals = Count()
    var activeDays = 0
    var sessions = 0

    static func build(_ events: [UsageEvent], query: AgentMetricQuery, now: Date) -> Self? {
        let calendar = Calendar.current
        // CalendarCanvas starts each column on Monday. Advance by local days,
        // never 86,400-second increments across DST boundaries.
        let offset = (calendar.component(.weekday, from: query.today) + 5) % 7
        let count = 51 * 7 + offset + 1
        var result = Self()
        for day in (1 - count)...0 {
            guard let date = calendar.date(byAdding: .day, value: day, to: query.today) else { return nil }
            result.days.append(DayCell(date: date))
        }
        var projects: [String: Count] = [:]
        var ids = Set<ConsentSession>()
        let start = result.days[0].date
        let lower = events.partitioningIndex { $0.date >= start }
        let upper = events.partitioningIndex { $0.date > now }
        guard lower <= upper else { return nil }
        var index = 0
        for i in lower..<upper {
            if i.isMultiple(of: 512), Task.isCancelled { return nil }
            let event = events[i]
            guard event.client != .chat, !event.sessionId.isEmpty,
                  query.client == nil || query.client == event.client else { continue }
            while index + 1 < count && event.date >= result.days[index + 1].date { index += 1 }
            // Ranking stays selectable across projects. Its date can be pinned
            // without shrinking the yearly overview to just one cell.
            if query.selectedDay == nil || query.selectedDay == result.days[index].date {
                projects[event.project, default: Count()].add(event)
            }
            guard query.project == nil || query.project == event.project else { continue }
            ids.insert(ConsentSession(client: event.client, session: event.sessionId))
            result.totals.add(event)
            result.weekdays[index % 7].add(event)
            result.days[index].tokens += event.total
            if event.kind == .request { result.days[index].requests += 1 }
        }
        guard !Task.isCancelled else { return nil }
        result.activeDays = result.days.filter { $0.tokens > 0 || $0.requests > 0 }.count
        result.sessions = ids.count
        let rows = projects.map { Project(id: $0.key, count: $0.value) }
        func top(_ key: KeyPath<Count, Int>) -> [Project] {
            Array(rows.filter { $0.count[keyPath: key] > 0 }.sorted {
                let a = $0.count[keyPath: key], b = $1.count[keyPath: key]
                return a == b ? $0.id < $1.id : a > b
            }.prefix(6))
        }
        result.projectsByTokens = top(\.tokens)
        result.projectsByRequests = top(\.requests)
        return result
    }
}

struct AgentMetrics: View {
    @Environment(UsageStore.self) private var store
    @ViewState private var metric: HeatMetric = .tokens
    @ViewState private var client: Client?
    @ViewState private var project: String?
    @ViewState private var day: Date?
    @ViewState private var hovered: DayCell?
    @ViewState private var snapshot: AgentMetricYear?
    @ViewState private var today = Calendar.current.startOfDay(for: Date.now)

    var body: some View {
        let query = AgentMetricQuery(generation: store.analysisGeneration, client: client, project: project,
                                     selectedDay: day, today: today)
        ScrollView {
            VStack(spacing: 12) {
                HStack {
                    Picker(tr("来源"), selection: $client) {
                        Text(tr("全部来源")).tag(Client?.none)
                        ForEach(Client.allCases.filter { $0 != .chat }, id: \.self) {
                            Text($0.short).tag(Optional($0))
                        }
                    }.labelsHidden().frame(width: 158)
                    if let project {
                        Button { self.project = nil } label: {
                            Label(projectName(project), systemImage: "xmark.circle.fill").lineLimit(1)
                        }.buttonStyle(.glass).help(tr("清除筛选"))
                    }
                    Spacer(minLength: 4)
                    GlassSegments(tr("指标"), selection: $metric, values: [.tokens, .requests], label: \.label)
                        .frame(width: 156)
                }
                if let snapshot {
                    overview(snapshot)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 12) {
                            weekdays(snapshot).frame(minWidth: 280)
                            ranking(snapshot).frame(minWidth: 315)
                        }
                        VStack(spacing: 12) { weekdays(snapshot); ranking(snapshot) }
                    }
                } else {
                    LensLoadingStatus(tr("正在整理会话…"), compact: true).padding(32)
                }
            }.padding(2)
        }
        .onChange(of: client) { project = nil; day = nil; hovered = nil; snapshot = nil }
        .onChange(of: project) { hovered = nil }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            today = Calendar.current.startOfDay(for: .now)
            day = nil
        }
        .task(id: query) {
            let loadStarted = LensWorkClock()
            defer { LensLoadClock.finish(tr("正在整理会话…"), since: loadStarted) }
            let events = store.liveTaskInput().events
            let worker = Task.detached(priority: .utility) { AgentMetricYear.build(events, query: query, now: .now) }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, store.analysisGeneration == query.generation, let result else { return }
            snapshot = result
            if let date = hovered?.date { hovered = result.days.first { $0.date == date } }
        }
    }

    private func projectName(_ id: String) -> String { id.isEmpty ? tr("未归属项目") : id }
    private func dateLabel(_ date: Date) -> String {
        date.formatted(.dateTime.year().month(.abbreviated).day().locale(AppLanguage.displayLocale))
    }
    private func overview(_ model: AgentMetricYear) -> some View {
        let peak = max(1, model.days.map(metric.value).max() ?? 1)
        let focus = hovered ?? model.days.first { $0.date == day }
        return GlassCard(spacing: 14) {
            CardHeader(title: tr("每日热力图"), subtitle: tr("近 52 周"), symbol: "calendar") {
                Text(tr("活跃 \(model.activeDays) 天")).font(.mono(11)).foregroundStyle(.secondary)
            }
            HStack(spacing: 18) {
                value(tr("会话"), String(model.sessions))
                Divider().frame(height: 30)
                value(tr("请求"), model.totals.requests.formatted(.number.locale(AppLanguage.displayLocale)))
                Divider().frame(height: 30)
                value(tr("Token 总量"), Fmt.tokens(model.totals.tokens))
            }
            CalendarCanvas(days: model.days, metric: metric, peak: peak, hovered: $hovered) { picked in
                day = day == picked.date ? nil : picked.date
            }
            .frame(maxWidth: 698).frame(height: 14 + 7 * CalendarCanvas.cell)
            .frame(maxWidth: .infinity)
            .help(tr("点击日期筛选项目排行"))
            HStack {
                if let focus {
                    Text(dateLabel(focus.date) + " · " + metric.format(metric.value(focus)))
                } else if let date = model.days.first?.date {
                    Text(dateLabel(date) + " – " + dateLabel(today))
                }
                Spacer()
                HeatLegend()
            }.font(.mono(11)).foregroundStyle(.secondary)
        }
    }
    private func value(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(text).font(.mono(20, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.68)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func weekdays(_ model: AgentMetricYear) -> some View {
        var calendar = Calendar.current
        calendar.locale = AppLanguage.displayLocale
        let symbols = calendar.shortWeekdaySymbols
        let labels = Array(symbols.dropFirst()) + Array(symbols.prefix(1))
        return DistributionCard(title: tr("按星期分布"), symbol: "calendar", labels: labels,
                                values: model.weekdays.map { $0.value(metric) }, format: metric.format)
    }
    private func ranking(_ model: AgentMetricYear) -> some View {
        let rows = metric == .tokens ? model.projectsByTokens : model.projectsByRequests
        let peak = max(1, rows.first?.count.value(metric) ?? 0)
        return GlassCard(spacing: 8) {
            CardHeader(title: tr("项目排行"), symbol: "folder") {
                if let day {
                    Button { self.day = nil } label: {
                        Label(dateLabel(day), systemImage: "xmark.circle.fill")
                    }.font(.caption).buttonStyle(.plain).help(tr("清除筛选"))
                }
            }
            if rows.isEmpty {
                Text(tr("所选时段没有活动记录")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                let amount = row.count.value(metric)
                Button { project = project == row.id ? nil : row.id } label: {
                    VStack(spacing: 4) {
                        HStack {
                            Text(projectName(row.id)).lineLimit(1)
                            Spacer(minLength: 6)
                            Text(metric.format(amount)).font(.mono(11, weight: .medium))
                        }
                        GeometryReader { geo in
                            Capsule().fill(.secondary.opacity(0.1)).overlay(alignment: .leading) {
                                Capsule().fill(Palette.accent.opacity(project == nil || project == row.id ? 1 : 0.38))
                                    .frame(width: geo.size.width * amount / peak)
                            }
                        }.frame(height: 4)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(projectName(row.id))
            }
        }.frame(minHeight: 224)
    }
}
