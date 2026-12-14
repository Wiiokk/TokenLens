import SwiftUI
import Charts

struct OverviewPage: View {
    @Binding var page: Page
    @Environment(UsageStore.self) private var store

    var body: some View {
        let s = store.snapshot
        ScrollView {
            VStack(spacing: 12) {
                if store.hasLoaded && store.eventCount == 0 {
                    NoDataCard().reveal(0)
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        HeroCard(snapshot: s)
                        CostCard(snapshot: s, goToBudget: { page = .budget })
                            .frame(width: 290)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .reveal(0)

                    Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                        GridRow {
                            let t = s.totals
                            StatTile(label: "输出", value: Fmt.tokens(t.output), numeric: Double(t.output),
                                     caption: "占 " + Fmt.percent(t.share(.output)), color: TokenKind.output.color)
                            StatTile(label: "缓存读取", value: Fmt.tokens(t.cacheRead), numeric: Double(t.cacheRead),
                                     caption: "占 " + Fmt.percent(t.share(.cacheRead)), color: TokenKind.cacheRead.color)
                            StatTile(label: "缓存写入", value: Fmt.tokens(t.cacheWrite), numeric: Double(t.cacheWrite),
                                     caption: "占 " + Fmt.percent(t.share(.cacheWrite)), color: TokenKind.cacheWrite.color)
                            StatTile(label: "缓存命中率", value: Fmt.percent(t.hitRate), numeric: t.hitRate,
                                     caption: "读取 ÷ 输入侧", symbol: "bolt.fill")
                            StatTile(label: "请求", value: Fmt.exact(t.requests), numeric: Double(t.requests),
                                     caption: "每次 " + Fmt.tokens(t.requests > 0 ? t.total / t.requests : 0),
                                     symbol: "arrow.left.arrow.right")
                            StatTile(label: "会话", value: Fmt.exact(s.sessionCount), numeric: Double(s.sessionCount),
                                     caption: "\(s.projects.count) 个项目 · \(s.activeDays) 天", symbol: "bubble.left")
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .reveal(1)

                    HStack(alignment: .top, spacing: 12) {
                        OverviewTrendCard(snapshot: s)
                        VendorSplitCard(snapshot: s).frame(width: 290)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .reveal(2)

                    HStack(alignment: .top, spacing: 12) {
                        TopModelsCard(models: s.models, total: s.totals) { page = .models }
                        RecentSessionsCard(sessions: s.sessions) { page = .sessions }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .reveal(3)
                }
            }
            .padding(16)
        }
    }
}

struct HeroCard: View {
    let snapshot: Snapshot
    @Environment(UsageStore.self) private var store
    @ViewState private var grow: Double = 0

    var body: some View {
        let t = snapshot.totals
        let (number, unit) = Fmt.compactParts(Double(t.total))
        GlassCard(padding: 18) {
            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 7) {
                    Label(snapshot.range.longLabel + " Token 总量", systemImage: "sparkles")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(number)
                            .font(.system(size: 52, weight: .semibold))
                            .contentTransition(.numericText(value: Double(t.total)))
                        Text(unit.isEmpty ? "tokens" : unit)
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    Text(Fmt.exact(t.total) + " tokens · " + Fmt.exact(t.requests) + " 次请求")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                    DeltaChip(current: Double(t.total), previous: snapshot.previous.map { Double($0.total) })
                }
                .fixedSize()

                Spacer(minLength: 0)

                let peak = snapshot.peakBucket
                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 14) {
                        miniStat("峰值", peak.map { Fmt.tokens($0.tokens) } ?? "—")
                        miniStat(snapshot.unit == .hour ? "小时均值" : "活跃日均",
                                 Fmt.tokens(snapshot.activeDays > 0 && snapshot.unit == .day
                                            ? t.total / snapshot.activeDays
                                            : t.total / max(1, snapshot.buckets.filter { $0.tokens > 0 }.count)))
                    }
                    Chart(snapshot.buckets) { b in
                        AreaMark(x: .value("时间", b.date, unit: snapshot.unit), y: .value("Token", Double(b.tokens) * grow))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(LinearGradient(colors: [Palette.accent.opacity(0.26), Palette.accent.opacity(0.02)],
                                                            startPoint: .top, endPoint: .bottom))
                        LineMark(x: .value("时间", b.date, unit: snapshot.unit), y: .value("Token", Double(b.tokens) * grow))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .foregroundStyle(Palette.accent)
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .chartYScale(domain: 0...max(1, Double(peak?.tokens ?? 1)) * 1.08)
                }
                .frame(maxWidth: 460)
                .frame(height: 118)
            }
        }
        .task(id: store.revision) {
            grow = 0
            withAnimation(.spring(response: 1.0, dampingFraction: 0.86).delay(0.1)) { grow = 1 }
        }
    }

    private func miniStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(label).font(.system(size: 10.5)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 13.5, weight: .semibold)).contentTransition(.numericText())
        }
    }
}

/// Cost headline with budget ring.
struct CostCard: View {
    let snapshot: Snapshot
    let goToBudget: () -> Void
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let budget = settings.monthlyBudget
        let m = store.month
        let used = budget > 0 ? m.spent / budget : 0
        GlassCard(padding: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Label(snapshot.range.longLabel + "费用", systemImage: settings.currency == .cny ? "yensign.circle" : "dollarsign.circle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(Fmt.money(snapshot.totals.cost))
                        .font(.system(size: 30, weight: .semibold))
                        .contentTransition(.numericText(value: snapshot.totals.cost))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text("按 API 官方单价估算")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    if snapshot.totals.unpriced > 0 {
                        Label("\(snapshot.totals.unpriced) 次请求未定价", systemImage: "exclamationmark.triangle")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 6)
                BudgetRing(fraction: used, hasBudget: budget > 0)
                    .frame(width: 64, height: 64)
            }
            Divider().opacity(0.5)
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("本月已用").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    Text(Fmt.money(m.spent)).font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text("月底预计").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    Text(Fmt.money(m.forecast)).font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                }
            }
            Button(budget > 0 ? "预算 \(Fmt.money(budget, digits: 0)) · 详情" : "设置月度预算", action: goToBudget)
                .buttonStyle(.glass)
                .controlSize(.small)
        }
    }
}

struct BudgetRing: View {
    let fraction: Double
    let hasBudget: Bool
    @ViewState private var shown = 0.0

    var body: some View {
        let color = fraction >= 1 ? Palette.critical : (fraction >= 0.8 ? Palette.warning : Palette.accent)
        ZStack {
            Circle().stroke(color.opacity(0.15), lineWidth: 7)
            Circle()
                .trim(from: 0, to: hasBudget ? min(1, fraction) * shown : 0)
                .stroke(color, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                if hasBudget {
                    Text(Fmt.percent(fraction, digits: 0)).font(.system(size: 13, weight: .semibold))
                    if fraction >= 0.8 {
                        Image(systemName: fraction >= 1 ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 8)).foregroundStyle(color)
                    }
                } else {
                    Image(systemName: "gauge.with.dots.needle.bottom.0percent").foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { withAnimation(.spring(response: 1.0, dampingFraction: 0.8).delay(0.2)) { shown = 1 } }
        .animation(.spring(response: 0.6, dampingFraction: 0.8), value: fraction)
    }
}

struct OverviewTrendCard: View {
    let snapshot: Snapshot
    @ViewState private var metric: TrendMetric = .tokens

    var body: some View {
        GlassCard {
            CardHeader(title: "用量趋势", subtitle: snapshot.unit == .hour ? "按小时" : "按天", symbol: "chart.bar.xaxis") {
                Picker("指标", selection: $metric) {
                    Text("Token").tag(TrendMetric.tokens)
                    Text("费用").tag(TrendMetric.cost)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 130)
            }
            StackedTrendChart(snapshot: snapshot, metric: metric, stack: metric == .tokens ? .kind : .vendor, height: 190)
        }
    }
}

struct VendorSplitCard: View {
    let snapshot: Snapshot
    @ViewState private var byCost = false
    @ViewState private var hovered: Vendor?

    var body: some View {
        let rows = snapshot.vendors
        let total = byCost ? snapshot.totals.cost : Double(snapshot.totals.total)
        GlassCard {
            CardHeader(title: "来源构成", symbol: "square.stack.3d.up") {
                Picker("口径", selection: $byCost) {
                    Text("Token").tag(false)
                    Text("费用").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 110)
            }
            if rows.isEmpty {
                EmptyHint()
            } else {
                ZStack {
                    Chart(rows) { r in
                        let v = byCost ? r.totals.cost : Double(r.totals.total)
                        SectorMark(angle: .value("值", v),
                                   innerRadius: .ratio(hovered == r.vendor ? 0.6 : 0.66),
                                   outerRadius: .ratio(hovered == r.vendor ? 1 : 0.94),
                                   angularInset: 1.5)
                            .cornerRadius(4)
                            .foregroundStyle(r.vendor.color)
                            .opacity(hovered == nil || hovered == r.vendor ? 1 : 0.35)
                    }
                    .animation(.spring(response: 0.35, dampingFraction: 0.75), value: hovered)
                    .animation(.smooth(duration: 0.4), value: byCost)
                    VStack(spacing: 1) {
                        Text(hovered?.label ?? "缓存命中率").font(.system(size: 10.5)).foregroundStyle(.secondary)
                        if let h = hovered, let r = rows.first(where: { $0.vendor == h }) {
                            let v = byCost ? r.totals.cost : Double(r.totals.total)
                            Text(Fmt.percent(total > 0 ? v / total : 0)).font(.system(size: 19, weight: .semibold))
                        } else {
                            Text(Fmt.percent(snapshot.totals.hitRate)).font(.system(size: 19, weight: .semibold))
                        }
                    }
                    .contentTransition(.numericText())
                    .allowsHitTesting(false)
                }
                .frame(height: 128)

                VStack(spacing: 2) {
                    ForEach(rows) { r in
                        let v = byCost ? r.totals.cost : Double(r.totals.total)
                        HStack(spacing: 7) {
                            Swatch(color: r.vendor.color)
                            Text(r.vendor.label).font(.system(size: 11.5))
                            Spacer()
                            Text(byCost ? Fmt.money(v) : Fmt.compact(v)).font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            Text(Fmt.percent(total > 0 ? v / total : 0))
                                .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .trailing)
                        }
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(hovered == r.vendor ? 0.07 : 0)))
                        .onHover { hovered = $0 ? r.vendor : (hovered == r.vendor ? nil : hovered) }
                    }
                }
            }
        }
    }
}

struct TopModelsCard: View {
    let models: [ModelRow]
    let total: Totals
    let more: () -> Void

    var body: some View {
        GlassCard {
            CardHeader(title: "模型排行", symbol: "cpu") {
                Button("全部", action: more).buttonStyle(.glass).controlSize(.small)
            }
            if models.isEmpty {
                EmptyHint()
            } else {
                VStack(spacing: 10) {
                    ForEach(models.prefix(5)) { m in
                        let share = total.total > 0 ? Double(m.tokens) / Double(total.total) : 0
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 7) {
                                Swatch(color: m.color)
                                Text(m.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                Text(m.vendor.label).font(.system(size: 10)).foregroundStyle(.secondary)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                                Spacer()
                                Text(Fmt.tokens(m.tokens)).font(.system(size: 12, weight: .semibold).monospacedDigit())
                                Text(m.priced ? Fmt.money(m.cost) : "未定价")
                                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                                    .frame(width: 70, alignment: .trailing)
                            }
                            MeterBar(fraction: share, color: m.color, height: 4)
                        }
                    }
                }
            }
        }
    }
}

struct RecentSessionsCard: View {
    let sessions: [SessionRow]
    let more: () -> Void
    @ViewState private var hovered: String?

    var body: some View {
        GlassCard {
            CardHeader(title: "最近会话", symbol: "bubble.left.and.text.bubble.right") {
                Button("全部", action: more).buttonStyle(.glass).controlSize(.small)
            }
            if sessions.isEmpty {
                EmptyHint()
            } else {
                VStack(spacing: 1) {
                    ForEach(sessions.prefix(5)) { s in
                        HStack(spacing: 8) {
                            Image(systemName: s.vendor.symbol)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(s.vendor.color))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(s.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Text("\(s.project) · \(s.client.rawValue) · \(s.end.formatted(.relative(presentation: .named)))")
                                    .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(Fmt.tokens(s.tokens)).font(.system(size: 12, weight: .semibold).monospacedDigit())
                                Text(Fmt.money(s.cost)).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 6).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(hovered == s.id ? 0.06 : 0)))
                        .onHover { hovered = $0 ? s.id : (hovered == s.id ? nil : hovered) }
                    }
                }
            }
        }
    }
}

struct NoDataCard: View {
    var body: some View {
        GlassCard(padding: 36) {
            VStack(spacing: 10) {
                Image(systemName: "tray").font(.system(size: 32)).foregroundStyle(.secondary)
                Text("还没有找到用量记录").font(.title3.weight(.semibold))
                Text("Token Lens 读取 Claude Code（~/.claude/projects）与 Codex（~/.codex/sessions）的本地记录。可以在「数据源」或设置里调整路径。")
                    .font(.system(size: 12.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
    }
}
