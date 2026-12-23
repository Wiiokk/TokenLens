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
        var title: String { pool.isEmpty ? label : pool + " · " + label }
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
            .map { Part(id: $0.0, name: $0.0, tokens: $0.1) }
            .filter { $0.tokens > 0 }
    }

    /// A quota tick or opening the card should not rescan today's requests. Only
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

struct PetStatsView: View {
    let stats: PetStats
    private enum Grouping: String, CaseIterable {
        case model = "模型"
        case client = "客户端"
        case composition = "构成"
    }
    @ViewState private var grouping = Grouping.model
    private let ink = Color.primary
    private let muted = Color.secondary
    private let jade = PetInk.jade
    private let amber = PetInk.amber

    private var parts: [PetStats.Part] {
        switch grouping {
        case .model: stats.models
        case .client: stats.clients
        case .composition: stats.composition
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                metric("今日 Token · " + stats.scope.label, Fmt.tokens(stats.total), width: 152, big: true)
                    .help("今日累计 " + Fmt.exact(stats.total) + " Token，含缓存读写")
                metric("请求", Fmt.exact(stats.requests), width: 72)
                metric(
                    "缓存命中", stats.total > stats.totals.output ? Fmt.percent(stats.totals.hitRate) : "—", width: 88)
            }
            HStack(spacing: 2) {
                ForEach(Grouping.allCases, id: \.self) { item in
                    Button {
                        grouping = item
                    } label: {
                        Text(item.rawValue).font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 8).frame(height: 23)
                            .foregroundStyle(grouping == item ? PetInk.card : muted)
                            .background(grouping == item ? PetInk.accent : .clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(grouping == item ? .isSelected : [])
                }
                Spacer(minLength: 2)
                if let n = stats.threadTokens ?? stats.latestTokens {
                    Text((stats.threadTokens == nil ? "最近请求 " : "当前会话今日 ") + Fmt.tokens(n))
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(muted)
                        .lineLimit(1).minimumScaleFactor(0.85).help(Fmt.exact(n) + " Token")
                }
            }
            breakdown
            quota
        }
        .font(.system(size: 12)).foregroundStyle(ink)
        .frame(width: 328, alignment: .leading)
        .privacySensitive()
    }

    private func metric(_ label: String, _ value: String, width: CGFloat, big: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 11)).foregroundStyle(muted)
            Text(stats.loaded ? value : "—").monospacedDigit()
                .font(.system(size: big ? 23 : 18, weight: .semibold, design: .rounded))
                .foregroundStyle(big ? jade : ink).frame(height: 26, alignment: .leading)
        }
        .lineLimit(1).minimumScaleFactor(0.75).frame(width: width, alignment: .leading)
    }

    private var breakdown: some View {
        let rows = parts
        return Group {
            if rows.isEmpty {
                Text(stats.loaded ? "今天还没有用量记录" : "正在读取今日用量…")
                    .foregroundStyle(muted).frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 5) {
                    PetStatsPages(rows: rows, size: 3) { row in
                        let share = Double(row.tokens) / Double(max(1, stats.total))
                        HStack(spacing: 6) {
                            Text(row.name).lineLimit(1).minimumScaleFactor(0.86)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            bar(share, color: jade).frame(width: 58)
                            Text(Fmt.tokens(row.tokens)).fontWeight(.semibold)
                                .frame(width: 74, alignment: .trailing)
                        }
                        .padding(.trailing, 8).frame(height: 21)
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                        .help(row.id + " · " + Fmt.exact(row.tokens) + " Token · " + Fmt.percent(share))
                    }
                    .id(grouping)
                    if rows.count == 1 && grouping != .composition {
                        HStack(spacing: 0) {
                            detail("新输入", stats.totals.input)
                            detail("缓存读写", stats.totals.cacheRead + stats.totals.cacheWrite)
                            detail("输出", stats.totals.output)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(ink.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
                    }
                }
            }
        }.frame(height: 72, alignment: rows.isEmpty ? .center : .top)
    }

    private func detail(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).foregroundStyle(muted).font(.system(size: 10.5))
            Text(Fmt.tokens(value)).fontWeight(.medium).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading).help(Fmt.exact(value) + " Token")
    }

    private func bar(_ fraction: Double, color: Color) -> some View {
        GeometryReader { proxy in
            Capsule().fill(color.opacity(0.13))
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: proxy.size.width * min(1, max(0, fraction)))
                }
        }.frame(height: 5).accessibilityHidden(true)
    }

    private var quota: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(stats.scope == .vendor(.deepseek) ? "账户余额" : "额度剩余").fontWeight(.semibold)
                Spacer()
                if let first = stats.allowances.first {
                    let same = stats.allowances.allSatisfy {
                        $0.observed == first.observed && $0.source == first.source
                    }
                    let source = same ? first.source : "各窗口独立读数"
                    let stamp = same ? (first.observed.map { " · " + timestamp($0) } ?? "") : ""
                    Text(source + stamp).font(.system(size: 10.5)).foregroundStyle(muted)
                }
            }
            if stats.allowances.isEmpty {
                Text(stats.quotaMessage).foregroundStyle(muted).frame(height: 31)
            } else {
                PetStatsPages(rows: stats.allowances, size: 2) { meter in
                    let color = meter.stale ? muted : ((meter.remaining ?? 100) <= 20 ? amber : jade)
                    HStack(spacing: 5) {
                        Text(meter.title).frame(width: 95, alignment: .leading)
                        if let remaining = meter.remaining {
                            bar(remaining / 100, color: color)
                            let prefix = meter.stale ? "上次 " : meter.estimated ? "≈" : ""
                            Text(prefix + Fmt.quotaPercentage(remaining / 100))
                                .fontWeight(.semibold).foregroundStyle(color)
                                .frame(width: meter.stale ? 65 : 52, alignment: .trailing)
                        } else {
                            Spacer(minLength: 0)
                            Text((meter.stale ? "上次 " : "") + (meter.amount ?? "—"))
                                .fontWeight(.semibold).foregroundStyle(color)
                        }
                        if stats.scope != .vendor(.deepseek) {
                            Text(meter.reset.map { timestamp($0) + (meter.estimatedReset ? " 预计重置" : " 重置") } ?? "未报重置时间")
                                .font(.system(size: 10.5)).foregroundStyle(muted)
                                .frame(width: 87, alignment: .trailing)
                        }
                    }
                    .padding(.trailing, 6).frame(height: 19)
                    .lineLimit(1).minimumScaleFactor(0.72).monospacedDigit()
                    .help(meter.title + " · " + meter.source + (meter.observed.map { " · " + timestamp($0) } ?? ""))
                }
                .id(stats.scope)
                .frame(height: stats.allowances.count == 1 ? 22 : 42)
            }
        }
        .font(.system(size: 11.5)).padding(.horizontal, 12).padding(.vertical, 10)
        .frame(width: 328).background(PetInk.soft, in: RoundedRectangle(cornerRadius: 13))
    }

    private func timestamp(_ date: Date) -> String {
        let style = Date.FormatStyle().hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        return date.formatted(
            (Calendar.current.isDateInToday(date) ? style : style.month(.defaultDigits).day())
                .locale(Locale(identifier: "zh_CN")))
    }
}

/// Keep every detail accessible without nesting scroll views in a small floating panel.
private struct PetStatsPages<Row: Identifiable, Content: View>: View {
    let rows: [Row]
    let size: Int
    @ViewBuilder let content: (Row) -> Content
    @ViewState private var page = 0

    var body: some View {
        let count = max(1, (rows.count + size - 1) / size)
        let index = min(page, count - 1)
        HStack(spacing: 0) {
            VStack(spacing: 4) {
                ForEach(rows.dropFirst(index * size).prefix(size)) { row in content(row) }
            }.frame(maxWidth: .infinity)
            if count > 1 {
                Button {
                    page = (index + 1) % count
                } label: {
                    VStack(spacing: 3) {
                        Text("\(index+1)/\(count)").monospacedDigit()
                        Image(systemName: "chevron.down")
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .frame(minWidth: 28, minHeight: 38)
                    .foregroundStyle(PetInk.accent)
                    .background(PetInk.jade.opacity(0.11), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .help(index + 1 < count ? "下一页" : "回到第一页")
                .accessibilityLabel("第 \(index+1) 页，共 \(count) 页，点按翻页")
            }
        }
    }
}
