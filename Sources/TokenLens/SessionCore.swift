import Foundation
import Darwin

/// A single local parser in the Token Lens process. It owns no window, channel,
/// background watcher, account connection or permission hooks. Serialize calls
/// and copy the results before releasing the library's response buffer.
actor SessionCore {
    static let shared: SessionCore = {
        guard AppPreferences.isDemo else { return SessionCore() }
        let home = FileManager.default.temporaryDirectory.appending(path: "LensSample-" + UUID().uuidString)
        // Even when setup fails, never fall through to a real home folder.
        try? makeSample(at: home)
        return SessionCore(home: home, base: home.appending(path: "index"))
    }()

    static func makeSample(at home: URL) throws {
        let folder = home.appending(path: ".codex/sessions/2026/12/23")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let id = "0123abca-cede-4222-8000-ae0000000abc"
        let when = Date().ISO8601Format()
        let entries: [(String, [String: Any])] = [
            ("session_meta", ["id":id, "cwd":"/tmp/Orbit", "timestamp":when, "originator":"codex_cli_rs"]),
            ("turn_context", ["model":"gpt-5.4", "turn_id":"turn", "cwd":"/tmp/Orbit"]),
            ("event_msg", ["type":"user_message", "message":"Review the release notes"]),
            ("response_item", ["type":"message", "role":"user", "content":[["type":"input_text", "text":"Review the release notes"]]]),
            ("response_item", ["type":"message", "role":"assistant", "content":[["type":"output_text", "text":"All three entries match the changes."]]]),
            ("event_msg", ["type":"token_count", "info":["total_token_usage":["input_tokens":1024, "cached_input_tokens":324, "output_tokens":60, "total_tokens":1084]]])
        ]
        var data = Data()
        for (type, payload) in entries {
            data.append(try JSONSerialization.data(withJSONObject: ["timestamp":when, "type":type, "payload":payload]))
            data.append(10)
        }
        try data.write(to: folder.appending(path: "rollout-2026-12-23T09-20-00-\(id).jsonl"))
    }
    struct Source: Identifiable, Equatable, Decodable, Sendable {
        var id: String
        var name: String
        var found: Int
    }

    struct Progress: Equatable, Sendable {
        let pending: Int
        let complete: Bool
        let bytesDone: Int64
        let bytesTotal: Int64
        let recentAgent: String?
        let oldestLog: Date?
        let readBackTo: Date?

        var fraction: Double? {
            guard bytesTotal > 0 else { return nil }
            return min(1, Double(bytesDone) / Double(bytesTotal))
        }

        init(index: [String: Any]) {
            func timestamp(_ key: String) -> Date? {
                guard let text = index[key] as? String else { return nil }
                return (try? Date(text, strategy: .iso8601)) ??
                    (try? Date(text, strategy: .iso8601.time(includingFractionalSeconds: true)))
            }
            pending = max(0, index["pending"] as? Int ?? 0)
            complete = index["complete"] as? Bool == true
            bytesTotal = max(0, (index["bytesTotal"] as? NSNumber)?.int64Value ?? 0)
            bytesDone = max(0, (index["bytesDone"] as? NSNumber)?.int64Value ?? 0)
            // Never retain the optional title, which can contain a prompt or a path.
            recentAgent = (index["recentRead"] as? [String: Any])?["agent"] as? String
            oldestLog = timestamp("oldestLogAt")
            readBackTo = timestamp("readBackTo")
        }
    }

    private final class Library {
        typealias Create = @convention(c) () -> UnsafeMutableRawPointer?
        typealias Destroy = @convention(c) (UnsafeMutableRawPointer) -> Void
        typealias Read = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?
        typealias Release = @convention(c) (UnsafeMutablePointer<CChar>) -> Void
        let handle: UnsafeMutableRawPointer
        let context: UnsafeMutableRawPointer
        let read: Read
        let release: Release
        let destroy: Destroy
        init(_ path: URL) throws {
            guard let h = dlopen(path.path, RTLD_NOW | RTLD_LOCAL | RTLD_NODELETE) else { throw HUDLink.Failure.unavailable }
            guard let create = dlsym(h, "lens_create"), let destroy = dlsym(h, "lens_destroy"),
                  let read = dlsym(h, "lens_read"), let release = dlsym(h, "lens_release"),
                  let context = unsafeBitCast(create, to: Create.self)() else {
                dlclose(h)
                throw HUDLink.Failure.invalid
            }
            handle = h
            self.context = context
            self.destroy = unsafeBitCast(destroy, to: Destroy.self)
            self.read = unsafeBitCast(read, to: Read.self)
            self.release = unsafeBitCast(release, to: Release.self)
        }
        deinit { destroy(context); dlclose(handle) }
        func run(_ line: Data) throws -> Data {
            try Task.checkCancellation()
            return try String(decoding: line, as: UTF8.self).withCString { cString in
                guard let ptr = read(context, cString) else { throw HUDLink.Failure.unavailable }
                defer { release(ptr) }
                return Data(bytes: ptr, count: strlen(ptr))
            }
        }
    }

    private var library: Library?
    private let path: URL
    private let home: URL
    private let base: URL
    private var active: [String] = []
    init(path: URL = Bundle.main.bundleURL.appending(path: "Contents/Frameworks/liblens_sessions.dylib"),
         home: URL = FileManager.default.homeDirectoryForCurrentUser,
         base: URL = URL.cachesDirectory.appending(path: (Bundle.main.bundleIdentifier ?? "local.tokenlens.app") + "/SessionCore")) {
        self.path = path
        self.home = home
        self.base = base
    }

    private func call(_ method: String, _ params: [String: Any]) throws -> Data {
        if library == nil { library = try Library(path) }
        let frame = try JSONSerialization.data(withJSONObject: ["method": method, "params": params])
        guard let library else { throw HUDLink.Failure.unavailable }
        return try library.run(frame)
    }

    func sources() throws -> [Source] {
        struct Envelope: Decodable { struct Items: Decodable { let items: [Source] }; let result: Items }
        let data = try call("inventory", ["home": home.path])
        return try JSONDecoder().decode(Envelope.self, from: data).result.items.sorted {
            if ($0.found > 0) != ($1.found > 0) { return $0.found > 0 }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// Different source sets must never see each other's retained index.
    func scan(_ ids: [String]) throws -> Progress {
        let selection = Array(Set(ids)).sorted()
        guard !selection.isEmpty else { throw HUDLink.Failure.invalid }
        if active != selection {
            let folder = base.appending(path: LedgerIndex.key(selection.joined(separator: "|")))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw HUDLink.Failure.invalid }
            let args: [String: Any] = ["sources": selection, "home": home.path, "directory": folder.path]
            guard try HUDLink.result(call("configure", args))["ready"] as? Bool == true else { throw HUDLink.Failure.invalid }
            active = selection
        }
        let response = try HUDLink.result(call("snapshot", [:]))
        guard let index = response["indexing"] as? [String: Any] else { throw HUDLink.Failure.invalid }
        return Progress(index: index)
    }

    func query(_ data: Data) throws -> Data {
        guard !active.isEmpty, let library else { throw HUDLink.Failure.unavailable }
        return try library.run(data)
    }

    /// Never touch client logs or the separate encrypted archive. A prior
    /// provider selection can leave a dormant index, so cover all selections.
    func clearIndexes() throws {
        close()
        let fm = FileManager.default
        guard fm.fileExists(atPath: base.path) else { return }
        guard try base.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw HUDLink.Failure.invalid
        }
        for entry in try fm.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) {
            guard entry.lastPathComponent.wholeMatch(of: #/[0-9a-f]{64}/#) != nil else { continue }
            let flags = try entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if flags.isDirectory == true, flags.isSymbolicLink != true { try fm.removeItem(at: entry) }
        }
    }

    func close() {
        active = []
        library = nil
    }
}
