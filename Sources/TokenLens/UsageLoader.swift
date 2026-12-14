import Foundation

/// Everything parsed out of one transcript file.
struct FileParse: Sendable {
    let modified: Date
    let size: Int
    var events: [(key: String, event: UsageEvent)] = []
    var titles: [String: String] = [:]
    var prompts: [String: String] = [:]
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

struct LoadConfig: Sendable {
    var claudeEnabled: Bool
    var claudePath: String
    var codexEnabled: Bool
    var codexPath: String
    var codexArchived: Bool
}

struct LoadResult: Sendable {
    var events: [UsageEvent]
    var metas: [String: SessionMeta]
    var cache: [String: FileParse]
    var sources: [SourceStatus]
}

/// Reads Claude Code (~/.claude/projects/**/*.jsonl) and Codex (~/.codex/sessions, archived_sessions) transcripts.
/// Unchanged files are served from `cache`, so periodic refreshes are cheap.
enum UsageLoader {
    static func load(config: LoadConfig, cache old: [String: FileParse]) -> LoadResult {
        var cache: [String: FileParse] = [:]
        var sources: [SourceStatus] = []
        var fileOwner: [String: Client] = [:]

        // Claude Code
        var claude = SourceStatus(client: .claudeCode, root: config.claudePath, enabled: config.claudeEnabled)
        if config.claudeEnabled {
            let root = URL(fileURLWithPath: config.claudePath, isDirectory: true)
            claude.exists = FileManager.default.fileExists(atPath: root.path)
            for (url, modified, size) in files(under: root, suffixes: [".jsonl"]) {
                fileOwner[url.path] = .claudeCode
                if let hit = old[url.path], hit.modified == modified, hit.size == size {
                    cache[url.path] = hit
                } else if let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
                    cache[url.path] = ClaudeParser.parse(data, path: url.path, modified: modified, size: size)
                }
            }
        }

        // Codex
        var codex = SourceStatus(client: .codex, root: config.codexPath, enabled: config.codexEnabled)
        var codexTitles: [String: String] = [:]
        if config.codexEnabled {
            let root = URL(fileURLWithPath: config.codexPath, isDirectory: true)
            codex.exists = FileManager.default.fileExists(atPath: root.appending(path: "sessions").path)
            codexTitles = CodexParser.threadNames(root.appending(path: "session_index.jsonl"))
            let zstd = config.codexArchived ? Zstd.binary : nil
            var targets = files(under: root.appending(path: "sessions"), suffixes: [".jsonl"])
            targets += files(under: root.appending(path: "archived_sessions"),
                             suffixes: zstd == nil ? [".jsonl"] : [".jsonl", ".jsonl.zst"])
            if config.codexArchived && zstd == nil {
                codex.note = "未找到 zstd，已跳过压缩的归档会话"
            }
            for (url, modified, size) in targets {
                fileOwner[url.path] = .codex
                if let hit = old[url.path], hit.modified == modified, hit.size == size {
                    cache[url.path] = hit
                    continue
                }
                let data: Data?
                if url.path.hasSuffix(".zst"), let zstd {
                    data = Zstd.decompress(url, binary: zstd)
                } else {
                    data = try? Data(contentsOf: url, options: .mappedIfSafe)
                }
                if let data {
                    cache[url.path] = CodexParser.parse(data, path: url.path, modified: modified, size: size)
                }
            }
        }

        // Merge: the same API response can be logged on several lines (and files), count it once.
        var seen = Set<String>()
        var events: [UsageEvent] = []
        var metas: [String: SessionMeta] = [:]
        var perClient: [Client: (files: Int, events: Int, latest: Date?)] = [:]
        for (path, file) in cache {
            let client = fileOwner[path] ?? .claudeCode
            var stat = perClient[client] ?? (0, 0, nil)
            stat.files += 1
            for (key, event) in file.events where seen.insert(key).inserted {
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

        for var s in [claude, codex] {
            if let stat = perClient[s.client] {
                s.files = stat.files
                s.events = stat.events
                s.latest = stat.latest
            }
            sources.append(s)
        }
        return LoadResult(events: events, metas: metas, cache: cache, sources: sources)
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

    static func parse(_ data: Data, path: String, modified: Date, size: Int) -> FileParse {
        var out = FileParse(modified: modified, size: size)
        let (isoFrac, iso) = UsageLoader.makeISO()

        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            let isAssistant = line.range(of: assistantMark) != nil && line.range(of: usageMark) != nil
            let isTitle = !isAssistant && line.range(of: titleMark) != nil
            let isUser = !isAssistant && !isTitle && line.range(of: userMark) != nil
                && line.range(of: toolResultMark) == nil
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

            let event = UsageEvent(
                date: date, sessionId: sid, project: UsageLoader.projectName(cwd: obj["cwd"] as? String),
                model: model, vendor: Vendor.detect(model: model, hint: .anthropic), client: .claudeCode,
                input: input, output: output, write5m: write - write1h, write1h: write1h, cacheRead: read,
                fast: (usage["speed"] as? String) == "fast"
            )
            let key = "cc|\(msg["id"] as? String ?? UUID().uuidString)|\(obj["requestId"] as? String ?? "")"
            out.events.append((key, event))
        }
        return out
    }
}

// MARK: - Codex

enum CodexParser {
    private static let recordMark = Data(#""token_usage_record""#.utf8)
    private static let countMark = Data(#""token_count""#.utf8)
    private static let contextMark = Data(#""turn_context""#.utf8)
    private static let metaMark = Data(#""session_meta""#.utf8)
    private static let userMark = Data(#""role":"user""#.utf8)

    static func parse(_ data: Data, path: String, modified: Date, size: Int) -> FileParse {
        var out = FileParse(modified: modified, size: size)
        let (isoFrac, iso) = UsageLoader.makeISO()

        var sessionId: String?
        var cwd: String?
        var model = "gpt-unknown"
        var firstModel: String?
        var providerHint: Vendor = .openai
        var fallback: [(key: String, event: UsageEvent)] = []
        var hasRecords = false

        func usageEvent(_ u: [String: Any], date: Date, sid: String) -> UsageEvent? {
            let input = u["input_tokens"] as? Int ?? 0
            let cached = u["cached_input_tokens"] as? Int ?? 0
            let write = u["cache_write_input_tokens"] as? Int ?? 0
            let output = u["output_tokens"] as? Int ?? 0
            guard input + output > 0 else { return nil }
            return UsageEvent(
                date: date, sessionId: sid, project: UsageLoader.projectName(cwd: cwd), model: model,
                vendor: Vendor.detect(model: model, hint: providerHint), client: .codex,
                input: max(0, input - cached - write), output: output, write5m: write, write1h: 0,
                cacheRead: cached, fast: false
            )
        }

        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            let isRecord = line.range(of: recordMark) != nil
            let isCount = !isRecord && line.range(of: countMark) != nil
            let isContext = !isRecord && !isCount && line.range(of: contextMark) != nil
            let isMeta = !isRecord && !isCount && !isContext && line.range(of: metaMark) != nil
            let isUser = !isRecord && !isCount && !isContext && !isMeta && line.range(of: userMark) != nil
            guard isRecord || isCount || isContext || isMeta || isUser,
                  let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any]
            else { continue }
            let type = obj["type"] as? String

            if type == "session_meta" {
                // Forked files repeat the parent's meta after their own; the first one is this file's.
                if sessionId == nil { sessionId = payload["id"] as? String ?? payload["session_id"] as? String }
                if cwd == nil { cwd = payload["cwd"] as? String }
                if let p = payload["model_provider"] as? String {
                    providerHint = p.lowercased().contains("deepseek") ? .deepseek : (p == "openai" ? .openai : .other)
                }
                continue
            }
            if type == "turn_context" {
                if let m = payload["model"] as? String, !m.isEmpty {
                    model = m
                    if firstModel == nil { firstModel = m }
                }
                if let c = payload["cwd"] as? String { cwd = c }
                continue
            }
            guard let ts = obj["timestamp"] as? String, let date = isoFrac.date(from: ts) ?? iso.date(from: ts) else { continue }

            if type == "token_usage_record" {
                hasRecords = true
                guard let u = payload["usage"] as? [String: Any],
                      let sid = payload["session_id"] as? String ?? payload["thread_id"] as? String ?? sessionId,
                      let event = usageEvent(u, date: date, sid: sid)
                else { continue }
                let rid = payload["response_id"] as? String ?? "\(path)#\(obj["ordinal"] ?? UUID().uuidString)"
                out.events.append(("cx|" + rid, event))
            } else if isCount, payload["type"] as? String == "token_count",
                      let info = payload["info"] as? [String: Any],
                      let last = info["last_token_usage"] as? [String: Any],
                      let total = info["total_token_usage"] as? [String: Any],
                      let sid = sessionId,
                      let event = usageEvent(last, date: date, sid: sid) {
                // Older Codex builds only log running totals; key on the total so repeats collapse.
                fallback.append(("cxt|\(sid)|\(total["total_tokens"] as? Int ?? 0)", event))
            } else if type == "response_item", let sid = sessionId, out.prompts[sid] == nil,
                      payload["type"] as? String == "message", payload["role"] as? String == "user",
                      let content = payload["content"] as? [[String: Any]] {
                let text = content.first { ($0["type"] as? String)?.hasSuffix("text") == true }?["text"] as? String
                if let p = UsageLoader.cleanPrompt(text) { out.prompts[sid] = p }
            }
        }
        if !hasRecords { out.events = fallback }
        // Records logged before the first turn_context (e.g. in forked files) belong to the file's first model.
        if let firstModel {
            out.events = out.events.map { key, e in
                guard e.model == "gpt-unknown" else { return (key, e) }
                return (key, UsageEvent(date: e.date, sessionId: e.sessionId, project: e.project, model: firstModel,
                                        vendor: Vendor.detect(model: firstModel, hint: providerHint), client: .codex,
                                        input: e.input, output: e.output, write5m: e.write5m, write1h: e.write1h,
                                        cacheRead: e.cacheRead, fast: e.fast))
            }
        }
        return out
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
