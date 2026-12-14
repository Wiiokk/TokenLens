import Foundation

/// Capture the arrays and filters before opening the save panel. Never read the live
/// store while writing, even if another refresh or a currency change finishes.
enum LedgerExport: Sendable {
    case sessions([SessionRow], SessionLogFilter)
    case filtered(RequestLogResult)
    case range([UsageEvent], [LedgerCharge], DateInterval, Vendor?)
    case daily([Bucket], Calendar.Component)

    /// Render only the header with the same writer used by the export.
    func columns(currency: Currency) -> String {
        switch self {
        case .sessions: UsageStore.csvSessions([], currency: currency)
        case .range, .filtered: UsageStore.requestCSV(rows: [FeedItem](), currency: currency)
        case .daily(_, let unit): UsageStore.csvDaily([], unit: unit, currency: currency)
        }
    }

    func write(currency: Currency, to sink: CSVWriter) throws {
        try Task.checkCancellation()
        switch self {
        case let .sessions(rows, filter):
            try UsageStore.writeSessions(filter.apply(to: rows), currency: currency, to: sink)
        case .filtered(let result):
            let rows = (0..<result.pageCount).lazy.flatMap { result.page($0) }
            try UsageStore.writeRequests(rows, currency: currency, to: sink)
        case let .range(events, costs, interval, vendor):
            guard events.count == costs.count else { throw CocoaError(.fileReadCorruptFile) }
            let lower = events.partitioningIndex { $0.date >= interval.start }
            let upper = events.partitioningIndex { $0.date >= interval.end }
            let rows = (lower..<upper).reversed().lazy.compactMap { i -> FeedItem? in
                let event = events[i]
                guard vendor == nil || event.vendor == vendor else { return nil }
                return UsageStore.feedItem(event, index: i, cost: costs[i], saved: 0)
            }
            try UsageStore.writeRequests(rows, currency: currency, to: sink)
        case let .daily(buckets, unit):
            try sink.line(UsageStore.csvDaily(buckets, unit: unit, currency: currency))
        }
    }

    func save(to url: URL, currency: Currency, includeNames: Bool) throws {
        let fm = FileManager.default
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: tmp.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { try? fm.removeItem(at: tmp) }
        let file = try FileHandle(forWritingTo: tmp)
        do {
            let sink = CSVWriter(file: file, includeNames: includeNames)
            try write(currency: currency, to: sink)
            try sink.flush()
            try file.close()
        } catch {
            try? file.close()
            throw error
        }
        try Task.checkCancellation()
        if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: tmp) }
        else { try fm.moveItem(at: tmp, to: url) }
    }
}

/// One alias map for the entire file, including rows in different pages.
final class CSVWriter {
    private let file: FileHandle?
    private let includeNames: Bool
    private var aliases: [String: [String: Int]] = [:]
    private var buffer = ""
    private var first = true

    init(file: FileHandle? = nil, includeNames: Bool = false) {
        self.file = file
        self.includeNames = includeNames
        if file != nil { buffer = "\u{FEFF}" }
    }

    static func text(_ write: (CSVWriter) throws -> Void) -> String {
        let sink = CSVWriter()
        do { try write(sink); return sink.buffer } catch { return "" }
    }

    func alias(_ key: String, _ kind: String, original: String? = nil) -> String {
        if includeNames { return original ?? key }
        guard !key.isEmpty else { return "" }
        if let n = aliases[kind]?[key] { return "\(kind) \(n)" }
        let n = (aliases[kind]?.count ?? 0) + 1
        aliases[kind, default: [:]][key] = n
        return "\(kind) \(n)"
    }

    static func cell(_ string: String) -> String {
        let unsafe = CharacterSet.whitespacesAndNewlines.union(.controlCharacters).union(.init(charactersIn: "\u{FEFF}"))
        let prefix = string.unicodeScalars.first { !unsafe.contains($0) }
        let formula = prefix.map { "=+-@＝＋－＠".unicodeScalars.contains($0) } ?? false
        let safe = formula ? "'" + string : string
        guard safe.utf8.contains(where: { $0 == 34 || $0 == 44 || $0 == 13 || $0 == 10 }) else { return safe }
        return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    func line(_ text: String) throws {
        try Task.checkCancellation()
        if !first { buffer.append("\n") }
        first = false
        buffer.append(text)
        if file != nil && buffer.utf8.count >= 65_536 { try flush() }
    }

    func flush() throws {
        guard let file, !buffer.isEmpty else { return }
        try file.write(contentsOf: Data(buffer.utf8))
        buffer.removeAll(keepingCapacity: true)
    }
}
