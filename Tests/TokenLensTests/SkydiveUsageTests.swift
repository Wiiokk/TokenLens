import Foundation
import SQLite3
import Testing
@testable import TokenLens

struct SkydiveUsageTests {
    private let files = FileManager.default

    private func withRoot(_ test: (URL) throws -> Void) throws {
        // macOS exposes the temporary directory through /var, a symlink. SQLite
        // NOFOLLOW checks every component of the path, including system aliases.
        let temp = try #require(realpath(files.temporaryDirectory.path, nil))
        defer { free(temp) }
        let directory = URL(fileURLWithPath: String(cString: temp), isDirectory: true).appending(path: UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: directory) }
        try test(directory.appending(path: "Tasks"))
    }

    private func execute(_ sql: String, on db: OpaquePointer) throws {
        let result = sqlite3_exec(db, sql, nil, nil, nil)
        try #require(result == SQLITE_OK, "\(String(cString: sqlite3_errmsg(db)))")
    }

    private func store(_ directory: URL, sql: String = "", whileOpen: (OpaquePointer) throws -> Void = { _ in }) throws {
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "primary.sqlite3")
        var handle: OpaquePointer?
        let code = sqlite3_open(url.path, &handle)
        defer { sqlite3_close(handle) }
        try #require(code == SQLITE_OK)
        let db = try #require(handle)
        try execute("""
            PRAGMA user_version = 4;
            CREATE TABLE tasks(id INTEGER PRIMARY KEY, record BLOB);
            CREATE TABLE history_items(id TEXT PRIMARY KEY, kind TEXT, created REAL, record BLOB);
            """, on: db)
        try execute(sql, on: db)
        try whileOpen(db)
    }

    @Test func missingDirectoryAndEmptyStoreAreDistinct() throws {
        try withRoot { root in
            let missing = SkydiveUsageReader.read(root: root)
            #expect(missing.status == .notFound)
            #expect(missing.stores.isEmpty)
            #expect(!files.fileExists(atPath: root.path))
            try files.createDirectory(at: root, withIntermediateDirectories: true)
            #expect(SkydiveUsageReader.read(root: root).status == .notFound)

            try store(root)
            let empty = SkydiveUsageReader.read(root: root)
            #expect(empty.status == .ready)
            let activity = try #require(empty.stores.first?.activity)
            #expect(activity.taskCount == 0)
            #expect(activity.incompleteTaskCount == 0)
            #expect(activity.commandCount == 0)
            #expect(activity.taskSpanMilliseconds == nil)
        }
    }

    @Test func mergesOverlapsAndCountsCommandsOnlyWithoutExposingPrivateRecords() throws {
        try withRoot { root in
            try store(root.appending(path: "PRIVATE_PROFILE"), sql: """
                INSERT INTO tasks VALUES
                  (1, CAST('{"activated":1800000000,"deactivated":1800000049.776,"title":"PRIVATE_TITLE","request":"PRIVATE_INPUT"}' AS BLOB)),
                  (2, '{"activated":1800000010,"deactivated":1800000040}'),
                  (3, '{"activated":1800000045,"deactivated":1800000055.776}'),
                  (4, '{"activated":1800000080,"deactivated":1800000082}');
                INSERT INTO history_items VALUES
                  ('PRIVATE_ID','command',1800000001,CAST('{"task_ids":[1,2],"ciphertext":"PRIVATE_CIPHER"}' AS BLOB)),
                  ('b','command_result',1800000002,'{}'),
                  ('c','command_result',1800000003,'{}'),
                  ('d','reasoning',1800000004,'{}'),
                  ('e','user_text',1800000005,'{"text":"PRIVATE_TEXT"}');
                """)
            let result = SkydiveUsageReader.read(root: root)
            #expect(result.status == .ready)
            try #require(result.stores.count == 1)
            let activity = try #require(result.stores.first?.activity)
            #expect(activity.taskCount == 4)
            #expect(activity.incompleteTaskCount == 0)
            #expect(activity.taskSpanMilliseconds == 57_776)
            #expect(activity.commandCount == 1)

            let data = try result.json()
            let text = String(decoding: data, as: UTF8.self)
            #expect(!text.contains("PRIVATE_"))
            #expect(!text.contains(root.deletingLastPathComponent().lastPathComponent))
            let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let stores = try #require(object["stores"] as? [[String: Any]])
            let first = try #require(stores.first)
            #expect(first["tokens"] is NSNull)
            #expect(first["credits"] is NSNull)
        }
    }

    @Test func invalidOrOpenIntervalsDoNotExtendTheTaskSpan() throws {
        try withRoot { root in
            try store(root, sql: """
                INSERT INTO tasks VALUES
                  (1, '{"activated":1800000000}'),
                  (2, '{"activated":1800000050,"deactivated":1800000040}'),
                  (3, '{"activated":"1800000000","deactivated":1800000005}'),
                  (4, '{"activated":true,"deactivated":1800000006}'),
                  (5, '{"activated":null,"deactivated":1800000007}'),
                  (6, '{"created":1800000000,"changed":1800000049}'),
                  (7, CAST('malformed' AS BLOB));
                """)
            let result = SkydiveUsageReader.read(root: root)
            let activity = try #require(result.stores.first?.activity)
            #expect(activity.taskCount == 7)
            #expect(activity.incompleteTaskCount == 7)
            #expect(activity.taskSpanMilliseconds == nil)
        }
    }

    @Test func differentStoresWithTheSameTaskIDStaySeparateAndUnknownVersionsAreSkipped() throws {
        try withRoot { root in
            try store(root.appending(path: "future"), sql: "PRAGMA user_version = 99;")
            let unknown = SkydiveUsageReader.read(root: root)
            #expect(unknown.status == .unavailable)
            #expect(unknown.stores.first?.status == .unsupported)
            #expect(unknown.stores.first?.activity == nil)

            for seconds in [3, 6] {
                try store(root.appending(path: "profile-\(seconds)"), sql: """
                    INSERT INTO tasks VALUES (1, '{"activated":1800000000,"deactivated":\(1_800_000_000 + seconds)}');
                    """)
            }
            try store(root.appending(path: "deeper/irrelevant"))
            let result = SkydiveUsageReader.read(root: root)
            #expect(result.status == .partial)
            #expect(result.stores.count == 3)
            let durations = result.stores.compactMap { $0.activity?.taskSpanMilliseconds }.sorted()
            #expect(durations == [3_000, 6_000])
            #expect(result.stores.filter { $0.status == .unsupported }.count == 1)
        }
    }

    @Test func readsCommittedWALOnlyAndDoesNotCreateSidecarsAfterClose() throws {
        try withRoot { root in
            try store(root, sql: """
                PRAGMA journal_mode = WAL;
                PRAGMA wal_autocheckpoint = 0;
                INSERT INTO tasks VALUES (1, '{"activated":1800000000,"deactivated":1800000010}');
                BEGIN IMMEDIATE;
                INSERT INTO tasks VALUES (2, '{"activated":1800000010,"deactivated":1800000030}');
                """) { writer in
                try #require(files.fileExists(atPath: root.appending(path: "primary.sqlite3-wal").path))
                let pending = SkydiveUsageReader.read(root: root)
                #expect(pending.stores.first?.activity?.taskCount == 1)
                #expect(pending.stores.first?.activity?.taskSpanMilliseconds == 10_000)
                try execute("COMMIT", on: writer)
                let committed = SkydiveUsageReader.read(root: root)
                #expect(committed.stores.first?.activity?.taskCount == 2)
                #expect(committed.stores.first?.activity?.taskSpanMilliseconds == 30_000)
                // Apple SQLite may keep WAL files after closing the last writer.
                // Explicitly exercise the clean, sidecar-free case as well.
                var persist: Int32 = 0
                try #require(sqlite3_file_control(writer, "main", SQLITE_FCNTL_PERSIST_WAL, &persist) == SQLITE_OK)
            }
            let before = try files.contentsOfDirectory(atPath: root.path)
            try #require(before == ["primary.sqlite3"])
            let db = root.appending(path: "primary.sqlite3")
            let bytes = try Data(contentsOf: db)
            let closed = SkydiveUsageReader.read(root: root)
            #expect(closed.stores.first?.activity?.taskCount == 2)
            #expect(try files.contentsOfDirectory(atPath: root.path) == before)
            #expect(try Data(contentsOf: db) == bytes)
        }
    }

    @Test func measurementRequiresAValidIntervalAndAtLeastOneNonnegativeCounter() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let span = DateInterval(start: start, duration: 60)
        let empty = DateInterval(start: start, duration: 0)
        #expect(SkydiveMeasurement(interval: empty, tokens: 1, credits: nil) == nil)
        #expect(SkydiveMeasurement(interval: span, tokens: nil, credits: nil) == nil)
        #expect(SkydiveMeasurement(interval: span, tokens: -1, credits: 5) == nil)
        #expect(SkydiveMeasurement(interval: span, tokens: 1, credits: -1) == nil)
        #expect(SkydiveMeasurement(interval: span, tokens: nil, credits: .nan) == nil)
        #expect(SkydiveMeasurement(interval: span, tokens: nil, credits: 0)?.credits == 0)
    }

    @Test func measurementRemainsScopedToItsStoreAndZeroIsDistinctFromMissing() throws {
        try withRoot { root in
            try store(root.appending(path: "matched"))
            try store(root.appending(path: "unmatched"))
            try store(root.appending(path: "incompatible"), sql: "PRAGMA user_version = 99;")
            let span = DateInterval(start: Date(timeIntervalSince1970: 1_800_000_000), duration: 60)
            var calls: [String] = []
            let result = SkydiveUsageReader.read(root: root) { url in
                let folder = url.deletingLastPathComponent().lastPathComponent
                calls.append(folder)
                guard folder == "matched" else { return nil }
                return SkydiveMeasurement(interval: span, tokens: 0, credits: nil)
            }
            #expect(calls.sorted() == ["matched", "unmatched"])
            #expect(result.status == .partial)
            let object = try #require(JSONSerialization.jsonObject(with: result.json()) as? [String: Any])
            let stores = try #require(object["stores"] as? [[String: Any]])
            try #require(stores.count == 3)
            let measured = try #require(stores.first { $0["tokens"] as? Int == 0 })
            #expect(measured["credits"] is NSNull)
            #expect(measured["measurementStart"] is String)
            #expect(measured["measurementEnd"] is String)
            let others = stores.filter { $0["tokens"] is NSNull }
            #expect(others.count == 2)
            #expect(others.allSatisfy { $0["credits"] is NSNull && $0["measurementStart"] == nil })
        }
    }

    @Test func busyStoreDoesNotReturnStaleDataOrCallTheMeasurementProvider() throws {
        try withRoot { root in
            try store(root, sql: """
                PRAGMA journal_mode = DELETE;
                BEGIN IMMEDIATE;
                INSERT INTO tasks VALUES (1, '{}');
                """) { writer in
                let journal = root.appending(path: "primary.sqlite3-journal")
                try #require(files.fileExists(atPath: journal.path))
                var called = false
                let result = SkydiveUsageReader.read(root: root) { _ in
                    called = true
                    return nil
                }
                #expect(!called)
                #expect(result.status == .unavailable)
                #expect(result.stores.first?.status == .busy)
                #expect(result.stores.first?.activity == nil)
                try execute("ROLLBACK", on: writer)
                let recovered = SkydiveUsageReader.read(root: root)
                #expect(recovered.status == .ready)
                #expect(recovered.stores.first?.activity?.taskCount == 0)
            }
        }
    }

    @Test func linksCannotReachAnUnrelatedStore() throws {
        try withRoot { root in
            let other = root.deletingLastPathComponent().appending(path: "Elsewhere")
            try store(other, sql: "INSERT INTO tasks VALUES (1, '{}');")
            try files.createSymbolicLink(at: root, withDestinationURL: other)
            let linkedRoot = SkydiveUsageReader.read(root: root)
            #expect(linkedRoot.stores.compactMap(\.activity).isEmpty)
            try files.removeItem(at: root)

            let child = root.appending(path: "profile")
            try files.createDirectory(at: child, withIntermediateDirectories: true)
            try files.createSymbolicLink(at: root.appending(path: "linked"), withDestinationURL: other)
            try files.createSymbolicLink(at: child.appending(path: "primary.sqlite3"),
                                         withDestinationURL: other.appending(path: "primary.sqlite3"))
            let linkedChildren = SkydiveUsageReader.read(root: root)
            #expect(linkedChildren.stores.compactMap(\.activity).isEmpty)
        }
    }
}
