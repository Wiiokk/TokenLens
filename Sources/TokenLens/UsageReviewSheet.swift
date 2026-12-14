import SwiftUI

struct UsageReviewSheet: View {
    enum Section: String, CaseIterable {
        case cost = "费用复盘", modes = "档位对比", year = "年度足迹"
    }
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var data: UsageInsights?
    @ViewState private var model: String?
    @ViewState private var refreshing = true
    @ViewState private var refresh = 0
    @ViewState private var tab: Section = .cost

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                GlassSegments(tr("复盘内容"), selection: $tab, values: Section.allCases, label: { localizedLabel($0.rawValue) })
                    .fixedSize()
                Spacer()
                if refreshing { ProgressView().controlSize(.small) }
                Button { refresh += 1 } label: { Image(systemName: "arrow.clockwise").frame(width: 22, height: 22) }
                    .accessibilityLabel(tr("更新复盘")).disabled(refreshing || store.appliedRevision != store.revision)
                Button(tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let data {
                HStack {
                    Text(data.scope + " · " + (tab == .year ? tr("\(data.year.year) 年") : Fmt.span(data.interval)))
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    if tab == .modes {
                        Picker(tr("模型"), selection: $model) {
                            Text(tr("全部模型")).tag(String?.none)
                            ForEach(Set(data.modes.keys.map(\.model)).sorted(), id: \.self) {
                                Text(Pricing.displayName($0)).tag(String?.some($0))
                            }
                        }.fixedSize()
                    }
                }
                ScrollView {
                    LazyVStack(spacing: 10) {
                        switch tab {
                        case .cost: costs(data)
                        case .modes: modes(data)
                        case .year: year(data.year, currency: data.currency)
                        }
                    }.padding(2)
                }.id(tab).interactionMotion(value: tab)
            } else if refreshing {
                ProgressView(tr("正在核对用量…")).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(tr("账本正在更新"), systemImage: "arrow.clockwise",
                                       description: Text(tr("更新完成后可重新生成复盘。")))
            }
        }
        .padding(18).frame(width: 704, height: 554)
        // Keep the comparison frozen while it is being read. A live pulse must
        // not trigger a year-long aggregation every second.
        .task(id: refresh) {
            refreshing = true
            let snapshot = await store.reviewUsage()
            guard !Task.isCancelled else { return }
            data = snapshot
            model = nil
            refreshing = false
        }
    }

    @ViewBuilder private func costs(_ data: UsageInsights) -> some View {
        let current = data.current
        let previous = data.previous
        if current.totals.requests == 0 {
            EmptyHint(text: tr("这段时间没有用量"))
        } else {
            GlassCard {
                CardHeader(title: tr("API 等价金额"), symbol: "sum")
                HStack(alignment: .firstTextBaseline) {
                    Text(Fmt.coveredMoney(current.totals, digits: 2, currency: data.currency))
                        .font(.mono(24, weight: .semibold))
                    Spacer()
                    if data.canCompare {
                        Text(tr("较上一等长时段 ") + delta(current.totals.cost - previous.totals.cost, data.currency))
                    } else if current.totals.unpriced > 0 || previous.totals.unpriced > 0 {
                        Text(tr("本期 \(current.totals.unpriced) 条待核 · 上期 \(previous.totals.unpriced) 条待核"))
                    } else { Text(tr("上期无记录")) }
                }.font(.callout).foregroundStyle(.secondary)
                ForEach(CostCategory.allCases) { category in
                    let amount = current.components[category] ?? 0
                    let last = previous.components[category] ?? 0
                    if amount > 0 || (data.canCompare && last > 0) {
                        HStack {
                            Text(category.label).frame(width: 100, alignment: .leading)
                            ProgressView(value: min(1, amount / max(0.000001, current.totals.cost)))
                                .tint(Palette.accent).accessibilityLabel(category.label)
                            Text(Fmt.money(amount, currency: data.currency)).frame(minWidth: 96, alignment: .trailing)
                            if data.canCompare {
                                Text(delta(amount - last, data.currency)).foregroundStyle(.secondary)
                                    .frame(minWidth: 96, alignment: .trailing)
                            }
                        }.monospacedDigit()
                    }
                }
                if data.canCompare {
                    Divider()
                    change(tr("模型"), current.byModel, previous.byModel, data.currency, isModel: true)
                    change(tr("项目"), current.byProject, previous.byProject, data.currency)
                }
            }
            GlassCard {
                CardHeader(title: tr("用量线索"), symbol: "magnifyingglass")
                LabeledContent(tr("请求记录"), value: tr("\(current.totals.requests) 条"))
                LabeledContent(tr("平均上下文"), value: Fmt.tokens(current.totals.avgPrompt))
                if current.totals.promptSum > 0 {
                    LabeledContent(tr("缓存读取占输入"), value: Fmt.percent(current.totals.hitRate))
                }
                forExpense(tr("加速档请求"), current.accelerated, currency: data.currency)
                forExpense(tr("子代理请求"), current.child, currency: data.currency)
                if current.retries > 0 { LabeledContent(tr("关联重试"), value: tr("\(current.retries) 次")) }
                if current.blocked > 0 { LabeledContent(tr("本地拦截的联网调用"), value: tr("\(current.blocked) 次")) }
                ForEach(current.cacheIssues.keys.sorted(), id: \.self) { reason in
                    LabeledContent(tr("缓存 · ") + RequestMode.cacheLabel(reason), value: tr("\(current.cacheIssues[reason] ?? 0) 次"))
                }
                if current.missed > 0 { LabeledContent(tr("估计漏读"), value: Fmt.tokens(current.missed) + " tok") }
                if current.pendingTokens > 0 { LabeledContent(tr("未归因"), value: Fmt.tokens(current.pendingTokens) + " tok") }
            }.monospacedDigit()
            if data.comparable > 0 {
                GlassCard {
                    CardHeader(title: tr("同批请求比价"), subtitle: tr("按当前汇率 · 有两份完整价格的 \(data.comparable) 条记录"), symbol: "clock")
                    LabeledContent(tr("请求时本机记录的价表"), value: Fmt.money(data.historical, currency: data.currency))
                    LabeledContent(tr("按当前价表回算"), value: Fmt.money(data.revalued, currency: data.currency))
                }
            }
        }
    }

    @ViewBuilder private func forExpense(_ label: String, _ amount: PricedAmount, currency: Currency) -> some View {
        if amount.pricedRecords > 0 || amount.unpriced > 0 {
            let known = amount.entirelyUnpriced ? "" : Fmt.money(amount.value, currency: currency)
            LabeledContent(label, value: amount.unpriced == 0 ? known : tr("\(known)  \(amount.unpriced) 条待核"))
        }
    }

    private func delta(_ amount: Double, _ currency: Currency) -> String {
        (amount < 0 ? "−" : amount > 0 ? "+" : "") + Fmt.money(abs(amount), currency: currency)
    }

    @ViewBuilder private func change(_ label: String, _ now: [String: Double], _ prior: [String: Double],
                                     _ currency: Currency, isModel: Bool = false) -> some View {
        let keys = Set(now.keys).union(prior.keys)
        let values = keys.map { ($0, (now[$0] ?? 0) - (prior[$0] ?? 0)) }
        if let best = values.max(by: { abs($0.1) < abs($1.1) }), abs(best.1) > 0.00001 {
            LabeledContent(label + tr("变化最大 · ") + (isModel ? Pricing.displayName(best.0) : best.0),
                           value: delta(best.1, currency))
        }
    }

    @ViewBuilder private func modes(_ data: UsageInsights) -> some View {
        let groups = data.modes.keys.filter { model == nil || $0.model == model }.sorted {
            let a = data.modes[$0]?.totals.requests ?? 0, b = data.modes[$1]?.totals.requests ?? 0
            return a == b ? ($0.model, $0.label, $0.client.short) < ($1.model, $1.label, $1.client.short) : a > b
        }
        if groups.isEmpty { EmptyHint(text: tr("暂无响应记录")) }
        ForEach(groups, id: \.self) { key in
            if let sample = data.modes[key] {
                let totals = sample.totals
                GlassCard {
                    HStack {
                        Text(Pricing.displayName(key.model)).font(.headline)
                        Text(key.client.short).foregroundStyle(.secondary)
                        Spacer()
                        Text(key.label).fontWeight(.medium)
                    }
                    HStack(spacing: 20) {
                        stat(tr("请求"), tr("\(totals.requests) 次"))
                        stat(tr("平均费用"), sample.meanCost.map { Fmt.billingMoney($0, currency: data.currency) } ?? tr("待核"))
                        stat(tr("缓存命中"), totals.promptSum > 0 ? Fmt.percent(totals.hitRate) : "—")
                        stat(tr("首 Token"), sample.turns > 0 ? String(format: "%.2f s", sample.firstTokenMs / Double(sample.turns) / 1000) : "—")
                            .help(tr("有等待记录的 \(sample.turns) 个回合，每回合只计一次"))
                        stat(tr("输出速度"), totals.latencyCount > 0 ? String(format: "%.1f tok/s", totals.outputSpeed) : "—")
                            .help(tr("含等待和思考，\(totals.latencyCount) 条有耗时记录"))
                    }
                }
            }
        }
    }

    @ViewBuilder private func year(_ y: YearProgress, currency: Currency) -> some View {
        GlassCard {
            CardHeader(title: tr("这一年的进展"), symbol: "calendar")
            HStack {
                stat(tr("活跃天数"), tr("\(y.activeDays) 天"))
                stat(tr("最长连续"), tr("\(y.longestRun) 天"))
                stat(tr("有活动的项目"), tr("\(y.projects.count) 个"))
                stat(tr("项目里程碑"), tr("\(y.milestones.count) 个"))
            }
            if let best = y.bestCacheDay {
                Divider()
                LabeledContent(tr("缓存命中最高 · 每天至少 10 次请求"), value: best.date.formatted(.dateTime.month().day()) + "  " + Fmt.percent(best.share))
            }
            if let budget = y.budget, y.closedMonths > 0 {
                LabeledContent(tr("按当前月预算 ") + Fmt.money(budget, currency: currency) + tr(" 回算 · 已结束且可完整计价的月份"),
                               value: "\(y.withinBudget) / \(y.closedMonths)")
            }
        }
        if !y.milestones.isEmpty {
            GlassCard {
                CardHeader(title: tr("项目里程碑"), symbol: "flag")
                ForEach(y.milestones) { milestone in
                    HStack {
                        Text(milestone.date.formatted(.dateTime.month().day())).foregroundStyle(.secondary)
                        Text(store.projectCatalog.label(milestone.projectID))
                        Text(milestone.title).fontWeight(.medium).lineLimit(2)
                        Spacer()
                        Text(localizedLabel(milestone.origin.rawValue)).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.mono(14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.86)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension RequestMode {
    static func cacheLabel(_ reason: String) -> String {
        switch reason {
        case "previous_message_not_found": tr("未找到上一条消息")
        case "messages_changed": tr("消息变化")
        case "tools_changed": tr("工具清单变化")
        case "system_changed": tr("系统指令变化")
        case "model_changed": tr("模型变化")
        default: tr("原因未识别")
        }
    }
}
