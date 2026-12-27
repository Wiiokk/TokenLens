import SwiftUI

enum HUDMetric: String, CaseIterable {
    case quota, burn, pace, tokens, cost
    var label: String {
        switch self {
        case .quota: tr("额度")
        case .burn: tr("额度消耗")
        case .pace: tr("速率")
        case .tokens: "Token"
        case .cost: tr("费用")
        }
    }
}

/// Only match the exact account and active cycle. Historical changes from
/// another plan, another account, or a redeemed reset card cannot cross over.
struct HUDBurn: Sendable {
    let window: String
    let used: Double
    let elapsed: TimeInterval
    var trace = [CGPoint]()

    static func measure(_ series: QuotaSeries, reading: PetStats.Allowance, account: String?) -> Self? {
        guard let latest = series.points.last, let remaining = reading.remaining,
              let observed = reading.observed, abs(latest.date.timeIntervalSince(observed)) < 2,
              abs((100 - remaining) - latest.used) < 0.02,
              let account, latest.account == account, reading.reset != nil,
              latest.reset == reading.reset else { return nil }
        let expected: String
        if reading.id.hasPrefix("antigravity/") {
            expected = "antigravity/" + latest.window
        } else if reading.id.hasPrefix("claude/") {
            switch latest.window {
            case "five_hour": expected = "claude/session"
            case "seven_day": expected = "claude/week"
            default: return nil
            }
        } else {
            expected = (latest.poolID ?? "") + "/" + latest.window
        }
        guard reading.id == expected else { return nil }
        // Stop at the exact sample, not a binary search by date. Two
        // observations on opposite sides of a refill can share a timestamp.
        var first = series.points.count - 1
        while first > 0 {
            let point = series.points[first - 1], next = series.points[first]
            guard point.account == account, point.reset == latest.reset,
                  point.window == latest.window, point.poolID == latest.poolID,
                  point.used <= next.used, point.date < next.date else { break }
            first -= 1
        }
        let initial = series.points[first]
        let seconds = latest.date.timeIntervalSince(initial.date)
        guard seconds >= 60 else { return nil }
        let used = latest.used - initial.used
        let run = series.points[first...]
        var trace = [CGPoint]()
        let step = max(1, (run.count + 98) / 99)
        for (i, point) in run.enumerated() where i.isMultiple(of: step) || i + 1 == run.count {
            trace.append(CGPoint(x: point.date.timeIntervalSince(initial.date) / seconds,
                                 y: used > 0 ? (point.used - initial.used) / used : 0))
        }
        return Self(window: reading.id, used: used, elapsed: seconds, trace: trace)
    }
}

/// In-flight refreshes may reuse a measurement only within its original
/// account and cycle. Compare every window, including secondary pools.
struct HUDBurnKey: Equatable {
    let provider: HomeProvider
    let account: String
    let readings: [PetStats.Allowance]

    func canDisplay(_ item: PetStats.Allowance, from old: Self) -> Bool {
        guard provider == old.provider, account == old.account,
              let prior = old.readings.first(where: { $0.id == item.id }),
              let reset = item.reset, reset == prior.reset,
              let before = prior.remaining, let after = item.remaining, after <= before,
              let date = item.observed, let previous = prior.observed, date >= previous,
              item.direct == prior.direct, !item.estimated, !item.stale else { return false }
        return true
    }
}

struct HUDMetricCard: View {
    let row: HUDItem
    let store: UsageStore
    let options: HUDOptions
    let stats: HUDProviderStats?
    let asOf: Date
    let loaded: Bool
    let motion: Bool
    var glance = false
    var tab: HUDMetric = .quota
    @AppStorage("hud.span", store: AppPreferences.defaults) private var span = HUDSpan.day
    @ViewState private var inspectedCycle: String?
    @ViewState private var burn: (key: HUDBurnKey, values: [String: HUDBurn])?
    @AppStorage("hud.displayEmail", store: AppPreferences.defaults) private var showEmail = false

    private var period: HUDWindowStats? { stats?.periods[span] }
    private var burnKey: HUDBurnKey? {
        guard !glance, tab == .burn, let account = accountID, !row.readings.isEmpty else { return nil }
        return HUDBurnKey(provider: row.provider, account: account, readings: row.readings)
    }
    private var accountID: String? {
        switch row.provider {
        case .chatgpt: store.currentCodexCard?.id
        case .antigravity: store.antigravityQuota?.accountKey
        case .claude: store.account.chatScope
        case .deepseek: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: glance ? 6 : options.compact ? 7 : 10) {
            HStack(spacing: 8) {
                HUDMark(provider: row.provider, size: 21)
                Text(row.provider.label).font(.system(size: 14, weight: .semibold)).fixedSize()
                if options.chrome.showAccount && !options.hideNames {
                    identity.font(.mono(10.5)).foregroundStyle(.secondary).minimumScaleFactor(0.86)
                }
                Spacer(minLength: 0)
                if row.provider == .chatgpt, store.settings.codexEnabled {
                    Button { Task { await store.refreshAccountLimits() } } label: {
                        Group {
                            if store.readingAccountLimits { ProgressView().controlSize(.mini) }
                            else { Image(systemName: "arrow.clockwise") }
                        }.frame(width: 22, height: 22).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(.secondary)
                        .disabled(store.readingAccountLimits || store.verifyingCodexAccount || store.isDemo)
                        .help(tr("核对账户额度")).accessibilityLabel(tr("核对账户额度"))
                } else if row.provider == .deepseek, !store.isDemo, store.settings.hasDeepSeekKey {
                    Button { Task { await store.settings.refreshDeepSeekBalance(manual: true) } } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 22, height: 22).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(.secondary).disabled(store.settings.refreshingDeepSeekBalance)
                        .help(tr("刷新 DeepSeek 余额")).accessibilityLabel(tr("刷新 DeepSeek 余额"))
                }
            }
            if glance {
                glanceValues.frame(height: 56)
            } else {
                Group {
                    switch tab {
                    case .quota: quota
                    case .burn:
                        if row.provider == .deepseek { balanceChanges }
                        else { quota }
                    case .pace: pace
                    case .tokens, .cost: breakdown
                    }
                }
                .animation(motion ? .easeOut(duration: 0.14) : nil, value: tab)
                if tab == .tokens || tab == .cost {
                    Divider().opacity(0.65)
                    trend
                    if tab == .cost { monthComparison }
                    else if let sum = period?.total, sum.requests > 0 { tokenFacts(sum) }
                } else if tab == .pace {
                    hourPulse
                } else if tab == .quota && options.chrome.showUsage {
                    Divider().opacity(0.65)
                    HStack {
                        tile(tr("今日 Token"), Fmt.tokens(stats?.today.total ?? 0))
                        tile(tr("今日请求"), Fmt.exact(stats?.today.requests ?? 0))
                        tile(tr("本月 API 等价"), Fmt.coveredMoney(stats?.month ?? .init()))
                    }
                }
            }
        }
        .font(.system(size: 12)).lineLimit(1)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .environment(\.motionDisabled, !motion)
        .task(id: burnKey) {
            guard let key = burnKey else { burn = nil; return }
            if burn?.key.provider != key.provider || burn?.key.account != key.account {
                burn = nil
                inspectedCycle = nil
            }
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            let now = Date.now
            let history = await store.quotaHistory(for: key.provider,
                interval: DateInterval(start: now.addingTimeInterval(-86400), end: now), hourly: true)
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .utility) {
                var found = [String: HUDBurn]()
                for group in history.series.values {
                    for series in group.values {
                        for item in key.readings {
                            if let value = HUDBurn.measure(series, reading: item, account: key.account) { found[item.id] = value }
                        }
                    }
                }
                return found
            }.value
            if !Task.isCancelled, key == burnKey { burn = (key, result) }
        }
    }

    @ViewBuilder private var identity: some View {
        switch row.provider {
        case .chatgpt:
            if let account = store.currentCodexCard {
                HStack(spacing: 7) {
                    Text(showEmail ? (store.hudEmail ?? account.name) : account.name).truncationMode(.middle)
                    if let plan = account.plan { Text(plan).foregroundStyle(.secondary) }
                    Spacer()
                    Text(tr("当前账户")).foregroundStyle(.secondary)
                }
            } else if !store.verifyingCodexAccount && !store.codexSwitchUnconfirmed, let plan = store.reportedQuotas.first?.snapshot.planLabel {
                Text(plan).foregroundStyle(.secondary)
            }
        case .claude:
            if store.plan.active { Text(store.plan.label).foregroundStyle(.secondary) }
        case .antigravity:
            if let snapshot = store.antigravityQuota {
                HStack {
                    Text(snapshot.sourceLabel)
                    if let tier = snapshot.tier { Text(tier) }
                    Spacer()
                    if let id = snapshot.accountKey { Text(tr("账户 ") + id.prefix(6).uppercased()) }
                }.foregroundStyle(.secondary)
            }
        case .deepseek:
            if let date = store.settings.deepSeekBalanceAt { Text(date, style: .relative).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private func selector<T: Hashable>(_ title: String, value: Binding<T>, choices: [T],
                                                    label: @escaping (T) -> String) -> some View {
        if options.chrome.surface == .glass || options.chrome.surface == .clear {
            GlassSegments(title, selection: value, values: choices, label: label).controlSize(.small)
        } else {
            Picker(title, selection: value) {
                ForEach(choices, id: \.self) { item in Text(label(item)).tag(item) }
            }.labelsHidden().pickerStyle(.segmented).controlSize(.small)
        }
    }

    private var ink: Color { row.provider.vendor?.color ?? Vendor.google.color }

    // Match the exact pool, window and reset before reusing the dashboard
    // estimator. Measured "used" and burn views keep their own semantics.
    private func outlook(_ item: PetStats.Allowance) -> (ReportedQuota, CodexQuota.Window)? {
        guard row.provider == .chatgpt, (glance || tab == .quota), !options.used, item.codex, item.reset != nil else { return nil }
        for report in store.reportedQuotas where report.supportsCodexWork {
            if let window = report.snapshot.windows.first(where: {
                item.id == report.id + "/" + $0.id && item.reset == $0.resetsAt
            }) { return (report, window) }
        }
        return nil
    }

    @ViewBuilder private var glanceValues: some View {
        // Keep the source order even when the tighter window changes.
        let selected = row.readings.first ?? row.quota
        let next = row.readings.first { $0.id != selected?.id }
        HStack(spacing: 12) {
            if let selected {
                face(selected)
            } else {
                Label(row.unavailable, systemImage: "info.circle")
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider().padding(.vertical, 4)
            if let next {
                face(next)
            } else {
                let day = stats?.today ?? Totals()
                VStack(spacing: 4) {
                    if options.chrome.showUsage {
                        fact(tr("今日请求"), Fmt.exact(day.requests))
                    } else {
                        fact(tr("今日 Token"), Fmt.tokens(day.total))
                    }
                    fact(tr("费用"), Fmt.coveredMoney(day))
                    fact(tr("缓存命中率"), day.requests > 0 ? Fmt.percent(day.hitRate) : "—")
                }.frame(maxWidth: .infinity)
            }
        }
    }

    private func fact(_ name: String, _ number: String) -> some View {
        HStack(spacing: 5) {
            Text(name).font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(loaded ? number : "—").font(.mono(11.5, weight: .medium))
        }.minimumScaleFactor(0.76)
    }

    @ViewBuilder private func face(_ item: PetStats.Allowance) -> some View {
        let name = HUDItem.title(item) + (item.remaining == nil ? "" : " " + (options.used ? tr("已用") : tr("剩余")))
        if let (report, window) = outlook(item) {
            CodexQuotaOutlook(report: report, window: window, now: .now, compact: true,
                              explainsForecast: false, menu: true, hudCountdown: options.resetCountdown,
                              hudFaceTitle: name)
                .id(report.snapshot.accountKey)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HUDQuotaFace(title: name, label: HUDItem.number(item, used: options.used),
                         percent: item.remaining.map(options.percent), reset: item.reset,
                         countdown: options.resetCountdown, warningBasis: item.remaining)
        }
    }

    @ViewBuilder private var quota: some View {
        if row.readings.isEmpty {
            Label(row.unavailable, systemImage: "info.circle").foregroundStyle(.secondary).padding(.vertical, 4)
        } else {
            ForEach(row.readings) { item in
                if tab == .burn {
                    consumptionRow(item)
                } else if let (report, window) = outlook(item) {
                    CodexQuotaOutlook(report: report, window: window, now: .now, compact: true,
                                      explainsForecast: false, menu: true, hudCountdown: options.resetCountdown)
                        .id(report.snapshot.accountKey)
                } else {
                    HStack(spacing: 9) {
                        let value = item.remaining ?? 100
                        let color = value <= 10 ? Palette.critical : value <= 30 ? Palette.warning : ink
                        Text(HUDItem.title(item)).font(.mono(11, weight: .semibold))
                            .frame(width: options.panelWidth >= 520 ? 122 : 100, alignment: .leading)
                            .help(HUDItem.title(item))
                        if let remaining = item.remaining {
                            MeterBar(fraction: options.percent(remaining) / 100, color: color)
                                .frame(minWidth: 38)
                        } else { Spacer() }
                        Text(HUDItem.number(item, used: options.used))
                            .font(.mono(16, weight: .semibold)).monospacedDigit()
                            .frame(minWidth: 71, alignment: .trailing)
                            .accessibilityLabel((options.used ? tr("已用") : tr("剩余")) + HUDItem.number(item, used: options.used))
                        if let date = item.reset {
                            if options.resetCountdown {
                                HStack(spacing: 3) {
                                    Image(systemName: "clock.arrow.circlepath").imageScale(.small)
                                    Text(date, style: .relative)
                                }.font(.mono(10.5)).foregroundStyle(.secondary).frame(width: 104, alignment: .trailing)
                                    .help(Fmt.quotaResetText(date))
                            } else {
                                Text(Fmt.quotaResetText(date)).font(.mono(10.5)).foregroundStyle(.secondary).frame(width: 116, alignment: .trailing)
                            }
                        }
                    }.frame(minHeight: 22).minimumScaleFactor(0.8)
                }
            }
            if tab == .burn {
                Text(tr("近 24 小时 · 同一周期内的实测变化")).font(.caption).foregroundStyle(.secondary)
                if let sample = selectedSample, let item = row.readings.first(where: { $0.id == sample.window }) {
                    cycleTrace(sample, title: HUDItem.title(item))
                }
            }
        }
        if row.provider == .chatgpt, let account = store.currentCodexCard,
           let live = store.currentAccountLimits, live.accountKey == account.id, let credits = live.resetCredits {
            HStack {
                Image(systemName: "ticket")
                Text(tr("重置卡 · 可用 \(credits.availableCount) 张"))
            }.foregroundStyle(.secondary)
        }
    }

    private var pace: some View {
        let now = stats?.recent ?? Totals()
        let prior = stats?.prior ?? Totals()
        return HStack {
            tile(tr("近 15 分钟"), Fmt.tokens(now.total / 15) + "/min")
            tile(tr("此前 15 分钟"), Fmt.tokens(prior.total / 15) + "/min")
            tile(tr("请求"), now.requests.formatted())
            tile(tr("缓存命中率"), now.requests == 0 ? "—" : Fmt.percent(now.hitRate))
        }
    }

    @ViewBuilder private var breakdown: some View {
        let sum = period?.total ?? Totals()
        if tab == .cost {
            HStack {
                tile(tr("API 等价金额"), Fmt.coveredMoney(sum))
                tile(tr("缓存节省"), Fmt.coveredMoney(sum, value: sum.saved))
                tile(tr("平均上下文"), Fmt.tokens(sum.avgPrompt))
            }
        } else if !options.compact && loaded && sum.total > 0 {
            TokenComposition(totals: sum)
            if let stats, !stats.models.isEmpty {
                HStack(spacing: 9) {
                    Text(tr("今日") + " · " + tr("主要模型")).font(.mono(10)).foregroundStyle(.secondary)
                    ForEach(stats.models.sorted { ($0.value, $0.key) > ($1.value, $1.key) }.prefix(2), id: \.key) { model in
                        Text(Pricing.displayName(model.key)).truncationMode(.middle)
                        Text(Fmt.tokens(model.value)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }.font(.mono(10.5))
            }
        } else {
            HStack {
                tile(tr("新输入"), Fmt.tokens(sum.input))
                tile(tr("输出"), Fmt.tokens(sum.output))
                tile(tr("缓存读取"), Fmt.tokens(sum.cacheRead))
                tile(tr("缓存写入"), Fmt.tokens(sum.cacheWrite))
            }
        }
    }

    private func tile(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.mono(10)).foregroundStyle(.secondary).help(title)
            Text(loaded ? value : "—").font(.mono(14, weight: .semibold)).monospacedDigit()
        }.minimumScaleFactor(0.72).frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var trend: some View {
        let sum = period?.total ?? Totals()
        let money = tab == .cost || (tab == .burn && row.provider == .deepseek)
        CardHeader(title: money ? tr("费用") : "Token", symbol: Page.trends.symbol) {
            Text(loaded ? (money ? Fmt.coveredMoney(sum) : Fmt.tokens(sum.total)) : "—")
                .font(.mono(15, weight: .semibold)).minimumScaleFactor(0.78)
            selector(tr("用量趋势"), value: $span, choices: HUDSpan.allCases) { $0.label }
                .fixedSize()
        }
        if let period, sum.requests > 0 {
            let peak = period.bins.map { money ? $0.cost : Double($0.total) }.max() ?? 0
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(period.bins.indices, id: \.self) { index in
                    let point = period.bins[index]
                    let value = money ? point.cost : Double(point.total)
                    let offset = TimeInterval(index - span.bins) * span.duration / Double(span.bins)
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(value == 0 ? Color.secondary.opacity(0.18) : ink.opacity(index == span.bins - 1 ? 1 : 0.68))
                            .frame(height: peak > 0 ? max(2, value / peak * 43) : 2)
                    }.frame(maxWidth: .infinity).contentShape(Rectangle())
                        .help(asOf.addingTimeInterval(offset).formatted(date: .abbreviated, time: .shortened)
                              + " · " + Fmt.tokens(point.total) + " tok · " + Fmt.coveredMoney(point))
                }
            }.frame(height: 44)
            HStack {
                Text(tr("请求") + " " + sum.requests.formatted())
                Spacer()
                Text(tr("缓存命中率") + " " + Fmt.percent(sum.hitRate))
                Spacer()
                Text(money ? Fmt.tokens(sum.total) + " tok" : Fmt.coveredMoney(sum))
            }.font(.mono(10.5)).foregroundStyle(.secondary).monospacedDigit().minimumScaleFactor(0.78)
        } else {
            Text(loaded ? tr("暂无记录") : tr("正在读取")).foregroundStyle(.secondary).frame(height: 36)
        }
    }
}

private extension HUDMetricCard {
    func sample(for item: PetStats.Allowance) -> HUDBurn? {
        guard let burn, burnKey?.canDisplay(item, from: burn.key) == true else { return nil }
        return burn.values[item.id]
    }

    var selectedSample: HUDBurn? {
        let samples = row.readings.compactMap { sample(for: $0) }
        return samples.first { $0.window == inspectedCycle } ?? samples.first
    }

    func consumptionRow(_ item: PetStats.Allowance) -> some View {
        let value = sample(for: item)
        let selected = selectedSample?.window == item.id
        let title = HUDItem.title(item)
        return Button { inspectedCycle = item.id } label: {
            HStack(spacing: 8) {
                Image(systemName: selected ? "chart.xyaxis.line" : "circle")
                    .foregroundStyle(selected ? Palette.accent : .secondary)
                    .frame(width: 16)
                Text(title).font(.system(size: 12, weight: .medium)).help(title)
                Spacer(minLength: 2)
                if let value {
                    Text(Fmt.shortDuration(value.elapsed)).foregroundStyle(.secondary)
                    Text(String(format: "%.2f", value.used) + tr(" 个百分点"))
                        .fontWeight(.semibold).monospacedDigit()
                } else {
                    Text(burnKey != nil && burn?.key != burnKey ? tr("正在读取") : tr("样本不足"))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 9).frame(minHeight: 29).minimumScaleFactor(0.8)
            .background(Palette.accent.opacity(selected ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(value == nil)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    func cycleTrace(_ sample: HUDBurn, title: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label(title, systemImage: "flame")
                Spacer()
                Text(tr("额度消耗") + " · " + String(format: "%.2f", sample.used) + tr(" 个百分点"))
                    .foregroundStyle(.secondary)
            }.font(.callout.weight(.medium))
            Canvas { context, size in
                var line = Path()
                for (i, point) in sample.trace.enumerated() {
                    let pixel = CGPoint(x: 2 + (size.width - 4) * point.x, y: 3 + (size.height - 6) * (1 - point.y))
                    if i == 0 { line.move(to: pixel) }
                    else { line.addLine(to: pixel) }
                }
                var fill = line
                fill.addLine(to: CGPoint(x: size.width - 2, y: size.height))
                fill.addLine(to: CGPoint(x: 2, y: size.height))
                fill.closeSubpath()
                context.fill(fill, with: .linearGradient(Gradient(colors: [Palette.accent.opacity(0.26), .clear]),
                                                          startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                context.stroke(line, with: .color(Palette.accent), style: .init(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }.frame(height: options.compact ? 45 : 71)
            HStack {
                Text(tr("近 ") + Fmt.duration(sample.elapsed))
                Spacer()
                Text(String(format: "%.2f", sample.used * 3600 / sample.elapsed) + tr(" 个百分点") + "/h")
            }.font(.mono(10.5)).foregroundStyle(.secondary)
        }
        .monospacedDigit().padding(11).background(.primary.opacity(0.043), in: RoundedRectangle(cornerRadius: 13))
    }

    @ViewBuilder var balanceChanges: some View {
        if let balance = store.settings.deepSeekBalance, store.settings.harnessEnabled {
            ForEach(balance.balance_infos, id: \.currency) { info in
                HStack(alignment: .firstTextBaseline) {
                    Text(info.currencySymbol + info.total_balance).font(.mono(19, weight: .semibold))
                    Text(info.currency).foregroundStyle(.secondary)
                    Spacer()
                    Text(tr("充值 \(info.topped_up_balance)"))
                    Text(tr("赠送 \(info.granted_balance)")).foregroundStyle(.secondary)
                }.monospacedDigit()
            }
            Label(balance.is_available ? tr("账户可用") : tr("账户当前不可用"),
                  systemImage: balance.is_available ? "checkmark.circle" : "xmark.octagon")
        } else { Text(row.unavailable).foregroundStyle(.secondary) }
        Divider()
        if options.chrome.showUsage { trend }
    }

    @ViewBuilder var monthComparison: some View {
        let settings = store.settings
        let book = settings.displayBook
        let plan = settings.planOverride == .auto ? store.plan.plan : settings.planOverride
        if store.pricingIsCurrent {
            let value = SubscriptionValue(provider: row.provider, month: store.month, book: book,
                                          fees: settings.monthlyFees, claudePriceUSD: settings.planPriceUSD,
                                          plan: plan, apiOnly: settings.planOverride == .api)
            HStack(spacing: 7) {
                Label(tr("本月 API 等价"), systemImage: "calendar").foregroundStyle(.secondary)
                Text(loaded ? Fmt.coveredMoney(value.fee == nil ? (stats?.month ?? .init()) : value.amount,
                                                  currency: book.display) : "—").fontWeight(.semibold)
                Spacer(minLength: 0)
                if let fee = value.fee {
                    Text(value.basis == .reference ? tr("套餐参考价") : tr("月费")).foregroundStyle(.secondary)
                    Text(Fmt.money(fee, digits: 2, currency: book.display))
                    if let multiple = value.multiple {
                        Text(multiple > 0 && multiple < 0.01 ? "<0.01×" : String(format: "%.2f×", multiple))
                            .foregroundStyle(Palette.accent).fontWeight(.bold)
                    }
                } else if value.basis == .metered { Text(tr("按量计费")).foregroundStyle(.secondary) }
            }
            .font(.system(size: 11)).monospacedDigit().minimumScaleFactor(0.8).padding(10)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 11))
            .help(tr("本机全部账户 · 按自然月统计") + "\n" +
                tr("倍数按 API 等价金额除以月费计算，已排除 Claude Fast。部分计价时不显示倍数，实际扣费以账单为准。"))
        }
    }

    func tokenFacts(_ sum: Totals) -> some View {
        HStack {
            tile(tr("平均上下文"), Fmt.tokens(sum.avgPrompt))
            tile(tr("思考"), Fmt.tokens(sum.thinking))
            tile(tr("压缩"), Fmt.exact(sum.compactions))
            tile(tr("搜索"), Fmt.exact(sum.webCalls))
        }
    }

    var hourPulse: some View {
        let pulse = stats?.pulse ?? Pulse()
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(tr("近 60 分钟每分钟 Token")).foregroundStyle(.secondary)
                Spacer()
                Text(Fmt.exact(pulse.requestsLastHour) + tr(" 次请求")).fontWeight(.semibold)
            }
            Sparkline(values: pulse.perMinute, color: Palette.accent).frame(height: options.compact ? 30 : 50)
            let sum = stats?.recent ?? Totals()
            HStack {
                tile(tr("平均上下文"), sum.requests > 0 ? Fmt.tokens(sum.avgPrompt) : "—")
                tile(tr("平均耗时"), sum.latencyCount > 0 ? String(format: "%.2f s", sum.avgLatency) : "—")
                tile(tr("输出速度"), sum.latencyCount > 0 ? String(format: "%.1f tok/s", sum.outputSpeed) : "—")
            }
        }
        .padding(10).background(.primary.opacity(0.043), in: RoundedRectangle(cornerRadius: 12))
    }
}
