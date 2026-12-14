import Foundation

/// Everything parsed out of one transcript file.
struct FileParse: Sendable {
    let modified: Date
    let size: Int
    var events: [(key: String, event: UsageEvent)] = []
    var titles: [String: String] = [:]
    var prompts: [String: String] = [:]
}

struct LoadResult: Sendable {
    var events: [UsageEvent]
    var metas: [String: SessionMeta]
    var cache: [String: FileParse]
    var fileCount: Int
}

/// Reads Claude Code transcripts (~/.claude/projects/**/*.jsonl).
/// Unchanged files are served from `cache`, so periodic refreshes are cheap.
enum UsageLoader {
    static var root: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/projects", directoryHint: .isDirectory)
    }

    static func load(cache old: [String: FileParse]) -> LoadResult {
        let fm = FileManager.default
        var cache: [String: FileParse] = [:]
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]

        if let walker = fm.enumerator(at: root, includingPropertiesForKeys: keys) {
            for case let url as URL in walker where url.pathExtension == "jsonl" {
                let values = try? url.resourceValues(forKeys: Set(keys))
                let modified = values?.contentModificationDate ?? .distantPast
                let size = values?.fileSize ?? 0
                if let hit = old[url.path], hit.modified == modified, hit.size == size {
                    cache[url.path] = hit
                } else if let parsed = parse(url, modified: modified, size: size) {
                    cache[url.path] = parsed
                }
            }
        }

        // Merge: the same API response can be logged on several lines (and files), count it once.
        var seen = Set<String>()
        var events: [UsageEvent] = []
        var metas: [String: SessionMeta] = [:]
        for file in cache.values {
            for (key, event) in file.events where seen.insert(key).inserted {
                events.append(event)
            }
            for (sid, title) in file.titles { metas[sid, default: SessionMeta()].title = title }
            for (sid, prompt) in file.prompts where metas[sid]?.firstPrompt == nil {
                metas[sid, default: SessionMeta()].firstPrompt = prompt
            }
        }
        events.sort { $0.date < $1.date }
        return LoadResult(events: events, metas: metas, cache: cache, fileCount: cache.count)
    }

    private static let usageMark = Data(#""usage""#.utf8)
    private static let assistantMark = Data(#""type":"assistant""#.utf8)
    private static let titleMark = Data(#""type":"custom-title""#.utf8)
    private static let userMark = Data(#""type":"user""#.utf8)
    private static let toolResultMark = Data(#""tool_result""#.utf8)

    private static func parse(_ url: URL, modified: Date, size: Int) -> FileParse? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        var out = FileParse(modified: modified, size: size)

        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let iso = ISO8601DateFormatter()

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
                      let text = promptText(obj["message"] as? [String: Any])
                else { continue }
                out.prompts[sid] = text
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
                write1h = split["ephemeral_1h_input_tokens"] as? Int ?? 0
            }
            let write5m = max(0, write - write1h)
            let fast = (usage["speed"] as? String) == "fast"

            let event = UsageEvent(
                date: date,
                sessionId: sid,
                project: projectName(cwd: obj["cwd"] as? String),
                model: model,
                input: input,
                output: output,
                cacheWrite: write,
                cacheRead: read,
                cost: Pricing.cost(model: model, input: input, output: output, write5m: write5m,
                                   write1h: write1h, cacheRead: read, fast: fast)
            )
            let key = "\(msg["id"] as? String ?? UUID().uuidString)|\(obj["requestId"] as? String ?? "")"
            out.events.append((key, event))
        }
        return out
    }

    private static func promptText(_ message: [String: Any]?) -> String? {
        guard let message else { return nil }
        var text: String?
        if let s = message["content"] as? String {
            text = s
        } else if let blocks = message["content"] as? [[String: Any]] {
            text = blocks.first(where: { $0["type"] as? String == "text" })?["text"] as? String
        }
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, !raw.hasPrefix("<"), !raw.hasPrefix("[Request interrupted")
        else { return nil }
        let firstLine = raw.split(whereSeparator: \.isNewline).first.map(String.init) ?? raw
        return String(firstLine.prefix(80))
    }

    static func projectName(cwd: String?) -> String {
        guard let cwd, !cwd.isEmpty else { return "未知项目" }
        if cwd.contains("/scratch-workspaces/") { return "无文件夹会话" }
        let name = URL(fileURLWithPath: cwd).lastPathComponent
        return name.isEmpty ? cwd : name
    }
}
