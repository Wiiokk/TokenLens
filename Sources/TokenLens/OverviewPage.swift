import SwiftUI
import Charts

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
            let wide = width >= 676
            let side = min(345, max(232, width * 0.33))
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    providerPicker.padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 6)
                    Section {
                        dashboardRows(s, wide: wide, side: side)
                    } header: {
                        if store.hasLoaded && (store.eventCount > 0 || store.boost.enabled) {
                            LiveStrip(goToBudget: { page = .budget }, openRecentRequest: openRecentRequest)
                                .padding(.vertical, 5).padding(.horizontal, 14)
                                .background { if liveStripPinned { Rectangle().fill(.regularMaterial) } }
                        }
                    }
                }
            }
            .onScrollGeometryChange(for: Bool.self) { position in
                position.contentOffset.y + position.contentInsets.top > 30
            } action: { _, pinned in liveStripPinned = pinned }
        }
    }

    // Expose each row to the pinned lazy stack so that offscreen charts can stay unmounted.
    @ViewBuilder
    private func dashboardRows(_ s: Snapshot, wide: Bool, side: CGFloat) -> some View {
        Group {
            if settings.homeProvider == .antigravity || settings.homeProvider == .deepseek {
                ServiceCoverageCard(provider: settings.homeProvider) { page = .sources }
            } else {
                HomeAllowanceCard { page = .sources }
            }
            if store.hasLoaded && store.eventCount == 0 {
                NoDataCard()
            } else {
                pair(wide: wide, side: side) {
                    HeroCard(snapshot: s) { insight in
                        store.flowSelection = FlowFilter(projects: [insight.project], label: insight.project)
                        page = .flow
                    }
                } right: {
                    ReadoutCard(snapshot: s)
                }

                pair(wide: wide, side: side) {
                    OverviewTrendCard(snapshot: s)
                } right: {
                    ModelMixCard(snapshot: s) { page = .models }
                }

                pair(wide: wide, side: side) {
                    RequestTailCard(feed: Array(s.feed.prefix(9))) { page = .requests }
                } right: {
                    ContextCard(snapshot: s)
                }

                if store.scope == .all || store.vendorFilter == .anthropic {
                    pair(wide: wide, side: side) {
                        CompactionCard(rows: s.compactions)
                    } right: {
                        ErrorCard(snapshot: s)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    private var providerChoice: some View {
        @Bindable var settings = settings
        return Picker("主要用量", selection: $settings.homeProvider) {
            ForEach(HomeProvider.allCases) { provider in Text(provider.label).tag(provider) }
        }
    }

    private var providerPicker: some View {
        return HStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                providerChoice.pickerStyle(.segmented).fixedSize()
                providerChoice.pickerStyle(.menu).fixedSize()
            }.labelsHidden()
            .accessibilityLabel("首页主要显示的服务")
            if store.scope != settings.homeProvider.scope {
                Text("当前筛选 · " + (store.scope.label))
                    .font(.mono(10.5)).foregroundStyle(.secondary).lineLimit(1)
                Button("仅看 " + settings.homeProvider.label) { store.selectScope(settings.homeProvider.scope) }
                    .controlSize(.small)
            }
            Spacer(minLength: 4)
            BoostSwitch()
            HStack(spacing: 10) {
                Button { page = .flow } label: { Label("用量流向", systemImage: "arrow.triangle.branch") }
                Divider().frame(height: 12)
                Button { showWeeklyReport = true } label: { Label("周报", systemImage: "square.and.arrow.up") }
            }
            .buttonStyle(.plain).font(.mono(10.5, weight: .medium)).foregroundStyle(.primary)
            .padding(.vertical, 5).padding(.horizontal, 10)
            .background(.primary.opacity(0.055), in: Capsule())
        }.padding(.horizontal, 2).padding(.bottom, 2)
    }

    @ViewBuilder
    private func pair<L: View, R: View>(wide: Bool, side: CGFloat, @ViewBuilder left: () -> L,
                                        @ViewBuilder right: () -> R) -> some View {
        if wide {
            HStack(alignment: .top, spacing: 10) {
                left().frame(minWidth: 0, maxWidth: .infinity)
                right().frame(width: side)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(spacing: 10) {
                left()
                right()
            }
        }
    }
}

// MARK: - Live strip

struct LiveStrip: View {
    @Environment(\.pixelLength) private var pixel
    let goToBudget: () -> Void
    let openRecentRequest: (FeedItem) -> Void
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled

    var body: some View {
        let on = store.boost.enabled
        let motion = reduced || disabled ? nil : BoostStyle.shift
        GlassCard(padding: 9, spacing: 0) {
            GeometryReader { bounds in
                HStack(spacing: 0) {
                    status(width: bounds.size.width >= 880 ? 201 : 154)
                    segmentDivider
                    // Keep the status lamp, menu hit regions and pinned header at a constant height.
                    ZStack(alignment: .leading) {
                        if on {
                            BoostStrip().transition(BoostStyle.change)
                        } else {
                            ViewThatFits(in: .horizontal) {
                                metrics(chartWidth: 76, showToday: true)
                                metrics(chartWidth: 44, showToday: true)
                                metrics(chartWidth: 32, showToday: false)
                            }.transition(BoostStyle.regular)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .animation(motion, value: on)
                }.frame(height: bounds.size.height)
            }.frame(height: 34)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background {
            // A fading-out readout must not keep a file subscription alive.
            if on { BoostVisibility(monitor: store.boost) }
        }
        .overlay {
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            shape.strokeBorder(BoostStyle.amber.opacity(0.44), lineWidth: pixel)
                .opacity(on ? 1 : 0)
                .animation(motion, value: on)
                .allowsHitTesting(false)
        }
    }

    private func status(width statusWidth: CGFloat) -> some View {
        let p = store.pulse
        return TimelineView(.periodic(from: p.last?.date ?? .now, by: 10)) { _ in
            let now = Date.now
            let latest = store.boost.readout.latest
            let ahead = (latest?.date ?? .distantPast) > (p.last?.date ?? .distantPast)
            let date = ahead ? latest?.date : p.last?.date
            let model = ahead ? latest.map { Pricing.displayName($0.model) } : p.last?.model
            let age = date.map { now.timeIntervalSince($0) } ?? .infinity
            let live = StatusDot.isLive(date, at: now)
            Button {
                if let last = p.last { openRecentRequest(last) }
            } label: {
                HStack(spacing: 3) {
                    StatusDot(active: live, boosted: store.boost.enabled)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text("实时用量").font(.system(size: 12, weight: .semibold))
                            LiveStatusLabel(active: live, boosted: store.boost.enabled)
                            Image(systemName: "chevron.right").font(.system(size: 8)).foregroundStyle(.secondary)
                        }
                        Text(model.map { Self.ago(age) + " · " + $0 } ?? "暂无请求")
                            .font(.mono(10)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }.frame(width: statusWidth, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(p.last == nil)
                .accessibilityLabel("实时用量，查看最近请求")
                .accessibilityValue((live ? "活跃，" : "空闲，") + (model.map { Self.ago(age) + "，" + $0 } ?? "暂无请求"))
                .help(ahead ? "最新请求正在同步，点击查看上一条已入账的请求" : (p.last.map { "在请求流中定位 " + $0.model + " 最近一次请求" } ?? "当前来源暂无请求"))
        }
    }

    private func metrics(chartWidth: CGFloat, showToday: Bool) -> some View {
        let p = store.pulse
        return HStack(spacing: 0) {
            segment("速率 · 15 分钟均值", Fmt.tokens(p.ratePerMinute) + "/min", raw: Double(p.ratePerMinute),
                    counting: { Fmt.tokens(Int($0.rounded())) + "/min" }) {
                Sparkline(values: p.perMinute, color: Palette.accent).frame(width: chartWidth, height: 22)
                    .accessibilityHidden(true).help("近 60 分钟每分钟 Token")
            }
            segmentDivider
            segment("近 1 小时", Fmt.exact(p.requestsLastHour) + " 次请求", raw: Double(p.requestsLastHour),
                    counting: { Fmt.exact(Int($0.rounded())) + " 次请求" }) { EmptyView() }
            if showToday {
                segmentDivider
                let today = store.scopedToday
                segment("今日", Fmt.tokens(today.total) + " · " + Fmt.coveredMoney(today), raw: Double(today.total),
                        counting: { Fmt.compact($0) + " · " + Fmt.coveredMoney(today) }) { EmptyView() }
            }
            segmentDivider
            Button(action: goToBudget) {
                segment("本月 API 等价", monthText(store.scopedMonth.cost), raw: store.scopedMonth.cost, counting: monthText) {
                    if settings.monthlyBudget > 0 && store.scope == .all && !store.month.amount.entirelyUnpriced {
                        let fraction = store.month.spent / settings.monthlyBudget
                        MeterBar(fraction: fraction, color: fraction >= 1 ? Palette.critical : Palette.accent)
                            .frame(width: 36)
                    }
                }
            }.buttonStyle(.plain).help("查看全部来源的预算与本月 API 等价金额")
        }
    }

    private func monthText(_ amount: Double) -> String {
        let spent = Fmt.coveredMoney(store.scopedMonth, value: amount, digits: 0)
        return settings.monthlyBudget > 0 && store.scope == .all ? spent + " / " + Fmt.money(settings.monthlyBudget, digits: 0) : spent
    }

    private var segmentDivider: some View {
        Rectangle().fill(Color.primary.opacity(0.1)).frame(width: pixel, height: 25).padding(.horizontal, 8)
    }

    private func segment<Extra: View>(_ label: String, _ value: String, raw: Double? = nil,
                                      counting: ((Double) -> String)? = nil, @ViewBuilder extra: () -> Extra) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.mono(9.5)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                RollingNumber(value, value: raw, counting: counting).font(.mono(12, weight: .semibold)).monospacedDigit().lineLimit(1).fixedSize()
            }
            extra()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func ago(_ seconds: TimeInterval) -> String {
        if !seconds.isFinite { return "—" }
        let s = Int(seconds)
        if s < 10 { return "刚刚" }
        if s < 60 { return "\(s / 10 * 10) 秒前" }
        if s < 3600 { return "\(s / 60) 分钟前" }
        if s < 86400 { return "\(s / 3600) 小时前" }
        return "\(s / 86400) 天前"
    }
}

// MARK: - Headline

/// A fast write refreshes just these two labels, not the chart or the surrounding dashboard.
private struct HeroNumbers: View {
    let snapshot: Snapshot
    @Environment(UsageStore.self) private var store

    @Environment(\.motionDisabled) private var disabled
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let boosted = store.boost.enabled
        let live = BoostProjection(snapshot: snapshot, pending: store.boost.outstanding)
        let amount = live.amount
        let total = live.tokens
        GeometryReader { bounds in
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(boosted ? "Token · 实时" : "Token").font(.mono(10)).foregroundStyle(.secondary)
                    ZStack(alignment: .leading) {
                        if boosted {
                            RollingNumber(Fmt.exact(total), value: Double(total), liftDigits: true, counting: { Fmt.exact(Int($0.rounded())) })
                                .font(.mono(25, weight: .semibold)).minimumScaleFactor(0.55)
                                .foregroundStyle(BoostStyle.tint)
                                .environment(\.boostCounting, true)
                                .transition(BoostStyle.change)
                        } else {
                            let (number, unit) = Fmt.compactParts(Double(total))
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                RollingNumber(number, value: Double(total))
                                    .font(.mono(32, weight: .semibold)).minimumScaleFactor(0.6)
                                Text(unit).font(.mono(13, weight: .medium)).foregroundStyle(.secondary)
                            }.transition(BoostStyle.regular)
                        }
                    }
                    .frame(height: 39, alignment: .leading)
                    .lineLimit(1).help(Fmt.exact(total) + " Token")
                    .animation(disabled || reduced ? nil : BoostStyle.shift, value: boosted)
                }
                .frame(width: min(217, bounds.size.width * 0.51), alignment: .leading)
                Divider().frame(height: 31)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text("API 等价金额")
                        if amount.unpriced > 0 { Image(systemName: "info.circle") }
                    }.font(.mono(10)).foregroundStyle(.secondary)
                        .help(amount.unpriced > 0 ? "\(amount.unpriced) 条记录未定价，金额包含已定价的部分。" : "按当前 API 价格折算")
                    RollingNumber(Fmt.coveredMoney(amount, approximate: true), value: amount.pricedRecords > 0 ? amount.value : nil,
                                  counting: { Fmt.coveredMoney(amount, value: $0, approximate: true) }).font(.mono(17, weight: .semibold))
                        .foregroundStyle(.primary).monospacedDigit().lineLimit(1)
                }
                .environment(\.boostCounting, boosted)
                Spacer(minLength: 0)
            }
        }.frame(height: 53)
    }
}

struct HeroCard: View {
    let snapshot: Snapshot
    let openChange: (ChangeInsight) -> Void
    @Environment(UsageStore.self) private var store

    var body: some View {
        let t = snapshot.totals
        let tone = store.boost.enabled ? BoostStyle.accent : (store.vendorFilter?.color ?? Palette.accent)
        GlassCard(padding: 14, spacing: 7) {
            HStack {
                Label("累计用量", systemImage: "chart.line.uptrend.xyaxis")
                    .font(.mono(12.5, weight: .semibold))
                Spacer()
                Text(snapshot.rangeTitle + " · " + (store.scope.label))
                    .font(.mono(10)).foregroundStyle(.secondary)
            }
            HeroNumbers(snapshot: snapshot)
            HStack(spacing: 8) {
                Text(snapshot.unit == .hour ? "逐小时累计" : "逐日累计")
                Label("新增", systemImage: "chart.bar.fill").foregroundStyle(tone)
                if snapshot.previous != nil {
                    DeltaChip(current: Double(t.total), previous: snapshot.previous.map { Double($0.total) })
                }
            }.font(.mono(10)).foregroundStyle(.secondary)
            Group {
                if t.total > 0 {
                    CumulativeChart(series: CumulativeSeries(snapshot.buckets), hourly: snapshot.unit == .hour, tone: tone)
                        .id(store.scope)
                } else {
                    Text("当前筛选暂无 Token 用量").font(.mono(11)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.frame(minHeight: 117, idealHeight: 124, maxHeight: 150)
            if let insight = store.exploration.insight, store.range != .all {
                Divider().opacity(0.5)
                Button { openChange(insight) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: insight.delta >= 0 ? "arrow.up.right" : "arrow.down.right")
                            .foregroundStyle(tone)
                        Text("变化最大").foregroundStyle(.secondary)
                        Text(insight.project.isEmpty ? "未归属项目" : insight.project)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 2)
                        RollingNumber(insight.comparison, value: Double(insight.delta)).fontWeight(.semibold).monospacedDigit()
                        Image(systemName: "chevron.right").font(.system(size: 8))
                    }.font(.mono(10.5)).contentShape(Rectangle())
                }.buttonStyle(.plain).help("与上一等长区间比较，查看项目关联记录")
            }
        }
    }

}

/// The Claude subscription: the 5-hour and weekly limit windows, and what the usage would cost on the API.
struct PlanCard: View {
    let status: PlanStatus
    var compact = false
    @Environment(UsageStore.self) private var store
    @ViewState private var connecting = false
    @Environment(\.openSettings) private var openSettings
    @ViewState private var calibrating = false

    var body: some View {
        GlassCard(padding: 14, spacing: 10) {
            CardHeader(title: "Claude 套餐", subtitle: subtitle, symbol: "gauge.with.dots.needle.33percent", tag: "plan") {
                HStack(spacing: 6) {
                    if let at = status.officialAt {
                        Text((status.officialFromDesktop ? "桌面快照 · " : "已核对 · ") + LiveStrip.ago(Date().timeIntervalSince(at)))
                            .font(.mono(10.5)).foregroundStyle(.secondary).lineLimit(1)
                        Button { Task { await store.account.refresh(manual: true) } } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .help("从 claude.ai 刷新")
                    } else {
                        Button("连接 claude.ai…") { connecting = true }
                            .help("显示官方百分比，包括网页端和 App 里的对话")
                        Button("校准…") { calibrating = true }
                            .popover(isPresented: $calibrating, arrowEdge: .bottom) { CalibrationPopover(status: status) }
                    }
                    Button("设置…") {
                        UserDefaults.standard.set(SettingsTab.general.rawValue, forKey: "settingsTab")
                        openSettings()
                    }
                }
                .buttonStyle(.glass).controlSize(.small)
            }
            let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                                 : AnyLayout(HStackLayout(alignment: .top, spacing: 18))
            layout {
                window(title: "5 小时窗口", w: status.session, resetKnown: true,
                       idle: "没有进行中的窗口，下一条消息开启新的 5 小时")
                if !compact { Divider() }
                window(title: "本周", w: status.week, resetKnown: status.weekResetKnown, idle: "本周还没有用量")
                if !compact { Divider() }
                valueColumn
            }
            .fixedSize(horizontal: false, vertical: true)
            Text(footnote).font(.mono(10)).foregroundStyle(accountProblem ? AnyShapeStyle(Palette.warning) : AnyShapeStyle(.secondary))
                .fixedSize(horizontal: false, vertical: true)
        }
        .sheet(isPresented: $connecting) { ConnectClaudeSheet() }
    }

    private var accountProblem: Bool {
        switch store.account.status {
        case .needsLogin, .failed: true
        default: false
        }
    }

    private var footnote: String {
        switch store.account.status {
        case .needsLogin: return "claude.ai 登录已过期，现在显示的是本机估算，不含网页端与 App 的对话。点「连接 claude.ai」重新登录。"
        case .failed(let why): return "\(why)，现在显示的是本机估算，不含网页端与 App 的对话。"
        default: break
        }
        if status.officialFromDesktop {
            return "标为「官方」的百分比来自 Claude 桌面端快照；其余窗口仍为本机估算。桌面快照没有重置时间，连接 claude.ai 可核对。"
        }
        if status.officialAt != nil {
            var parts = ["标为「官方」的窗口来自 claude.ai；未返回有效读数的窗口仍标明估算来源。费用与 Token 只统计 Claude Code，对话用量见「数据源」。"]
            if let o = status.opusWeek { parts.append("Opus 周限额 " + Fmt.percent(o, digits: 0) + "。") }
            if let s = status.sonnetWeek { parts.append("Sonnet 周限额 " + Fmt.percent(s, digits: 0) + "。") }
            return parts.joined()
        }
        return "现在是本机估算：网页端和 App 里的对话也占限额，但只存在 Anthropic 的服务器上。点「连接 claude.ai」显示官方数字，或点「校准」手动填入 /usage 显示的百分比。"
    }

    private var subtitle: String {
        status.plan.label + (status.detected ? "（自动检测）" : "") + " · 月费 " + Fmt.money(status.monthlyPrice, digits: 0)
    }

    /// Same layout for every column: title and reset, big figure with its basis, meter, one line of detail.
    private func column<Meter: View>(title: String, trailing: String?, big: String, basis: String,
                                     @ViewBuilder meter: () -> Meter, left: String, right: String?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(.mono(11, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 6)
                if let trailing {
                    Text(trailing).font(.mono(10.5)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                RollingNumber(big).font(.mono(26, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                Text(basis).font(.mono(10.5)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            meter().frame(height: 6)
            HStack(spacing: 6) {
                Text(left).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                if let right { Text(right).lineLimit(1).fixedSize() }
            }
            .font(.mono(10.5).monospacedDigit()).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func window(title: String, w: PlanWindow?, resetKnown: Bool, idle: String) -> some View {
        let share = w?.share
        let reset: String? = if let end = w?.end, resetKnown { "重置 " + Self.resetText(end) } else if w != nil { "近 7 天" } else { nil }
        let basis: String = if let w {
            if w.source == .official {
                status.officialFromDesktop ? "官方快照 · 重置估算" : "官方 · 含网页/App"
            } else {
                share == nil ? "未校准" : w.source.label
            }
        } else {
            "未开始"
        }
        let detail = w.map { Fmt.money($0.cost) + " · " + Fmt.tokens($0.tokens) + " tok · \($0.requests) 次" } ?? idle
        let remaining = w?.end.map { "剩 " + Fmt.shortDuration(max(0, $0.timeIntervalSinceNow)) }
        return column(title: title, trailing: reset, big: share.map { Fmt.percent(min($0, 9.99), digits: 0) } ?? "—",
                      basis: basis, meter: {
            if let share {
                MeterBar(fraction: min(1, share), color: share >= 0.9 ? Palette.critical : (share >= 0.7 ? Palette.warning : Palette.accent))
            } else {
                MeterBar(fraction: 0, color: Palette.accent)
            }
        }, left: detail, right: remaining)
    }

    private var valueColumn: some View {
        column(title: "API 等价金额对比", trailing: Fmt.span(status.period),
               big: status.monthlyPrice > 0 ? String(format: status.multiple >= 1 ? "%.1f×" : "%.2f×", status.multiple) : "—",
               basis: "订阅费",
               meter: { MeterBar(fraction: min(1, status.multiple / 30), color: Palette.series(4)) },
               left: "API 等价 " + Fmt.money(status.periodValue)
                   + (status.lastHit.map { " · 触顶 " + Fmt.stamp($0.date) } ?? ""),
               right: "月费 " + Fmt.money(status.monthlyPrice, digits: 0))
            .frame(maxWidth: compact ? .infinity : 240)
    }

    static func resetText(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened)
            : d.formatted(.dateTime.month(.defaultDigits).day().weekday(.abbreviated).hour().minute())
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
            Text("按 Claude 显示的用量校准").font(.mono(12.5, weight: .semibold))
            Text("在 Claude Code 里输入 /usage，或打开 claude.ai › 设置 › 用量，把当前的百分比填进来。")
                .font(.mono(10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("当前会话（5 小时）").font(.mono(11))
                    field($session, enabled: status.session != nil)
                }
                GridRow {
                    Text("本周（所有模型）").font(.mono(11))
                    field($week, enabled: status.week != nil)
                }
            }
            if status.session == nil {
                Text("现在没有进行中的 5 小时窗口，发一条消息后再校准。").font(.mono(10)).foregroundStyle(.tertiary)
            }
            HStack {
                Button("清除校准") { store.clearCalibration(); dismiss() }
                Spacer()
                Button("保存") {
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
            TextField("例如 42", text: text).frame(width: 70).multilineTextAlignment(.trailing)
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
        GlassCard(padding: 14, spacing: 9) {
            CardHeader(title: "用量构成", symbol: "chart.bar.xaxis") {
                Button {
                    expanded.toggle()
                } label: {
                    Image(systemName: expanded ? "chevron.up" : "ellipsis")
                        .font(.system(size: 11, weight: .medium)).padding(4)
                }.buttonStyle(.plain).accessibilityLabel(expanded ? "收起统计明细" : "展开统计明细")
                    .help(expanded ? "收起统计明细" : "展开统计明细")
            }
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(TokenKind.allCases) { k in
                        Rectangle().fill(k.color).frame(width: geo.size.width * t.share(k))
                    }
                }
            }.frame(height: 7).background(.quaternary).clipShape(Capsule()).accessibilityHidden(true)
            Grid(horizontalSpacing: 7, verticalSpacing: 6) {
                ForEach(TokenKind.allCases) { k in
                    GridRow {
                        HStack(spacing: 6) {
                            Swatch(color: k.color, size: 6)
                            Text(k.label).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        RollingNumber(Fmt.tokens(t.value(k)), value: Double(t.value(k))).fontWeight(.semibold).gridColumnAlignment(.trailing)
                        RollingNumber(Fmt.percent(t.share(k), digits: t.share(k) > 0 && t.share(k) < 0.001 ? 2 : 1), value: t.share(k))
                            .foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    }
                }
            }.font(.mono(11)).monospacedDigit()
            Divider().opacity(0.55)
            HStack(spacing: 12) {
                metric("请求", Fmt.exact(t.requests), raw: Double(t.requests), hint: Fmt.unitCost(t, per: t.requests, unit: "/次"))
                metric("缓存命中率", Fmt.percent(t.hitRate), raw: t.hitRate, hint: "缓存读取 ÷ 全部输入")
            }
            HStack(spacing: 12) {
                metric("缓存节省", Fmt.coveredMoney(t, value: t.saved), raw: t.saved, hint: "按未缓存价对照")
                metric("平均上下文", Fmt.tokens(t.avgPrompt), raw: Double(t.avgPrompt), hint: "P95 " + Fmt.tokens(snapshot.p95Prompt))
            }
            if expanded {
                Divider().opacity(0.55)
                ReadoutRow(key: "API 等价", value: Fmt.coveredMoney(t), note: Fmt.unitCost(t, per: t.total, scale: 1_000_000, unit: "/M"))
                ReadoutRow(key: "思考", value: Fmt.tokens(t.thinking), note: "占输出 " + Fmt.percent(t.thinkingShare, digits: 0))
                ReadoutRow(key: "平均耗时", value: t.latencyCount > 0 ? String(format: "%.1fs", t.avgLatency) : "—",
                           note: t.latencyCount > 0 ? "\(Int(t.outputSpeed)) tok/s" : nil)
                let hourly = snapshot.unit == .hour
                ReadoutRow(key: hourly ? "小时峰值" : "单日峰值", value: Fmt.tokens(snapshot.peakBucket?.tokens ?? 0))
                ReadoutRow(key: hourly ? "活跃小时均量" : "活跃日均量", value: Fmt.tokens(t.total / max(1, snapshot.buckets.filter { $0.tokens > 0 }.count)),
                           note: "\(snapshot.activeDays) 天活跃")
                if store.scope == .all || store.vendorFilter == .anthropic {
                    ReadoutRow(key: "压缩与后台", value: Fmt.tokens(t.hiddenTokens),
                               note: t.compactions > 0 ? "压缩 \(t.compactions) 次" : "无压缩", color: Palette.series[4])
                    ReadoutRow(key: "API 错误", value: "\(snapshot.errorCount)",
                               note: snapshot.errorKinds.first.map { "\($0.0) \($0.1)" })
                }
            }
        }
    }

    private func metric(_ title: String, _ amount: String, raw: Double, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.mono(10)).foregroundStyle(.secondary)
            RollingNumber(amount, value: raw).font(.mono(16, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7).allowsTightening(true)
        }.frame(maxWidth: .infinity, alignment: .leading).help(hint)
    }
}

// MARK: - Trend & models

struct OverviewTrendCard: View {
    let snapshot: Snapshot
    @ViewState private var metric: TrendMetric = .tokens
    @AppStorage("overview.stack") private var stack: StackMode = .vendor

    var body: some View {
        GlassCard {
            CardHeader(title: "用量趋势", subtitle: snapshot.unit == .hour ? "按小时" : "按天", symbol: "chart.bar.xaxis", tag: "usage") {
                HStack(spacing: 8) {
                    Picker("分组", selection: $stack) {
                        Text("来源").tag(StackMode.vendor)
                        Text("类型").tag(StackMode.kind)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .disabled(metric == .cost)
                    Picker("指标", selection: $metric) {
                        Text("Token").tag(TrendMetric.tokens)
                        Text("费用").tag(TrendMetric.cost)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            // Cost has no per-kind split, so it always stacks by vendor.
            StackedTrendChart(snapshot: snapshot, metric: metric, stack: metric == .cost ? .vendor : stack, height: 200)
        }
    }
}

struct ModelMixCard: View {
    let snapshot: Snapshot
    let more: () -> Void

    var body: some View {
        let total = max(1, snapshot.totals.total)
        GlassCard(spacing: 9) {
            CardHeader(title: snapshot.vendors.count > 1 ? "模型与来源" : "主要模型", symbol: "cpu") {
                Button("全部", action: more).buttonStyle(.plain).font(.mono(10)).foregroundStyle(Palette.accent)
                    .accessibilityLabel("查看全部模型")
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
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Swatch(color: m.color, size: 7)
                            Text(m.name).font(.mono(11.5, weight: .semibold)).lineLimit(1).truncationMode(.middle).help(m.name)
                            if snapshot.vendors.count > 1 { TagLabel(text: m.vendor.label) }
                            Spacer(minLength: 2)
                            RollingNumber(Fmt.tokens(m.tokens), value: Double(m.tokens)).font(.mono(11.5, weight: .semibold)).monospacedDigit()
                            RollingNumber(Fmt.coveredMoney(m.totals), value: m.cost)
                                .font(.mono(10.5)).foregroundStyle(.secondary)
                                .frame(minWidth: 43, alignment: .trailing)
                        }
                        MeterBar(fraction: Double(m.tokens) / Double(total), color: m.color, height: 3)
                    }
                }
            }
        }
    }
}

// MARK: - Request tail & context

struct RequestTailCard: View {
    let feed: [FeedItem]
    let more: () -> Void

    var body: some View {
        GlassCard(spacing: 6) {
            CardHeader(title: "请求流", subtitle: "最新的 API 响应", symbol: "text.line.last.and.arrowtriangle.forward", tag: "tail -f") {
                Button("全部", action: more).buttonStyle(.plain).font(.mono(10)).foregroundStyle(Palette.accent)
                    .accessibilityLabel("查看全部请求")
            }
            if feed.isEmpty {
                EmptyHint()
            } else {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
                    GridRow {
                        ForEach(["时间", "模型", "上下文", "输出", "命中", "费用", "项目"], id: \.self) { h in
                            Text(h).font(.mono(9.5, weight: .medium)).foregroundStyle(.tertiary)
                        }
                    }
                    ForEach(feed) { r in
                        GridRow {
                            Text(RequestsPage.stamp(r.date).suffix(8)).foregroundStyle(.secondary)
                            HStack(spacing: 4) {
                                Circle().fill(r.vendor.color).frame(width: 5, height: 5)
                                Text(r.model).lineLimit(1)
                                if r.kind.isHidden { KindTag(kind: r.kind) }
                            }
                            RollingNumber(Fmt.tokens(r.prompt), value: Double(r.prompt)).gridColumnAlignment(.trailing)
                            RollingNumber(Fmt.tokens(r.output), value: Double(r.output)).gridColumnAlignment(.trailing)
                            RollingNumber(Fmt.percent(r.hitRate, digits: 0), value: r.hitRate).gridColumnAlignment(.trailing).foregroundStyle(.secondary)
                            RollingNumber(RequestsPage.money(r.cost), value: r.cost).gridColumnAlignment(.trailing)
                            Text(r.project).lineLimit(1).foregroundStyle(.secondary)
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
    @Environment(UsageStore.self) private var store

    var body: some View {
        let t = snapshot.totals
        GlassCard(spacing: 8) {
            CardHeader(title: "上下文", subtitle: "每次请求的提示长度（含缓存）", symbol: "text.alignleft", tag: "context")
            HStack(spacing: 0) {
                stat("AVG", Fmt.tokens(t.avgPrompt))
                stat("P50", Fmt.tokens(snapshot.p50Prompt))
                stat("P95", Fmt.tokens(snapshot.p95Prompt))
                stat("MAX", Fmt.tokens(t.promptMax))
            }
            Entrance(trigger: store.appliedRevision) { elapsed in
                binsChart(elapsed: elapsed)
            }
            .frame(height: 112)
        }
    }

    private func binsChart(elapsed: Double) -> some View {
        let bins = snapshot.contextBins
        let top = Double(max(bins.map(\.count).max() ?? 0, 1)) * 1.25
        return Chart(Array(bins.enumerated()), id: \.element.id) { i, b in
            BarMark(x: .value("区间", b.label),
                    y: .value("请求", Double(b.count) * Motion.stagger(elapsed, index: i, count: bins.count)),
                    width: .ratio(0.6))
                .foregroundStyle(Palette.accent)
                .cornerRadius(2)
                .annotation(position: .top, spacing: 2) {
                    if b.count > 0 { Text("\(b.count)").font(.mono(9)).foregroundStyle(.secondary) }
                }
        }
        .chartYScale(domain: 0...top)
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks { _ in AxisValueLabel().font(.mono(8.5)) }
        }
        .transaction { $0.animation = nil }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.mono(9, weight: .medium)).kerning(1).foregroundStyle(.tertiary)
            RollingNumber(value).font(.mono(13, weight: .semibold)).monospacedDigit()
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
            CardHeader(title: "会话压缩", subtitle: "/compact 与自动压缩的用量（对账自 Claude Code 累计记录）",
                       symbol: "arrow.down.right.and.arrow.up.left", tag: "compact")
            if rows.isEmpty {
                EmptyHint(text: "这个时间段没有压缩")
            } else {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
                    GridRow {
                        ForEach(["时间", "会话", "方式", "压缩前 → 后", "用量", "费用"], id: \.self) { h in
                            Text(h).font(.mono(9.5, weight: .medium)).foregroundStyle(.tertiary)
                        }
                    }
                    ForEach(rows.prefix(6)) { r in
                        GridRow {
                            Text(Fmt.stamp(r.date)).foregroundStyle(.secondary)
                            Text(r.title).lineLimit(1).frame(maxWidth: 220, alignment: .leading)
                            Text(r.trigger == "manual" ? "手动" : "自动").foregroundStyle(.secondary)
                            RollingNumber(r.preTokens > 0 ? Fmt.tokens(r.preTokens) + " → " + Fmt.tokens(r.postTokens) : "—")
                            HStack(spacing: 4) {
                                RollingNumber(Fmt.tokens(r.tokens), value: Double(r.tokens)).fontWeight(.semibold)
                                if r.estimated { TagLabel(text: "估算") }
                            }
                            RollingNumber(Fmt.money(r.cost), value: r.cost).gridColumnAlignment(.trailing)
                        }
                        .font(.mono(10.5))
                        .monospacedDigit()
                    }
                }
                if rows.contains(where: \.estimated) {
                    Text("估算：按压缩前上下文（缓存读取）与摘要长度推算；Claude Code 写入下一条累计记录后自动换成准确值。")
                        .font(.mono(9.5)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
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
            CardHeader(title: "API 错误", subtitle: "Claude Code 记录的失败与重试", symbol: "exclamationmark.triangle", tag: "errors") {
                Text("\(snapshot.errorCount)").font(.mono(14, weight: .semibold)).monospacedDigit()
            }
            if snapshot.errorKinds.isEmpty {
                EmptyHint(text: "没有错误")
            } else {
                RankedBarList(rows: snapshot.errorKinds.prefix(5).map { k in
                    RankedRow(id: k.0, name: k.0, color: Palette.series[7], fraction: Double(k.1) / peak,
                              value: "\(k.1) 次", share: Double(k.1) / Double(max(1, snapshot.errorCount)))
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
                    Text("缺少价格").font(.mono(10)).foregroundStyle(.secondary)
                } else if hasBudget {
                    RollingNumber(Fmt.percent(fraction, digits: 0), value: fraction).font(.mono(13, weight: .semibold))
                    if fraction >= 0.8 {
                        Image(systemName: fraction >= 1 ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 8)).foregroundStyle(color)
                    }
                } else {
                    Text("未设置").font(.mono(10)).foregroundStyle(.secondary)
                }
            }
        }
        .animation(.spring(response: 0.6, dampingFraction: 0.8), value: fraction)
    }
}

struct NoDataCard: View {
    var body: some View {
        GlassCard(padding: 32) {
            VStack(spacing: 10) {
                Image(systemName: "tray").font(.system(size: 30)).foregroundStyle(.secondary)
                Text("还没有找到用量记录").font(.mono(15, weight: .semibold))
                Text("Token Lens 读取 Claude Code（含 Cowork 任务）、Codex 与 DeepSeek Harness 的本地记录；连接 claude.ai 后还会统计网页和 App 里的对话。可以在「数据源」查看每个位置的扫描结果，或在设置里添加目录。")
                    .font(.mono(11.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
    }
}
