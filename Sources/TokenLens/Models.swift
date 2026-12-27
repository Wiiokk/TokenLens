import SwiftUI
import AppKit

// The macOS 27 SDK exposes `@State` as a macro whose plugin ships only with Xcode.
// Referencing the property-wrapper type through an alias compiles with the Command Line Tools too.
typealias ViewState<Value> = SwiftUI.State<Value>

// MARK: - Sources

/// Who served the model. Colour follows the vendor, never its rank.
enum Vendor: String, CaseIterable, Identifiable, Codable, Sendable {
    case anthropic, openai, deepseek, google, other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .anthropic: "Claude"
        case .openai: "ChatGPT"
        case .deepseek: "DeepSeek"
        case .google: "Gemini"
        case .other: tr("其他")
        }
    }

    var company: String {
        switch self {
        case .anthropic: "Anthropic"
        case .openai: "OpenAI"
        case .deepseek: "DeepSeek"
        case .google: "Google"
        case .other: tr("其他厂商")
        }
    }

    var symbol: String {
        switch self {
        case .anthropic: "asterisk"
        case .openai: "circle.hexagongrid"
        case .deepseek: "fish"
        case .google: "sparkles"
        case .other: "cube"
        }
    }

    var color: Color {
        switch self {
        case .anthropic: Palette.series[1]
        case .openai: Palette.series[2]
        case .deepseek: Palette.series[0]
        case .google: Palette.series[3]
        case .other: Palette.series[6]
        }
    }

    static func detect(model: String, hint: Vendor? = nil) -> Vendor {
        let m = model.lowercased().split(separator: "/").last.map(String.init) ?? ""
        if m == "gemini" || m.hasPrefix("gemini-") || m.hasPrefix("gemini ") { return .google }
        if m.contains("deepseek") { return .deepseek }
        if m.hasPrefix("claude") || ["opus", "sonnet", "haiku", "fable", "mythos"].contains(where: m.contains) {
            return .anthropic
        }
        if m.hasPrefix("gpt") || m.hasPrefix("chatgpt") || m.hasPrefix("o1") || m.hasPrefix("o3")
            || m.hasPrefix("o4") || m.contains("codex") {
            return .openai
        }
        return hint ?? .other
    }
}

/// Which local tool wrote the record.
enum Client: String, CaseIterable, Codable, Sendable {
    case claudeCode = "Claude Code"
    case codex = "Codex"
    case harness = "DeepSeek Harness"
    case antigravity = "Antigravity"
    case chat = "Claude 对话"

    var symbol: String {
        switch self {
        case .claudeCode: "terminal"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .antigravity: "paperplane"
        case .harness: "point.3.connected.trianglepath.dotted"
        case .chat: "bubble.left.and.text.bubble.right"
        }
    }
    /// Short name for tight spots (segmented pickers, tags).
    var short: String {
        switch self {
        case .harness: "DS Harness"
        case .chat: tr("对话")
        default: rawValue
        }
    }
}

// MARK: - Claude plan

/// A plan limit Claude Code ran into (its synthetic "You've hit your … limit" reply).
struct LimitHit: Sendable, Codable {
    let date: Date
    /// "five_hour", "seven_day", "seven_day_opus", …
    let type: String
    let resetsAt: Date

    var isWeekly: Bool { type.hasPrefix("seven_day") }
    var label: String {
        switch type {
        case "five_hour": tr("5 小时限额")
        case "seven_day": tr("周限额")
        case "seven_day_opus": tr("Opus 周限额")
        case "seven_day_sonnet": tr("Sonnet 周限额")
        default: type
        }
    }
}

/// Which Claude subscription Claude Code runs on. Usage on a plan is capped by limits, not billed per token.
enum ClaudePlan: String, CaseIterable, Identifiable, Sendable {
    case auto, pro, max5, max20, maxUnknown, ultra, team, enterprise, api
    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: tr("自动检测")
        case .pro: "Pro"
        case .max5: "Max 5×"
        case .max20: "Max 20×"
        case .maxUnknown: tr("Max（档位未知）")
        case .ultra: "Ultra"
        case .team: "Team"
        case .enterprise: "Enterprise"
        case .api: tr("按 API 计费（无套餐）")
        }
    }

    /// List price per month in USD.
    var monthlyUSD: Double {
        switch self {
        case .pro: 20
        case .max5: 100
        case .max20: 200
        case .auto, .api, .maxUnknown, .ultra, .team, .enterprise: 0
        }
    }

    // These fields are local hints. Missing Max multipliers must not invent a monthly fee.
    struct Profile: Equatable, Sendable {
        var plan: ClaudePlan = .api
        var start: Date?
        var organization: String?
        var accountKey: String?
    }

    static var profileFile: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folder = ClaudeCodeQuota.profile
        return (folder == home.appending(path: ".claude").standardizedFileURL.resolvingSymlinksInPath()
                ? home : folder).appending(path: ".claude.json")
    }

    static func profile(file: URL = profileFile) -> Profile {
        guard let data = try? Data(contentsOf: file),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let account = obj["oauthAccount"] as? [String: Any] else { return Profile() }
        var result = Profile()
        result.organization = account["organizationUuid"] as? String
        if let id = account["accountUuid"] as? String, !id.isEmpty {
            result.accountKey = LedgerIndex.key(id + "|" + (result.organization ?? ""))
        }
        if let raw = account["subscriptionCreatedAt"] as? String {
            let (frac, plain) = UsageLoader.makeISO()
            result.start = frac.date(from: raw) ?? plain.date(from: raw)
        }
        let tiers = ["userRateLimitTier", "organizationRateLimitTier", "rateLimitTier"]
            .compactMap { (account[$0] as? String)?.lowercased() }.filter { !$0.isEmpty }
        let type = ["subscriptionType", "organizationType"].compactMap { account[$0] as? String }
            .map { $0.lowercased() }.first { !$0.isEmpty }
        switch type {
        case "claude_pro", "pro": result.plan = .pro
        case "claude_max", "max", "max_5x", "max_20x":
            let values = [type ?? ""] + tiers
            let multiplier = values.flatMap { $0.split(separator: "_") }.first { $0 == "5x" || $0 == "20x" }
            result.plan = multiplier == "20x" ? .max20 : multiplier == "5x" ? .max5 : .maxUnknown
        case "claude_ultra", "ultra": result.plan = .ultra
        case "claude_team", "team": result.plan = .team
        case "claude_enterprise", "enterprise": result.plan = .enterprise
        default: break
        }
        return result
    }

    static func subscriptionStart(home: String = profileFile.deletingLastPathComponent().path) -> Date? {
        profile(file: URL(fileURLWithPath: home + "/.claude.json")).start
    }

    /// The billing period containing `now` for a plan billed on `day` of each month (clamped to short months).
    static func billingPeriod(day: Int, now: Date, calendar cal: Calendar = .current) -> DateInterval {
        func anchor(monthOffset: Int) -> Date {
            let base = cal.date(byAdding: .month, value: monthOffset, to: cal.dateInterval(of: .month, for: now)!.start)!
            let days = cal.range(of: .day, in: .month, for: base)!.count
            return cal.date(byAdding: .day, value: min(max(1, day), days) - 1, to: base)!
        }
        var start = anchor(monthOffset: 0)
        var offset = 0
        if start > now { offset = -1; start = anchor(monthOffset: -1) }
        return DateInterval(start: start, end: anchor(monthOffset: offset + 1))
    }

    /// The organization Claude Code is signed in to (~/.claude.json), to pick the same one on claude.ai.
    static func organizationId(home: String = profileFile.deletingLastPathComponent().path) -> String? {
        profile(file: URL(fileURLWithPath: home + "/.claude.json")).organization
    }

    /// Reads the plan type Claude Code caches in ~/.claude.json (no credentials involved).
    static func detect(home: String = profileFile.deletingLastPathComponent().path) -> ClaudePlan {
        profile(file: URL(fileURLWithPath: home + "/.claude.json")).plan
    }
}

// MARK: - Raw records

/// A compact log of one response: kept small because every parsed event carries it.
struct EventDetail: Sendable, Codable {
    var requestId: String?
    var stopReason: String?
    var serviceTier: String?
    /// "Tool  key argument", one per tool call, in order.
    var tools: [String] = []
    /// Start of the visible reply text.
    var text: String?
    var reasoningChars = 0

    /// Folds one transcript content array into the log (Claude Code writes each block on its own line).
    mutating func absorb(_ content: [[String: Any]]) {
        for block in content {
            switch block["type"] as? String {
            case "tool_use", "tool-call":
                guard tools.count < 24, let name = block["name"] as? String else { continue }
                var input = block["input"] as? [String: Any]
                if input == nil, let raw = block["arguments"] as? String, let data = raw.data(using: .utf8) {
                    input = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                }
                tools.append(Self.describe(tool: name, input: input ?? [:]))
            case "text":
                if text == nil, let t = block["text"] as? String {
                    let clean = t.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { text = String(clean.replacingOccurrences(of: "\n", with: " ").prefix(220)) }
                }
            case "thinking", "reasoning":
                reasoningChars += ((block["thinking"] ?? block["text"]) as? String)?.count ?? 0
            default:
                continue
            }
        }
    }

    /// The one argument that says what a tool call did: the command, path, pattern, URL or query.
    static func describe(tool: String, input: [String: Any]) -> String {
        let keys = ["command", "file_path", "path", "pattern", "url", "query", "queries", "description", "prompt", "skill"]
        var arg = ""
        for k in keys {
            if let v = input[k] as? String, !v.isEmpty { arg = v; break }
            if let v = input[k] as? [String], let first = v.first { arg = first + (v.count > 1 ? " …+\(v.count - 1)" : ""); break }
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        arg = arg.replacingOccurrences(of: home, with: "~").replacingOccurrences(of: "\n", with: " ")
        let short = arg.count > 110 ? String(arg.prefix(110)) + "…" : arg
        return short.isEmpty ? tool : tool + "  " + short
    }
}

struct UsageEvent: Sendable, Codable {
    /// Parser deduplication key, preserved through sorting and incremental refreshes.
    var recordID: String = ""
    var turnID: String? = nil
    var rootTurnID: String? = nil
    var contextWindow: Int? = nil
    let date: Date
    let sessionId: String
    var project: String
    var projectDirectory: String? = nil
    var sourceProjectID: String? = nil
    var model: String
    var vendor: Vendor
    let client: Client
    let input: Int
    let output: Int
    let write5m: Int
    let write1h: Int
    let cacheRead: Int
    let fast: Bool
    var branch: String? = nil
    var kind: EventKind = .request
    /// Reasoning tokens, already included in `output`.
    var thinking = 0
    /// Server-side web search / fetch calls made during the request.
    var webCalls = 0
    /// Web searches among `webCalls` (searches are billed per call, fetches only as tokens).
    var searches = 0
    /// Send-to-last-block time, when the transcript records the request.
    var latencyMs: Int? = nil
    /// What the response did, for the request log's detail panel.
    var detail: EventDetail? = nil
    /// Original file for request detail deliberately omitted from the disk index.
    var indexedDetailFile: String? = nil
    var indexedDetailIdentity: LedgerFileIdentity? = nil

    var openAIWrites: CacheWriteRetention?
    var deepSeekWeb: DeepSeekWebUsage?
    var mode: RequestMode = .unknown
    var cacheWrite: Int { write5m + write1h + (openAIWrites?.total ?? 0) }
    var total: Int { input + output + cacheWrite + cacheRead }
    /// Prompt-side size of the request, for long-context price tiers.
    var promptSize: Int { input + cacheWrite + cacheRead }
}

/// What produced a usage record. Only `.request` appears in transcripts as a response;
/// the others are reconstructed from Claude Code's per-session totals.
enum EventKind: String, Sendable, Codable {
    case request, compaction, compactionEstimate, background

    var label: String {
        switch self {
        case .request: tr("请求")
        case .compaction: tr("压缩")
        case .compactionEstimate: tr("压缩·估算")
        case .background: tr("后台")
        }
    }

    var isHidden: Bool { self != .request }
}

/// A `/compact` (manual or automatic) seen in a Claude Code transcript.
struct Compaction: Sendable, Identifiable, Codable {
    let date: Date
    let sessionId: String
    let trigger: String
    let preTokens: Int
    let postTokens: Int
    let durationMs: Int
    var model: String?
    var summaryChars: Int?
    /// Number of responses parsed from the same file before this line.
    var eventIndex = 0
    /// Replayed copies in continued sessions share date and size.
    var id: String { "\(sessionId)|\(date.timeIntervalSince1970)|\(preTokens)" }
}

/// Claude Code's cumulative per-session usage, written as `cost-state` lines.
struct CostState: Sendable, Codable {
    let sessionId: String
    let at: Date
    let startTime: Date
    let totalUSD: Double
    /// model -> [input, output, cacheRead, cacheWrite]
    let usage: [String: [Int]]
    /// Number of responses parsed from the same file before this line.
    var eventIndex = 0
    /// Boundaries already written when this snapshot was observed. Older indexes omit the cursor.
    var compactionCount: Int?
    /// model -> web searches, and Claude Code's own cost for that model (USD).
    var searches: [String: Int] = [:]
    var costUSD: [String: Double] = [:]
}

/// A failed API call that Claude Code retried or gave up on.
struct ApiError: Sendable, Codable {
    let date: Date
    let sessionId: String
    let category: String
    var eventID: String? = nil

    private enum Identity: Hashable {
        case record(session: String, id: String)
        case timestamp(session: String, at: Date, category: String)
    }

    static func unique(_ errors: [Self]) -> [Self] {
        // Older indexes have no UUID. A restored copy of a newly parsed record
        // must not be counted twice; distinct UUIDs in the same slot still count.
        let knownSlots = Set(errors.compactMap { error -> Identity? in
            guard let id = error.eventID, !id.isEmpty else { return nil }
            return .timestamp(session: error.sessionId, at: error.date, category: error.category)
        })
        var seen = Set<Identity>()
        return errors.filter { error in
            if let id = error.eventID, !id.isEmpty { return seen.insert(.record(session: error.sessionId, id: id)).inserted }
            let key = Identity.timestamp(session: error.sessionId, at: error.date, category: error.category)
            return !knownSlots.contains(key) && seen.insert(key).inserted
        }
    }

    static func categorize(_ text: String) -> String {
        let t = text.lowercased()
        if t.contains("429") || t.contains("rate") { return tr("限流") }
        if t.contains("529") || t.contains("overload") { return tr("过载") }
        if t.contains("timeout") || t.contains("timed out") { return tr("超时") }
        if t.contains("econn") || t.contains("connection") || t.contains("network") || t.contains("socket") { return tr("连接中断") }
        if t.contains("500") || t.contains("502") || t.contains("503") || t.contains("504") { return tr("服务端错误") }
        if t.contains("401") || t.contains("403") || t.contains("auth") { return tr("认证") }
        return tr("其他")
    }
}

struct SessionMeta: Sendable, Hashable {
    var title: String?
    var firstPrompt: String?
    var file: String?
}

// MARK: - Aggregates

/// A per-record subtotal in the current display currency. Partial values contain
/// only independently priced components, never a guessed upper bound or midpoint.
enum LedgerCharge: Equatable, Sendable {
    case complete(Double), partial(Double), unknown

    init(_ exact: Double?) { self = exact.map(Self.complete) ?? .unknown }

    var known: Double? {
        switch self {
        case let .complete(value), let .partial(value): value
        case .unknown: nil
        }
    }
    var exact: Double? {
        if case let .complete(value) = self { return value }
        return nil
    }
    var incomplete: Bool { exact == nil }
    var coverageLabel: String {
        switch self {
        case .complete: tr("已计价")
        case .partial: tr("部分已核")
        case .unknown: tr("未定价")
        }
    }
}

struct PricedAmount: Sendable, Equatable {
    var value = 0.0
    var pricedRecords = 0
    var unpriced = 0
    var partialRecords = 0
    var entirelyUnpriced: Bool { unpriced > 0 && pricedRecords == 0 }

    mutating func add(_ cost: Double?) { add(LedgerCharge(cost)) }

    mutating func add(_ charge: LedgerCharge) {
        if let known = charge.known { value += known; pricedRecords += 1 }
        if charge.incomplete { unpriced += 1 }
        if case .partial = charge { partialRecords += 1 }
    }

    mutating func remove(_ charge: LedgerCharge) {
        if let known = charge.known { value = max(0, value - known); pricedRecords -= 1 }
        if charge.incomplete { unpriced -= 1 }
        if case .partial = charge { partialRecords -= 1 }
    }

    mutating func merge(_ other: Self) {
        value += other.value
        pricedRecords += other.pricedRecords
        unpriced += other.unpriced
        partialRecords += other.partialRecords
    }
}

struct Totals: Sendable, Equatable {
    var input = 0
    var output = 0
    var cacheWrite = 0
    var cacheRead = 0
    var requests = 0
    /// Includes background records. A known zero-dollar charge still has a price.
    var amount = PricedAmount()
    var cost: Double { amount.value }
    var pricedRecords: Int { amount.pricedRecords }
    var unpriced: Int { amount.unpriced }
    /// What the cache reads would have cost at the uncached input price, minus what they did cost.
    var saved = 0.0
    var promptSum = 0
    var promptMax = 0
    var thinking = 0
    var webCalls = 0
    var compactions = 0
    /// Tokens from compactions and other calls that never appear as responses in transcripts.
    var hiddenTokens = 0
    var hiddenCost = 0.0
    var estimatedTokens = 0
    var latencySum = 0
    var latencyCount = 0
    var timedOutput = 0

    var total: Int { input + output + cacheWrite + cacheRead }
    var avgPrompt: Int { requests > 0 ? promptSum / requests : 0 }
    var avgLatency: Double { latencyCount > 0 ? Double(latencySum) / Double(latencyCount) / 1000 : 0 }
    /// Output tokens per second of request time (includes queueing and thinking).
    var outputSpeed: Double { latencySum > 0 ? Double(timedOutput) / (Double(latencySum) / 1000) : 0 }
    var thinkingShare: Double { output > 0 ? Double(thinking) / Double(output) : 0 }
    /// Blended price per million tokens.
    var blendedRate: Double { total > 0 ? cost / Double(total) * 1_000_000 : 0 }

    /// Share of all prompt-side tokens that were served from cache.
    var hitRate: Double {
        let denom = Double(input + cacheWrite + cacheRead)
        return denom > 0 ? Double(cacheRead) / denom : 0
    }

    mutating func add(_ e: UsageEvent, cost: Double?, saved: Double = 0) {
        add(e, cost: LedgerCharge(cost), saved: saved)
    }

    mutating func add(_ e: UsageEvent, cost c: LedgerCharge, saved s: Double = 0) {
        input += e.input
        output += e.output
        cacheWrite += e.cacheWrite
        cacheRead += e.cacheRead
        requests += 1
        amount.add(c)
        saved += s
        thinking += e.thinking
        webCalls += e.webCalls
        switch e.kind {
        case .request:
            promptSum += e.promptSize
            promptMax = max(promptMax, e.promptSize)
            if let l = e.latencyMs, l > 0 {
                latencySum += l
                latencyCount += 1
                timedOutput += e.output
            }
        case .compaction, .compactionEstimate, .background:
            // Keep context statistics about real requests only.
            requests -= 1
            if e.kind != .background { compactions += 1 }
            if e.kind == .compactionEstimate || e.client == .chat { estimatedTokens += e.total }
            hiddenTokens += e.total
            hiddenCost += c.known ?? 0
        }
    }

    func value(_ kind: TokenKind) -> Int {
        switch kind {
        case .cacheRead: cacheRead
        case .cacheWrite: cacheWrite
        case .output: output
        case .input: input
        }
    }

    func share(_ kind: TokenKind) -> Double {
        total > 0 ? Double(value(kind)) / Double(total) : 0
    }
}

enum TokenKind: Int, CaseIterable, Identifiable, Sendable {
    case cacheRead, cacheWrite, output, input

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .cacheRead: tr("缓存读取")
        case .cacheWrite: tr("缓存写入")
        case .output: tr("输出")
        case .input: tr("新输入")
        }
    }

    var note: String {
        switch self {
        case .cacheRead: tr("复用上下文，单价最低")
        case .cacheWrite: tr("写入提示缓存")
        case .output: tr("模型生成（含思考）")
        case .input: tr("未命中缓存的输入")
        }
    }

    var color: Color { Palette.series[rawValue] }
}

enum TimeRange: String, CaseIterable, Identifiable, Sendable {
    case today, week, month, days30, all, custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .today: tr("今天")
        case .week: tr("7 天")
        case .month: tr("本月")
        case .days30: tr("30 天")
        case .all: tr("全部")
        case .custom: AppLanguage.current == .chinese ? tr("自定义") : tr("选日期")
        }
    }

    var longLabel: String {
        switch self {
        case .today: tr("今日")
        case .week: tr("近 7 天")
        case .month: tr("本月")
        case .days30: tr("近 30 天")
        case .all: tr("累计")
        case .custom: tr("自定义")
        }
    }

    /// Half-open interval [start, end) for this range.
    func interval(now: Date, earliest: Date?, calendar cal: Calendar = .current, custom: CustomPeriod = .recent(14)) -> DateInterval {
        let todayStart = cal.startOfDay(for: now)
        let tomorrow = cal.date(byAdding: .day, value: 1, to: todayStart)!
        let start: Date
        switch self {
        case .today: start = todayStart
        case .week: start = cal.date(byAdding: .day, value: -6, to: todayStart)!
        case .month: start = cal.dateInterval(of: .month, for: now)!.start
        case .days30: start = cal.date(byAdding: .day, value: -29, to: todayStart)!
        case .all: start = cal.startOfDay(for: min(earliest ?? todayStart, todayStart))
        case .custom: return custom.interval(now: now, calendar: cal)
        }
        return DateInterval(start: start, end: tomorrow)
    }
}

// MARK: - Palette (reference data-viz palette, light/dark selected per slot)

enum Palette {
    static let series: [Color] = [
        Color(light: 0x2a78d6, dark: 0x3987e5), // blue
        Color(light: 0xeb6834, dark: 0xd95926), // orange
        Color(light: 0x1baf7a, dark: 0x199e70), // aqua
        Color(light: 0xeda100, dark: 0xc98500), // yellow
        Color(light: 0xe87ba4, dark: 0xd55181), // magenta
        Color(light: 0x008300, dark: 0x008300), // green
        Color(light: 0x6250d6, dark: 0x9085e9), // violet
        Color(light: 0xe34948, dark: 0xe66767), // red
    ]
    static let other = Color(hex: 0x898781)
    static let accent = series[0]
    static let warning = Color(hex: 0xfab219)
    static let critical = Color(hex: 0xd03b3b)

    static func series(_ index: Int) -> Color {
        index >= 0 && index < series.count ? series[index] : other
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xff) / 255,
                  green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255,
                  opacity: alpha)
    }

    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let hex = isDark ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
                           green: CGFloat((hex >> 8) & 0xff) / 255,
                           blue: CGFloat(hex & 0xff) / 255,
                           alpha: 1)
        })
    }
}

// MARK: - Formatting

enum Currency: String, CaseIterable, Identifiable, Codable, Sendable {
    case cny = "CNY", usd = "USD"
    var id: String { rawValue }
    var symbol: String { self == .cny ? "¥" : "$" }
    var label: String { self == .cny ? tr("人民币 ¥") : tr("美元 $") }
}

enum UnitStyle: String, CaseIterable, Identifiable, Sendable {
    case chinese, western
    var id: String { rawValue }
    var label: String { self == .chinese ? tr("万 / 亿") : "K / M / B" }
}

/// Code-font switch; `AppSettings` keeps it in sync and the root view re-renders on change.
enum Typography {
    nonisolated(unsafe) static var mono = true
}

extension Font {
    /// The app's type ramp: SF Mono by default, the system sans when the user turns the code font off.
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: max(10, size), weight: weight, design: Typography.mono ? .monospaced : .default)
    }
}

/// Formatting follows the user's settings; `AppSettings` keeps these in sync.
enum Fmt {
    nonisolated(unsafe) static var currency: Currency = .cny
    nonisolated(unsafe) static var units: UnitStyle = .chinese

    /// A narrow-column alternative to an already formatted model name.
    /// Keep versions and variant tokens intact. Raw IDs, sorting and pricing
    /// always use the original strings.
    static func compactModelName(_ displayName: String) -> String {
        let prefix: String
        let short: String
        if displayName.hasPrefix("GPT-") { (prefix, short) = ("GPT-", "GPT") }
        else if displayName.hasPrefix("Gemini ") { (prefix, short) = ("Gemini ", "Gem") }
        else if displayName.hasPrefix("DeepSeek ") { (prefix, short) = ("DeepSeek ", "DS ") }
        else if displayName.hasPrefix("Claude ") { (prefix, short) = ("Claude ", "") }
        else { return displayName }
        let parts = displayName.dropFirst(prefix.count).split(separator: " ").map { part -> String in
            switch part {
            case "Preview": "Prev"
            case "Flash": "Fl"
            case "Codex": "Cdx"
            case "Thinking": "Think"
            default: String(part)
            }
        }
        return parts.isEmpty ? displayName : short + parts.joined(separator: " ")
    }

    /// Splits a value into a number and a magnitude unit: (5.78, "亿").
    static func compactParts(_ v: Double) -> (String, String) {
        let a = abs(v)
        let sig = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...3)).locale(AppLanguage.displayLocale)
        switch units {
        case .chinese:
            if a >= 1e8 { return ((v / 1e8).formatted(sig), tr("亿")) }
            if a >= 1e4 { return ((v / 1e4).formatted(sig), tr("万")) }
        case .western:
            if a >= 1e9 { return ((v / 1e9).formatted(sig), "B") }
            if a >= 1e6 { return ((v / 1e6).formatted(sig), "M") }
            if a >= 1e3 { return ((v / 1e3).formatted(sig), "K") }
        }
        return (Int(v.rounded()).formatted(.number.locale(AppLanguage.displayLocale)), "")
    }

    static func compact(_ v: Double) -> String {
        let (n, u) = compactParts(v)
        return n + u
    }

    static func tokens(_ v: Int) -> String { compact(Double(v)) }

    static func exact(_ v: Int) -> String { v.formatted(.number.locale(AppLanguage.displayLocale)) }

    static func billingMoney(_ value: Double, currency: Currency? = nil) -> String {
        (currency ?? Self.currency).symbol + value.formatted(.number.locale(AppLanguage.displayLocale).precision(.fractionLength(2...8)))
    }

    static func money(_ v: Double, digits: Int? = nil, currency: Currency? = nil) -> String {
        let s = (currency ?? Self.currency).symbol
        if v != 0 && abs(v) < 0.01 { return "<" + s + 0.01.formatted(.number.locale(AppLanguage.displayLocale)) }
        // Keep amounts to ~8 characters so they fit tiles and table cells at any size.
        if digits == nil, abs(v) >= 1_000_000 {
            let (n, u) = compactParts(v)
            return s + n + u
        }
        let d = digits ?? (abs(v) >= 1_000 ? 0 : 2)
        return s + v.formatted(.number.locale(AppLanguage.displayLocale).precision(.fractionLength(d)))
    }

    static func coveredMoney(_ totals: Totals, value: Double? = nil, digits: Int? = nil,
                             approximate: Bool = false, currency: Currency? = nil) -> String {
        coveredMoney(totals.amount, value: value, digits: digits, approximate: approximate, currency: currency)
    }

    static func coveredMoney(_ amount: PricedAmount, value: Double? = nil, digits: Int? = nil,
                             approximate: Bool = false, currency: Currency? = nil) -> String {
        if amount.entirelyUnpriced { return tr("未定价") }
        let formatted = money(value ?? amount.value, digits: digits, currency: currency)
        if amount.partialRecords > 0 { return tr("已核 ") + formatted }
        if amount.unpriced > 0 { return tr("已计 ") + formatted }
        return approximate ? "≈ " + formatted : formatted
    }

    static func unitCost(_ totals: Totals, per count: Int, scale: Double = 1, unit: String) -> String {
        guard totals.unpriced == 0, count > 0 else { return "—" }
        return money(totals.cost / Double(count) * scale) + unit
    }

    /// "11/1" for a one-day range, "10/3–11/1" otherwise (the interval's end is exclusive).
    static func span(_ i: DateInterval) -> String {
        guard i.duration > 0 else { return "" }
        let f = Date.FormatStyle().month(.defaultDigits).day().locale(AppLanguage.displayLocale)
        let last = i.end.addingTimeInterval(-1)
        let a = i.start.formatted(f), b = last.formatted(f)
        return a == b ? a : a + "–" + b
    }

    static func percent(_ v: Double, digits: Int = 1) -> String {
        (v * 100).formatted(.number.locale(AppLanguage.displayLocale).precision(.fractionLength(digits))) + "%"
    }

    /// Compact duration for table cells: "45m", "3h08m", "1d19h".
    static func shortDuration(_ seconds: TimeInterval) -> String {
        let m = Int(seconds / 60)
        if m < 1 { return "<1m" }
        if m < 60 { return "\(m)m" }
        let h = m / 60
        if h < 24 { return String(format: "%dh%02dm", h, m % 60) }
        return h % 24 == 0 ? "\(h / 24)d" : "\(h / 24)d\(h % 24)h"
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    /// Compact timestamp for table cells: "10-26 14:41".
    static func stamp(_ date: Date) -> String { stampFormatter.string(from: date) }

    /// Use a common cadence for downloads and imports. Keep useful
    /// second-level detail without visually churning on longer operations.
    static func timeRemaining(_ seconds: Int) -> String {
        if seconds < 60 { return tr("还需约 \(seconds) 秒") }
        if seconds >= 600 { return tr("还需约 \(Fmt.duration(Double(seconds)))") }
        let rounded = ((seconds + 2) / 5) * 5
        return rounded % 60 == 0 ? tr("还需约 \(rounded / 60) 分钟") : tr("还需约 \(rounded / 60) 分 \(rounded % 60) 秒")
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let m = Int(seconds / 60)
        if m < 1 { return tr("<1 分钟") }
        if m < 60 { return tr("\(m) 分钟") }
        let h = m / 60, r = m % 60
        if h >= 24 { return h % 24 == 0 ? tr("\(h / 24) 天") : tr("\(h / 24) 天 \(h % 24) 小时") }
        return r == 0 ? tr("\(h) 小时") : tr("\(h) 小时 \(r) 分")
    }
}
