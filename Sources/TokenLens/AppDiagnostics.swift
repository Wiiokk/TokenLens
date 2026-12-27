import Darwin
import Foundation
import OSLog

/// Small local incident log. The public methods accept operational metadata only.
/// Formatting, deduplication, rotation and disk I/O all run on the same utility queue.
final class AppDiagnostics: @unchecked Sendable {
    static let standard = AppDiagnostics(directory: URL.libraryDirectory.appending(path: "Logs/Token Lens"))
    private let directory: URL
    private let byteLimit: Int
    private let queue = DispatchQueue(label: "local.tokenlens.diagnostics", qos: .utility)
    private let clock = ISO8601DateFormatter()
    private var signatures: [String: String] = [:]
    private var lastScan: (at: Date, failures: Int)?
    private var lastReplay: Date?
    private var replayCount = 0
    private var failedToWrite = false

    init(directory: URL, byteLimit: Int = 512 * 1024) {
        self.directory = directory
        self.byteLimit = byteLimit
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        clock.timeZone = .current
    }

    private func file(_ generation: Int = 0) -> URL {
        directory.appending(path: generation == 0 ? "TokenLens.log" : "TokenLens.\(generation).log")
    }

    private func percentage(_ value: Double?, digits: Int = 1) -> String {
        guard let value, value.isFinite, (0...100).contains(value) else { return "-" }
        return String(format: "%.*f", locale: Locale(identifier: "en_US_POSIX"), min(2, max(0, digits)), value)
    }

    enum ReplyDecision: String, Sendable { case checking, superseded, confirmed }

    /// Never hand the log a session ID, project name, path or message.
    func reply(client: Client, outcome: WorkReply.Outcome, decision: ReplyDecision) {
        queue.async {
            self.record("notice.issue", "client=\(client.rawValue) event=\(outcome.rawValue) decision=\(decision.rawValue)")
        }
    }

    func launched() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "dev"
        queue.async { self.record("app.start", "version=\(version) build=\(build)") }
    }

    func scan(files: Int, records: Int, failures: Int, elapsedMS: Int) {
        queue.async {
            let now = Date.now
            if let prior = self.lastScan, prior.failures == failures, now.timeIntervalSince(prior.at) < 60 { return }
            self.lastScan = (now, failures)
            self.record("ledger.scan", "files=\(files) records=\(records) failed=\(failures) elapsed_ms=\(elapsedMS)")
        }
    }

    func accountRead(automatic: Bool, error: Error? = nil, buckets: Int? = nil, journalSaved: Bool = true) {
        let result: String
        if let error {
            result = (error as? LimitReadError).map { String(describing: $0) } ?? "unavailable"
        } else {
            result = buckets == nil ? "started" : journalSaved ? "ok" : "journal_write_failed"
        }
        queue.async {
            self.record("account.read", "trigger=\(automatic ? "automatic" : "manual") result=\(result) buckets=\(buckets ?? 0)")
        }
    }

    func replaysIgnored(_ count: Int) {
        guard count > 0 else { return }
        queue.async {
            self.replayCount += count
            let now = Date.now
            guard self.lastReplay.map({ now.timeIntervalSince($0) >= 30 }) ?? true else { return }
            self.record("quota.replay", "ignored_since_last=\(self.replayCount)")
            self.lastReplay = now
            self.replayCount = 0
        }
    }

    func sample(_ quota: CodexQuota, direct: Bool) {
        guard quota.supportsCodexWork, let weekly = quota.windows.first(where: { $0.minutes == 10_080 }) else { return }
        queue.async {
            let fields = "source=\(direct ? "account" : "session") remaining=\(self.percentage(weekly.remainingPercent)) reset=\(self.stamp(weekly.resetsAt))"
            self.record("weekly.input", fields + " observed=" + self.stamp(quota.observedAt),
                        key: direct ? "input.account" : "input.session", signature: fields)
        }
    }

    // Use the timeline's accounting rules, not a second interpretation of a
    // balance increase. The account key is used only to scope the in-memory check.
    func confirmedWeeklyReset(in rows: [QuotaReading], account: CodexAccountLimits) {
        guard let key = account.accountKey, !key.isEmpty,
              let report = account.buckets.first(where: { $0.supportsCodexWork }),
              let window = report.snapshot.windows.first(where: { $0.minutes == 10_080 }),
              let deadline = window.resetsAt, deadline > account.observedAt else { return }
        queue.async {
            let scope = "reset." + account.root + "|" + key + "|" + report.id + "|" + window.id
            let signature = self.stamp(deadline)
            guard self.signatures[scope] != signature else { return }
            let start = account.observedAt.addingTimeInterval(-48 * 3600)
            let history = rows.filter { $0.source == account.root && $0.account == key && $0.poolID == report.id &&
                $0.window == window.id && $0.minutes == 10_080 && $0.date >= start && $0.date <= account.observedAt }
            let interval = DateInterval(start: start, end: account.observedAt.addingTimeInterval(0.001))
            let changes = QuotaReplenishment(history: history, interval: interval)
            guard let event = changes.events.last, event.kind == .earlyReset, event.evidence == .direct,
                  history.contains(where: { $0.date == event.observedAt && $0.direct == true &&
                      CodexQuota.Window.sameReset($0.reset, deadline) }) else {
                self.signatures[scope] = signature
                return
            }
            let fields = "kind=early evidence=account before=\(self.percentage(100 - event.beforeUsed))" +
                " after=\(self.percentage(100 - event.afterUsed)) restored_points=\(self.percentage(event.points))" +
                " first_seen=\(self.stamp(event.date)) confirmed=\(self.stamp(event.observedAt)) reset=\(signature)"
            self.record("weekly.reset", fields, key: scope, signature: signature,
                        confirmation: self.stamp(event.observedAt))
        }
    }

    // Stable, nonlocalized codes only. Never record an arbitrary status,
    // project name, or the rotating display copy as a diagnostic.
    enum WeeklyState: String, Sendable {
        case checking = "checking_log", older = "older_log", bridged = "last_estimate"
        case measured, estimated, syncing, calculating, expired, validating, unconfirmed
        case unaccounted = "shared_debit", sampling, small = "small_change"
        case unmatched = "unmatched_work", unstable, insufficient

        static func reason(_ forecast: CodexQuotaForecast, at date: Date, computing: Bool, syncing: Bool) -> Self {
            if forecast.unattributedUsage != nil { return .unaccounted }
            if syncing { return .syncing }
            if forecast.atMeasurement { return .measured }
            if computing { return .calculating }
            if let estimate = forecast.estimate {
                return date >= estimate.validUntil ? .expired : .validating
            }
            switch forecast.waitingReason {
            case .insufficientSteps: return .sampling
            case .awaitingConfirmedWork: return .unconfirmed
            case .smallChange: return .small
            case .unmatchedWork: return .unmatched
            case .unstableCalibration: return .unstable
            case .unreliableValidation: return .validating
            case .staleMeasurement: return .expired
            case nil: return .insufficient
            }
        }
    }

    func weekly(measured: Double, estimate: Double?, state: String, direct: Bool, observed: Date,
                reset: Date?, surface: String = "dashboard", boost: Bool = false, estimateDigits: Int? = nil) {
        let safeState = WeeklyState(rawValue: state)?.rawValue ?? "unknown"
        let location = surface == "menu" ? "menu" : "dashboard"
        queue.async {
            let fields = "surface=\(location) mode=\(boost ? "boost" : "standard") measured=\(self.percentage(measured)) estimate=\(self.percentage(estimate, digits: estimateDigits ?? (boost ? 2 : 1))) state=\(safeState) source=\(direct ? "account" : "session") reset=\(self.stamp(reset))"
            self.record("weekly.display", fields + " observed=" + self.stamp(observed),
                        key: "display." + location, signature: fields)
        }
    }

    private func stamp(_ date: Date?) -> String { date.map(clock.string(from:)) ?? "-" }

    /// Drain pending events before opening the current file from Settings.
    func fileForViewing() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    try self.withFileLock { try self.createFileIfNeeded() }
                    continuation.resume(returning: self.file())
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    private func record(_ event: String, _ fields: String, key: String? = nil, signature: String? = nil,
                        confirmation: String? = nil) {
        if let key, let signature, signatures[key] == signature { return }
        let data = Data("\(stamp(.now)) \(event) \(fields)\n".utf8)
        do {
            try withFileLock {
                try createFileIfNeeded()
                // Reopening the app replays the same account journal. Only a
                // confirmed reset needs this cross-launch check, under the lock.
                if let confirmation {
                    let marker = Data(" confirmed=\(confirmation) reset=".utf8)
                    for generation in 0...2 {
                        if let log = try? Data(contentsOf: file(generation)), log.range(of: marker) != nil { return }
                    }
                }
                let attributes = try FileManager.default.attributesOfItem(atPath: file().path)
                let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
                if size > 0 && size + data.count > byteLimit {
                    let fm = FileManager.default
                    if fm.fileExists(atPath: file(2).path) { try fm.removeItem(at: file(2)) }
                    if fm.fileExists(atPath: file(1).path) { try fm.moveItem(at: file(1), to: file(2)) }
                    try fm.moveItem(at: file(), to: file(1))
                    try createFileIfNeeded()
                }
                let handle = try FileHandle(forWritingTo: file())
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            }
            if let key { signatures[key] = signature }
            failedToWrite = false
        } catch {
            if !failedToWrite {
                Logger(subsystem: "local.tokenlens.app", category: "diagnostics").error("Could not append local diagnostic log")
                failedToWrite = true
            }
        }
    }

    private func createFileIfNeeded() throws {
        let fd = Darwin.open(file().path, O_CREAT | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        Darwin.close(fd)
    }

    private func withFileLock(_ work: () throws -> Void) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let fd = Darwin.open(directory.appending(path: ".lock").path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { Darwin.close(fd) }
        while flock(fd, LOCK_EX) != 0 {
            if errno != EINTR { throw POSIXError(.EIO) }
        }
        try work()
    }
}
