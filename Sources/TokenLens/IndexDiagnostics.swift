import CryptoKit
import Foundation

/// Opt-in local regression benchmark. Output contains counts and a checksum, never source content.
enum IndexDiagnostics {
    static func run(root: String, directory: String, mode: String) throws {
        guard ["full", "cold", "recover"].contains(mode) else { throw CocoaError(.fileReadUnknown) }
        let config = LoadConfig(claudeEnabled: false, claudePath: "", codexEnabled: true, codexPath: root,
                                codexArchived: true, harnessEnabled: false, harnessPath: "", chatEnabled: false)
        let index = LedgerIndex(directory: URL(fileURLWithPath: directory))
        let start = ProcessInfo.processInfo.systemUptime
        let restored = mode == "recover" ? UsageLoader.load(config: config, cache: [:], codexRoots: [root], index: index, mode: .previous) : nil
        let first = ProcessInfo.processInfo.systemUptime - start
        let result = UsageLoader.load(config: config, cache: restored?.cache ?? [:], codexRoots: [root],
                                      index: mode == "full" ? nil : index, mode: mode == "cold" ? .rebuild : .refresh)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        var hasher = SHA256()
        let book = PriceBook(rules: Pricing.defaults, usdToCny: 7, display: .usd)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        var total = 0, cost = 0.0, unknown = 0
        for var event in result.events {
            event.detail = nil; event.indexedDetailFile = nil; event.indexedDetailIdentity = nil
            hasher.update(data: try encoder.encode(event))
            total += event.total
            let charge = book.charge(event)
            cost += charge.known ?? 0
            if charge.incomplete { unknown += 1 }
        }
        hasher.update(data: try encoder.encode(result.execution))
        for point in result.quotaHistory {
            hasher.update(data: Data("\(point.source)|\(point.account ?? "")|\(point.window)|\(point.minutes ?? -1)|\(point.date.timeIntervalSince1970)|\(point.used)|\(point.reset?.timeIntervalSince1970 ?? 0)\n".utf8))
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        let times = String(format: "%.3fs previous=%.3fs", elapsed, first)
        print("mode=\(mode) time=\(times) files=\(result.cache.count) records=\(result.events.count) tokens=\(total) USD=\(cost) unpriced=\(unknown) quota=\(result.quotaHistory.count) failures=\(result.sources.reduce(0) { $0 + $1.failed }) digest=\(digest)")
    }
}
