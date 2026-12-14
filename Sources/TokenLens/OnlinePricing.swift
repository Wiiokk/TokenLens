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
            case .format: return tr("未能验证官方标准文本价格表的格式。")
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
        return try parse(markdown)
    }

    private static let basicColumns: Set<String> = ["model", "input", "output", "cached input"]
    private static let tierColumns: Set<String> = ["model", "short context input", "short context output",
        "short context cached input", "short context 30m write", "short context 12h write",
        "long context input", "long context output", "long context cached input",
        "long context 30m write", "long context 12h write"]

    static func parse(_ markdown: String) throws -> [PriceRule] {
        let lines = markdown.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let section = lines.firstIndex(of: "### Standard pricing data"),
              lines[..<section].last(where: { $0.hasPrefix("Prices per ") }) == "Prices per 1M tokens."
        else { throw Failure.format }
        let threshold = try contextThreshold(in: lines)
        var columns: [String] = []
        var rules: [PriceRule] = []
        var ids = Set<String>()
        // Bind both accepted tables to this one named section. A following heading ends it.
        for index in lines.indices.dropFirst(section + 1) {
            let line = lines[index]
            if line.hasPrefix("#") { break }
            guard !line.isEmpty else { continue }
            guard line.first == "|", line.last == "|" else {
                // A background-window discount note now separates Standard from Fast.
                // Only accept it after the table, immediately before a verified tier boundary.
                if !rules.isEmpty, !line.contains("|"), line.contains("eligible background requests"),
                   line.contains("below Standard") {
                    let next = lines.dropFirst(index + 1).lazy.filter { !$0.isEmpty }.prefix(2)
                    guard next.elementsEqual(["Fast", "### Fast pricing data"]) else { throw Failure.format }
                    break
                }
                // The publisher puts a plain tab label immediately before the next tier's heading.
                let next = lines.dropFirst(index + 1).first { !$0.isEmpty }
                guard next == "### \(line) pricing data" else { throw Failure.format }
                break
            }
            let cells = line.dropFirst().dropLast().components(separatedBy: "|")
                .map { $0.trimmingCharacters(in: .whitespaces) }
            let header = cells.map { $0.lowercased() }
            if header.contains("model") {
                let names = Set(header)
                guard names.count == header.count, names == basicColumns || names == tierColumns else { throw Failure.format }
                columns = header
                continue
            }
            guard !columns.isEmpty, columns.count == cells.count else { throw Failure.format }
            if cells.allSatisfy({ $0.range(of: #"^:?-{3,}:?$"#, options: .regularExpression) != nil }) { continue }
            let row = Dictionary(uniqueKeysWithValues: zip(columns, cells))
            if let rule = try rule(from: row, threshold: threshold) {
                guard ids.insert(rule.pattern).inserted else { throw Failure.format }
                rules.append(rule)
            }
        }
        guard !rules.isEmpty else { throw Failure.format }
        return rules
    }

    /// A different threshold may be published later. Use the pair of explicit bounds
    /// only when they agree. Tiered prices are otherwise ambiguous.
    private static func contextThreshold(in lines: [String]) throws -> Int? {
        let declarations = lines.filter { $0.hasPrefix("Short context:") }
        guard !declarations.isEmpty else { return nil }
        let pattern = #"^Short context: ≤([1-9][0-9]{0,5})(K?) input tokens\. Long context: >([1-9][0-9]{0,5})(K?) input tokens\.$"#
        var thresholds = Set<Int>()
        for declaration in declarations {
            guard let match = declaration.wholeMatch(of: try Regex(pattern)),
                  let first = match[1].substring, let second = match[3].substring,
                  first == second, match[2].substring == match[4].substring, let amount = Int(first)
            else { throw Failure.format }
            thresholds.insert(amount * (match[2].substring == "K" ? 1000 : 1))
        }
        guard thresholds.count == 1 else { throw Failure.format }
        return thresholds.first
    }

    private static func rule(from row: [String: String], threshold: Int?) throws -> PriceRule? {
        let tiered = row["short context input"] != nil
        guard var model = row["model"] else { throw Failure.format }
        if tiered, let threshold, threshold.isMultiple(of: 1000) {
            let suffix = " (<\(threshold / 1000)K context length)"
            if model.hasSuffix(suffix) { model.removeLast(suffix.count) }
        }
        guard model.range(of: #"^[a-z0-9][a-z0-9.-]{0,99}$"#, options: .regularExpression) != nil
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
