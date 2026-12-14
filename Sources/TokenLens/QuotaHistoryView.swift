import SwiftUI
import Charts

struct QuotaHistoryView: View {
    let provider: HomeProvider
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var days = 7
    @ViewState private var history: QuotaHistoryData?
    @ViewState private var source = ""
    @ViewState private var window = ""
    @ViewState private var cursor: Date?
    @ViewState private var interval = DateInterval()

    private func range(endingAt end: Date) -> DateInterval {
        let start = Calendar.current.date(byAdding: .day, value: 1-days, to: Calendar.current.startOfDay(for: end))!
        return DateInterval(start: start, end: end)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Label((provider == .chatgpt ? "OpenAI" : provider.label) + " 额度时间线", systemImage: "gauge.with.dots.needle.33percent").font(.title3.weight(.semibold))
                Spacer()
                Picker("时间范围", selection: $days) {
                    Text("7 天").tag(7); Text("30 天").tag(30); Text("90 天").tag(90)
                }.pickerStyle(.segmented).frame(width: 165)
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let history {
                if history.readings.isEmpty {
                    ContentUnavailableView("当前时段没有额度快照", systemImage: "clock",
                                           description: Text("选择更长的时段，或在数据源检查本地记录。"))
                } else {
                    charts(history)
                }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .padding(20).frame(width: 716, height: 492)
        .task(id: "\(days)|\(store.currentAccountLimits?.observedAt.timeIntervalSince1970 ?? 0)|\(store.settings.codexPath)|\(store.settings.codexEnabled)|\(store.analysisGeneration)|\(store.lastUpdated?.timeIntervalSince1970 ?? 0)|\(store.account.usage?.fetchedAt.timeIntervalSince1970 ?? 0)") {
            let range = range(endingAt: .now)
            let result = await store.quotaHistory(for: provider, interval: range)
            guard !Task.isCancelled else { return }
            interval = range
            history = result
        }
    }

    @ViewBuilder private func charts(_ data: QuotaHistoryData) -> some View {
        let sources = data.series.keys.sorted()
        let currentSource = data.series[source] == nil ? (data.latestSource ?? "") : source
        let byWindow = data.series[currentSource] ?? [:]
        let windows = byWindow.keys.sorted {
            let lhs = byWindow[$0]?.points.first?.minutes ?? 0, rhs = byWindow[$1]?.points.first?.minutes ?? 0
            return lhs == rhs ? $0 < $1 : lhs < rhs
        }
        // On opening, match the pool and window visible in the collapsed allowance card.
        let preferred = provider == .chatgpt ? store.reportedQuotas.first : nil
        let matching = preferred.flatMap { report in
            windows.first { key in
                guard let point = byWindow[key]?.points.last, let first = report.snapshot.windows.first else { return false }
                return point.poolID == report.id && point.window == first.id && point.minutes == first.minutes
            }
        }
        let currentWindow = byWindow[window] == nil ? (matching ?? windows.first ?? "") : window
        let series = byWindow[currentWindow]
        let selected = series?.nearest(to: cursor)
        let domain = interval.start...interval.end
        let resets = series?.resets ?? []
        HStack {
            Picker("来源", selection: Binding(get: { currentSource }, set: { source = $0; cursor = nil })) {
                ForEach(sources, id: \.self) { key in
                    if let r = data.series[key]?.values.first?.points.first { Text(sourceLabel(r)).tag(key) }
                }
            }.fixedSize()
            Picker("额度窗口", selection: Binding(get: { currentWindow }, set: { window = $0; cursor = nil })) {
                ForEach(windows, id: \.self) { key in
                    if let points = byWindow[key]?.points, let r = points.last(where: { $0.poolName != nil }) ?? points.first { Text(r.label).tag(key) }
                }
            }.fixedSize()
            Spacer()
            RollingNumber("\(series?.points.count ?? 0) 次观测", value: Double(series?.points.count ?? 0)).font(.caption).foregroundStyle(.secondary)
        }.controlSize(.small)
        HStack(alignment: .firstTextBaseline) {
            RollingNumber(selected.map { Fmt.percent($0.used / 100, digits: 1) } ?? "—", value: selected?.used).font(.mono(27, weight: .semibold))
            Text("已用").font(.caption).foregroundStyle(.secondary)
            Spacer()
            if let selected { Text((selected.poolID == nil ? "" : selected.direct == true ? "账户直读 · " : "本机快照 · ") + Fmt.stamp(selected.date)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
        }
        Chart {
            ForEach(series?.plot ?? [], id: \.self) { r in
                PointMark(x: .value("观测", r.date), y: .value("已用 %", r.used))
                    .symbolSize(13).foregroundStyle(Palette.accent.opacity(0.8))
            }
            ForEach(resets, id: \.self) { d in
                RuleMark(x: .value("重置", d)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    .foregroundStyle(Palette.series(6).opacity(0.75))
            }
            if let selected {
                PointMark(x: .value("选中", selected.date), y: .value("已用 %", selected.used))
                    .symbolSize(45).foregroundStyle(Palette.accent)
            }
        }
        .chartYAxis { AxisMarks(position: .leading, values: [0, 50, 100]) { v in
            AxisGridLine().foregroundStyle(.secondary.opacity(0.16))
            AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%").frame(width: 38, alignment: .trailing) }
        } }
        .chartXScale(domain: domain).chartXSelection(value: $cursor)
        .frame(height: 145)
        HStack {
            Label("点为实际快照", systemImage: "circle.fill").foregroundStyle(Palette.accent)
            if !resets.isEmpty { Label("虚线为重置", systemImage: "line.diagonal").foregroundStyle(Palette.series(6)) }
            Spacer()
            if let reset = selected?.reset { Text("窗口重置 " + Fmt.stamp(reset)) }
        }.font(.caption).foregroundStyle(.secondary)
        Divider()
        Text(provider == .chatgpt ? "同期本机项目活动 · 全部 Codex 账户" : "同期本机项目活动").font(.subheadline.weight(.semibold))
        Chart(data.activity) { a in
            BarMark(x: .value("日期", a.date, unit: .day), y: .value("请求", a.requests), width: .ratio(0.62))
                .foregroundStyle(Palette.series(2).opacity(0.72))
        }
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 2)) { v in
            AxisGridLine(); AxisValueLabel { Text(Fmt.compact(v.as(Double.self) ?? 0)).frame(width: 38, alignment: .trailing) }
        } }
        .chartXScale(domain: domain).chartXSelection(value: $cursor)
        .frame(height: 63)
        let day = cursor ?? selected?.date ?? interval.end
        let activity = data.activity.first { Calendar.current.isDate($0.date, inSameDayAs: day) }
        let projects = activity?.projects.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(3)
        Text(day.formatted(.dateTime.month().day()) + " · " +
             (projects?.map { $0.key + " " + String($0.value) + " 次" }.joined(separator: "  ·  ").nonEmpty ?? "暂无已记录请求"))
            .lineLimit(1).truncationMode(.tail).font(.caption).foregroundStyle(.secondary)
    }

    private func sourceLabel(_ r: QuotaReading) -> String {
        let name = URL(fileURLWithPath: r.source).lastPathComponent
        let origin = r.source.hasPrefix("/") ? name + " " + String(LedgerIndex.key(r.source).prefix(4)) : name
        return origin + (r.account.map { " · " + String($0.prefix(6)) } ?? " · 账户未知")
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
