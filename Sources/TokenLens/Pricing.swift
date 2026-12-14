import Foundation

/// USD per million tokens. Cache writes are priced off `input`
/// (1.25x for the 5-minute TTL, 2x for the 1-hour TTL).
struct ModelPrice: Sendable {
    let input: Double
    let output: Double
    let cacheRead: Double
}

enum Pricing {
    // Anthropic first-party API list prices, longest prefix wins.
    private static let table: [(prefix: String, price: ModelPrice)] = [
        ("claude-fable-5-1", .init(input: 10, output: 50, cacheRead: 0.25)),
        ("claude-mythos-5-1", .init(input: 10, output: 50, cacheRead: 0.25)),
        ("claude-fable-5", .init(input: 10, output: 50, cacheRead: 1.0)),
        ("claude-mythos-5", .init(input: 10, output: 50, cacheRead: 1.0)),
        ("claude-opus-5-5", .init(input: 4, output: 20, cacheRead: 0.20)),
        ("claude-opus-5", .init(input: 5, output: 25, cacheRead: 0.5)),
        ("claude-opus-4-8", .init(input: 5, output: 25, cacheRead: 0.5)),
        ("claude-opus-4-7", .init(input: 5, output: 25, cacheRead: 0.5)),
        ("claude-opus-4-6", .init(input: 5, output: 25, cacheRead: 0.5)),
        ("claude-sonnet-5-5", .init(input: 2, output: 10, cacheRead: 0.20)),
        ("claude-sonnet-5", .init(input: 2, output: 10, cacheRead: 0.20)),
        ("claude-sonnet-4-6", .init(input: 3, output: 15, cacheRead: 0.3)),
        ("claude-haiku-5-5", .init(input: 0.1, output: 0.5, cacheRead: 0.01)),
        ("claude-haiku-4-5", .init(input: 1, output: 5, cacheRead: 0.1)),
    ].sorted { $0.prefix.count > $1.prefix.count }

    // Family-level fallback for ids not in the table.
    private static let families: [(String, ModelPrice)] = [
        ("fable", .init(input: 10, output: 50, cacheRead: 0.25)),
        ("mythos", .init(input: 10, output: 50, cacheRead: 0.25)),
        ("opus", .init(input: 5, output: 25, cacheRead: 0.5)),
        ("sonnet", .init(input: 3, output: 15, cacheRead: 0.3)),
        ("haiku", .init(input: 1, output: 5, cacheRead: 0.1)),
    ]

    static func price(for model: String) -> ModelPrice? {
        let id = model.lowercased()
        if let hit = table.first(where: { id.hasPrefix($0.prefix) }) { return hit.price }
        return families.first(where: { id.contains($0.0) })?.1
    }

    static func cost(model: String, input: Int, output: Int, write5m: Int, write1h: Int,
                     cacheRead: Int, fast: Bool) -> Double {
        guard let p = price(for: model) else { return 0 }
        let usd = Double(input) * p.input
            + Double(output) * p.output
            + Double(write5m) * p.input * 1.25
            + Double(write1h) * p.input * 2
            + Double(cacheRead) * p.cacheRead
        return usd / 1_000_000 * (fast ? 2 : 1)
    }

    /// "claude-opus-5-5" -> "Opus 5.5", "claude-sonnet-4-5-20250929" -> "Sonnet 4.5".
    static func displayName(_ model: String) -> String {
        var parts = model.lowercased().split(separator: "-").map(String.init)
        if parts.first == "claude" { parts.removeFirst() }
        guard let familyIndex = parts.firstIndex(where: { Int($0) == nil }) else { return model }
        let family = parts[familyIndex].prefix(1).uppercased() + parts[familyIndex].dropFirst()
        let version = parts.enumerated()
            .filter { $0.offset != familyIndex && Int($0.element) != nil && $0.element.count <= 2 }
            .map(\.element)
        return version.isEmpty ? family : family + " " + version.joined(separator: ".")
    }
}
