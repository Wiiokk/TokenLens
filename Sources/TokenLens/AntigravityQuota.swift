import Darwin
import Foundation

/// A status-line callback is an account observation. Its cumulative context counters are never usage events.
struct AntigravityQuota: Codable, Equatable, Sendable {
    struct Bucket: Codable, Identifiable, Equatable, Sendable {
        let id: String
        let fraction: Double?
        let amount: Double?
        let reset: Date?
        let disabled: Bool

        var readout: String {
            if disabled { return "已停用" }
            if let fraction { return "剩余 " + (fraction * 100).formatted(.number.precision(.fractionLength(0...1))) + "%" }
            if let amount { return "剩余额度 " + amount.formatted() }
            return "暂无读数"
        }
    }
    let observed: Date
    let buckets: [Bucket]

    static func file(root: String) -> URL {
        let products = AntigravityFiles.products(root)
        let product = products.first { $0.url.lastPathComponent == "antigravity-cli" } ?? products[0]
        return product.url.appending(path: "tokenlens-usage/quota.json")
    }

    static func load(root: String) -> Self? {
        guard let data = try? Data(contentsOf: file(root: root)) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    static func parse(_ data: Data, at now: Date) throws -> Self? {
        struct Status: Decodable {
            struct Raw: Decodable {
                var remainingFraction: Double?
                var remainingAmount: Double?
                var resetTime: String?
                var resetInSeconds: Double?
                var disabled: Bool?
            }
            let product: String?
            let quota: [String: Raw]?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let status = try decoder.decode(Status.self, from: data)
        guard status.product == "antigravity" || (status.product == nil && status.quota != nil) else {
            throw CocoaError(.coderReadCorrupt)
        }
        guard let quota = status.quota else { return nil }
        let (fractional, plain) = UsageLoader.makeISO()
        let groups = quota.compactMap { id, raw -> Bucket? in
            guard !id.isEmpty, id.count <= 100 else { return nil }
            let fraction = raw.remainingFraction.flatMap { (0...1).contains($0) ? $0 : nil }
            let amount = raw.remainingAmount.flatMap { $0 >= 0 ? $0 : nil }
            guard fraction != nil || amount != nil || raw.disabled == true else { return nil }
            let reset = raw.resetTime.flatMap { fractional.date(from: $0) ?? plain.date(from: $0) }
                ?? raw.resetInSeconds.flatMap { (0...31_622_400).contains($0) ? Date(timeIntervalSince1970: (now.timeIntervalSince1970 + $0).rounded()) : nil }
            return Bucket(id: id, fraction: fraction, amount: amount, reset: reset, disabled: raw.disabled == true)
        }.sorted { $0.id < $1.id }
        return Self(observed: now, buckets: groups)
    }

    static func save(_ snapshot: Self, root: String) throws {
        let url = file(root: root)
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        // Multiple CLI windows may finish their callbacks in a different order.
        let lock = Darwin.open(directory.appending(path: ".quota.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { Darwin.close(lock) }
        while flock(lock, LOCK_EX) != 0 {
            if errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        if let last = load(root: root) {
            guard snapshot.observed >= last.observed else { return }
            let unchanged = last.buckets.count == snapshot.buckets.count && zip(last.buckets, snapshot.buckets).allSatisfy { a, b in
                let sameReset = a.reset == b.reset || (a.reset.flatMap { x in b.reset.map { abs(x.timeIntervalSince($0)) <= 2 } } == true)
                return a.id == b.id && a.fraction == b.fraction && a.amount == b.amount && a.disabled == b.disabled && sameReset
            }
            if unchanged && snapshot.observed.timeIntervalSince(last.observed) < 900 { return }
        }
        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
    }
}
