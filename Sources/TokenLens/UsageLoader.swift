import Foundation
import CoreServices

/// Codex parse state that has to survive between incremental reads of the same file.
struct CodexState: Sendable {
    var sessionId: String?
    var cwd: String?
    var model = "gpt-unknown"
    var firstModel: String?
    var providerHint: Vendor = .openai
}

/// Everything parsed out of one transcript file. Transcripts are append-only JSONL,
/// so a grown file is read from `offset` (the end of the last complete line) instead of from the start.
struct FileParse: Sendable {
    var modified: Date
    var size: Int
    var offset = 0
    var events: [(key: String, event: UsageEvent)] = []
    /// Codex running-total events, used only when the file has no per-response records.
    var fallback: [(key: String, event: UsageEvent)] = []
    var hasRecords = false
    var titles: [String: String] = [:]
    var prompts: [String: String] = [:]
    var codex: CodexState?
}

struct SourceStatus: Sendable, Identifiable {
    let client: Client
    let root: String
    var enabled: Bool
    var exists = false
    var files = 0
    var events = 0
    var latest: Date?
    var note: String?
    var id: String { client.rawValue }
}

struct LoadConfig: Sendable, Equatable {
    var claudeEnabled: Bool
    var claudePath: String
    var codexEnabled: Bool
    var codexPath: String
    var codexArchived: Bool

    var watchedPaths: [String] {
        (claudeEnabled ? [claudePath] : []) + (codexEnabled ? [codexPath + "/sessions"] : [])
    }
}

struct LoadResult: Sendable {
    var events: [UsageEvent]
    var metas: [String: SessionMeta]
    var cache: [String: FileParse]
    var sources: [SourceStatus]
    /// Cheap fingerprint of the merged data; unchanged means nothing to redraw.
    var signature: String
}

/// Reads Claude Code (~/.claude/projects/**/*.jsonl) and Codex (~/.codex/sessions, archived_sessions) transcripts.
enum UsageLoader {
    static func load(config: LoadConfig, cache old: [String: FileParse]) -> LoadResult {
        var cache: [String: FileParse] = [:]
        var owner: [String: Client] = [:]

        var claude = SourceStatus(client: .claudeCode, root: config.claudePath, enabled: config.claudeEnabled)
        var codex = SourceStatus(client: .codex, root: config.codexPath, enabled: config.codexEnabled)
        var codexTitles: [String: String] = [:]
        var targets: [(url: URL, modified: Date, size: Int, kind: Client)] = []

        if config.claudeEnabled {
            let root = URL(fileURLWithPath: config.claudePath, isDirectory: true)
            claude.exists = FileManager.default.fileExists(atPath: root.path)
            targets += files(under: root, suffixes: [".jsonl"]).map { ($0.0, $0.1, $0.2, Client.claudeCode) }
        }
        let zstd = config.codexArchived ? Zstd.binary : nil
        if config.codexEnabled {
            let root = URL(fileURLWithPath: config.codexPath, isDirectory: true)
            codex.exists = FileManager.default.fileExists(atPath: root.appending(path: "sessions").path)
            codexTitles = CodexParser.threadNames(root.appending(path: "session_index.jsonl"))
            var found = files(under: root.appending(path: "sessions"), suffixes: [".jsonl"])
            found += files(under: root.appending(path: "archived_sessions"),
                           suffixes: zstd == nil ? [".jsonl"] : [".jsonl", ".jsonl.zst"])
            if config.codexArchived && zstd == nil { codex.note = "未找到 zstd，已跳过压缩的归档会话" }
            targets += found.map { ($0.0, $0.1, $0.2, Client.codex) }
        }
        for t in targets { owner[t.url.path] = t.kind }

        // Files are independent: parse them across cores.
        var parsed = [FileParse?](repeating: nil, count: targets.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: targets.count) { i in
            let t = targets[i]
            let p = refresh(t.url, modified: t.modified, size: t.size, old: old[t.url.path], kind: t.kind, zstd: zstd)
            lock.lock()
            parsed[i] = p
            lock.unlock()
        }
        for (i, t) in targets.enumerated() {
            if let p = parsed[i] { cache[t.url.path] = p }
        }

        // Merge: the same API response can be logged on several lines (and files), count it once.
        var seen = Set<String>()
        var events: [UsageEvent] = []
        var metas: [String: SessionMeta] = [:]
        var perClient: [Client: (files: Int, events: Int, latest: Date?)] = [:]
        for path in cache.keys.sorted() {
            let file = cache[path]!
            let client = owner[path] ?? .claudeCode
            var stat = perClient[client] ?? (0, 0, nil)
            stat.files += 1
            let rows = client == .codex && !file.hasRecords ? file.fallback : file.events
            let firstModel = file.codex?.firstModel
            for (key, raw) in rows where seen.insert(key).inserted {
                var event = raw
                // Codex records logged before the first turn_context belong to the file's first model.
                if event.model == "gpt-unknown", let firstModel {
                    event = UsageEvent(date: raw.date, sessionId: raw.sessionId, project: raw.project, model: firstModel,
                                       vendor: Vendor.detect(model: firstModel, hint: file.codex?.providerHint),
                                       client: .codex, input: raw.input, output: raw.output, write5m: raw.write5m,
                                       write1h: raw.write1h, cacheRead: raw.cacheRead, fast: raw.fast)
                }
                events.append(event)
                stat.events += 1
                stat.latest = max(stat.latest ?? event.date, event.date)
                if metas[event.sessionId]?.file == nil { metas[event.sessionId, default: SessionMeta()].file = path }
            }
            perClient[client] = stat
            for (sid, title) in file.titles { metas[sid, default: SessionMeta()].title = title }
            for (sid, prompt) in file.prompts where metas[sid]?.firstPrompt == nil {
                metas[sid, default: SessionMeta()].firstPrompt = prompt
            }
        }
        for (sid, title) in codexTitles { metas[sid, default: SessionMeta()].title = title }
        events.sort { $0.date < $1.date }

        var sources: [SourceStatus] = []
        for var s in [claude, codex] {
            if let stat = perClient[s.client] {
                s.files = stat.files
                s.events = stat.events
                s.latest = stat.latest
            }
            sources.append(s)
        }
        let signature = "\(events.count)|\(events.last?.date.timeIntervalSince1970 ?? 0)|\(metas.count)|\(cache.count)"
        return LoadResult(events: events, metas: metas, cache: cache, sources: sources, signature: signature)
    }

    /// Reuses, extends or re-reads one file's parse.
    private static func refresh(_ url: URL, modified: Date, size: Int, old: FileParse?, kind: Client,
                                zstd: String?) -> FileParse? {
        if let old, old.modified == modified, old.size == size { return old }
        let compressed = url.path.hasSuffix(".zst")

        if !compressed, var p = old, size > p.size, p.offset > 0, p.offset <= size {
            p.modified = modified
            p.size = size
            if let chunk = readTail(url, from: p.offset) { consume(chunk, into: &p, kind: kind) }
            return p
        }

        var p = FileParse(modified: modified, size: size)
        if kind == .codex { p.codex = CodexState() }
        let data: Data?
        if compressed, let zstd {
            data = Zstd.decompress(url, binary: zstd)
        } else {
            data = try? Data(contentsOf: url, options: .mappedIfSafe)
        }
        guard let data else { return old }
        consume(data, into: &p, kind: kind)
        if compressed { p.offset = 0 }
        return p
    }

    /// Parses only complete lines, so a half-written last line is picked up on the next read.
    private static func consume(_ data: Data, into p: inout FileParse, kind: Client) {
        guard let lastNewline = data.lastIndex(of: 0x0A) else { return }
        let complete = data[data.startIndex...lastNewline]
        switch kind {
        case .claudeCode: ClaudeParser.parse(complete, into: &p)
        case .codex: CodexParser.parse(complete, into: &p)
        }
        p.offset += complete.count
    }

    private static func readTail(_ url: URL, from offset: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: UInt64(offset))
            return try handle.readToEnd()
        } catch {
            return nil
        }
    }

    private static func files(under root: URL, suffixes: [String]) -> [(URL, Date, Int)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { return [] }
        var out: [(URL, Date, Int)] = []
        for case let url as URL in walker where suffixes.contains(where: { url.lastPathComponent.hasSuffix($0) }) {
            let v = try? url.resourceValues(forKeys: Set(keys))
            out.append((url, v?.contentModificationDate ?? .distantPast, v?.fileSize ?? 0))
        }
        return out
    }

    static func projectName(cwd: String?) -> String {
        guard let cwd, !cwd.isEmpty else { return "未知项目" }
        if cwd.contains("/scratch-workspaces/") { return "无文件夹会话" }
        let name = URL(fileURLWithPath: cwd).lastPathComponent
        return name.isEmpty ? cwd : name
    }

    static func cleanPrompt(_ text: String?) -> String? {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, !raw.hasPrefix("<"), !raw.hasPrefix("[Request interrupted"), !raw.hasPrefix("#")
        else { return nil }
        let firstLine = raw.split(whereSeparator: \.isNewline).first.map(String.init) ?? raw
        return String(firstLine.prefix(80))
    }

    static func makeISO() -> (ISO8601DateFormatter, ISO8601DateFormatter) {
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return (frac, ISO8601DateFormatter())
    }
}

// MARK: - Claude Code

enum ClaudeParser {
    private static let usageMark = Data(#""usage""#.utf8)
    private static let assistantMark = Data(#""type":"assistant""#.utf8)
    private static let titleMark = Data(#""type":"custom-title""#.utf8)
    private static let userMark = Data(#""type":"user""#.utf8)
    private static let toolResultMark = Data(#""tool_result""#.utf8)

    static func parse(_ data: Data, into out: inout FileParse) {
        let (isoFrac, iso) = UsageLoader.makeISO()

        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            let isAssistant = line.has(assistantMark) && line.has(usageMark)
            let isTitle = !isAssistant && line.has(titleMark)
            let isUser = !isAssistant && !isTitle && line.has(userMark)
                && !line.has(toolResultMark)
            guard isAssistant || isTitle || isUser,
                  let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  let sid = obj["sessionId"] as? String
            else { continue }

            if isTitle {
                if let t = obj["customTitle"] as? String, !t.isEmpty { out.titles[sid] = t }
                continue
            }

            if isUser {
                guard out.prompts[sid] == nil, obj["isSidechain"] as? Bool != true, obj["isMeta"] as? Bool != true,
                      let msg = obj["message"] as? [String: Any]
                else { continue }
                var text = msg["content"] as? String
                if text == nil, let blocks = msg["content"] as? [[String: Any]] {
                    text = blocks.first(where: { $0["type"] as? String == "text" })?["text"] as? String
                }
                if let p = UsageLoader.cleanPrompt(text) { out.prompts[sid] = p }
                continue
            }

            guard let msg = obj["message"] as? [String: Any],
                  let usage = msg["usage"] as? [String: Any],
                  let model = msg["model"] as? String, !model.hasPrefix("<"),
                  let ts = obj["timestamp"] as? String,
                  let date = isoFrac.date(from: ts) ?? iso.date(from: ts)
            else { continue }

            let input = usage["input_tokens"] as? Int ?? 0
            let output = usage["output_tokens"] as? Int ?? 0
            let write = usage["cache_creation_input_tokens"] as? Int ?? 0
            let read = usage["cache_read_input_tokens"] as? Int ?? 0
            guard input + output + write + read > 0 else { continue }

            var write1h = 0
            if let split = usage["cache_creation"] as? [String: Any] {
                write1h = min(write, split["ephemeral_1h_input_tokens"] as? Int ?? 0)
            }
            let branch = (obj["gitBranch"] as? String).flatMap { $0.isEmpty || $0 == "HEAD" ? nil : $0 }

            var event = UsageEvent(
                date: date, sessionId: sid, project: UsageLoader.projectName(cwd: obj["cwd"] as? String),
                model: model, vendor: Vendor.detect(model: model, hint: .anthropic), client: .claudeCode,
                input: input, output: output, write5m: write - write1h, write1h: write1h, cacheRead: read,
                fast: (usage["speed"] as? String) == "fast"
            )
            event.branch = branch
            let key = "cc|\(msg["id"] as? String ?? UUID().uuidString)|\(obj["requestId"] as? String ?? "")"
            out.events.append((key, event))
        }
    }
}

// MARK: - Codex

enum CodexParser {
    private static let recordMark = Data(#""token_usage_record""#.utf8)
    private static let countMark = Data(#""token_count""#.utf8)
    private static let contextMark = Data(#""turn_context""#.utf8)
    private static let metaMark = Data(#""session_meta""#.utf8)
    private static let userMark = Data(#""role":"user""#.utf8)

    static func parse(_ data: Data, into out: inout FileParse) {
        let (isoFrac, iso) = UsageLoader.makeISO()
        var st = out.codex ?? CodexState()
        defer { out.codex = st }

        func usageEvent(_ u: [String: Any], date: Date, sid: String) -> UsageEvent? {
            let input = u["input_tokens"] as? Int ?? 0
            let cached = u["cached_input_tokens"] as? Int ?? 0
            let write = u["cache_write_input_tokens"] as? Int ?? 0
            let output = u["output_tokens"] as? Int ?? 0
            guard input + output > 0 else { return nil }
            return UsageEvent(
                date: date, sessionId: sid, project: UsageLoader.projectName(cwd: st.cwd), model: st.model,
                vendor: Vendor.detect(model: st.model, hint: st.providerHint), client: .codex,
                input: max(0, input - cached - write), output: output, write5m: write, write1h: 0,
                cacheRead: cached, fast: false
            )
        }

        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            let isRecord = line.has(recordMark)
            let isCount = !isRecord && line.has(countMark)
            let isContext = !isRecord && !isCount && line.has(contextMark)
            let isMeta = !isRecord && !isCount && !isContext && line.has(metaMark)
            let isUser = !isRecord && !isCount && !isContext && !isMeta && line.has(userMark)
            guard isRecord || isCount || isContext || isMeta || isUser,
                  let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any]
            else { continue }
            let type = obj["type"] as? String

            if type == "session_meta" {
                // Forked files repeat the parent's meta after their own; the first one is this file's.
                if st.sessionId == nil { st.sessionId = payload["id"] as? String ?? payload["session_id"] as? String }
                if st.cwd == nil { st.cwd = payload["cwd"] as? String }
                if let p = payload["model_provider"] as? String {
                    st.providerHint = p.lowercased().contains("deepseek") ? .deepseek : (p == "openai" ? .openai : .other)
                }
                continue
            }
            if type == "turn_context" {
                if let m = payload["model"] as? String, !m.isEmpty {
                    st.model = m
                    if st.firstModel == nil { st.firstModel = m }
                }
                if let c = payload["cwd"] as? String { st.cwd = c }
                continue
            }
            guard let ts = obj["timestamp"] as? String, let date = isoFrac.date(from: ts) ?? iso.date(from: ts) else { continue }

            if type == "token_usage_record" {
                out.hasRecords = true
                guard let u = payload["usage"] as? [String: Any],
                      let sid = payload["session_id"] as? String ?? payload["thread_id"] as? String ?? st.sessionId,
                      let event = usageEvent(u, date: date, sid: sid)
                else { continue }
                let rid = payload["response_id"] as? String ?? "\(sid)#\(obj["ordinal"] ?? UUID().uuidString)"
                out.events.append(("cx|" + rid, event))
            } else if isCount, payload["type"] as? String == "token_count",
                      let info = payload["info"] as? [String: Any],
                      let last = info["last_token_usage"] as? [String: Any],
                      let total = info["total_token_usage"] as? [String: Any],
                      let sid = st.sessionId,
                      let event = usageEvent(last, date: date, sid: sid) {
                // Older Codex builds only log running totals; key on the total so repeats collapse.
                out.fallback.append(("cxt|\(sid)|\(total["total_tokens"] as? Int ?? 0)", event))
            } else if type == "response_item", let sid = st.sessionId, out.prompts[sid] == nil,
                      payload["type"] as? String == "message", payload["role"] as? String == "user",
                      let content = payload["content"] as? [[String: Any]] {
                let text = content.first { ($0["type"] as? String)?.hasSuffix("text") == true }?["text"] as? String
                if let p = UsageLoader.cleanPrompt(text) { out.prompts[sid] = p }
            }
        }
    }

    /// session_index.jsonl: one line per rename, the last one wins.
    static func threadNames(_ url: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        var out: [String: String] = [:]
        for line in data.split(separator: 0x0A) {
            guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  let id = obj["id"] as? String, let name = obj["thread_name"] as? String, !name.isEmpty
            else { continue }
            out[id] = name
        }
        return out
    }
}

enum Zstd {
    static let binary: String? = {
        let candidates = ["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd", "/opt/miniconda3/bin/zstd",
                          "/opt/anaconda3/bin/zstd", "/usr/bin/zstd"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    static func decompress(_ url: URL, binary: String) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["-dcq", url.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }
}

extension Data {
    /// Substring test via memmem; much faster than `range(of:)` for scanning large transcripts.
    func has(_ needle: Data) -> Bool {
        withUnsafeBytes { hay in
            needle.withUnsafeBytes { n in
                memmem(hay.baseAddress, hay.count, n.baseAddress, n.count) != nil
            }
        }
    }
}

// MARK: - File-system watching

/// FSEvents on the transcript folders, so new requests show up within seconds without polling.
final class DirectoryWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let onChange: @Sendable () -> Void

    init(paths: [String], latency: TimeInterval = 2.0, onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
        let existing = paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard !existing.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue().onChange()
        }
        stream = FSEventStreamCreate(nil, callback, &context, existing as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagNoDefer))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, DispatchQueue.global(qos: .utility))
            FSEventStreamStart(stream)
        }
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
