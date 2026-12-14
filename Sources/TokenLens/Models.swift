import SwiftUI
import AppKit

// MARK: - Raw records

struct UsageEvent: Sendable {
    let date: Date
    let sessionId: String
    let project: String
    let model: String
    let input: Int
    let output: Int
    let cacheWrite: Int
    let cacheRead: Int
    let cost: Double

    var total: Int { input + output + cacheWrite + cacheRead }
}

struct SessionMeta: Sendable {
    var title: String?
    var firstPrompt: String?
}

// MARK: - Aggregates

struct Totals: Sendable, Equatable {
    var input = 0
    var output = 0
    var cacheWrite = 0
    var cacheRead = 0
    var requests = 0
    var cost = 0.0

    var total: Int { input + output + cacheWrite + cacheRead }

    /// Share of all prompt-side tokens that were served from cache.
    var hitRate: Double {
        let denom = Double(input + cacheWrite + cacheRead)
        return denom > 0 ? Double(cacheRead) / denom : 0
    }

    mutating func add(_ e: UsageEvent) {
        input += e.input
        output += e.output
        cacheWrite += e.cacheWrite
        cacheRead += e.cacheRead
        requests += 1
        cost += e.cost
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
        case .cacheRead: "缓存读取"
        case .cacheWrite: "缓存写入"
        case .output: "输出"
        case .input: "新输入"
        }
    }

    var note: String {
        switch self {
        case .cacheRead: "复用上下文，单价最低"
        case .cacheWrite: "首次写入提示缓存"
        case .output: "模型生成（含思考）"
        case .input: "未命中缓存的输入"
        }
    }

    var color: Color { Palette.series[rawValue] }
}

enum TimeRange: String, CaseIterable, Identifiable, Sendable {
    case today, week, month, days30, all

    var id: String { rawValue }

    var label: String {
        switch self {
        case .today: "今天"
        case .week: "7 天"
        case .month: "本月"
        case .days30: "30 天"
        case .all: "全部"
        }
    }

    var heroLabel: String {
        switch self {
        case .today: "今日 Token 总量"
        case .week: "近 7 天 Token 总量"
        case .month: "本月 Token 总量"
        case .days30: "近 30 天 Token 总量"
        case .all: "累计 Token 总量"
        }
    }

    /// Half-open interval [start, end) for this range.
    func interval(now: Date, earliest: Date?, calendar cal: Calendar = .current) -> DateInterval {
        let todayStart = cal.startOfDay(for: now)
        let tomorrow = cal.date(byAdding: .day, value: 1, to: todayStart)!
        let start: Date
        switch self {
        case .today: start = todayStart
        case .week: start = cal.date(byAdding: .day, value: -6, to: todayStart)!
        case .month: start = cal.dateInterval(of: .month, for: now)!.start
        case .days30: start = cal.date(byAdding: .day, value: -29, to: todayStart)!
        case .all: start = cal.startOfDay(for: min(earliest ?? todayStart, todayStart))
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
    static let claude = Color(hex: 0xD97757)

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

enum Fmt {
    /// Splits a value into a number and a Chinese magnitude unit: (5.78, "亿").
    static func compactParts(_ v: Double) -> (String, String) {
        let a = abs(v)
        let sig = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...3))
        if a >= 1e8 { return ((v / 1e8).formatted(sig), "亿") }
        if a >= 1e4 { return ((v / 1e4).formatted(sig), "万") }
        return (Int(v.rounded()).formatted(), "")
    }

    static func compact(_ v: Double) -> String {
        let (n, u) = compactParts(v)
        return n + u
    }

    static func tokens(_ v: Int) -> String { compact(Double(v)) }

    static func exact(_ v: Int) -> String { v.formatted() }

    static func usd(_ v: Double) -> String {
        if v >= 1000 { return "$" + v.formatted(.number.precision(.fractionLength(0))) }
        if v > 0 && v < 0.01 { return "<$0.01" }
        return "$" + v.formatted(.number.precision(.fractionLength(2)))
    }

    static func percent(_ v: Double, digits: Int = 1) -> String {
        (v * 100).formatted(.number.precision(.fractionLength(digits))) + "%"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let m = Int(seconds / 60)
        if m < 1 { return "<1 分钟" }
        if m < 60 { return "\(m) 分钟" }
        let h = m / 60, r = m % 60
        return r == 0 ? "\(h) 小时" : "\(h) 小时 \(r) 分"
    }
}

// The macOS 27 SDK exposes `@State` as a macro whose plugin ships only with Xcode.
// Referencing the property-wrapper type through an alias compiles with the Command Line Tools too.
typealias ViewState<Value> = SwiftUI.State<Value>
