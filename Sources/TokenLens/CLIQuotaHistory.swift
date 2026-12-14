import Darwin
import Foundation

/// One append per accepted snapshot, under the writer's existing per-profile/root file lock.
/// History stays beside its snapshot. A callback never reads an entire growing history to append.
enum CLIQuotaJournal {
    private static func directory(_ file: URL) -> URL {
        file.deletingPathExtension().appendingPathExtension("history")
    }

    private static func month(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return String(format: "%04d-%02d", calendar.component(.year, from: date), calendar.component(.month, from: date))
    }

    static func append<T: Encodable>(_ item: T, at date: Date, beside file: URL) throws {
        let folder = directory(file)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = folder.appending(path: month(date) + ".jsonl").path
        let fd = Darwin.open(path, O_CREAT | O_APPEND | O_WRONLY | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        // A partial last write after a crash cannot swallow the first valid row on retry.
        var data = Data([10]); data.append(try JSONEncoder().encode(item)); data.append(10)
        try output.write(contentsOf: data)
        try output.close()
    }

    static func read<T: Decodable>(_ type: T.Type, beside file: URL, in interval: DateInterval) -> [T] {
        let directory = directory(file), first = month(interval.start), last = month(interval.end)
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        var rows: [T] = []
        for url in files where url.pathExtension == "jsonl" {
            guard !Task.isCancelled else { return [] }
            let month = url.deletingPathExtension().lastPathComponent
            guard month >= first && month <= last,
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
            let decoder = JSONDecoder()
            for line in data.split(separator: 10) {
                if Task.isCancelled { return [] }
                if let item = try? decoder.decode(type, from: line) { rows.append(item) }
            }
        }
        return rows
    }
}

struct QuotaCountReading: Hashable, Identifiable, Sendable {
    let window, label: String
    let date: Date
    let remaining: Double
    let reset: Date?
    let source: String
    var id: Self { self }
}

extension AntigravityQuota {
    func historyReadings() -> (percentages: [QuotaReading], counts: [QuotaCountReading]) {
        var percentages: [QuotaReading] = [], counts: [QuotaCountReading] = []
        for bucket in buckets where !bucket.disabled && !bucket.isExpired(at: observed) {
            if let fraction = bucket.fraction, fraction.isFinite, (0...1).contains(fraction) {
                let window = bucket.window ?? bucket.id.split(separator: "-").last.map(String.init)
                let minutes = window == "5h" ? 300 : window == "weekly" ? 10_080 : nil
                percentages.append(QuotaReading(source: "Antigravity CLI", account: accountKey, window: bucket.id, minutes: minutes,
                    date: observed, used: (1 - fraction) * 100, reset: bucket.reset, direct: source == .usageCommand, windowLabel: bucket.label))
            }
            if let remaining = bucket.amount, remaining.isFinite, remaining >= 0 {
                counts.append(QuotaCountReading(window: bucket.id, label: bucket.label, date: observed,
                    remaining: remaining, reset: bucket.reset, source: sourceLabel + (accountKey.map { " · " + $0.prefix(6) } ?? tr(" · 未识别账户"))))
            }
        }
        return (percentages, counts)
    }
}

extension ClaudeCodeQuota {
    static func history(beside file: URL, account: String?, in interval: DateInterval) -> [QuotaReading] {
        // Distinct sign-ins on an unidentified profile cannot be attributed to the same person.
        var samples = account == nil ? [] : CLIQuotaJournal.read(Self.self, beside: file, in: interval)
        if let current = load(file, account: account) { samples.append(current) }
        return Array(Set(samples.filter {
            $0.account == account && $0.observed >= interval.start && $0.observed < interval.end
        }.flatMap { $0.historyReadings() }))
    }

    func historyReadings() -> [QuotaReading] {
        [("five_hour", 300, fiveHour), ("seven_day", 10_080, sevenDay)].compactMap { id, minutes, window in
            guard let window, window.used.isFinite, (0...100).contains(window.used), window.reset.map({ $0 > observed }) ?? true else { return nil }
            return QuotaReading(source: "Claude Code CLI", account: account, window: id, minutes: minutes,
                                date: observed, used: window.used, reset: window.reset)
        }
    }
}
