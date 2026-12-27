import Foundation
import SQLite3

/// Activity and billing have different clocks. A pause may occur inside a task,
/// and listening can consume allowance even when no task exists.
struct SkydiveUsageSnapshot: Encodable, Sendable {
    enum Status: String, Encodable { case ready, partial, unavailable, notFound }
    enum StoreStatus: String, Error, Encodable { case ready, busy, unsupported, unavailable }

    struct Activity: Encodable, Sendable {
        let taskCount: Int
        let incompleteTaskCount: Int
        let commandCount: Int
        let taskSpanMilliseconds: Int64?
    }

    struct Store: Encodable, Sendable {
        let status: StoreStatus
        let activity: Activity?
        let measurement: SkydiveMeasurement?

        private enum CodingKeys: CodingKey {
            case status, activity, tokens, credits, measurementStart, measurementEnd
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(status, forKey: .status)
            try container.encode(activity, forKey: .activity)
            // Explicit nulls distinguish unavailable metering from a measured zero.
            try container.encode(measurement?.tokens, forKey: .tokens)
            try container.encode(measurement?.credits, forKey: .credits)
            try container.encodeIfPresent(measurement?.interval.start, forKey: .measurementStart)
            try container.encodeIfPresent(measurement?.interval.end, forKey: .measurementEnd)
        }
    }

    let schemaVersion = 1
    let source = "skydive"
    let status: Status
    let stores: [Store]

    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self) + Data([0x0A])
    }
}

/// A future provider must verify the store association and return only
/// Skydive-specific totals for one explicit interval. Shared quota changes,
/// percentages of daily usage and estimated prices do not qualify.
struct SkydiveMeasurement: Sendable {
    let interval: DateInterval
    let tokens: Int64?
    let credits: Decimal?

    init?(interval: DateInterval, tokens: Int64?, credits: Decimal?) {
        guard interval.duration.isFinite, interval.duration > 0,
              interval.start.timeIntervalSince1970.isFinite, interval.end.timeIntervalSince1970.isFinite,
              tokens != nil || credits != nil, (tokens ?? 0) >= 0,
              credits?.isNaN != true, (credits ?? 0) >= 0 else { return nil }
        self.interval = interval
        self.tokens = tokens
        self.credits = credits
    }
}

/// Only called on explicit request. No monitoring, trial requests, or UsageEvent writes.
enum SkydiveUsageReader {
    private typealias StoreStatus = SkydiveUsageSnapshot.StoreStatus
    private static let tasks = URL.applicationSupportDirectory.appending(path: "com.openai.sky.dive/Tasks")

    static func read(root: URL = tasks, measurement: ((URL) -> SkydiveMeasurement?)? = nil) -> SkydiveUsageSnapshot {
        let databases: [URL]
        do {
            guard let rootInfo = try attributes(root) else { return .init(status: .notFound, stores: []) }
            guard rootInfo[.type] as? FileAttributeType == .typeDirectory else { throw StoreStatus.unavailable }
            let children = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            let folders = try children.filter { try attributes($0)?[.type] as? FileAttributeType == .typeDirectory }
            databases = try ([root] + folders.sorted { $0.path < $1.path }).compactMap { folder in
                let url = folder.appending(path: "primary.sqlite3")
                return try attributes(url)?[.type] as? FileAttributeType == .typeRegular ? url : nil
            }
        } catch {
            return .init(status: .unavailable, stores: [])
        }
        guard !databases.isEmpty else { return .init(status: .notFound, stores: []) }

        let stores = databases.map { url -> SkydiveUsageSnapshot.Store in
            do {
                let activity = try activity(at: url)
                return .init(status: .ready, activity: activity, measurement: measurement?(url))
            } catch {
                return .init(status: error as? StoreStatus ?? .unavailable, activity: nil, measurement: nil)
            }
        }
        let ready = stores.filter { $0.status == .ready }.count
        let status: SkydiveUsageSnapshot.Status = ready == stores.count ? .ready : ready == 0 ? .unavailable : .partial
        return .init(status: status, stores: stores)
    }

    private static func attributes(_ url: URL) throws -> [FileAttributeKey: Any]? {
        do { return try FileManager.default.attributesOfItem(atPath: url.path) }
        catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    private struct FileStamp: Equatable {
        let inode: UInt64
        let size: UInt64
        let modified: Date

        init?(_ url: URL) throws {
            guard let info = try attributes(url) else { return nil }
            guard info[.type] as? FileAttributeType == .typeRegular,
                  let inode = info[.systemFileNumber] as? NSNumber,
                  let size = info[.size] as? NSNumber, let date = info[.modificationDate] as? Date else {
                throw StoreStatus.unavailable
            }
            self.inode = inode.uint64Value
            self.size = size.uint64Value
            modified = date
        }
    }

    private static func activity(at url: URL) throws -> SkydiveUsageSnapshot.Activity {
        let wal = URL(fileURLWithPath: url.path + "-wal")
        let journal = URL(fileURLWithPath: url.path + "-journal")
        guard let before = try FileStamp(url), before.size > 0,
              try FileStamp(journal) == nil else { throw StoreStatus.busy }
        let hasWAL = try FileStamp(wal) != nil
        // Read live WAL pages in a transaction. A cleanly closed WAL database needs
        // immutable mode to prevent SQLite from creating new sidecars on read.
        if hasWAL, try FileStamp(URL(fileURLWithPath: url.path + "-shm")) == nil { throw StoreStatus.busy }
        let uri = url.absoluteString + (hasWAL ? "?mode=ro" : "?mode=ro&immutable=1")
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW
        let rc = sqlite3_open_v2(uri, &handle, flags, nil)
        defer { sqlite3_close(handle) }
        guard rc == SQLITE_OK, let db = handle else { throw StoreStatus.unavailable }
        sqlite3_busy_timeout(db, 150)
        try check(sqlite3_exec(db, "PRAGMA query_only=ON; PRAGMA trusted_schema=OFF; BEGIN", nil, nil, nil))
        guard try scalar(db, "PRAGMA user_version") == 4,
              try scalar(db, "SELECT count(*) FROM sqlite_schema WHERE type='table' AND name IN ('tasks','history_items')") == 2
        else { throw StoreStatus.unsupported }

        // Extract only the two timestamps in SQL. Transcript fields and encrypted
        // history payloads must never cross the database boundary.
        let sql = """
            SELECT CASE WHEN json_valid(body) THEN
                     CASE WHEN json_type(body,'$.activated') IN ('integer','real')
                          THEN json_extract(body,'$.activated') END END,
                   CASE WHEN json_valid(body) THEN
                     CASE WHEN json_type(body,'$.deactivated') IN ('integer','real')
                          THEN json_extract(body,'$.deactivated') END END
            FROM (SELECT CAST(record AS TEXT) AS body FROM tasks)
            """
        var count = 0
        var spans: [DateInterval] = []
        try rows(db, sql) { statement in
            count += 1
            let start = sqlite3_column_double(statement, 0)
            let end = sqlite3_column_double(statement, 1)
            guard start > 0, end >= start, end < 32_503_680_000 else { return }
            spans.append(DateInterval(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end)))
        }
        let commands = try scalar(db, "SELECT count(*) FROM history_items WHERE kind='command'")
        // No locks protect an immutable snapshot. Discard it if a writer arrived.
        if !hasWAL {
            guard try FileStamp(url) == before, try FileStamp(wal) == nil,
                  try FileStamp(journal) == nil else { throw StoreStatus.busy }
        }
        let ms = spans.isEmpty ? nil : Int64((ExecutionSnapshot.unionDuration(spans) * 1000).rounded())
        return .init(taskCount: count, incompleteTaskCount: count - spans.count,
                     commandCount: commands, taskSpanMilliseconds: ms)
    }

    private static func check(_ result: Int32) throws {
        if result == SQLITE_BUSY || result == SQLITE_LOCKED { throw StoreStatus.busy }
        guard result == SQLITE_OK else { throw StoreStatus.unavailable }
    }

    private static func scalar(_ db: OpaquePointer, _ sql: String) throws -> Int {
        var value: Int?
        try rows(db, sql) { value = Int(sqlite3_column_int64($0, 0)) }
        guard let value else { throw StoreStatus.unavailable }
        return value
    }

    private static func rows(_ db: OpaquePointer, _ sql: String, body: (OpaquePointer) -> Void) throws {
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        try check(sqlite3_prepare_v2(db, sql, -1, &query, nil))
        guard let query else { throw StoreStatus.unavailable }
        while true {
            switch sqlite3_step(query) {
            case SQLITE_ROW: body(query)
            case SQLITE_DONE: return
            case SQLITE_BUSY, SQLITE_LOCKED: throw StoreStatus.busy
            default: throw StoreStatus.unavailable
            }
        }
    }
}
