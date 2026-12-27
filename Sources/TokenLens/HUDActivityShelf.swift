import SwiftUI

/// Compute only when the activity page is visible. Index calendar hours, not
/// wall-clock seconds modulo 24h. Repeated hours at the DST boundary combine.
struct HUDActivityWeek: Sendable {
    struct Day: Sendable {
        let start: Date
        var slots = Array(repeating: 0, count: 24)
        var total = 0
        var requests = 0
    }
    struct Rank: Identifiable, Sendable {
        let id: String
        let tokens: Int
    }
    let days: [Day]
    let models: [Rank]
    let projects: [Rank]
    let total: Int
    let peak: Int

    static func build(_ events: [UsageEvent], provider: HomeProvider, hideNames: Bool,
                      now: Date, calendar: Calendar = .current) -> Self? {
        let today = calendar.startOfDay(for: now)
        var rows = (-6...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today).map { Day(start: $0) } }
        guard rows.count == 7 else { return nil }
        var byModel = [String: Int](), byProject = [String: Int]()
        var day = 6, slot = 0
        var boundary = Date.distantFuture
        for i in events.indices.reversed() {
            if i.isMultiple(of: 256), Task.isCancelled { return nil }
            let event = events[i]
            if event.date < rows[0].start { break }
            guard event.date <= now, HomeProvider.hudProvider(event.client) == provider else { continue }
            if event.date < boundary {
                while day > 0, event.date < rows[day].start { day -= 1 }
                slot = calendar.component(.hour, from: event.date)
                boundary = calendar.dateInterval(of: .hour, for: event.date)?.start ?? event.date
            }
            let count = event.total
            rows[day].slots[slot] += count
            rows[day].total += count
            if event.kind == .request { rows[day].requests += 1 }
            byModel[event.model, default: 0] += count
            if !hideNames, !event.project.isEmpty { byProject[event.project, default: 0] += count }
        }
        func rank(_ groups: [String: Int]) -> [Rank] {
            groups.map { Rank(id: $0.key, tokens: $0.value) }
                .sorted { ($0.tokens, $0.id) > ($1.tokens, $1.id) }.prefix(3).map { $0 }
        }
        return Self(days: rows, models: rank(byModel), projects: rank(byProject),
                    total: rows.reduce(0) { $0 + $1.total }, peak: rows.flatMap(\.slots).max() ?? 0)
    }
}

struct HUDActivityShelf: View {
    let provider: HomeProvider
    let store: UsageStore
    let options: HUDOptions
    let controller: EdgeHUDController
    @ViewState private var snapshot: HUDActivityWeek?
    @ViewState private var cursor: Int?
    @ViewState private var projects = false
    private let axis: CGFloat = 44
    private struct Key: Equatable {
        let generation: Int
        let day: Date
        let hideNames: Bool
    }

    var body: some View {
        let key = Key(generation: store.analysisGeneration, day: Calendar.current.startOfDay(for: Date()),
                      hideNames: options.hideNames)
        Group {
            if let snapshot {
                ScrollView {
                    VStack(spacing: 9) {
                        activity(snapshot)
                        ranking(snapshot)
                    }.padding(.horizontal, 4)
                }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
            } else { Text(tr("正在读取")).foregroundStyle(.secondary) }
        }
        .font(.callout).monospacedDigit().lineLimit(1)
        .task(id: key) {
            if snapshot != nil {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
            let events = store.hudUsageInput().events
            let worker = Task.detached(priority: .utility) { [provider] in
                HUDActivityWeek.build(events, provider: provider, hideNames: key.hideNames, now: Date())
            }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, store.analysisGeneration == key.generation else { return }
            snapshot = result
        }
    }

    private func activity(_ week: HUDActivityWeek) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(tr("近 7 天")).fontWeight(.semibold)
                Text(Fmt.tokens(week.total) + " Token").font(.mono(13, weight: .semibold))
                Spacer(minLength: 5)
                if let cursor, (0..<168).contains(cursor) {
                    let day = week.days[cursor / 24]
                    Text(day.start, format: .dateTime.month(.twoDigits).day(.twoDigits))
                    Text(String(format: "%02d:00", cursor % 24))
                    Text(Fmt.exact(day.slots[cursor % 24])).fontWeight(.semibold)
                } else {
                    Button { controller.showWorkspace(.metrics) } label: {
                        Label(AgentSection.metrics.title, systemImage: "arrow.up.forward")
                    }.buttonStyle(.plain).foregroundStyle(Palette.accent)
                }
            }.frame(height: 21).minimumScaleFactor(0.8)
            HStack(spacing: 5) {
                VStack(spacing: 0) {
                    ForEach(week.days, id: \.start) { row in
                        Text(row.start, format: .dateTime.month(.twoDigits).day(.twoDigits))
                            .frame(maxHeight: .infinity)
                    }
                }.frame(width: axis, alignment: .leading)
                matrix(week)
                VStack(spacing: 0) {
                    ForEach(week.days, id: \.start) { row in
                        Text(Fmt.tokens(row.total)).frame(maxHeight: .infinity)
                            .help(Fmt.exact(row.requests) + tr(" 次请求"))
                    }
                }.frame(width: 58, alignment: .trailing)
            }.font(.mono(10)).frame(height: options.compact ? 98 : 119)
            HStack {
                ForEach([0, 6, 12, 18, 23], id: \.self) { number in
                    if number != 0 { Spacer() }
                    Text(String(format: "%02d", number))
                }
            }.padding(.leading, axis + 5).padding(.trailing, 63)
                .font(.mono(10)).foregroundStyle(.secondary)
        }.padding(10).background(.primary.opacity(0.043), in: RoundedRectangle(cornerRadius: 13))
    }

    private func matrix(_ week: HUDActivityWeek) -> some View {
        GeometryReader { layout in
            let w = layout.size.width / 24, h = layout.size.height / 7
            let selected = cursor
            Canvas { context, _ in
                guard w > 0 && h > 0 else { return }
                for i in 0..<168 {
                    let rect = CGRect(x: CGFloat(i % 24) * w, y: CGFloat(i / 24) * h, width: w, height: h)
                    let value = week.days[i / 24].slots[i % 24]
                    let density = sqrt(Double(value) / Double(max(1, week.peak)))
                    let box = Path(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerRadius: 2.5)
                    let tint = Palette.accent.opacity(0.21 + 0.79 * density)
                    context.fill(box, with: .color(value > 0 ? tint : Color.primary.opacity(0.055)))
                    if i == selected { context.stroke(box, with: .color(.primary), lineWidth: 1) }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { point in
                if case .active(let position) = point, w > 0, h > 0 {
                    let index = min(6, max(0, Int(position.y / h))) * 24 + min(23, max(0, Int(position.x / w)))
                    if cursor != index { cursor = index }
                } else { cursor = nil }
            }
        }.accessibilityLabel(AgentSection.metrics.title)
    }

    private func ranking(_ week: HUDActivityWeek) -> some View {
        let showProjects = projects && !options.hideNames
        let rows = showProjects ? week.projects : week.models
        return VStack(spacing: 7) {
            HStack {
                Text(tr("近 7 天用量")).fontWeight(.medium)
                Spacer()
                if !options.hideNames {
                    Picker(tr("分类"), selection: $projects) {
                        Text(Page.models.title).tag(false)
                        Text(Page.projects.title).tag(true)
                    }.labelsHidden().pickerStyle(.segmented).controlSize(.small).frame(width: 175)
                }
            }
            if rows.isEmpty { Text(tr("暂无记录")).foregroundStyle(.secondary) }
            ForEach(rows) { group in
                HStack(spacing: 9) {
                    Text(showProjects ? group.id : Pricing.displayName(group.id))
                        .truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                    let fraction = Double(group.tokens) / Double(max(1, week.total))
                    MeterBar(fraction: fraction, color: Palette.accent, height: 5).frame(width: 100)
                    Text(Fmt.tokens(group.tokens)).frame(width: 66, alignment: .trailing)
                    Text(Fmt.percent(fraction)).frame(width: 48, alignment: .trailing).foregroundStyle(.secondary)
                }.font(.mono(11)).frame(height: 19)
            }
        }.padding(.horizontal, 8)
    }
}
