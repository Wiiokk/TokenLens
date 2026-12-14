import Foundation
import SQLite3

/// Optional desktop metadata. Only one explicit, local folder can identify a session's project.
/// The transcript remains the usage source when the database is absent, busy, or has changed schema.
enum AntigravityWorkspace {
    static func directories(for paths: [String]) -> [String: String] {
        var products: [URL: [String: [String]]] = [:]
        for path in paths {
            let url = URL(fileURLWithPath: path)
            let session = AntigravityFiles.session(for: url)
            var product = url.deletingLastPathComponent().deletingLastPathComponent()
            if !AntigravityFiles.isCapture(path) {
                product = product.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            }
            guard AntigravityFiles.names.contains(where: { $0.1 == product.lastPathComponent }), AntigravityFiles.validID(session) else { continue }
            products[product, default: [:]][session, default: []].append(path)
        }
        var result: [String: String] = [:]
        for (product, sessions) in products {
            let url = product.appending(path: "conversation_summaries.db")
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            var database: OpaquePointer?
            let rc = sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
            defer { sqlite3_close(database) }
            guard rc == SQLITE_OK, let database else { continue }
            let sql = "SELECT workspace_uris FROM conversation_summaries WHERE conversation_id = ? AND length(workspace_uris) BETWEEN 1 AND 32768"
            var query: OpaquePointer?
            guard sqlite3_prepare_v2(database, sql, -1, &query, nil) == SQLITE_OK else { continue }
            defer { sqlite3_finalize(query) }
            for (session, sources) in sessions {
                guard !Task.isCancelled else { return result }
                // Bind by copy so SQLite cannot outlive Swift's temporary UTF-8 representation.
                let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                guard sqlite3_bind_text(query, 1, session, -1, copied) == SQLITE_OK else { continue }
                defer { sqlite3_reset(query) }
                guard sqlite3_step(query) == SQLITE_ROW, sqlite3_column_type(query, 0) == SQLITE_TEXT,
                      let utf8 = sqlite3_column_text(query, 0) else { continue }
                let raw = Data(bytes: utf8, count: Int(sqlite3_column_bytes(query, 0)))
                guard let uris = try? JSONDecoder().decode([String].self, from: raw), let first = uris.first,
                      uris.allSatisfy({ $0 == first }), let uri = URLComponents(string: first), uri.scheme == "file",
                      uri.user == nil, uri.password == nil, uri.port == nil, uri.query == nil, uri.fragment == nil,
                      uri.host == nil || uri.host == "" || uri.host == "localhost", uri.path.hasPrefix("/"),
                      uri.path.count > 1, uri.path.rangeOfCharacter(from: .controlCharacters) == nil,
                      sqlite3_step(query) == SQLITE_DONE else { continue }
                for source in sources { result[source] = URL(fileURLWithPath: uri.path).standardizedFileURL.path }
            }
        }
        return result
    }
}
