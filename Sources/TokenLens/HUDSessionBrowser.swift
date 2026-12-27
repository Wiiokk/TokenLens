import SwiftUI

struct HUDMiniTurn: Sendable {
    var input = 0, thinking = 0, output = 0
    var total: Int { input + thinking + output }

    mutating func append(_ event: UsageEvent) {
        let reasoning = max(0, min(event.thinking, event.output))
        input += event.input + event.cacheWrite
        thinking += reasoning
        output += event.output - reasoning
    }
}

enum HUDSessionScope: CaseIterable, Hashable, Sendable {
    case date, active, archived
    var label: String {
        switch self {
        case .date: tr("按日期")
        case .active: tr("活跃")
        case .archived: tr("已归档")
        }
    }
}

struct HUDSessionFilter: Equatable, Sendable {
    var scope = HUDSessionScope.date
    var query = ""
    var client: Client?
    var project: String?
    var archived = Data()
    var revision = 0

    var markers: Set<String> { (try? JSONDecoder().decode(Set<String>.self, from: archived)) ?? [] }

    func toggling(_ key: HUDSessionKey) -> Data {
        var ids = markers
        let id = key.shelfID
        if !ids.insert(id).inserted { ids.remove(id) }
        return (try? JSONEncoder().encode(ids.sorted())) ?? archived
    }
}

struct HUDSessionBrowser: Sendable {
    struct Section: Identifiable, Sendable {
        let id: Date
        let sessions: [HUDSession]
    }

    var groups: [Section] = []
    var projects: [String] = []
    var today = Totals()
    var leaders: [HUDSession] = []
    var count = 0
    var todayCount = 0

    static func build(_ rows: [HUDSession], filter: HUDSessionFilter, now: Date = .now,
                      calendar: Calendar = .current) -> Self {
        var result = Self()
        let archived = filter.markers
        let since = now.addingTimeInterval(-86400)
        let text = filter.query.trimmingCharacters(in: .whitespacesAndNewlines)
        var projectNames = Set<String>()
        var grouped: [Date: [HUDSession]] = [:]
        for (index, row) in rows.enumerated() {
            if index.isMultiple(of: 128), Task.isCancelled { return Self() }
            projectNames.insert(row.project)
            guard filter.client == nil || filter.client == row.id.client,
                  filter.project == nil || filter.project == row.project,
                  filter.scope != .active || row.latest >= since || row.live != nil else { continue }
            if !archived.isEmpty && archived.contains(row.archiveID ?? row.cachedShelfID ?? row.id.shelfID) {
                guard filter.scope == .archived else { continue }
            } else if filter.scope == .archived { continue }
            if !text.isEmpty, ![row.name, row.project, row.model, row.branch, row.id.client.short, row.id.session,
                                row.directory ?? "", row.log ?? ""].contains(where: {
                $0.localizedCaseInsensitiveContains(text)
            }) { continue }
            let date = filter.scope == .active ? Date.distantPast : calendar.startOfDay(for: row.latest)
            grouped[date, default: []].append(row)
            result.count += 1
            guard let t = row.today else { continue }
            result.todayCount += 1
            result.today.amount.merge(t.amount)
            result.today.input += t.input
            result.today.cacheWrite += t.cacheWrite
            result.today.cacheRead += t.cacheRead
            result.today.output += t.output
            result.today.thinking += t.thinking
            result.today.requests += t.requests
            guard t.total > 0 else { continue }
            let order = result.leaders.firstIndex { ($0.today?.total ?? 0) < t.total } ?? result.leaders.count
            if order < 3 {
                result.leaders.insert(row, at: order)
                if result.leaders.count > 3 { result.leaders.removeLast() }
            }
        }
        result.projects = projectNames.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        result.groups = grouped.keys.sorted(by: >).map {
            Section(id: $0, sessions: HUDSessionIndex.nested(grouped[$0] ?? []))
        }
        return result
    }
}

struct HUDSessionSummary: View {
    @ViewState private var unfolded = false
    let browser: HUDSessionBrowser
    let select: (HUDSession) -> Void

    var body: some View {
        let t = browser.today
        let reasoning = min(t.output, max(t.thinking, 0))
        let parts: [(String, Int, Color)] = [
            (tr("输入"), t.input + t.cacheWrite, HUDTurnPalette.input),
            (tr("思考"), reasoning, HUDTurnPalette.thinking),
            (tr("输出"), t.output - reasoning, HUDTurnPalette.output),
            (tr("缓存读取"), t.cacheRead, HUDTurnPalette.cache)
        ]
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(tr("今天") + " · " + tr("\(browser.todayCount) 个会话")).fontWeight(.semibold)
                Spacer(minLength: 0)
                Text(Fmt.coveredMoney(t, approximate: true)).foregroundStyle(.secondary)
            }.font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(Fmt.tokens(t.total)).font(.system(size: 23, weight: .semibold)).monospacedDigit()
                Text("Token").foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button { unfolded.toggle() } label: {
                    Image(systemName: unfolded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold)).frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(unfolded ? tr("收起") : tr("今日用量占比"))
                .buttonStyle(.plain).help(tr("今日用量占比"))
            }
            Canvas { ctx, size in
                var x = 0.0
                for (_, n, color) in parts where n > 0 {
                    let width = size.width * CGFloat(n) / CGFloat(max(t.total, 1))
                    ctx.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)), with: .color(color))
                    x += width
                }
            }.frame(height: 6).clipShape(Capsule()).accessibilityHidden(true)
            if unfolded {
                LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 5) {
                    ForEach(parts.indices, id: \.self) { i in
                        let part = parts[i]
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 2).fill(part.2).frame(width: 7, height: 7)
                            Text(part.0).foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            Text(Fmt.tokens(part.1)).monospacedDigit()
                        }
                        .font(.system(size: 10.5)).lineLimit(1).minimumScaleFactor(0.76)
                        .help(i == 0 ? tr("输入含缓存写入") : Fmt.exact(part.1))
                    }
                }
                if !browser.leaders.isEmpty {
                    Divider()
                    Text(tr("今日用量占比")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    ForEach(browser.leaders) { row in
                        let n = row.today?.total ?? 0
                        let share = Double(n) / Double(max(1, t.total))
                        Button { select(row) } label: {
                            VStack(spacing: 4) {
                                HStack {
                                    Text(verbatim: row.name).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Text(Fmt.tokens(n)).monospacedDigit()
                                    Text(Fmt.percent(share, digits: 0)).foregroundStyle(.secondary).monospacedDigit()
                                }.font(.system(size: 11))
                                GeometryReader { proxy in
                                    Capsule().fill(.secondary.opacity(0.13)).overlay(alignment: .leading) {
                                        Capsule().fill(.secondary.opacity(0.65)).frame(width: proxy.size.width * share)
                                    }
                                }.frame(height: 3)
                            }
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(11).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct HUDSessionMiniChart: View {
    let turns: [HUDMiniTurn]
    var body: some View {
        Canvas { context, size in
            let scale = CGFloat(max(1, turns.map(\.total).max() ?? 0))
            let width = min(6, size.width / CGFloat(max(turns.count, 1)))
            for (index, turn) in turns.enumerated() {
                var y = size.height
                for (n, color) in [(turn.input, HUDTurnPalette.input), (turn.thinking, HUDTurnPalette.thinking),
                                   (turn.output, HUDTurnPalette.output)] where n > 0 {
                    let height = max(0.7, CGFloat(n) / scale * (size.height - 2))
                    y -= height
                    let rect = CGRect(x: CGFloat(index) * width, y: y, width: max(1, width - 0.8), height: height)
                    context.fill(Path(rect), with: .color(color.opacity(0.9)))
                }
            }
        }.frame(width: 66, height: 26).accessibilityHidden(true)
    }
}
