import SwiftUI

/// The pinned strip and the allowance card share one guide. Keep the width
/// classes discrete so a window resize doesn't invalidate every reading.
struct DashboardColumns: Equatable {
    static let liveInset: CGFloat = 9
    static let allowanceInset: CGFloat = 10
    static let gap: CGFloat = 8
    static let gutter: CGFloat = 12
    static let minChartWidth: CGFloat = 404
    static let minDetailWidth: CGFloat = 266
    static func detailWidth(for width: CGFloat) -> CGFloat? {
        guard width >= minChartWidth + gutter + minDetailWidth else { return nil }
        return min(388, max(minDetailWidth, (width * 0.35).rounded()))
    }
    let statusWidth: CGFloat
    let inlineContext: Bool

    init(cardWidth: CGFloat) {
        statusWidth = cardWidth - 2 * Self.liveInset >= 880 ? 201 : 166
        inlineContext = cardWidth >= 740
    }

    func allowanceLead(pixel: CGFloat) -> CGFloat {
        Self.liveInset + statusWidth + 2 * Self.gap + pixel - Self.allowanceInset
    }
}

private struct DashboardColumnsKey: EnvironmentKey {
    static let defaultValue: DashboardColumns? = nil
}

extension EnvironmentValues {
    var dashboardColumns: DashboardColumns? {
        get { self[DashboardColumnsKey.self] }
        set { self[DashboardColumnsKey.self] = newValue }
    }
}

/// Console: live strip, headline, readout, trend, model mix, request tail, context profile.
struct OverviewPage: View {
    @Binding var page: Page
    @Binding var showWeeklyReport: Bool
    let openRecentRequest: (FeedItem) -> Void
    @ViewState private var liveStripPinned = false
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let s = store.snapshot
        // The right-hand column narrows with the window and moves under the left one when there's no room.
        GeometryReader { geo in
            let width = geo.size.width - 28
            let side = DashboardColumns.detailWidth(for: width)
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    providerPicker.padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
                    Section {
                        // The live counters own the motion during Boost. Avoid replaying native
                        // slides across every secondary metric on each ledger reconciliation.
                        dashboardRows(s, side: side)
                            .environment(\.boostCounting, store.boost.enabled)
                    } header: {
                        if store.eventCount > 0 || store.boost.enabled || store.hasScopedWait {
                            LiveStrip(goToBudget: { page = .budget }, openRecentRequest: openRecentRequest)
                                .padding(.top, 6).padding(.bottom, 10).padding(.horizontal, 14)
                                .background { if liveStripPinned { Rectangle().fill(.regularMaterial) } }
                        }
                    }
                }
            }
            .environment(\.dashboardColumns, DashboardColumns(cardWidth: width))
            .onScrollGeometryChange(for: Bool.self) { position in
                position.contentOffset.y + position.contentInsets.top > 30
            } action: { _, pinned in liveStripPinned = pinned }
        }
    }

    // Expose each row to the pinned lazy stack so that offscreen charts can stay unmounted.
    @ViewBuilder
    private func dashboardRows(_ s: Snapshot, side: CGFloat?) -> some View {
        Group {
            if settings.homeProvider == .antigravity {
                GlassCard(padding: DashboardColumns.allowanceInset, spacing: 7) { AntigravityAllowance() }
            } else if settings.homeProvider == .deepseek {
                DeepSeekCard()
            } else {
                HomeAllowanceCard { page = .sources }
            }
            if store.hasLoaded && store.eventCount == 0 {
                NoDataCard()
            } else {
                pair(side: side) {
                    HeroCard(snapshot: s) { insight in
                        store.flowSelection = FlowFilter(projects: [insight.project], label: insight.project)
                        page = .flow
                    }
                } right: {
                    ReadoutCard(snapshot: s)
                }

                pair(side: side) {
                    OverviewTrendCard(snapshot: s)
                } right: {
                    ModelMixCard(snapshot: s) { page = .models }
                }

                pair(side: side) {
                    RequestTailCard(feed: s.feed) { page = .requests }
                } right: {
                    ContextCard(snapshot: s)
                }

                if store.scope == .all || store.vendorFilter == .anthropic {
                    pair(side: side) {
                        CompactionCard(rows: s.compactions)
                    } right: {
                        ErrorCard(snapshot: s)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, DashboardColumns.gutter)
    }

    private var providerChoice: some View {
        @Bindable var settings = settings
        return GlassSegments(tr("首页主要显示的服务"), selection: $settings.homeProvider,
                             values: HomeProvider.allCases, image: ProviderMarks.image(for:)) { $0.label }
            .controlSize(.extraLarge)
            .fixedSize()
    }

    private var providerPicker: some View {
        ProviderBarLayout {
            providerChoice
            HStack(spacing: 6) {
                scopeChoice
                Spacer(minLength: 4)
                providerActions
            }
        }
        .padding(.horizontal, 2).padding(.bottom, 2)
    }

    @ViewBuilder private var scopeChoice: some View {
        if store.scope != settings.homeProvider.scope {
            HStack(spacing: 6) {
                Text(tr("当前筛选 · ") + store.scope.label)
                    .font(.mono(10.5)).foregroundStyle(.secondary).lineLimit(1)
                Button(tr("仅看 ") + settings.homeProvider.label) { store.selectScope(settings.homeProvider.scope) }
                    .controlSize(.small)
            }
            .fixedSize()
        }
    }

    private var providerActions: some View {
        HStack(spacing: 8) {
            BoostSwitch()
            HStack(spacing: 8) {
                Button { page = .flow } label: { Label(tr("用量流向"), systemImage: "arrow.triangle.branch") }
                Divider().frame(height: 12)
                Button { showWeeklyReport = true } label: { Label(tr("周报"), systemImage: "square.and.arrow.up") }
            }
            .buttonStyle(.plain).font(.mono(10.5, weight: .medium)).foregroundStyle(.primary)
            .padding(.horizontal, 10).frame(height: 23)
            .lensSurface(in: Capsule())
        }
        .fixedSize()
    }

    @ViewBuilder
    private func pair<L: View, R: View>(side: CGFloat?, @ViewBuilder left: () -> L,
                                        @ViewBuilder right: () -> R) -> some View {
        if let side {
            HStack(alignment: .top, spacing: DashboardColumns.gutter) {
                left().frame(minWidth: 0, maxWidth: .infinity)
                right().frame(width: side)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(spacing: DashboardColumns.gutter) {
                left()
                right()
            }
        }
    }
}

/// Move the actions onto a second line using the same controls in both layouts.
/// In particular, changing the account scope never remounts the native selector.
private struct ProviderBarLayout: Layout {
    private let gap: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let choice = subviews[0].sizeThatFits(.unspecified)
        let actions = subviews[1].sizeThatFits(.unspecified)
        let needed = choice.width + gap + actions.width
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? needed
        let height = width >= needed ? max(choice.height, actions.height) : choice.height + 5 + actions.height
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let choice = subviews[0].sizeThatFits(.unspecified)
        let actions = subviews[1].sizeThatFits(.unspecified)
        let onOneLine = bounds.width >= choice.width + gap + actions.width
        let leftY = onOneLine ? bounds.midY - choice.height / 2 : bounds.minY
        subviews[0].place(at: CGPoint(x: bounds.minX, y: leftY), proposal: .unspecified)
        let x = onOneLine ? bounds.minX + choice.width + gap : bounds.minX
        let y = onOneLine ? bounds.midY - actions.height / 2 : bounds.maxY - actions.height
        subviews[1].place(at: CGPoint(x: x, y: y),
                          proposal: ProposedViewSize(width: bounds.maxX - x, height: actions.height))
    }
}


// MARK: - Live strip

/// Both surfaces prefer newly appended usage until the main ledger catches up.
/// Only this local clock refreshes each second, independently of ledger scans.
struct LiveReading {
    let date: Date?
    let model: String?
    let ahead: Bool
    let interval: TimeInterval

    @MainActor init(last: FeedItem?, boost: BoostMonitor) {
        let pending = boost.readout.latest
        ahead = (pending?.date ?? .distantPast) > (last?.date ?? .distantPast)
        date = ahead ? pending?.date : last?.date
        model = ahead ? pending.map { Pricing.displayName($0.model) } : last?.model
        interval = boost.enabled && !boost.conserving && (date?.timeIntervalSinceNow ?? -.infinity) > -3600 ? 1 : 10
    }

    func age(at now: Date) -> String {
        date.map { LiveStrip.ago(now.timeIntervalSince($0), precise: interval == 1) } ?? tr("暂无请求")
    }
}

struct RateArrowSample: Equatable {
    let direction: Pulse.RateDirection
    let rate: Int
}

struct RateArrowCue {
    private var anchorRate: Int?
    private var lastPass = -Double.infinity
    private(set) var playing: Pulse.RateDirection?
    private(set) var sequence: UInt = 0

    /// Share a cooldown between sample changes, appearances, and pointer entries.
    mutating func present(_ sample: RateArrowSample, at now: TimeInterval) {
        guard now - lastPass >= MotionVisit.quietPeriod else { return }
        playing = sample.direction
        anchorRate = sample.rate
        lastPass = now
        sequence &+= 1
    }

    mutating func update(from old: RateArrowSample, to new: RateArrowSample, at now: TimeInterval, animated: Bool) {
        guard old != new else { return }
        guard animated else {
            playing = nil
            anchorRate = new.rate
            return
        }
        if old.direction != new.direction {
            // A rapid reversal must not inherit the previous arrow's in-flight position.
            playing = nil
            anchorRate = new.rate
            present(new, at: now)
            return
        }
        if anchorRate == nil { anchorRate = old.rate }
        let baseline = Double(anchorRate ?? old.rate)
        let delta = Double(new.rate) - baseline
        let change = switch new.direction {
        case .rising: delta
        case .falling: -delta
        case .steady: abs(delta)
        }
        let threshold = max(1, max(baseline, Double(new.rate)) * 0.05)
        if change >= threshold { present(new, at: now) }
    }
}

struct RateDirectionMark: View {
    let sample: RateArrowSample
    @ViewState private var cue = RateArrowCue()

    @Environment(\.pageVisit) private var visit
    private var direction: Pulse.RateDirection { sample.direction }
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled

    private var display: (symbol: String, color: Color, label: String) {
        switch direction {
        case .rising:  ("arrow.up", .red, tr("速率持续上升"))
        case .falling: ("arrow.down", .green, tr("速率持续下降"))
        case .steady:  ("arrow.right", .secondary, tr("速率平稳或方向未定"))
        }
    }

    // A full arrow scrolls into the same slot as the outgoing arrow, like a reel.
    static let pitch: CGFloat = 17

    static func bounce(for direction: Pulse.RateDirection) -> some Keyframes<CGFloat> {
        KeyframeTrack(\CGFloat.self) {
            MoveKeyframe(CGFloat.zero)
            CubicKeyframe(pitch + 2.5, duration: 0.24, startVelocity: 0, endVelocity: 0)
            SpringKeyframe(pitch, duration: 0.26, spring: .bouncy(duration: 0.25))
            MoveKeyframe(pitch)
        }
    }

    /// Both glyphs share one clipping rect. At either end of a pass only the centered arrow is visible.
    func glyphs(at travel: CGFloat) -> some View {
        let glyph = Image(systemName: display.symbol)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(display.color)
            .contentTransition(.identity)
        let axis: CGSize = switch direction {
        case .rising:  CGSize(width: 0, height: -1)
        case .falling: CGSize(width: 0, height: 1)
        case .steady:  CGSize(width: 1, height: 0)
        }
        return ZStack {
            glyph.offset(x: axis.width * travel, y: axis.height * travel)
            glyph.offset(x: axis.width * (travel - Self.pitch), y: axis.height * (travel - Self.pitch))
        }
        .frame(width: 14, height: 18)
        .clipped()
    }

    var body: some View {
        let animated = !disabled && !reduced && !ProcessInfo.processInfo.isLowPowerModeEnabled
        Group {
            if !animated {
                glyphs(at: 0)
            } else {
                KeyframeAnimator(initialValue: CGFloat.zero, trigger: cue.sequence) { travel in
                    glyphs(at: cue.playing == direction ? travel : 0)
                } keyframes: { _ in
                    Self.bounce(for: direction)
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .task(id: visit.sequence) {
            guard animated, visit.sequence == 0 || visit.animated else { return }
            // Install the animator at its resting position before sending the first cue.
            try? await Task.sleep(for: .milliseconds(17))
            guard !Task.isCancelled else { return }
            cue.present(sample, at: ProcessInfo.processInfo.systemUptime)
        }
        .onHover { entered in
            if entered && animated { cue.present(sample, at: ProcessInfo.processInfo.systemUptime) }
        }
        .onChange(of: sample) { old, new in
            cue.update(from: old, to: new, at: ProcessInfo.processInfo.systemUptime, animated: animated)
        }
        .accessibilityLabel(display.label)
        .help(display.label)
    }
}

struct LiveStrip: View {
    @Environment(\.pixelLength) private var pixel
    @Environment(\.dashboardColumns) private var columns
    let goToBudget: () -> Void
    let openRecentRequest: (FeedItem) -> Void
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let on = store.boost.enabled
        GlassCard(padding: DashboardColumns.liveInset, spacing: 0) {
            GeometryReader { bounds in
                HStack(spacing: 0) {
                    let statusWidth = columns?.statusWidth ?? 166
                    if !store.hasScopedWait { status(width: statusWidth) }
                    else { ConsentLiveButton(sessions: store.scopedActiveAgents, width: statusWidth) }
                    segmentDivider
                    // Keep the status lamp, menu hit regions and pinned header at a constant height.
                    ZStack(alignment: .leading) {
                        if on {
                            BoostStrip().transition(.identity)
                        } else {
                            ViewThatFits(in: .horizontal) {
                                metrics(chartWidth: 76, showToday: true)
                                metrics(chartWidth: 44, showToday: true)
                                metrics(chartWidth: 32, showToday: false)
                            }.transition(.identity)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: bounds.size.height)
            }.frame(height: 34)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background {
            // File monitoring is independent of the strip’s appearance.
            if on { BoostVisibility(monitor: store.boost) }
        }
        .overlay {
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            shape.strokeBorder(BoostStyle.amber.opacity(0.44), lineWidth: pixel)
                .opacity(on ? 1 : 0)
                .allowsHitTesting(false)
        }
        .transaction(value: on) { $0.animation = nil }
    }

    private func status(width statusWidth: CGFloat) -> some View {
        let p = store.pulse
        let reading = LiveReading(last: p.last, boost: store.boost)
        let date = reading.date
        let model = reading.model
        return TimelineView(.periodic(from: date ?? .now, by: reading.interval)) { _ in
            let now = Date.now
            let age = reading.age(at: now)
            let live = StatusDot.isLive(date, at: now)
            Button {
                if let last = p.last { openRecentRequest(last) }
            } label: {
                HStack(spacing: 3) {
                    StatusDot(active: live, boosted: store.boost.enabled)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(tr("实时用量")).font(.system(size: 12, weight: .semibold))
                            LiveStatusLabel(active: live, boosted: store.boost.enabled)
                            Image(systemName: "chevron.right").font(.system(size: 8)).foregroundStyle(.secondary)
                        }
                        ViewThatFits(in: .horizontal) {
                            if let model {
                                Text(age + " · " + model).fixedSize()
                                Text(age + " · " + Fmt.compactModelName(model)).fixedSize()
                            }
                            Text(age).fixedSize()
                        }.font(.mono(10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }.frame(width: statusWidth, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(p.last == nil)
                .accessibilityLabel(tr("实时用量，查看最近请求"))
                .accessibilityValue((live ? tr("活跃，") : tr("空闲，")) + (model.map { age + "，" + $0 } ?? tr("暂无请求")))
                .help(model.map { $0 + (reading.ahead ? tr(" · 正在同步，点击查看上一条已入账的请求") : tr(" · 点击在请求流中定位")) } ?? tr("当前来源暂无请求"))
        }
    }

    private func metrics(chartWidth: CGFloat, showToday: Bool) -> some View {
        let p = store.pulse
        return HStack(spacing: 0) {
            segment(tr("速率 · 15 分钟均值"), Fmt.tokens(p.ratePerMinute) + "/min", raw: Double(p.ratePerMinute),
                    counting: { Fmt.tokens(Int($0.rounded())) + "/min" }, trend: RateArrowSample(direction: p.rateDirection, rate: p.ratePerMinute)) {
                Sparkline(values: p.perMinute, color: Palette.accent).frame(width: chartWidth, height: 22)
                    .accessibilityHidden(true).help(tr("近 60 分钟每分钟 Token"))
            }
            segmentDivider
            segment(tr("近 1 小时"), Fmt.exact(p.requestsLastHour) + tr(" 次请求"), raw: Double(p.requestsLastHour),
                    counting: { Fmt.exact(Int($0.rounded())) + tr(" 次请求") }) { EmptyView() }
            if showToday {
                segmentDivider
                let today = store.scopedToday
                segment(tr("今日"), Fmt.tokens(today.total) + " · " + Fmt.coveredMoney(today), raw: Double(today.total),
                        counting: { Fmt.compact($0) + " · " + Fmt.coveredMoney(today) }) { EmptyView() }
            }
            segmentDivider
            Button(action: goToBudget) {
                segment(tr("本月 API 等价"), monthText(store.scopedMonth.cost), raw: store.scopedMonth.cost, counting: monthText) {
                    if store.pricingIsCurrent && settings.monthlyBudget > 0 && store.scope == .all && !store.month.amount.entirelyUnpriced {
                        let fraction = store.month.spent / settings.monthlyBudget
                        MeterBar(fraction: fraction, color: fraction >= 1 ? Palette.critical : Palette.accent)
                            .frame(width: 36)
                    }
                }
            }.buttonStyle(.plain).help(tr("查看全部来源的预算与本月 API 等价金额"))
        }
    }

    private func monthText(_ amount: Double) -> String {
        guard store.pricingIsCurrent else { return tr("正在更新") }
        let spent = Fmt.coveredMoney(store.scopedMonth, value: amount, digits: 0)
        return settings.monthlyBudget > 0 && store.scope == .all ? spent + " / " + Fmt.money(settings.monthlyBudget, digits: 0) : spent
    }

    private var segmentDivider: some View {
        Rectangle().fill(Color.primary.opacity(0.1)).frame(width: pixel, height: 25)
            .padding(.horizontal, DashboardColumns.gap)
    }

    private func segment<Extra: View>(_ label: String, _ value: String, raw: Double? = nil,
                                      counting: ((Double) -> String)? = nil, trend: RateArrowSample? = nil,
                                      @ViewBuilder extra: () -> Extra) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                HStack(spacing: 3) {
                    RollingNumber(value, value: raw, counting: counting)
                        .font(.mono(12, weight: .semibold)).monospacedDigit().lineLimit(1).fixedSize()
                    if let trend { RateDirectionMark(sample: trend) }
                }
            }
            extra()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    nonisolated static func ago(_ seconds: TimeInterval, precise: Bool = false) -> String {
        guard seconds.isFinite, seconds < Double(Int.max) else { return "—" }
        let s = Int(max(0, seconds))
        if precise && s < 3600 {
            if s < 60 { return tr("\(s) 秒前") }
            return String(format: tr("%d分%02d秒前"), s / 60, s % 60)
        }
        if s < 10 { return tr("刚刚") }
        if s < 60 { return tr("\(s / 10 * 10) 秒前") }
        if s < 3600 { return tr("\(s / 60) 分钟前") }
        if s < 86400 { return tr("\(s / 3600) 小时前") }
        return tr("\(s / 86400) 天前")
    }
}

// MARK: - Headline

/// A fast write refreshes just these two labels, not the chart or the surrounding dashboard.
private struct HeroNumbers: View {
    let snapshot: Snapshot
    @Environment(UsageStore.self) private var store

    var body: some View {
        let boosted = store.boost.enabled
        let live = BoostProjection(snapshot: snapshot, pending: store.boost.outstanding)
        let amount = live.amount
        let total = live.tokens
        GeometryReader { bounds in
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(boosted ? tr("实时 Token") : tr("Token 总量")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    ZStack(alignment: .leading) {
                        if boosted {
                            RollingNumber(Fmt.exact(total), value: Double(total), counting: { Fmt.exact(Int($0.rounded())) })
                                .font(.mono(25, weight: .semibold)).minimumScaleFactor(0.55)
                                .foregroundStyle(BoostStyle.tint)
                                .transition(BoostStyle.change)
                        } else {
                            let (number, unit) = Fmt.compactParts(Double(total))
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                RollingNumber(number, value: Double(total))
                                    .font(.mono(34, weight: .semibold)).minimumScaleFactor(0.6)
                                Text(unit).font(.system(size: 16, weight: .semibold)).foregroundStyle(.secondary)
                            }.transition(BoostStyle.regular)
                        }
                    }
                    .frame(height: 41, alignment: .leading)
                    .lineLimit(1).help(Fmt.exact(total) + " Token")
                    .interactionMotion(value: boosted)
                }
                .frame(width: bounds.size.width * 0.46, alignment: .leading)
                Divider().frame(height: 36).padding(.top, 9).opacity(0.6)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(tr("API 等价金额"))
                        if amount.unpriced > 0 { Image(systemName: "info.circle") }
                    }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                        .help(amount.unpriced > 0 ? tr("\(amount.unpriced) 条记录金额待核，已知分项已计入。") : tr("按当前 API 价格折算"))
                    RollingNumber(Fmt.coveredMoney(amount, approximate: true), value: amount.pricedRecords > 0 ? amount.value : nil,
                                  counting: { Fmt.coveredMoney(amount, value: $0, approximate: true) })
                        .font(.mono(21, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.64)
                        .frame(height: 41, alignment: .leading)
                }
                Spacer(minLength: 0)
            }
        }.frame(height: 57)
    }
}

struct HeroCard: View {
    let snapshot: Snapshot
    let openChange: (ChangeInsight) -> Void
    @Environment(UsageStore.self) private var store
    @ViewState private var chartMode: UsageChartMode = .cumulative

    var body: some View {
        let t = snapshot.totals
        let tone = store.boost.enabled ? BoostStyle.accent : (store.vendorFilter?.color ?? Palette.accent)
        GlassCard(padding: 16, spacing: 10) {
            CardHeader(title: chartMode == .cumulative ? tr("累计用量") : tr("分时用量"),
                       symbol: chartMode == .cumulative ? "chart.line.uptrend.xyaxis" : "chart.bar.fill") {
                if let previous = snapshot.previous, previous.total > 0 {
                    DeltaChip(current: Double(t.total), previous: Double(previous.total))
                }
                chartPicker
            }
            HeroNumbers(snapshot: snapshot)
            Group {
                if t.total > 0 {
                    CumulativeChart(series: CumulativeSeries(snapshot.buckets), mode: chartMode,
                                    hourly: snapshot.unit == .hour, tone: tone, scope: store.scope)
                } else {
                    Text(tr("当前筛选暂无 Token 用量")).font(.mono(11)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.frame(minHeight: 122, idealHeight: 140, maxHeight: .infinity)
            if let insight = store.projectInsight, store.range != .all {
                Divider().opacity(0.5)
                Button { openChange(insight) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: insight.delta >= 0 ? "arrow.up.right" : "arrow.down.right")
                            .foregroundStyle(tone)
                        Text(tr("变化最大")).foregroundStyle(.secondary).fixedSize()
                        Text(insight.project.isEmpty ? tr("未归属项目") : insight.project)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 2)
                        RollingNumber(insight.comparison, value: Double(insight.delta)).fontWeight(.semibold).monospacedDigit()
                        Image(systemName: "chevron.right").font(.system(size: 8))
                    }.font(.system(size: 11, weight: .medium)).contentShape(Rectangle())
                }.buttonStyle(.plain).help(tr("与上一等长区间比较，查看项目关联记录"))
            }
        }
    }

    private var chartPicker: some View {
        let hourly = snapshot.unit == .hour
        let cumulative = chartMode == .cumulative
        let next = cumulative ? (hourly ? tr("每小时新增") : tr("每日新增")) : tr("累计走势")
        // Read the live state even when a second press arrives before layout.
        return Button {
            chartMode.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: cumulative ? "chart.bar.fill" : "chart.line.uptrend.xyaxis")
                    .frame(width: 13)
                Text(next)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 9)
            .frame(height: 23)
            .background(.primary.opacity(0.065), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(cumulative ? tr("查看分时新增柱图") : tr("返回累计用量图"))
        .help(cumulative ? tr("查看各时段用量") : tr("返回累计走势与新增柱图"))
        .font(.system(size: 11, weight: .medium))
        .fixedSize()
    }
}

/// Enter the percentages Claude shows; the current windows' usage then gives the size of each limit.
struct CalibrationPopover: View {
    let status: PlanStatus
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var session = ""
    @ViewState private var week = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("按 Claude 显示的用量校准")).font(.mono(12.5, weight: .semibold))
            Text(tr("在 Claude Code 里输入 /usage，或打开 claude.ai › 设置 › 用量，把当前的百分比填进来。"))
                .font(.mono(10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text(tr("当前会话（5 小时）")).font(.mono(11))
                    field($session, enabled: status.session != nil)
                }
                GridRow {
                    Text(tr("本周（所有模型）")).font(.mono(11))
                    field($week, enabled: status.week != nil)
                }
            }
            if status.session == nil {
                Text(tr("现在没有进行中的 5 小时窗口，发一条消息后再校准。")).font(.mono(10)).foregroundStyle(.tertiary)
            }
            HStack {
                Button(tr("清除校准")) { store.clearCalibration(); dismiss() }
                Spacer()
                Button(tr("保存")) {
                    store.calibrate(sessionPercent: Double(session), weekPercent: Double(week))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(Double(session) == nil && Double(week) == nil)
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    private func field(_ text: Binding<String>, enabled: Bool) -> some View {
        HStack(spacing: 4) {
            TextField(tr("例如 42"), text: text).frame(width: 70).multilineTextAlignment(.trailing)
            Text("%").foregroundStyle(.secondary)
        }
        .disabled(!enabled)
    }
}

struct ReadoutCard: View {
    let snapshot: Snapshot
    @Environment(UsageStore.self) private var store

    @ViewState private var expanded = false

    var body: some View {
        let t = snapshot.totals
        GlassCard(padding: 16, spacing: 12) {
            CardHeader(title: tr("用量构成"), symbol: "chart.pie.fill") {
                Button {
                    expanded.toggle()
                } label: {
                    Image(systemName: expanded ? "chevron.up" : "ellipsis")
                        .font(.system(size: 11, weight: .medium)).padding(4)
                }.buttonStyle(.plain).accessibilityLabel(expanded ? tr("收起统计明细") : tr("展开统计明细"))
                    .help(expanded ? tr("收起统计明细") : tr("展开统计明细"))
            }
            TokenComposition(totals: t)
                .frame(maxHeight: .infinity)
            Divider().opacity(0.55)
            HStack(spacing: 20) {
                metric(tr("请求"), Fmt.exact(t.requests), raw: Double(t.requests), hint: Fmt.unitCost(t, per: t.requests, unit: tr("/次")))
                metric(tr("缓存命中率"), Fmt.percent(t.hitRate), raw: t.hitRate, hint: tr("缓存读取 ÷ 全部输入"))
            }.frame(maxHeight: .infinity)
            HStack(spacing: 20) {
                metric(tr("缓存节省"), Fmt.coveredMoney(t, value: t.saved), raw: t.saved, hint: tr("按未缓存价对照"))
                metric(tr("平均上下文"), Fmt.tokens(t.avgPrompt), raw: Double(t.avgPrompt), hint: "P95 " + Fmt.tokens(snapshot.p95Prompt))
            }.frame(maxHeight: .infinity)
            if expanded {
                Divider().opacity(0.55)
                ReadoutRow(key: tr("API 等价"), value: Fmt.coveredMoney(t), note: Fmt.unitCost(t, per: t.total, scale: 1_000_000, unit: "/M"))
                ReadoutRow(key: tr("思考"), value: Fmt.tokens(t.thinking), note: tr("占输出 ") + Fmt.percent(t.thinkingShare, digits: 0))
                ReadoutRow(key: tr("平均耗时"), value: t.latencyCount > 0 ? String(format: "%.1fs", t.avgLatency) : "—",
                           note: t.latencyCount > 0 ? "\(Int(t.outputSpeed)) tok/s" : nil)
                let hourly = snapshot.unit == .hour
                ReadoutRow(key: hourly ? tr("小时峰值") : tr("单日峰值"), value: Fmt.tokens(snapshot.peakBucket?.tokens ?? 0))
                ReadoutRow(key: hourly ? tr("活跃小时均量") : tr("活跃日均量"), value: Fmt.tokens(t.total / max(1, snapshot.buckets.filter { $0.tokens > 0 }.count)),
                           note: tr("\(snapshot.activeDays) 天活跃"))
                if store.scope == .all || store.vendorFilter == .anthropic {
                    ReadoutRow(key: tr("压缩与后台"), value: Fmt.tokens(t.hiddenTokens),
                               note: t.compactions > 0 ? tr("压缩 \(t.compactions) 次") : tr("无压缩"), color: Palette.series[4])
                    ReadoutRow(key: tr("API 错误"), value: "\(snapshot.errorCount)",
                               note: snapshot.errorKinds.first.map { "\($0.0) \($0.1)" })
                }
            }
        }
        .interactionMotion(value: expanded)
    }

    private func metric(_ title: String, _ amount: String, raw: Double, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            RollingNumber(amount, value: raw).font(.mono(16, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7).allowsTightening(true)
        }.frame(maxWidth: .infinity, alignment: .leading).help(hint)
    }
}

// MARK: - Trend & models

struct OverviewTrendCard: View {
    let snapshot: Snapshot
    @ViewState private var metric: TrendMetric = .tokens
    @AppStorage("overview.stack") private var stack: StackMode = .kind

    var body: some View {
        GlassCard(padding: 16, spacing: 12) {
            CardHeader(title: snapshot.unit == .hour
                       ? (metric == .cost ? tr("每小时费用") : tr("每小时用量"))
                       : (metric == .cost ? tr("每日费用") : tr("每日用量")),
                       symbol: "chart.bar.fill") {
                HStack(spacing: 8) {
                    GlassSegments(tr("分组"), selection: metric == .cost ? .constant(.vendor) : $stack,
                                  values: [.vendor, .kind]) { $0 == .vendor ? tr("来源") : tr("类型") }
                        .fixedSize()
                        .disabled(metric == .cost)
                    GlassSegments(tr("指标"), selection: $metric, values: [.tokens, .cost], label: \.label)
                        .fixedSize()
                }
            }
            // Cost has no per-kind split, so it always stacks by vendor.
            StackedTrendChart(snapshot: snapshot, metric: metric, stack: metric == .cost ? .vendor : stack,
                              height: 148, fillHeight: true)
        }
    }
}

struct ModelMixCard: View {
    let snapshot: Snapshot
    let more: () -> Void

    var body: some View {
        let total = max(1, snapshot.totals.total)
        GlassCard(padding: 16, spacing: 10) {
            CardHeader(title: snapshot.vendors.count > 1 ? tr("模型与来源") : tr("主要模型"), symbol: "cpu") {
                OverviewLink(title: tr("查看全部模型"), more: more)
            }
            if snapshot.vendors.count > 1 {
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        ForEach(snapshot.vendors) { row in
                            Rectangle().fill(row.vendor.color)
                                .frame(width: geo.size.width * Double(row.totals.total) / Double(total))
                        }
                    }
                }.frame(height: 5).clipShape(Capsule()).accessibilityHidden(true)
                FlowLayout(spacing: 10) {
                    ForEach(snapshot.vendors) { row in
                        HStack(spacing: 4) {
                            Swatch(color: row.vendor.color, size: 6)
                            Text(row.vendor.label)
                            RollingNumber(Fmt.percent(Double(row.totals.total) / Double(total), digits: 0), value: Double(row.totals.total) / Double(total)).foregroundStyle(.secondary)
                        }.font(.mono(10)).fixedSize()
                    }
                }
                Divider().opacity(0.4)
            }
            if snapshot.models.isEmpty {
                EmptyHint()
            } else {
                ForEach(snapshot.models.prefix(5)) { m in
                    let share = Double(m.tokens) / Double(total)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Swatch(color: m.color, size: 7)
                            FittingModelName(name: m.name).font(.system(size: 12, weight: .semibold))
                            if snapshot.vendors.count > 1 { TagLabel(text: m.vendor.label) }
                            Spacer(minLength: 0)
                            RollingNumber(Fmt.percent(share), value: share)
                                .font(.mono(11.5, weight: .semibold)).fixedSize()
                        }
                        MeterBar(fraction: share, color: m.color, height: 4)
                        HStack(spacing: 4) {
                            RollingNumber(Fmt.tokens(m.tokens), value: Double(m.tokens))
                            Text("Token")
                            Spacer(minLength: 0)
                            RollingNumber(Fmt.coveredMoney(m.totals), value: m.cost)
                        }
                        .font(.mono(10.5)).foregroundStyle(.secondary)
                        .monospacedDigit().lineLimit(1)
                    }
                    .frame(maxHeight: .infinity)
                }
                if let model = snapshot.models.first, snapshot.models.count == 1 {
                    Divider().opacity(0.5)
                    ReadoutRow(key: tr("输出"), value: Fmt.tokens(model.output), note: tr("思考 ") + Fmt.tokens(model.thinking))
                    ReadoutRow(key: tr("单次均价"), value: Fmt.unitCost(model.totals, per: model.requests, unit: ""))
                    if model.totals.latencyCount > 0 {
                        ReadoutRow(key: tr("平均耗时"), value: String(format: "%.1f s", model.latency),
                                   note: "\(Int(model.speed)) tok/s")
                    }
                }
            }
        }
    }
}

private struct OverviewLink: View {
    let title: String
    let more: () -> Void
    var body: some View {
        Button(action: more) {
            HStack(spacing: 3) {
                Text(tr("全部"))
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
            }
            .font(.system(size: 11, weight: .medium)).frame(height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(.secondary)
        .accessibilityLabel(title)
    }
}

// MARK: - Request tail & context

struct RequestTailCard: View {
    let feed: [FeedItem]
    let more: () -> Void

    var body: some View {
        GlassCard(padding: 16, spacing: 9) {
            CardHeader(title: tr("最近请求"), symbol: "text.line.last.and.arrowtriangle.forward") {
                OverviewLink(title: tr("查看全部请求"), more: more)
            }
            if feed.isEmpty {
                EmptyHint()
            } else {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
                    GridRow {
                        ForEach([tr("时间"), tr("模型"), tr("上下文"), tr("输出"), tr("命中"), tr("费用"), tr("项目")], id: \.self) { h in
                            Text(h).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(feed) { r in
                        GridRow {
                            Text(RequestsPage.stamp(r.date).suffix(8)).foregroundStyle(.secondary)
                            HStack(spacing: 4) {
                                Circle().fill(r.vendor.color).frame(width: 5, height: 5)
                                FittingModelName(name: r.model)
                                if r.kind.isHidden { KindTag(kind: r.kind) }
                            }
                            RollingNumber(Fmt.tokens(r.prompt), value: Double(r.prompt)).gridColumnAlignment(.trailing)
                            RollingNumber(Fmt.tokens(r.output), value: Double(r.output)).gridColumnAlignment(.trailing)
                            RollingNumber(Fmt.percent(r.hitRate, digits: 0), value: r.hitRate).gridColumnAlignment(.trailing).foregroundStyle(.secondary)
                            RollingNumber(RequestsPage.money(r.charge), value: r.cost).gridColumnAlignment(.trailing)
                            Text(r.project).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading).help(r.project)
                        }
                        .font(.mono(10.5))
                        .monospacedDigit()
                    }
                }
            }
        }
    }
}

struct ContextCard: View {
    let snapshot: Snapshot
    var body: some View {
        let t = snapshot.totals
        let bins = snapshot.contextBins
        let count = bins.reduce(0) { $0 + $1.count }
        GlassCard(padding: 16, spacing: 12) {
            CardHeader(title: tr("上下文分布"), symbol: "text.alignleft")
            HStack(spacing: 6) {
                stat(tr("平均"), Fmt.tokens(t.avgPrompt))
                stat("P50", Fmt.tokens(snapshot.p50Prompt))
                stat("P95", Fmt.tokens(snapshot.p95Prompt))
                stat(tr("最高"), Fmt.tokens(t.promptMax))
            }
            if count > 0 {
                // Use the same denominator for the bar and label. A vertical
                // axis couldn't fit six interval names in the narrow sidebar.
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                    ForEach(bins) { bin in
                        let share = Double(bin.count) / Double(count)
                        GridRow {
                            Text(bin.label).foregroundStyle(.secondary).fixedSize()
                            MeterBar(fraction: share, color: Palette.accent, height: 5)
                                .accessibilityHidden(true)
                            RollingNumber(Fmt.exact(bin.count), value: Double(bin.count))
                                .fontWeight(.medium).gridColumnAlignment(.trailing)
                            RollingNumber(Fmt.percent(share), value: share)
                                .foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .font(.mono(10.5)).monospacedDigit()
                .frame(maxHeight: .infinity)
            } else {
                EmptyHint(text: tr("暂无上下文记录"))
            }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
            RollingNumber(value).font(.mono(13, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Compaction & errors

/// Compactions in range: Claude Code bills the summary request but never writes it as a response.
struct CompactionCard: View {
    let rows: [CompactionRow]

    var body: some View {
        GlassCard(spacing: 7) {
            CardHeader(title: tr("会话压缩"),
                       symbol: "arrow.down.right.and.arrow.up.left")
            if rows.isEmpty {
                EmptyHint(text: tr("这个时间段没有压缩"))
            } else {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
                    GridRow {
                        ForEach([tr("时间"), tr("会话"), tr("方式"), tr("压缩前 → 后"), tr("用量"), tr("费用")], id: \.self) { h in
                            Text(h).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(rows.prefix(6)) { r in
                        GridRow {
                            Text(Fmt.stamp(r.date)).foregroundStyle(.secondary)
                            Text(r.title).lineLimit(1).frame(maxWidth: 220, alignment: .leading)
                            Text(r.trigger == "manual" ? tr("手动") : tr("自动")).foregroundStyle(.secondary)
                            RollingNumber(r.preTokens > 0 ? Fmt.tokens(r.preTokens) + " → " + Fmt.tokens(r.postTokens) : "—")
                            HStack(spacing: 4) {
                                RollingNumber(Fmt.tokens(r.tokens), value: Double(r.tokens)).fontWeight(.semibold)
                                if r.estimated { TagLabel(text: tr("估算")).help(tr("等待 Claude Code 累计记录校准")) }
                            }
                            RollingNumber(Fmt.coveredMoney(r.amount), value: r.amount.entirelyUnpriced ? nil : r.amount.value).gridColumnAlignment(.trailing)
                        }
                        .font(.mono(10.5))
                        .monospacedDigit()
                    }
                }
            }
        }
    }
}

struct ErrorCard: View {
    let snapshot: Snapshot

    var body: some View {
        let peak = Double(max(1, snapshot.errorKinds.first?.1 ?? 1))
        GlassCard(spacing: 8) {
            CardHeader(title: tr("API 错误"), subtitle: tr("Claude Code 记录的失败与重试"), symbol: "exclamationmark.triangle") {
                Text("\(snapshot.errorCount)").font(.mono(14, weight: .semibold)).monospacedDigit()
            }
            if snapshot.errorKinds.isEmpty {
                EmptyHint(text: tr("没有错误"))
            } else {
                RankedBarList(rows: snapshot.errorKinds.prefix(5).map { k in
                    RankedRow(id: k.0, name: k.0, color: Palette.series[7], fraction: Double(k.1) / peak,
                              value: tr("\(k.1) 次"), share: Double(k.1) / Double(max(1, snapshot.errorCount)))
                }, nameWidth: 80)
            }
        }
    }
}

struct KindTag: View {
    let kind: EventKind

    var body: some View {
        TagLabel(text: kind.label, color: kind == .background ? Palette.other : Palette.series[4])
    }
}

// MARK: - Shared

struct BudgetRing: View {
    let fraction: Double
    let hasBudget: Bool
    var incomplete = false

    var body: some View {
        let color = fraction >= 1 ? Palette.critical : (fraction >= 0.8 ? Palette.warning : Palette.accent)
        ZStack {
            Circle().stroke(color.opacity(0.15), lineWidth: 7)
            Circle()
                .trim(from: 0, to: hasBudget ? min(1, fraction) : 0)
                .stroke(color, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                if incomplete && hasBudget {
                    Text(tr("缺少价格")).font(.mono(10)).foregroundStyle(.secondary)
                } else if hasBudget {
                    RollingNumber(Fmt.percent(fraction, digits: 0), value: fraction).font(.mono(13, weight: .semibold))
                    if fraction >= 0.8 {
                        Image(systemName: fraction >= 1 ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 8)).foregroundStyle(color)
                    }
                } else {
                    Text(tr("未设置")).font(.mono(10)).foregroundStyle(.secondary)
                }
            }
        }
        .interactionMotion(value: fraction)
    }
}

struct NoDataCard: View {
    var body: some View {
        GlassCard(padding: 32) {
            VStack(spacing: 10) {
                Image(systemName: "tray").font(.system(size: 30)).foregroundStyle(.secondary)
                Text(tr("还没有找到用量记录")).font(.mono(15, weight: .semibold))
                Text(tr("在「数据源」检查扫描位置，或在设置中添加记录目录。"))
                    .font(.mono(11.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
    }
}
