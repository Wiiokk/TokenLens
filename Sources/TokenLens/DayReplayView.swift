import SwiftUI

struct DayReplayView: View {
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionDisabled) private var motionDisabled
    @Environment(\.scenePhase) private var phase
    @ViewState private var day: Date
    @ViewState private var replay: DayReplay?
    @ViewState private var cursor: Date
    @ViewState private var index: Int?
    @ViewState private var playing = false
    @ViewState private var hourScale = false
    @ViewState private var opened: ReplayMark?
    private let labelWidth: CGFloat = 142

    private let projectID: String?

    init(day: Date, projectID: String? = nil) {
        self.projectID = projectID
        _day = ViewState(initialValue: day)
        _cursor = ViewState(initialValue: Calendar.current.startOfDay(for: day))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "play.rectangle").foregroundStyle(Palette.accent)
                Text(projectID == nil ? tr("回放我的一天") : tr("项目日回放")).font(.mono(16, weight: .semibold))
                Spacer()
                DatePicker(tr("回放日期"), selection: $day, in: ...Date.now, displayedComponents: .date)
                    .labelsHidden().accessibilityLabel(tr("回放日期")).disabled(projectID != nil)
                Button(tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let replay {
                RollingNumber((store.scope.label) + " · " + String(replay.requests) + tr(" 次请求 · ") + String(replay.lanes.count) + tr(" 条项目轨道"), value: Double(replay.requests))
                    .font(.mono(11)).foregroundStyle(.secondary)
                if replay.marks.isEmpty {
                    ContentUnavailableView(tr("当天没有可回放的记录"), systemImage: "calendar",
                        description: Text(tr("选择其他日期，或在活跃时段切换来源。")))
                } else {
                    player(replay)
                    tracks(replay)
                    eventPanel(replay)
                }
            } else {
                LensLoadingStatus(tr("正在整理当天记录…")).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(18).frame(width: 800, height: 540)
        .task(id: "\(Calendar.current.startOfDay(for: day))|\(store.vendorFilter?.rawValue ?? "*")|\(store.analysisGeneration)") {
            let midnight = Calendar.current.startOfDay(for: day)
            let changedDay = replay?.interval.start != midnight
            if changedDay { playing = false; replay = nil }
            let loadStarted = LensWorkClock()
            defer { LensLoadClock.finish(tr("正在整理当天记录…"), since: loadStarted) }
            let result = await store.replay(on: midnight, projectID: projectID)
            guard !Task.isCancelled else { return }
            let priorMark = index.flatMap { i in replay.flatMap { $0.marks.indices.contains(i) ? $0.marks[i].id : nil } }
            replay = result
            if changedDay {
                index = result.marks.isEmpty ? nil : 0
                cursor = result.marks.first?.date ?? result.interval.start
            } else {
                index = priorMark.flatMap { id in result.marks.firstIndex { $0.id == id } } ?? result.index(at: cursor)
            }
        }
        .task(id: playing) {
            guard playing else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(reduceMotion || motionDisabled ? 950 : 550)) }
                catch { return }
                guard playing, let replay, let next = nextIndex(in: replay) else { playing = false; return }
                select(next, in: replay)
            }
        }
        .onDisappear { playing = false }
        .onChange(of: phase) { _, phase in if phase != .active { playing = false } }
        .lensSheet(item: $opened) { mark in
            SessionTimelineView(sessionID: mark.session, title: store.sessionTitle(mark.session), fullSession: projectID == nil, recordID: mark.recordID)
        }
    }

    private func nextIndex(in replay: DayReplay) -> Int? {
        let next = (index ?? -1) + 1
        return replay.marks.indices.contains(next) ? next : nil
    }

    private func select(_ i: Int, in replay: DayReplay) {
        guard replay.marks.indices.contains(i) else { return }
        index = i
        cursor = replay.marks[i].date
    }

    private func seek(_ date: Date, in replay: DayReplay) {
        playing = false
        cursor = min(max(date, replay.interval.start), replay.interval.end.addingTimeInterval(-0.001))
        index = replay.index(at: cursor)
    }

    private func player(_ replay: DayReplay) -> some View {
        HStack(spacing: 9) {
            Button {
                if !playing && nextIndex(in: replay) == nil { select(0, in: replay) }
                playing.toggle()
            } label: { Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 17) }
                .buttonStyle(.glassProminent).keyboardShortcut(.space, modifiers: [])
                .accessibilityLabel(playing ? tr("暂停") : tr("按事件播放")).help(tr("逐条播放，跳过没有记录的时段"))
            Button {
                playing = false; select((index ?? 0) - 1, in: replay)
            } label: { Image(systemName: "backward.end.fill") }.disabled((index ?? 0) < 1)
                .accessibilityLabel(tr("上一条")).keyboardShortcut(.leftArrow, modifiers: [])
            Button {
                if let next = nextIndex(in: replay) { playing = false; select(next, in: replay) }
            } label: { Image(systemName: "forward.end.fill") }.disabled(nextIndex(in: replay) == nil)
                .accessibilityLabel(tr("下一条")).keyboardShortcut(.rightArrow, modifiers: [])
            Text(cursor.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)))
                .font(.mono(13, weight: .semibold)).monospacedDigit().frame(minWidth: 63)
            Slider(value: Binding(get: { max(0, cursor.timeIntervalSince(replay.interval.start)) }, set: {
                seek(replay.interval.start.addingTimeInterval($0), in: replay)
            }), in: 0...max(1, replay.interval.duration - 0.001))
                .accessibilityLabel(tr("当天回放位置"))
                .accessibilityValue(cursor.formatted(.dateTime.hour().minute().second()))
        }.controlSize(.small)
    }

    private func tracks(_ replay: DayReplay) -> some View {
        let domain = hourScale ? Calendar.current.dateInterval(of: .hour, for: cursor) ?? replay.interval : replay.interval
        return GlassCard(padding: 12, spacing: 8) {
            HStack {
                Text(tr("项目")).font(.mono(11, weight: .semibold)).frame(width: labelWidth, alignment: .leading)
                HStack {
                    ForEach(0..<5) { i in
                        if i > 0 { Spacer() }
                        let t = domain.start.addingTimeInterval(Double(i) * domain.duration / 4)
                        let parts = Calendar.current.dateComponents([.hour, .minute], from: t)
                        Text(t == replay.interval.end ? "24:00" : String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0))
                    }
                }.font(.mono(9)).foregroundStyle(.secondary)
            }
            Divider()
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(replay.lanes) { lane in
                        HStack(spacing: 8) {
                            Text(lane.label).font(.mono(11, weight: .medium)).lineLimit(1)
                                .truncationMode(.middle).frame(width: labelWidth, alignment: .leading).help(lane.label)
                            ReplayTrack(lane: lane, interval: domain, cursor: cursor) { date, picked in
                                if let picked, let i = replay.marks.firstIndex(where: { $0.id == picked.id }) {
                                    playing = false; select(i, in: replay)
                                } else { seek(date, in: replay) }
                            }
                        }
                    }
                }
            }.frame(maxHeight: .infinity)
            HStack(spacing: 13) {
                legend("circle.fill", tr("请求"), Palette.accent)
                legend("minus", tr("工具起止"), Palette.series(2))
                legend("diamond.fill", tr("压缩"), Palette.warning)
                legend("circle", tr("模型切换"), Palette.series(6))
                Spacer()
                GlassSegments(tr("轨道刻度"), selection: $hourScale, values: [false, true]) { $0 ? tr("当前小时") : tr("全天") }
                    .controlSize(.small).fixedSize()
            }
        }
    }

    private func legend(_ symbol: String, _ text: String, _ color: Color) -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(color) }
            .font(.mono(10)).foregroundStyle(.secondary)
    }

    private func eventPanel(_ replay: DayReplay) -> some View {
        let active = replay.activeTools(at: cursor)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Label(tr("此刻工具活动"), systemImage: "clock").font(.mono(10, weight: .medium))
                if active.isEmpty {
                    Text(tr("暂无已记录的活动区间")).font(.mono(10)).foregroundStyle(.secondary)
                } else {
                    ScrollView(.horizontal) {
                        HStack(spacing: 5) {
                            ForEach(active) { mark in
                                Button(mark.project.isEmpty ? mark.detail : mark.project + " · " + mark.detail) {
                                    playing = false; opened = mark
                                }
                                .buttonStyle(LensActionStyle()).controlSize(.mini).help(store.sessionTitle(mark.session))
                            }
                        }
                    }
                }
            }.frame(height: 22)
            Divider()
            detail(replay)
        }
    }

    private func detail(_ replay: DayReplay) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let index, replay.marks.indices.contains(index) {
                let mark = replay.marks[index]
                HStack(spacing: 8) {
                    Text(localizedLabel(mark.kind.rawValue)).font(.mono(11, weight: .semibold)).foregroundStyle(Palette.accent)
                    Text(mark.detail).font(.mono(12, weight: .medium)).lineLimit(1)
                    Spacer()
                    Button(tr("查看会话")) { playing = false; opened = mark }
                        .controlSize(.small)
                }
                HStack(spacing: 8) {
                    let start = mark.date.formatted(.dateTime.hour().minute().second())
                    Text(start + (mark.end.map { "–" + $0.formatted(.dateTime.hour().minute().second()) } ?? ""))
                    Text(mark.project.isEmpty ? tr("未归属项目") : mark.project).lineLimit(1)
                    Text(store.sessionTitle(mark.session)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    RollingNumber("\(index + 1) / \(replay.marks.count)", value: Double(index)).monospacedDigit()
                }.font(.mono(10)).foregroundStyle(.secondary)
            } else {
                Text(tr("此刻之前尚无记录")).font(.mono(12)).foregroundStyle(.secondary)
            }
        }.frame(minHeight: 43, alignment: .leading)
    }
}

private struct ReplayTrack: View {
    let lane: ReplayLane
    let interval: DateInterval
    let cursor: Date
    let select: (Date, ReplayMark?) -> Void

    private func fraction(_ date: Date) -> CGFloat {
        max(0, min(1, date.timeIntervalSince(interval.start) / interval.duration))
    }

    var body: some View {
        GeometryReader { geo in
            Canvas { ctx, size in
                let width = size.width
                ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4),
                         with: .color(Color.primary.opacity(0.035)))
                for i in 1..<4 {
                    ctx.fill(Path(CGRect(x: width * Double(i) / 4, y: 0, width: 1, height: size.height)),
                             with: .color(Color.primary.opacity(0.07)))
                }
                for mark in lane.marks where visible(mark) {
                    let x = fraction(mark.date) * width
                    switch mark.kind {
                    case .activity:
                        guard let end = mark.end else { continue }
                        let rect = CGRect(x: x, y: 17, width: max(1, fraction(end) * width - x), height: 4)
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(Palette.series(2)))
                    case .request:
                        ctx.fill(Path(ellipseIn: CGRect(x: x - 1.8, y: 10, width: 3.6, height: 3.6)),
                                 with: .color(Palette.accent.opacity(0.85)))
                    case .switchModel:
                        ctx.stroke(Path(ellipseIn: CGRect(x: x - 2.4, y: 2, width: 4.8, height: 4.8)),
                                   with: .color(Palette.series(6)), lineWidth: 1.5)
                    case .compaction:
                        var path = Path()
                        path.move(to: CGPoint(x: x, y: 1)); path.addLine(to: CGPoint(x: x + 3, y: 4))
                        path.addLine(to: CGPoint(x: x, y: 7)); path.addLine(to: CGPoint(x: x - 3, y: 4))
                        path.closeSubpath()
                        ctx.fill(path, with: .color(Palette.warning))
                    }
                }
            }
            .overlay(alignment: .leading) {
                Rectangle().fill(.primary.opacity(0.65)).frame(width: 1)
                    .offset(x: min(geo.size.width - 1, fraction(cursor) * geo.size.width)).allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onTapGesture { p in
                guard geo.size.width > 0 else { return }
                let date = interval.start.addingTimeInterval(interval.duration * min(1, max(0, p.x / geo.size.width)))
                // Use both axes so a short operation and response at the same minute can each be selected.
                let picked = lane.marks.filter(visible).min { distance($0, to: p, width: geo.size.width) < distance($1, to: p, width: geo.size.width) }
                select(date, picked.flatMap { distance($0, to: p, width: geo.size.width) <= 8 ? $0 : nil })
            }
        }.frame(height: 24)
        .accessibilityElement(children: .ignore).accessibilityLabel(lane.label + "，" + String(lane.marks.count) + tr(" 条事件"))
    }

    private func visible(_ mark: ReplayMark) -> Bool {
        if let end = mark.end { return end > interval.start && mark.date < interval.end }
        return mark.date >= interval.start && mark.date < interval.end
    }

    private func distance(_ mark: ReplayMark, to point: CGPoint, width: CGFloat) -> CGFloat {
        let x = fraction(mark.date) * width
        let xEnd = mark.end.map { fraction($0) * width } ?? x
        let dx = max(0, x - point.x, point.x - xEnd)
        let y: CGFloat = switch mark.kind {
        case .request: 12; case .activity: 19; case .compaction, .switchModel: 4
        }
        return hypot(dx, point.y - y)
    }
}
