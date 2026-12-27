import Foundation

/// Reads the public Standard text-token tables. No model ID or local usage is sent.
enum OnlinePricing {
    static let sourceURL = URL(string: "https://developers.openai.com/api/docs/pricing.md")!
    private static let maxBytes = 1_048_576

    enum Failure: LocalizedError {
        case http(Int), format, size

        var errorDescription: String? {
            switch self {
            case .http(let status): return tr("OpenAI 价格文档暂时无法读取（HTTP \(status)）。")
            case .format: return tr("官方价表结构发生变化，仍使用上次可用的价格。")
            case .size: return tr("官方价格文档超出了可读取的大小。")
            }
        }
    }

    static func fetch() async throws -> [PriceRule] {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: sourceURL, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("text/markdown", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse,
              response.url?.scheme == "https", response.url?.host == sourceURL.host else { throw Failure.format }
        guard http.statusCode == 200 else { throw Failure.http(http.statusCode) }
        guard response.expectedContentLength <= Int64(maxBytes) else { throw Failure.size }
        var data = Data()
        for try await byte in bytes {
            guard data.count < maxBytes else { throw Failure.size }
            data.append(byte)
        }
        guard let markdown = String(data: data, encoding: .utf8) else { throw Failure.format }
        return try parse(markdown, requireBoundary: true)
    }

    private static let basicColumns: Set<String> = ["model", "input", "output", "cached input"]
    private static let tierColumns: Set<String> = ["model", "short context input", "short context output",
        "short context cached input", "short context 30m write", "short context 12h write",
        "long context input", "long context output", "long context cached input",
        "long context 30m write", "long context 12h write"]

    static func parse(_ markdown: String, requireBoundary: Bool = false) throws -> [PriceRule] {
        let lines = markdown.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let standard = "### Standard pricing data"
        guard let section = lines.firstIndex(of: standard), section == lines.lastIndex(of: standard),
              lines[..<section].last(where: { $0.hasPrefix("Prices per ") }) == "Prices per 1M tokens."
        else { throw Failure.format }
        let threshold = try contextThreshold(in: lines)
        var result = try table(lines, after: section, threshold: threshold, requireBoundary: requireBoundary)

        // A new model can ship with Fast on day one. Look up a separate,
        // uniquely delimited Fast table. It may annotate an existing Standard
        // row, but cannot introduce a model or replace a Standard component.
        let heading = "### Fast pricing data"
        if let fast = lines.firstIndex(of: heading), fast > section, fast == lines.lastIndex(of: heading),
           lines[fast - 1] == "Fast", lines[section..<fast].allSatisfy({ !$0.hasPrefix("Prices per ") }),
           let rows = try? table(lines, after: fast, threshold: threshold, requireBoundary: true, fast: true) {
            let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.key, $0) })
            for i in result.indices {
                let base = result[i]
                if let quote = byID[base.key] { result[i].publishedFastFactor = fastFactor(base, quote) }
            }
        }
        return result
    }

    /// Use a ratio only if *every* rate (including long contexts, reads
    /// and writes) supports it. Never assume a new model costs 2× on Fast.
    private static func fastFactor(_ base: PriceRule, _ quote: PriceRule) -> Double? {
        guard base.longThreshold == quote.longThreshold, base.input > 0 else { return nil }
        let factor = quote.input / base.input
        guard factor.isFinite, factor >= 1 else { return nil }
        func terms(_ r: PriceRule) -> [Double?] {
            [r.output, r.cacheReadRate(long: false), r.cacheWrite, r.cacheWrite12h, r.longInput, r.longOutput,
             r.longThreshold == nil ? nil : r.cacheReadRate(long: true), r.longCacheWrite, r.longCacheWrite12h]
        }
        for (standard, fast) in zip(terms(base), terms(quote)) {
            if standard == nil && fast == nil { continue }
            guard let standard, let fast, abs(standard * factor - fast) <= max(fast, 1) * 1e-10 else { return nil }
        }
        return factor
    }

    private static func table(_ lines: [String], after section: Int, threshold: Int?,
                              requireBoundary: Bool, fast: Bool = false) throws -> [PriceRule] {
        var columns: [String] = []
        var rules: [PriceRule] = []
        var ids = Set<String>()
        var needsSeparator = false, needsRow = false, ended = false
        // A section can have both short/long rows and a simple table. Both
        // must be complete and validated before any rates are published.
        for index in lines.indices.dropFirst(section + 1) {
            let line = lines[index]
            if line.hasPrefix("#") { ended = true; break }
            guard line.first == "|", line.last == "|" else {
                guard !rules.isEmpty, !line.contains("|") else { throw Failure.format }
                let next = lines.index(after: index)
                if next < lines.count, lines[next] == "### \(line) pricing data" {
                    ended = true
                    break
                }
                // Document anchors and descriptive text following the last
                // table are not part of its schema. Verify the next boundary.
                if line.wholeMatch(of: #/<a id="[a-z0-9-]+"><\/a>/#) != nil
                    || (line.contains("eligible background requests") && line.contains("below Standard"))
                    || (fast && line.hasPrefix("Priority processing was renamed Fast mode")) {
                    for i in lines.indices.dropFirst(next) {
                        let note = lines[i]
                        guard !note.contains("|"), !note.hasPrefix("Prices per ") else { throw Failure.format }
                        if note.hasPrefix("#") {
                            guard note.hasSuffix(" pricing data"), note == "### \(lines[i-1]) pricing data" else {
                                throw Failure.format
                            }
                            ended = true
                            break
                        }
                    }
                    guard ended else { throw Failure.format }
                    break
                }
                throw Failure.format
            }
            let cells = line.dropFirst().dropLast().components(separatedBy: "|")
                .map { $0.trimmingCharacters(in: .whitespaces) }
            let header = cells.map { $0.lowercased() }
            if header.contains("model") && !cells.contains(where: { $0.hasPrefix("$") }) {
                let names = Set(header)
                guard !needsRow, !needsSeparator, names.count == header.count,
                      names == basicColumns || names == tierColumns else { throw Failure.format }
                columns = header
                needsSeparator = true
                continue
            }
            guard !columns.isEmpty, columns.count == cells.count else { throw Failure.format }
            if needsSeparator {
                guard cells.allSatisfy({ $0.wholeMatch(of: #/:?-{3,}:?/#) != nil }) else { throw Failure.format }
                needsSeparator = false
                needsRow = true
                continue
            }
            let row = Dictionary(uniqueKeysWithValues: zip(columns, cells))
            if let rule = try rule(from: row, threshold: threshold) {
                guard ids.insert(rule.pattern).inserted else { throw Failure.format }
                rules.append(rule)
                needsRow = false
            }
        }
        guard !rules.isEmpty, !needsRow, !needsSeparator, ended || !requireBoundary else { throw Failure.format }
        return rules
    }

    /// Accept both forms published by OpenAI. Always require two consistent,
    /// explicit bounds, so a changed breakpoint cannot silently inherit 272K.
    private static func contextThreshold(in lines: [String]) throws -> Int? {
        var thresholds = Set<Int>()
        for line in lines {
            let text = line.replacingOccurrences(of: "**", with: "")
            if text.hasPrefix("Short context:") {
                guard let match = text.wholeMatch(of: #/Short context: ≤\s*([1-9][0-9]{0,6})(K?) input tokens\. Long context: >\s*([1-9][0-9]{0,6})(K?) input tokens\./#),
                      match.1 == match.3, match.2 == match.4, let n = Int(match.1) else { throw Failure.format }
                thresholds.insert(n * (match.2 == "K" ? 1_000 : 1))
            } else if text.contains("use Short for requests with up to") {
                guard let match = text.firstMatch(of: #/use Short for requests with up to ([1-9][0-9]{0,2}(?:,[0-9]{3}){1,2}|[1-9][0-9]{0,8}) input tokens(?:, including cached input)?\. Above ([1-9][0-9]{0,2}(?:,[0-9]{3}){1,2}|[1-9][0-9]{0,8}) input tokens, Long rates apply/#),
                      match.1 == match.2, let n = Int(match.1.replacingOccurrences(of: ",", with: "")) else { throw Failure.format }
                thresholds.insert(n)
            }
        }
        guard thresholds.count <= 1 else { throw Failure.format }
        return thresholds.first
    }

    private static func rule(from row: [String: String], threshold: Int?) throws -> PriceRule? {
        let tiered = row["short context input"] != nil
        guard var model = row["model"] else { throw Failure.format }
        if tiered, let threshold, threshold.isMultiple(of: 1000) {
            let suffix = " (<\(threshold / 1000)K context length)"
            if model.hasSuffix(suffix) { model.removeLast(suffix.count) }
        }
        if model.count > 2, model.first == "`", model.last == "`" {
            model = String(model.dropFirst().dropLast())
        }
        guard model.range(of: #"^[a-z0-9][a-z0-9._-]{0,99}$"#, options: .regularExpression) != nil
        else { throw Failure.format }
        func price(_ key: String) throws -> Double? {
            guard let value = row[key] else { throw Failure.format }
            if value == "-" || value == "—" { return nil }
            guard value.range(of: #"^\$[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil,
                  let number = Double(value.dropFirst()), number.isFinite else { throw Failure.format }
            return number
        }
        let prefix = tiered ? "short context " : ""
        guard let input = try price(prefix + "input"), let output = try price(prefix + "output") else { return nil }
        let cached = try price(prefix + "cached input")
        var result = PriceRule(pattern: model, vendor: .openai, input: input, output: output, cacheRead: cached ?? 0)
        result.cacheReadUnavailable = cached == nil ? true : nil
        if tiered {
            guard let threshold else { throw Failure.format }
            guard let longInput = try price("long context input"),
                  let longOutput = try price("long context output") else { return nil }
            let longRead = try price("long context cached input")
            result.longThreshold = threshold
            result.longInput = longInput
            result.longOutput = longOutput
            result.longCacheRead = longRead ?? 0
            result.longCacheReadUnavailable = longRead == nil ? true : nil
            result.cacheWrite = try price("short context 30m write")
            result.longCacheWrite = try price("long context 30m write")
            result.cacheWrite12h = try price("short context 12h write")
            result.longCacheWrite12h = try price("long context 12h write")
        }
        let hasWriteRate = result.cacheWrite != nil || result.longCacheWrite != nil
        result.note = hasWriteRate ? tr("OpenAI Standard · 按留存时长计费") : tr("OpenAI Standard · USD / 百万 Token")
        return result
    }
}

/// A new model gets an earlier check, without a download on each write or each
/// window activation. The minute clock handles retries when publication lags.
struct PriceCheckPolicy {
    var missing: [String: Date] = [:]
    private var checked = Set<String>()
    private var lastAttempt: Date?

    private func recent(at now: Date) -> Set<String> {
        Set(missing.compactMap { id, date in
            (0..<86_400).contains(now.timeIntervalSince(date)) ? id : nil
        })
    }

    func due(lastSuccess: Date?, now: Date) -> Bool {
        let age = lastAttempt.map { now.timeIntervalSince($0) } ?? .infinity
        let since = lastSuccess.map { now.timeIntervalSince($0) } ?? .infinity
        let ids = recent(at: now)
        if !ids.isEmpty && !ids.isSubset(of: checked) && age >= 120 && since >= 120 { return true }
        return age >= 3600 && since >= (ids.isEmpty ? 86_400 : 3600)
    }

    mutating func recordAttempt(at now: Date) {
        lastAttempt = now
        checked = recent(at: now)
    }
}
