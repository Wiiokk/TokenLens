import SwiftUI

private extension HUDPosition {
    var alignment: Alignment {
        switch self {
        case .top, .notch: .top
        case .bottom: .bottom
        case .left: .leading
        case .right: .trailing
        }
    }
}

extension HUDItem {
    var statusColor: Color {
        if !waiting.isEmpty { return .orange }
        if let reply = replies.first { return reply.outcome == .completed ? .blue : .red }
        return working > 0 ? .mint : .secondary
    }
}

struct HUDMark: View {
    let provider: HomeProvider
    let size: CGFloat
    var body: some View {
        Group {
            if let image = ProviderMarks.image(for: provider) {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "sparkles").resizable().scaledToFit()
            }
        }.frame(width: size, height: size).clipShape(Circle())
    }
}

struct HUDMeter: View {
    let row: HUDItem
    let options: HUDOptions
    let vertical: Bool
    let folded: Bool
    private var meter: HUDOptions.Meter { folded ? .logos : options.meter }
    private var size: CGFloat { CGFloat(options.size) }
    private var values: [Double] { Array(row.readings.compactMap(\.remaining).prefix(3)) }

    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 4))
        let item = options.slot(vertical: vertical, folded: folded)
        layout {
            indicator
            if meter == .bars {
                VStack(spacing: 1.5) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, percent in
                        Capsule().fill(.secondary.opacity(0.18))
                            .frame(width: 18, height: 2)
                            .overlay(alignment: .leading) {
                                Capsule().fill(color(percent)).frame(width: 18 * options.percent(percent) / 100)
                            }
                    }
                }
            }
            if options.writesNumbers && !folded {
                Text(row.compactValue(used: options.used)).font(.mono(10.5, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.70)
            }
        }.frame(width: item.width, height: item.height)
    }

    private func color(_ value: Double) -> Color {
        value <= 10 ? .red : value <= 25 ? .orange : .accentColor
    }
    @ViewBuilder private var rings: some View {
        let count = values.count
        ForEach(Array(values.enumerated()), id: \.offset) { index, percent in
            let segmented = meter == .segments
            let arc = segmented ? 1.0 / Double(count) : 1.0
            let gap = segmented && count > 1 ? 0.035 : 0.0
            let start = segmented ? Double(index) * arc + gap / 2 : 0
            let end = start + (arc - gap)
            ZStack {
                Circle().trim(from: start, to: end).stroke(.secondary.opacity(0.22), lineWidth: 1.5)
                Circle().trim(from: start, to: start + options.percent(percent) / 100 * (arc - gap))
                    .stroke(color(percent), style: .init(lineWidth: 1.5, lineCap: .round))
            }.padding(segmented ? 0 : CGFloat(index) * 2.1).rotationEffect(.degrees(-90))
        }
    }
    private var indicator: some View {
        let inset: CGFloat = meter == .rings ? CGFloat(values.count) * 4.2 : meter == .segments ? 5 : 2
        return ZStack {
            if meter == .rings || meter == .segments { rings }
            HUDMark(provider: row.provider, size: max(8, size - inset))
        }
        .frame(width: size, height: size)
        .overlay(alignment: .bottomTrailing) {
            if !row.active.isEmpty || !row.replies.isEmpty {
                Circle().fill(row.statusColor).frame(width: 7, height: 7)
                    .overlay { Circle().stroke(.background, lineWidth: 1) }
            }
        }
    }
}

struct EdgeHUD: View {
    let controller: EdgeHUDController
    let store: UsageStore
    var detachedDetail = false
    @Environment(\.motionDisabled) private var disabled
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var motion: Bool { controller.options.motion && !disabled && !reduce && !controller.lowPower }
    private var vertical: Bool { controller.edge.vertical }

    var body: some View {
        ZStack {
            if !controller.asleep {
                if !detachedDetail && controller.islandHeight > 0 {
                    HUDOutline(attached: true).fill(.black)
                        .contentShape(Rectangle())
                        .onTapGesture { if controller.hover == nil { controller.showFromMenu() } }
                        .accessibilityLabel(tr("展开用量"))
                        .accessibilityHidden(controller.hover != nil)
                } else if !detachedDetail || controller.hover != nil || controller.preparation != nil {
                    content
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { controller.trackedPointer($0, detail: detachedDetail, location: NSEvent.mouseLocation) }
    }
    private var content: some View {
        TimelineView(.periodic(from: .init(timeIntervalSince1970: 0), by: 60)) { tick in
            let now = max(Date.now, tick.date)
            let signals = store.activeAgents
            let rows = controller.options.providers.map {
                HUDItem($0, store: store, signals: signals, now: now, options: controller.options)
            }
            let edge = controller.edge
            Group {
                if detachedDetail {
                    detail(rows)
                        .padding(edge.gapEdge, controller.islandHeight > 0 ? 0 : HUDPosition.paneGap)
                } else {
                    rail(rows, now: now)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge.alignment)
        }
        .preferredColorScheme(store.settings.theme.scheme)
    }

    @ViewBuilder private func rail(_ rows: [HUDItem], now: Date) -> some View {
        let options = controller.options
        let folded = controller.folded
        let frame = options.railSize(vertical: vertical, folded: folded)
        let gap = CGFloat(options.spacing)
        let layout = vertical ? AnyLayout(VStackLayout(spacing: gap)) : AnyLayout(HStackLayout(spacing: gap))
        if folded && (options.rest == .bar || options.rest == .hidden) {
            Capsule().fill(options.rest == .bar ? Color.secondary : Color.clear)
                .frame(width: frame.width, height: frame.height).contentShape(Rectangle())
        } else {
            layout {
                ForEach(rows) { row in
                    let description = [row.provider.label, row.summary, row.description(used: options.used)].joined(separator: " · ")
                    Button { controller.choose(row.provider) } label: {
                        HUDMeter(row: row, options: options, vertical: vertical, folded: folded)
                            .background(Color.primary.opacity(controller.railSelection == row.provider ? 0.11 : 0), in: Capsule())
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(description)
                    .help(description)
                }
                if options.clock && !folded {
                    Text(now, style: .time).font(.mono(10, weight: .medium)).foregroundStyle(.secondary)
                        .frame(width: vertical ? frame.width - 4 : 59).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .frame(width: frame.width, height: frame.height)
            .background { HUDSourceMaterial(controller: controller, outline: HUDOutline(attached: false, pill: true), style: options.chrome.surface) }
        }
    }

    @ViewBuilder private func detail(_ rows: [HUDItem]) -> some View {
        if let current = rows.first(where: { $0.provider == (controller.hover ?? controller.preparation?.provider) }) {
            HUDPane(controller: controller, store: store, rows: rows, current: current, motion: motion)
        }
    }
}

struct HUDNotchBackdrop: View {
    let controller: EdgeHUDController
    var body: some View {
        HUDSourceMaterial(controller: controller, outline: HUDOutline(attached: true),
                          style: controller.options.chrome.surface)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct HUDPane: View {
    let controller: EdgeHUDController
    let store: UsageStore
    let rows: [HUDItem]
    let current: HUDItem
    let motion: Bool
    @ViewState private var refreshing = false
    private var sections: [HUDSection] { HUDSection.sections(options: options) }
    private var page: HUDSection {
        if controller.preparation != nil { return options.firstSection }
        return sections.contains(controller.section) ? controller.section : .glance
    }
    @Namespace private var selectionMotion
    @ViewState private var snapshot: HUDRecentSession.Summary?
    private var summary: HUDRecentSession.Summary { snapshot ?? controller.cachedSummary ?? .init() }
    private var options: HUDOptions { controller.options }

    private var loaded: Bool { snapshot != nil || controller.cachedSummary != nil }
    private var attached: Bool { controller.islandHeight > 0 }
    private func ready(_ part: EdgeHUDController.Preparation.Part) -> Bool {
        controller.preparedPart.rawValue >= part.rawValue
    }
    private var cameraRest: CGRect { controller.preparation?.rest ?? controller.islandRest }
    private var cameraBar: Bool {
        attached && controller.islandHeight >= 28 && cameraRest.minX >= 82
    }

    var body: some View {
        VStack(spacing: 8) {
            if cameraBar { cameraHeader } else { header }
            if attached && ready(.tools) {
                HStack(spacing: 4) {
                    ForEach(rows) { row in
                        Button { controller.choose(row.provider) } label: {
                            HUDMeter(row: row, options: options, vertical: false, folded: false)
                                .frame(maxWidth: .infinity)
                                .frame(height: max(30, CGFloat(options.size) + 8))
                                .background {
                                    if row.provider == current.provider {
                                        Capsule().fill(Color.accentColor.opacity(0.14))
                                            .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.21), lineWidth: 0.75))
                                            .matchedGeometryEffect(id: "hud-selection", in: selectionMotion)
                                    }
                                }
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(row.provider.label + " · " + row.description(used: options.used))
                        .accessibilityLabel(row.provider.label)
                        .accessibilityAddTraits(row.provider == current.provider ? .isSelected : [])
                    }
                }
                .padding(3)
                .background(.primary.opacity(0.05), in: Capsule())
                .animation(motion ? .smooth(duration: 0.2) : nil, value: current.provider)
            }
            if ready(.tools) {
                HUDSectionBar(sections: sections, selected: page, item: current, motion: motion,
                              choose: controller.selectSection)
            }
            let value = summary
            let stats = value.stats[current.provider]
            GeometryReader { area in
                if !ready(.live) {
                    Color.clear
                } else if page != .glance {
                    let reading = page != .pace && options.chrome.history && store.readMonitor.isShowingProgress
                    Group {
                        if page == .sessions {
                            HUDSessionShelf(item: current, options: options, store: store,
                                            recent: value.recent[current.provider, default: []], loaded: loaded,
                                            controller: controller)
                        } else if page == .tasks {
                            HUDTaskShelf(item: current, options: options, store: store, controller: controller)
                        } else if page == .activity {
                            HUDActivityShelf(provider: current.provider, store: store, options: options,
                                             controller: controller)
                        } else if let metric = page.metric {
                            ScrollView {
                                VStack(spacing: 8) {
                                    if metric == .pace {
                                        HUDLiveStrip(provider: current.provider, store: store, stats: stats, loaded: loaded,
                                                     compact: options.compact, hideNames: options.hideNames, motion: motion,
                                                     asOf: value.asOf, showsProgress: options.chrome.history, conserving: controller.lowPower,
                                                     cadence: options.interaction.cadence)
                                    }
                                    HUDMetricCard(row: current, store: store, options: options, stats: stats,
                                                  asOf: value.asOf, loaded: loaded, motion: motion, tab: metric)
                                }
                            }
                            .scrollIndicators(.never)
                            .scrollBounceBehavior(.basedOnSize)
                        }
                    }
                    .padding(.bottom, reading ? 74 : 0)
                    .frame(width: area.size.width, height: area.size.height, alignment: .top)
                    .id(page.rawValue + "/" + current.provider.rawValue)
                    .overlay(alignment: .bottom) {
                        if reading {
                            HUDReadProgressCard(store: store, hideNames: options.hideNames, compact: true)
                                .frame(height: 68)
                        }
                    }
                } else {
                    let short = options.compact || (options.chrome.showSessions && area.size.height < 307)
                    let required: CGFloat = 96 + (options.chrome.showUsage ? (short ? 94.0 : 136) : 0) + (options.chrome.showSessions ? 66 : 0)
                    ScrollView {
                        VStack(spacing: 8) {
                            if options.chrome.showUsage {
                                HUDLiveStrip(provider: current.provider, store: store, stats: stats, loaded: loaded,
                                             compact: short, hideNames: options.hideNames, motion: motion,
                                             asOf: value.asOf, showsProgress: options.chrome.history, conserving: controller.lowPower,
                                             cadence: options.interaction.cadence)
                                    .id(current.provider)
                            }
                            if ready(.metrics) {
                                Group {
                                    if !options.chrome.showUsage && options.chrome.history && store.readMonitor.isShowingProgress {
                                        HUDReadProgressCard(store: store, hideNames: options.hideNames, compact: true)
                                    } else {
                                        HUDMetricCard(row: current, store: store, options: options, stats: stats,
                                                      asOf: value.asOf, loaded: loaded, motion: motion, glance: true)
                                    }
                                }.frame(height: 92)
                            }
                            if options.chrome.showSessions && ready(.sessions) {
                                Divider().opacity(0.62)
                                HUDGlanceSessions(item: current, options: options, store: store,
                                    recent: value.recent[current.provider, default: []], loaded: loaded && store.hasLoaded,
                                    conserving: controller.lowPower) { destination in
                                        controller.activate(current.provider, destination: destination)
                                    }
                                    .id(current.provider)
                                    .frame(maxHeight: .infinity)
                            }
                        }
                        .frame(width: area.size.width, height: max(area.size.height, required), alignment: .top)
                    }
                    .scrollIndicators(.never)
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            // Replace the data as a unit before animating its arrival. A
            // crossfade can briefly superimpose two unrelated sets of totals.
            .keyframeAnimator(initialValue: 0.0, trigger: motion ? page : nil) { surface, amount in
                surface.opacity(1 - 0.28 * amount).offset(y: 3 * amount)
            } keyframes: { _ in
                KeyframeTrack(\Double.self) {
                    MoveKeyframe(1.0)
                    CubicKeyframe(0.0, duration: 0.16, startVelocity: -9, endVelocity: 0)
                }
            }
            Divider().opacity(0.65)
            footer.frame(height: 22)
        }
        .padding(.horizontal, attached ? 22 : 13).padding(.bottom, 11)
        .padding(.top, cameraBar ? 0 : controller.islandHeight + 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            if !attached {
                HUDSourceMaterial(controller: controller, outline: HUDOutline(attached: false), style: options.chrome.surface)
            }
        }
        .background {
            if controller.hover != nil {
                BoostVisibility(monitor: store.boost, surface: .hud)
                    .onChange(of: store.boost.hudVisible, initial: true) { store.promoteHUDRefresh() }
            }
        }
        .allowsHitTesting(controller.revealed)
        .accessibilityHidden(!controller.revealed)
        .task(id: [store.analysisGeneration, options.slots, Int(Date.now.timeIntervalSince1970 / 60),
                    controller.revealed ? 1 : 0]) {
            guard controller.revealed else { return }
            if snapshot != nil {
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            }
            guard !Task.isCancelled, controller.revealed else { return }
            if let result = await controller.sessionSummary(), !Task.isCancelled {
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { snapshot = result }
            }
        }
    }

    private var brand: some View {
        HStack(spacing: 7) {
            AppIconView().frame(width: 19, height: 19)
            if !cameraBar || cameraRest.minX >= 138 {
                Text("Token Lens").font(.mono(13, weight: .semibold))
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 7) {
            Button { controller.togglePin() } label: {
                Image(systemName: controller.pinned ? "pin.fill" : "pin")
                    .foregroundStyle(controller.pinned ? Color.accentColor : .secondary)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }.help(controller.pinned ? tr("取消固定") : tr("固定"))
            Button { controller.closePane() } label: {
                Image(systemName: "xmark").frame(width: 22, height: 22).contentShape(Rectangle())
            }.help(tr("收起"))
        }.buttonStyle(.plain)
    }

    /// Keep the centre empty for the hardware. The extra row this frees up
    /// keeps the glance above the bottom of a small display.
    private var cameraHeader: some View {
        GeometryReader { geometry in
            let inset = min(cameraRest.minX - 22, geometry.size.width - cameraRest.maxX + 22)
            HStack(spacing: 0) {
                brand.frame(width: max(0, inset), alignment: .leading)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    if inset >= 111 {
                        Text(Date.now, format: .dateTime.month(.twoDigits).day(.twoDigits))
                            .font(.mono(10.5)).foregroundStyle(.secondary).minimumScaleFactor(0.78)
                    }
                    actions.fixedSize()
                }.frame(width: max(0, inset), alignment: .trailing)
            }.lineLimit(1).frame(height: geometry.size.height)
        }.frame(height: controller.islandHeight)
    }

    private var header: some View {
        HStack(spacing: 8) {
            brand
            Text(Date.now, format: .dateTime.month(.abbreviated).day().weekday()).font(.mono(10.5)).foregroundStyle(.secondary)
            Spacer()
            actions
        }.lineLimit(1).padding(.horizontal, 3)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button { controller.showWorkspace(.appearance) } label: { Image(systemName: "gearshape") }.help(tr("浮条"))
            Button { controller.activate(current.provider) } label: {
                Label(Page.overview.title, systemImage: Page.overview.symbol)
            }
            Button { controller.showWorkspace(.inbox) } label: {
                Label(AgentSection.inbox.title, systemImage: "checklist")
            }
            Spacer()
            if let date = store.lastUpdated {
                Text(date, style: .time).monospacedDigit().foregroundStyle(.secondary)
            }
            Button {
                guard !refreshing else { return }
                refreshing = true
                Task {
                    await store.reload()
                    refreshing = false
                }
            } label: {
                Group {
                    if refreshing { ProgressView().controlSize(.mini) }
                    else { Image(systemName: "arrow.clockwise") }
                }.frame(width: 22, height: 22)
            }.disabled(refreshing).help(tr("刷新本机记录"))
            Spacer()
            Button { controller.showWorkspace(.sessions) } label: {
                Label(Page.sessions.title, systemImage: Page.sessions.symbol)
            }
        }.buttonStyle(.plain).font(.callout).padding(.horizontal, 4)
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.78)
    }

}

struct HUDSessionStyle: ButtonStyle {
    @ViewState private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Palette.accent.opacity(configuration.isPressed ? 0.18 : over ? 0.09 : 0),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .onHover { over = $0 }
    }
}
