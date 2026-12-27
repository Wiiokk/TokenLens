import SwiftUI

/// Identity, one or more true windows, and controls. At smaller widths controls move
/// alongside the identity instead of shrinking the meter and the official readout.
struct AllowanceLayout<Identity: View, Rows: View, Controls: View>: View {
    @Environment(\.dashboardColumns) private var columns
    @Environment(\.pixelLength) private var pixel
    @ViewBuilder let identity: () -> Identity
    @ViewBuilder let rows: () -> Rows
    @ViewBuilder let controls: () -> Controls

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                if let columns {
                    identity().padding(.trailing, 12)
                        .frame(width: columns.allowanceLead(pixel: pixel), alignment: .leading)
                } else {
                    identity().frame(maxWidth: 165, alignment: .leading)
                    Divider().frame(height: 26).padding(.horizontal, 15)
                }
                rows()
                controls().padding(.leading, 15)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack { identity(); Spacer(minLength: 6); controls() }
                rows().environment(\.dashboardColumns, nil)
            }
        }
    }
}

struct AntigravityAllowance: View {
    var showsHistory = true
    @ViewState private var historyVisible = false
    @ViewState private var expanded = false
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = max(context.date, Date.now)
            let snapshot = settings.antigravityEnabled ? store.antigravityQuota : nil
            VStack(alignment: .leading, spacing: 8) {
                AllowanceLayout {
                    identity(snapshot, now: now)
                } rows: {
                    if let snapshot, !snapshot.buckets.isEmpty {
                        meters(snapshot, now: now)
                    } else if store.antigravityQuotaError == nil {
                        Text(missingLabel(snapshot)).font(.mono(11)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Spacer(minLength: 0)
                    }
                } controls: {
                    if settings.antigravityEnabled { controls(hasSnapshot: snapshot != nil) }
                }
                if expanded, let snapshot {
                    Divider().opacity(0.5)
                    Text([snapshot.tier, snapshot.sourceLabel, snapshot.observed.formatted(date: .abbreviated, time: .standard)]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.mono(10)).foregroundStyle(.secondary)
                    if snapshot.accountKey == nil {
                        Text(tr("CLI 未上报账户标识，仅读取实测值。")).font(.mono(10)).foregroundStyle(.secondary)
                    }
                }
                if settings.antigravityEnabled, let error = store.antigravityQuotaError {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.mono(10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .interactionMotion(value: expanded)
        }
        .lensSheet(isPresented: $historyVisible) { QuotaHistoryView(provider: .antigravity) }
        .task(id: store.antigravityRefreshInput) { await store.observeAntigravityQuota() }
    }

    private func missingLabel(_ snapshot: AntigravityQuota?) -> String {
        guard settings.antigravityEnabled else { return tr("数据源已关闭") }
        if snapshot != nil { return tr("账户未返回额度窗口") }
        return store.readingAntigravityQuota ? tr("正在读取账户额度…") : tr("暂无额度快照")
    }

    private func identity(_ snapshot: AntigravityQuota?, now: Date) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "gauge.with.dots.needle.33percent").foregroundStyle(Palette.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Antigravity 额度")).font(.mono(11, weight: .semibold))
                if let snapshot {
                    let source = snapshot.source == .usageCommand ? tr("CLI 账户") : tr("CLI 快照")
                    let age = snapshot.observed > now ? tr("时间异常") : LiveStrip.ago(now.timeIntervalSince(snapshot.observed))
                    Text(source + " · " + age).font(.mono(10)).foregroundStyle(.secondary)
                }
            }
        }.fixedSize()
    }

    private func controls(hasSnapshot: Bool) -> some View {
        HStack(spacing: 11) {
            if showsHistory {
                Button { historyVisible = true } label: { Image(systemName: "clock.arrow.circlepath") }
                    .help(tr("查看额度时间线")).accessibilityLabel(tr("额度时间线"))
            }
            if hasSnapshot {
                Button { expanded.toggle() } label: {
                    Label(expanded ? tr("收起") : tr("详情"), systemImage: expanded ? "chevron.up" : "chevron.down")
                }.font(.mono(10)).accessibilityLabel(expanded ? tr("收起额度详情") : tr("展开额度详情"))
            }
            Button { Task { await store.refreshAntigravityQuota() } } label: {
                Group {
                    if store.readingAntigravityQuota { ProgressView().controlSize(.mini) }
                    else { Image(systemName: "arrow.clockwise") }
                }.frame(width: 15, height: 15)
            }
            .disabled(store.readingAntigravityQuota || store.isDemo)
            .help(tr("通过 Antigravity CLI 读取额度")).accessibilityLabel(tr("刷新 Antigravity 额度"))
        }.buttonStyle(.plain).fixedSize()
    }

    @ViewBuilder private func meters(_ snapshot: AntigravityQuota, now: Date) -> some View {
        let buckets = snapshot.buckets
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(stride(from: 0, to: buckets.count, by: 2)), id: \.self) { index in
                if index + 1 < buckets.count {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 16) {
                            meter(snapshot, buckets[index], now: now).frame(minWidth: 172)
                            meter(snapshot, buckets[index + 1], now: now).frame(minWidth: 172)
                        }
                        VStack(alignment: .leading, spacing: 9) {
                            meter(snapshot, buckets[index], now: now)
                            meter(snapshot, buckets[index + 1], now: now)
                        }
                    }
                } else {
                    meter(snapshot, buckets[index], now: now)
                }
            }
        }
    }

    private func meter(_ snapshot: AntigravityQuota, _ item: AntigravityQuota.Bucket, now: Date) -> some View {
        let assessment = store.antigravityQuotaError == nil ? store.antigravityPace.assessment(for: snapshot, bucket: item) : nil
        return AntigravityMeter(snapshot: snapshot, item: item, assessment: assessment, now: now,
                                expanded: expanded, menu: !showsHistory)
            .id([snapshot.accountKey ?? "", snapshot.tier ?? "", item.id, item.window ?? "",
                 item.reset.map { String($0.timeIntervalSince1970) } ?? ""])
    }
}

private struct AntigravityMeter: View {
    @Environment(UsageStore.self) private var store
    let snapshot: AntigravityQuota
    let item: AntigravityQuota.Bucket
    let assessment: AntigravityPace.Assessment?
    let now: Date
    let expanded: Bool
    let menu: Bool

    var body: some View {
        let mode = store.settings.quotaPaceWindow
        let horizons = mode == .automatic ? assessment?.horizons : nil
        let pair = mode == .automatic ? snapshot.pacePair(for: item) : nil
        let dates: [Date?] = [item.reset, pair?.until, snapshot.observed.addingTimeInterval(3600),
                              mode != .long ? assessment?.shortComparison?.validUntil : nil,
                              horizons?.short?.validUntil, horizons?.long?.validUntil,
                              assessment?.lastConsumption.addingTimeInterval(StatusDot.liveWindow)]
        let upcoming = Set(dates.compactMap { $0 }).filter { $0 > now }.sorted()
        TimelineView(.explicit([now] + upcoming)) { context in
            let date = max(context.date, Date.now)
            let placement = pair.flatMap { $0.until > date ? $0.placement : nil } ?? .rotating
            content(at: date, mode: mode, horizons: horizons, placement: placement)
        }
    }

    private func content(at date: Date, mode: QuotaPaceWindow, horizons: QuotaPaceHorizons?,
                         placement: QuotaPacePlacement) -> some View {
        let expired = item.isExpired(at: date)
        let stale = snapshot.isStale(at: date)
        let available = !item.disabled && !expired
        let fraction = available ? item.fraction : nil
        let comparison = assessment?.displayedComparison(at: date, mode: mode)
        let sampling = comparison == nil && assessment?.isSampling(at: date) == true
        let fit = assessment?.fit
        let outcome = fit?.projection(at: date)
        let tint: Color = stale ? .secondary : (fraction ?? 1) <= 0.1 ? Palette.critical :
            (fraction ?? 1) <= 0.3 ? Palette.warning : StatusDot.labelColor
        return VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    readout(available: available, stale: stale, fraction: fraction)
                    if available, let reset = item.reset { resetLabel(reset) }
                }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 3) {
                    readout(available: available, stale: stale, fraction: fraction)
                    if available, let reset = item.reset { resetLabel(reset) }
                }
            }
            if let fraction {
                let observation = stale ? nil : snapshot.historyReadings().percentages.first { $0.window == item.id }
                MeterBar(fraction: fraction, color: tint, height: 3)
                    .quotaPaceTick(observation, remaining: fraction, now: date, details: expanded)
                    .frame(maxWidth: menu ? 192 : 216)
            }
            if available && !stale && (sampling || comparison != nil || outcome != nil) {
                ZStack(alignment: .leading) {
                    if sampling {
                        QuotaSamplingHint(kind: .antigravity, compact: menu)
                    } else {
                        let basis = fit.map {
                            let rate = $0.pointsPerHour.formatted(.number.precision(.fractionLength(0...2)))
                            return tr("按近期加权平均，每小时消耗 ") + rate + tr(" 个百分点")
                        } ?? tr("竖柱显示当前额度池的实测消耗，时间预测需通过回测。")
                        QuotaPaceLine(comparison: comparison, scenario: outcome.map(scenario), now: date,
                                      basis: basis, horizons: horizons, detailHorizons: assessment?.horizons,
                                      placement: placement)
                            .id(mode)
                            .transition(.opacity)
                    }
                }
                .quotaSamplingTransition(active: sampling)
            }
            if expanded, available {
                if item.reset == nil { Text(tr("重置时间未上报")).font(.mono(10)).foregroundStyle(.secondary) }
                if item.fraction != nil, let amount = item.amount {
                    Text(tr("剩余额度数 ") + amount.formatted()).font(.mono(10)).foregroundStyle(.secondary)
                }
                if let fit, !stale {
                    Text(tr("回测 \(fit.checks) 段 · 平均误差 ") + fit.meanError.formatted(.number.precision(.fractionLength(2))) + tr(" 个百分点"))
                        .font(.mono(10)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func resetLabel(_ date: Date) -> some View {
        Text(tr("重置 ") + Fmt.quotaResetText(date)).font(.mono(10)).foregroundStyle(.secondary)
    }

    private func readout(available: Bool, stale: Bool, fraction: Double?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(item.label).font(.mono(11, weight: .semibold))
            if !available {
                Text(item.disabled ? tr("已停用") : tr("已到重置时间 · 待更新")).font(.mono(11)).foregroundStyle(.secondary)
            } else if let fraction {
                RollingNumber(Fmt.quotaPercentage(fraction), value: fraction, counting: Fmt.quotaPercentage)
                    .font(.mono(18, weight: .semibold)).monospacedDigit().layoutPriority(1)
                Text(stale ? tr("历史剩余") : tr("实测剩余")).font(.mono(10)).foregroundStyle(.secondary)
            } else if let amount = item.amount {
                RollingNumber(amount.formatted(), value: amount).font(.mono(18, weight: .semibold))
                Text(stale ? tr("历史剩余数") : tr("剩余额度数")).font(.mono(10)).foregroundStyle(.secondary)
            } else {
                Text(tr("暂无读数")).font(.mono(11)).foregroundStyle(.secondary)
            }
        }
    }

    private func scenario(_ outcome: AntigravityPace.Projection) -> QuotaPaceLine.Scenario {
        switch outcome {
        case .exhausts(let end): .until(end)
        case .remainingAtReset(let remaining): .throughReset(remaining)
        }
    }
}
