import SwiftUI
import UniformTypeIdentifiers

struct ProjectAtlasView: View {
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @ViewState private var month = Calendar.current.dateInterval(of: .month, for: .now)!.start
    @ViewState private var day = Calendar.current.component(.day, from: Date.now)
    private struct Scope: Equatable { let month: Date; let generation: Int; let vendor: Vendor? }
    @ViewState private var loadedScope: Scope?
    @ViewState private var data: MonthlyAtlas?
    @ViewState private var pinned = ""
    @ViewState private var link: AtlasLink?
    @ViewState private var playing = false
    @ViewState private var replay: DayCell?
    @ViewState private var project: LocalProject?
    @ViewState private var exportNames = false
    @ViewState private var exportNotes = false
    @ViewState private var exportError: String?
    init(initialDate: Date = .now) {
        let cal = Calendar.current
        let date = min(initialDate, Date.now)
        _month = ViewState(initialValue: cal.dateInterval(of: .month, for: date)!.start)
        _day = ViewState(initialValue: cal.component(.day, from: date))
    }
    private let cal = Calendar.current
    private var domain: DateInterval { cal.dateInterval(of: .month, for: month)! }
    private var maxDay: Int { cal.component(.day, from: min(Date.now, domain.end.addingTimeInterval(-1))) }
    private var date: Date { cal.date(byAdding: .day, value: min(max(day, 1), maxDay) - 1, to: domain.start)! }
    private var scope: String { store.scope.label }

    var body: some View {
        let query = Scope(month: month, generation: store.analysisGeneration, vendor: store.vendorFilter)
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(tr("月度项目星图"), systemImage: "sparkle.magnifyingglass").font(.title3.bold())
                Text(scope).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { changeMonth(-1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel(tr("上个月"))
                Text(month.formatted(.dateTime.year().month(.wide))).font(.headline).monospacedDigit()
                Button { changeMonth(1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel(tr("下个月")).disabled(domain.end > Date.now)
                Button(tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let data, query == loadedScope {
                atlas(data)
            } else { LensLoadingStatus(tr("月度项目星图")).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }.padding(16).frame(width: 775, height: 510)
        .task(id: query) {
            let loadStarted = LensWorkClock()
            defer { LensLoadClock.finish(tr("月度项目星图"), since: loadStarted) }
            let facts = await store.projectDays(domain)
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated) { MonthlyAtlas(facts) }
            let monthData = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            data = monthData; loadedScope = query
        }
        .task(id: playing) {
            guard playing else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
                guard day < maxDay else { playing = false; return }
                day += 1
            }
        }
        .onDisappear { playing = false }
        .onChange(of: phase) { _, new in if new != .active { playing = false } }
        .lensSheet(item: $replay) { DayReplayView(day: $0.date) }
        .lensSheet(item: $project) { ProjectStoryView(projectID: $0.id) }
        .alert(tr("无法保存星图"), isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button(tr("好")) { exportError = nil }
        } message: { Text(exportError ?? "") }
    }

    @ViewBuilder private func atlas(_ data: MonthlyAtlas) -> some View {
        let stars = data.stars(through: date)
        let full = data.full
        let colors = AtlasMap.colors(data.modelIDs)
        let monthlyNames = data.names
        let focus = stars.first { $0.id == pinned }
        let neighbors = focus.map { star in
            stars.filter { $0.id != star.id }.compactMap { AtlasLink.between(star, $0) }.sorted {
                $0.days.count != $1.days.count ? $0.days.count > $1.days.count : $0.id.lexicographicallyPrecedes($1.id)
            }
        } ?? []
        let monthNeighbors = full.first(where: { $0.id == pinned }).map { center in
            full.compactMap { AtlasLink.between(center, $0) }.sorted {
                $0.days.count != $1.days.count ? $0.days.count > $1.days.count : $0.id.lexicographicallyPrecedes($1.id)
            }
        } ?? []
        let keys = orderedKeys(data.ranking, neighbors: monthNeighbors)
        let visible = keys.compactMap { id in stars.first { $0.id == id } }
        let shownLink = link.flatMap { old in
            guard let a = stars.first(where: { $0.id == old.a }), let b = stars.first(where: { $0.id == old.b }) else { return nil as AtlasLink? }
            return AtlasLink.between(a, b)
        }
        let marks = store.projectJournal.milestones.filter { domain.start <= $0.date && $0.date < cal.dateInterval(of: .day, for: date)!.end
            && keys.contains(store.projectCatalog.rootID($0.projectID)) }
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                AtlasMap(stars: visible, slots: keys, highlighted: pinned, selected: shownLink, showNames: true, maxTokens: full.first?.tokens, modelColors: colors, onStar: pick, onLink: pickLink)
                if stars.isEmpty { Text(tr("截至当天暂无项目用量")).foregroundStyle(.white.opacity(0.85)) }
            }
            VStack(alignment: .leading, spacing: 8) {
                Picker(tr("定位项目"), selection: Binding(get: { pinned }, set: { pick($0) })) {
                    Text(tr("全部项目")).tag("")
                    ForEach(full) { star in Text(star.name).tag(star.id) }
                }.labelsHidden().accessibilityLabel(tr("定位项目"))
                    .interactionMotion(value: pinned)
                if let shownLink {
                    Text(tr("共同活跃日期")).font(.headline)
                    Text((monthlyNames[shownLink.a] ?? "") + " × " + (monthlyNames[shownLink.b] ?? ""))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    dateList(shownLink.days)
                } else if let focus {
                    Text(focus.name).font(.headline).lineLimit(2)
                    RollingNumber(Fmt.tokens(focus.tokens) + " Token · " + String(focus.days.count) + tr(" 天"), value: Double(focus.tokens))
                        .font(.caption.monospacedDigit())
                    Text(Pricing.displayName(focus.model)).font(.caption).foregroundStyle(.secondary)
                    Button(tr("查看项目里程碑")) { playing = false; project = store.projectCatalog.projects[focus.id] }.controlSize(.small)
                    if !neighbors.isEmpty {
                        Menu(tr("共同活跃的项目")) {
                            ForEach(neighbors) { edge in
                                let other = edge.a == pinned ? edge.b : edge.a
                                Button((monthlyNames[other] ?? "") + " · " + String(edge.days.count) + tr(" 天")) { pickLink(edge) }
                            }
                        }.controlSize(.small)
                    }
                    dateList(focus.days.sorted())
                } else {
                    Text(tr("项目")).font(.headline)
                    Text(tr("面积 · Token　颜色 · 主要模型　连线 · 同日活跃")).font(.caption).foregroundStyle(.secondary)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(stars) { star in
                                Button { pick(star.id) } label: {
                                    HStack {
                                        Circle().fill(colors[star.model] ?? .cyan).frame(width: 7, height: 7)
                                        Text(star.name).lineLimit(1)
                                        Spacer()
                                        RollingNumber(Fmt.tokens(star.tokens), value: Double(star.tokens)).font(.caption.monospacedDigit())
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }.frame(width: 178, alignment: .leading)
        }.frame(maxHeight: .infinity)
        AtlasLegend(stars: visible, colors: colors)
        HStack {
            Button {
                if !playing && day >= maxDay { day = 1 }
                playing.toggle()
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .contentTransition(.opacity)
                    .interactionMotion(value: playing)
            }
                .keyboardShortcut(.space, modifiers: []).accessibilityLabel(playing ? tr("暂停") : tr("逐日播放")).disabled(maxDay <= 1 || full.isEmpty)
            Text(tr("截至 ") + date.formatted(.dateTime.month().day())).font(.callout.monospacedDigit()).frame(minWidth: 86)
            Slider(value: Binding(get: { Double(day) }, set: { day = Int($0); playing = false }),
                   in: 1...Double(max(2, maxDay)), step: 1)
                .accessibilityLabel(tr("累计到本月第几天"))
                .accessibilityValue(date.formatted(.dateTime.month().day()))
                .disabled(maxDay < 2)
            RollingNumber(tr("\(visible.count) / \(stars.count) 个项目"), value: Double(stars.count)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        HStack {
            Toggle(tr("导出项目名"), isOn: $exportNames)
            Toggle(tr("导出手动标记"), isOn: $exportNotes)
            Spacer()
            Button(tr("保存 PNG…")) {
                playing = false
                let poster = AtlasPoster(stars: visible, slots: keys, date: date, scope: scope, showNames: exportNames,
                                         notes: exportNotes ? marks.sorted { $0.date < $1.date }.map(\.title) : [], maxTokens: full.first?.tokens, modelColors: colors)
                save(poster)
            }.disabled(visible.isEmpty)
        }.font(.caption).toggleStyle(.checkbox)
    }

    private func orderedKeys(_ ranking: [String], neighbors: [AtlasLink]) -> [String] {
        guard !pinned.isEmpty, ranking.contains(pinned) else { return Array(ranking.prefix(12)) }
        var ordered = [pinned]
        if let link {
            for id in link.id where id != pinned && ranking.contains(id) { ordered.append(id) }
        }
        for edge in neighbors {
            let neighbor = edge.a == pinned ? edge.b : edge.a
            if !ordered.contains(neighbor) { ordered.append(neighbor) }
            if ordered.count == 12 { return ordered }
        }
        for id in ranking where !ordered.contains(id) {
            ordered.append(id)
            if ordered.count == 12 { break }
        }
        return ordered
    }

    private func changeMonth(_ delta: Int) {
        guard let next = cal.date(byAdding: .month, value: delta, to: month), next <= Date.now else { return }
        month = next; day = maxDay; pinned = ""; link = nil; playing = false; data = nil
    }
    private func pick(_ id: String) { pinned = id; link = nil; playing = false }
    private func pickLink(_ edge: AtlasLink) { link = edge; playing = false }
    private func dateList(_ days: [Date]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(days.reversed(), id: \.self) { d in
                    Button { playing = false; replay = DayCell(date: d) } label: {
                        Label(d.formatted(.dateTime.month().day().weekday()), systemImage: "play.rectangle")
                    }.buttonStyle(.link).accessibilityLabel(tr("回放 ") + d.formatted(date: .complete, time: .omitted))
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func save(_ poster: AtlasPoster) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = tr("TokenLens-项目星图-") + date.formatted(.iso8601.year().month().day()) + ".png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try poster.png().write(to: url, options: .atomic) } catch { exportError = error.localizedDescription }
    }
}

struct AtlasPoster: View {
    let stars: [AtlasStar]
    let slots: [String]
    let date: Date
    let scope: String
    let showNames: Bool
    let notes: [String]
    var maxTokens: Int? = nil
    var modelColors: [String: Color] = [:]

    var body: some View {
        let colors = modelColors.isEmpty ? AtlasMap.colors(stars.map(\.model)) : modelColors
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("月度项目星图")).font(.title.bold())
                Spacer()
                Text(date.formatted(.dateTime.year().month().day()) + " · " + scope).font(.body.monospacedDigit())
            }
            AtlasMap(stars: stars, slots: slots, highlighted: "", selected: nil, showNames: showNames, maxTokens: maxTokens, modelColors: colors)
                .frame(height: 390)
            AtlasLegend(stars: stars, colors: colors)
            HStack {
                Text(tr("星点面积 · 累计 Token")).font(.caption)
                Spacer()
                Text(tr("连线 · 同日活跃")).font(.caption)
            }.foregroundStyle(.secondary)
            if !notes.isEmpty {
                Divider()
                Text(notes.joined(separator: "  ·  ")).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(24).frame(width: 800).background(Color(hex: 0x101A2B)).foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
    }

    @MainActor func png() throws -> Data {
        try environment(\.locale, Locale(identifier: "zh_CN"))
            .environment(\.displayScale, 2)
            .renderedPNG(opaque: true)
    }
}
