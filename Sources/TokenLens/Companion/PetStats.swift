import SwiftUI

/// Only display aggregates cross into the pet. Never retain ledger rows, workspace
/// names, session titles, account labels, credentials or message text.
struct PetStats: Equatable {
    struct Part: Equatable, Identifiable {
        let id: String
        let name: String
        let tokens: Int
    }

    struct Allowance: Equatable, Identifiable {
        let id: String
        let pool: String
        let label: String
        let remaining: Double?
        let reset: Date?
        let observed: Date?
        let direct: Bool
        let stale: Bool
        let codex: Bool
        var origin: String?
        var estimated = false
        var estimatedReset = false
        // Absolute CLI amounts and monetary balances never become percentages.
        var amount: String?

        var source: String { origin ?? (direct ? "账户直读" : "本机快照") }
        var title: String {
            let name = localizedLabel(label)
            return pool.isEmpty ? name : pool + " · " + name
        }
    }

    var loaded = false
    var scope = UsageScope.all
    var totals = Totals()
    var models: [Part] = []
    var clients: [Part] = []
    var threadTokens: Int?
    var latestTokens: Int?
    var allowances: [Allowance] = []
    var quotaMessage = "暂无有效额度读数"

    var total: Int { totals.total }
    var requests: Int { totals.requests }
    /// Alerts only apply to a fresh Codex-capable pool. A separate ChatGPT
    /// allowance is never combined with Codex or converted into a token count.
    var remainingPercent: Double? {
        allowances.filter { $0.codex && !$0.stale }.compactMap(\.remaining).min()
    }

    var composition: [Part] {
        [("新输入", totals.input), ("缓存读取", totals.cacheRead), ("缓存写入", totals.cacheWrite), ("输出", totals.output)]
            .map { Part(id: $0.0, name: localizedLabel($0.0), tokens: $0.1) }
            .filter { $0.tokens > 0 }
    }

    /// A quota tick or opening this tab should not rescan today's requests. Only
    /// cache aggregates, never the ledger or quota responses. Each PetModel owns
    /// its own cache so a different store cannot reuse these numbers.
    @MainActor final class Cache {
        fileprivate struct Key: Equatable {
            let generation: Int
            let updated: Date?
            let scope: UsageScope
            let day: Date
            let enabled: Set<Client>
            let thread: String?
            let upperBound: Int
        }
        fileprivate var key: Key?
        fileprivate var totals: PetStats?
        func clear() { key = nil; totals = nil }
    }

    /// The same in-memory snapshot used for exports holds the sorted, deduplicated
    /// scoped ledger even when the dashboard is showing a different date range.
    /// No CSV is generated and the abbreviated nine-row feed is never used.
    @MainActor static func read(from store: UsageStore, threadID: String? = nil, now: Date = .now,
                                cache: Cache? = nil) -> Self {
        let settings = store.settings
        let scope = store.scope
        var result = Self(scope: scope)
        if store.hasLoaded, store.snapshot.client == scope.client, store.snapshot.vendor == scope.vendor,
            case .range(let events, _, _, _) = store.rangeExport()
        {
            let enabled = Set(
                Client.allCases.filter { client -> Bool in
                    if store.isDemo { return true }
                    switch client {
                    case .codex: return settings.codexEnabled
                    case .claudeCode: return settings.claudeEnabled
                    case .chat: return settings.chatEnabled
                    case .harness: return settings.harnessEnabled
                    case .antigravity: return settings.antigravityEnabled
                    }
                })
            let key = Cache.Key(generation: store.analysisGeneration, updated: store.lastUpdated,
                                scope: scope, day: Calendar.current.startOfDay(for: now),
                                enabled: enabled, thread: threadID,
                                upperBound: events.partitioningIndex { $0.date > now })
            if cache?.key == key, let previous = cache?.totals {
                result = previous
            } else {
                result = Self.today(events: events, scope: scope, enabled: enabled, threadID: threadID, now: now)
                cache?.key = key
                cache?.totals = result
            }
        } else {
            cache?.clear()
        }

        result.updateProviderAllowance(from: store, now: now)
        return result
    }

    /// Read only the dashboard's existing snapshot, independently of the ledger cache.
    @MainActor mutating func updateProviderAllowance(from store: UsageStore, now: Date) {
        allowances = []
        quotaMessage = "暂无有效额度读数"
        let settings = store.settings
        switch scope {
        case .all, .vendor(.openai):
            if !settings.codexEnabled {
                quotaMessage = "Codex 数据源已关闭"
            } else if store.verifyingCodexAccount || store.codexSwitchUnconfirmed {
                quotaMessage = "正在核对当前账户，额度暂不显示"
            } else {
                updateAllowances(store.reportedQuotas, now: now)
            }
        case .vendor(.anthropic):
            guard settings.claudeEnabled || settings.chatEnabled else {
                quotaMessage = "Claude 数据源已关闭"
                return
            }
            updateClaude(store.plan, now: now)
        case .antigravity:
            guard settings.antigravityEnabled else {
                quotaMessage = "Antigravity 数据源已关闭"
                return
            }
            if let snapshot = store.antigravityQuota { updateAntigravity(snapshot, now: now) }
        case .vendor(.deepseek):
            quotaMessage = "暂无 DeepSeek 余额读数"
            if let balance = settings.deepSeekBalance {
                updateBalance(balance, at: settings.deepSeekBalanceAt, failed: settings.deepSeekError != nil, now: now)
            }
        case .vendor(.google), .vendor(.other):
            quotaMessage = "该来源暂未提供独立额度"
        }
    }

    mutating func updateClaude(_ plan: PlanStatus, now: Date) {
        allowances = []
        guard plan.active else {
            quotaMessage = "暂无 Claude 套餐额度"
            return
        }
        for (id, label, entry, known) in [("session", "5 小时", plan.session, true), ("week", "每周", plan.week, plan.weekResetKnown)] {
            guard let window = entry, let share = window.share, share.isFinite, share >= 0,
                  window.source != .none else { continue }
            let measured = window.source == .official
            if window.end.map({ $0 <= now }) == true {
                quotaMessage = "额度窗口已重置，等待新读数"
                continue
            }
            if measured {
                guard let date = plan.officialAt, (0..<3600).contains(now.timeIntervalSince(date)) else {
                    quotaMessage = "Claude 实测已过期，等待新读数"
                    continue
                }
            } else if window.start > now { continue }
            allowances.append(Allowance(
                id: "claude/" + id, pool: "Claude", label: label, remaining: max(0, 100 - 100 * share),
                reset: known ? window.end : nil, observed: measured ? plan.officialAt : nil,
                direct: measured, stale: false, codex: false, origin: measured ? "官方实测" : "本机估算",
                estimated: !measured, estimatedReset: measured && plan.officialFromDesktop))
        }
    }

    mutating func updateAntigravity(_ snapshot: AntigravityQuota, now: Date) {
        allowances = []
        guard snapshot.observed <= now else { return }
        for bucket in snapshot.buckets where !bucket.disabled && !bucket.isExpired(at: now) {
            let percent = bucket.fraction.flatMap { (0...1).contains($0) ? $0 * 100 : nil }
            let amount = bucket.amount.flatMap { $0.isFinite && $0 >= 0 ? $0.formatted() : nil }
            guard percent != nil || amount != nil else { continue }
            allowances.append(Allowance(
                id: "antigravity/" + bucket.id, pool: "", label: bucket.label, remaining: percent,
                reset: bucket.reset, observed: snapshot.observed, direct: snapshot.source == .usageCommand,
                stale: snapshot.isStale(at: now), codex: false, origin: snapshot.sourceLabel, amount: amount))
        }
    }

    mutating func updateBalance(_ balance: DeepSeekBalance, at date: Date?, failed: Bool, now: Date) {
        allowances = []
        guard date.map({ $0 <= now }) ?? true else { return }
        for info in balance.balance_infos where Double(info.total_balance)?.isFinite == true {
            allowances.append(Allowance(
                id: "deepseek/" + info.currency, pool: "DeepSeek", label: info.currency, remaining: nil,
                reset: nil, observed: date, direct: true, stale: failed || date == nil, codex: false,
                origin: balance.is_available ? "账户可用" : "账户不可用", amount: info.total_balance))
        }
    }

    static func today(
        events: [UsageEvent], scope: UsageScope, enabled: Set<Client>,
        threadID: String?, now: Date
    ) -> Self {
        let start = Calendar.current.startOfDay(for: now)
        let lower = events.partitioningIndex { $0.date >= start }
        let upper = events.partitioningIndex { $0.date > now }
        let thread = threadID?.lowercased()
        var result = Self(loaded: true, scope: scope)
        var models: [String: Int] = [:]
        var clients: [Client: Int] = [:]
        for index in lower..<upper {
            let event = events[index]
            guard enabled.contains(event.client),
                scope.client == nil || scope.client == event.client,
                scope.vendor == nil || scope.vendor == event.vendor
            else { continue }
            result.totals.add(event, cost: nil)
            models[event.model, default: 0] += event.total
            clients[event.client, default: 0] += event.total
            if let thread, !thread.isEmpty, event.client == .codex, event.sessionId.lowercased() == thread {
                result.threadTokens = (result.threadTokens ?? 0) + event.total
            }
            if event.kind == .request { result.latestTokens = event.total }
        }
        func ranked(_ parts: [Part]) -> [Part] {
            parts.filter { $0.tokens > 0 }.sorted { a, b in
                a.tokens == b.tokens ? a.id < b.id : a.tokens > b.tokens
            }
        }
        result.models = ranked(
            models.map {
                Part(id: $0.key, name: $0.key.isEmpty ? "未记录模型" : Pricing.displayName($0.key), tokens: $0.value)
            })
        result.clients = ranked(clients.map { Part(id: $0.key.rawValue, name: $0.key.rawValue, tokens: $0.value) })
        return result
    }

    mutating func updateAllowances(_ reports: [ReportedQuota], now: Date) {
        allowances = []
        for report in reports where report.supportsCodexWork || report.id == "chatgpt" {
            let reading = report.snapshot
            guard reading.observedAt <= now else { continue }
            for window in reading.windows where !window.expired(at: now) && (0...100).contains(window.usedPercent)
            {
                let name: String
                switch window.minutes {
                case 10_080: name = "每周"
                case 300: name = "5 小时"
                default: name = window.label
                }
                allowances.append(
                    Allowance(
                        id: report.id + "/" + window.id,
                        pool: report.isShared ? "共享" : (report.id == "chatgpt" ? "ChatGPT" : "Codex"),
                        label: name, remaining: window.remainingPercent, reset: window.resetsAt,
                        observed: reading.observedAt, direct: report.direct, stale: reading.stale(at: now),
                        codex: report.supportsCodexWork))
            }
        }
        if allowances.isEmpty && reports.contains(where: { $0.snapshot.windows.contains { $0.expired(at: now) } })
        {
            quotaMessage = "额度窗口已重置，等待新读数"
        }
    }
}

struct PetUsageRow: View {
    let row: PetStats.Part
    let total: Int

    var body: some View {
        let share = Double(row.tokens) / Double(max(1, total))
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(row.name).font(.system(size: 12, weight: .medium))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Text(Fmt.tokens(row.tokens)).font(.mono(12, weight: .semibold))
                    Text(Fmt.percent(share)).font(.mono(11)).foregroundStyle(.secondary)
                        .frame(minWidth: 42, alignment: .trailing)
                }
                .fixedSize()
            }
            MeterBar(fraction: share, color: PetInk.accent)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .help(row.id + " · " + Fmt.exact(row.tokens) + " Token · " + Fmt.percent(share))
    }
}

struct PetStatsView: View {
    let stats: PetStats
    private enum Grouping: String, CaseIterable {
        case model = "模型"
        case client = "客户端"
        case composition = "构成"
    }
    @ViewState private var grouping = Grouping.model
    @ViewState private var expanded = false

    private var parts: [PetStats.Part] {
        switch grouping {
        case .model: stats.models
        case .client: stats.clients
        case .composition: stats.composition
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            summary
            quota
            breakdown
        }
        .privacySensitive()
        .onChange(of: grouping) { expanded = false }
        .onChange(of: stats.scope) { expanded = false }
    }

    private var summary: some View {
        GlassCard(spacing: 12) {
            HStack(spacing: 10) {
                metric(tr("Token 总量"), Fmt.tokens(stats.total), primary: true)
                    .help(stats.loaded ? tr("\(Fmt.exact(stats.total)) Token，含缓存读写") : tr("正在读取今日用量"))
                Divider().frame(height: 30)
                metric(tr("请求"), Fmt.exact(stats.requests))
                metric(tr("缓存命中"), stats.total > stats.totals.output ? Fmt.percent(stats.totals.hitRate) : "—")
            }
            if let n = stats.threadTokens ?? stats.latestTokens {
                Divider()
                ReadoutRow(key: stats.threadTokens == nil ? tr("最近请求") : tr("当前会话今日"),
                           value: Fmt.tokens(n) + " Token", color: PetInk.accent)
                    .help(Fmt.exact(n) + " Token")
            }
        }
    }

    private func metric(_ label: String, _ value: String, primary: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(stats.loaded ? value : "—")
                .font(.mono(primary ? 24 : 19, weight: .semibold))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
                .frame(height: 29, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var breakdown: some View {
        let rows = parts
        return GlassCard(spacing: 12) {
            CardHeader(title: tr("用量分布"), symbol: "chart.bar.fill") {
                GlassSegments(tr("用量分组"), selection: $grouping, values: Grouping.allCases, label: { localizedLabel($0.rawValue) })
                    .controlSize(.small).fixedSize()
            }
            if rows.isEmpty {
                Text(stats.loaded ? tr("今天还没有用量记录") : tr("正在读取今日用量…"))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(rows.prefix(expanded ? rows.count : 5)) { row in
                    PetUsageRow(row: row, total: stats.total)
                }
                if rows.count > 5 {
                    Button(expanded ? tr("收起") : tr("展开全部 \(rows.count) 项")) { expanded.toggle() }
                        .buttonStyle(LensActionStyle()).controlSize(.small)
                } else if rows.count == 1 && grouping != .composition {
                    Divider()
                    HStack(spacing: 8) {
                        detail(tr("新输入"), stats.totals.input)
                        detail(tr("缓存读写"), stats.totals.cacheRead + stats.totals.cacheWrite)
                        detail(tr("输出"), stats.totals.output)
                    }
                }
            }
        }
    }

    private func detail(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).foregroundStyle(.secondary).font(.caption)
            Text(Fmt.tokens(value)).font(.mono(12, weight: .medium))
        }
        .frame(maxWidth: .infinity, alignment: .leading).help(Fmt.exact(value) + " Token")
        .accessibilityElement(children: .combine)
    }

    private var quota: some View {
        let balance = stats.scope == .vendor(.deepseek)
        return GlassCard(spacing: 12) {
            CardHeader(title: balance ? tr("账户余额") : tr("额度剩余"),
                       symbol: balance ? "creditcard" : "gauge.with.dots.needle.33percent")
            if stats.allowances.isEmpty {
                Text(localizedLabel(stats.quotaMessage)).font(.callout).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 268), spacing: 20)], spacing: 16) {
                    ForEach(stats.allowances) { meter in
                        allowance(meter, balance: balance)
                    }
                }
            }
        }
    }

    private func allowance(_ meter: PetStats.Allowance, balance: Bool) -> some View {
        let color: Color = meter.stale ? .secondary : ((meter.remaining ?? 100) <= 20 ? PetInk.amber : PetInk.accent)
        let source = localizedLabel(meter.source) + (meter.observed.map { " · " + Fmt.quotaResetText($0) } ?? "")
        let prefix = meter.estimated ? "≈" : ""
        let value = meter.remaining.map { Fmt.quotaPercentage($0 / 100) } ?? meter.amount ?? "—"
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(meter.title).font(.system(size: 12, weight: .medium)).lineLimit(2)
                Spacer(minLength: 0)
                Text(meter.stale ? tr("上次 \(value)") : prefix + value).font(.mono(17, weight: .semibold))
                    .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
            }
            if let remaining = meter.remaining {
                MeterBar(fraction: remaining / 100, color: color, height: 5).accessibilityHidden(true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    Text(source).fixedSize()
                    Spacer(minLength: 0)
                    if !balance { resetText(meter).fixedSize() }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(source)
                    if !balance { resetText(meter) }
                }
            }
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func resetText(_ meter: PetStats.Allowance) -> Text {
        guard let reset = meter.reset else { return Text(tr("未报重置时间")) }
        return Text((meter.estimatedReset ? tr("预计重置 ") : tr("重置 ")) + Fmt.quotaResetText(reset))
    }
}
