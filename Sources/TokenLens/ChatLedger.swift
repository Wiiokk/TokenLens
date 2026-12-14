import Foundation

/// Claude chat (claude.ai and the apps) keeps nothing on this machine and reports no token counts, so each reply
/// is estimated from its length and stored here, one file per conversation. Only numbers and the title are kept.
enum ChatLedger {
    static let directory = URL.applicationSupportDirectory.appending(path: "Token Lens/claude-chat", directoryHint: .isDirectory)
    private static let indexFile = URL.applicationSupportDirectory.appending(path: "Token Lens/claude-chat-index-v2.json")

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: "chatEnabled") as? Bool ?? true }

    static func loadIndex() -> [String: String] {
        (try? Data(contentsOf: indexFile)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    static func saveIndex(_ index: [String: String]) {
        try? JSONEncoder().encode(index).write(to: indexFile, options: .atomic)
    }

    /// Roughly 3.6 Latin characters per token, and a little under one token per CJK character.
    static func tokens(_ text: String) -> Int {
        var ascii = 0, other = 0
        for scalar in text.unicodeScalars { if scalar.isASCII { ascii += 1 } else { other += 1 } }
        return Int((Double(ascii) / 3.6 + Double(other) * 0.85).rounded(.up))
    }

    struct Turn: Equatable {
        var id: String
        var at: Date
        var model: String
        var input = 0, output = 0, cacheRead = 0, thinking = 0, searches = 0
    }

    /// One turn per reply, retries included: each cost a real request. The reply's context is everything above it on
    /// its own branch, as cache reads; the message that prompted it is new input.
    static func turns(in conversation: [String: Any]) -> [Turn] {
        let messages = conversation["chat_messages"] as? [[String: Any]] ?? []
        var byId: [String: [String: Any]] = [:]
        for m in messages { if let id = m["uuid"] as? String { byId[id] = m } }

        func visible(_ m: [String: Any]) -> (tokens: Int, thinking: Int, searches: Int) {
            var tokens = 0, thinking = 0, searches = 0
            let blocks = m["content"] as? [[String: Any]] ?? []
            for b in blocks {
                switch b["type"] as? String {
                case "thinking": thinking += ChatLedger.tokens(b["thinking"] as? String ?? "")
                case "tool_use":
                    if let input = b["input"], JSONSerialization.isValidJSONObject(input),
                       let data = try? JSONSerialization.data(withJSONObject: input) {
                        tokens += ChatLedger.tokens(String(decoding: data, as: UTF8.self))
                    }
                    if (b["name"] as? String)?.contains("web_search") == true { searches += 1 }
                case "tool_result":
                    if let inner = b["content"], JSONSerialization.isValidJSONObject(inner),
                       let data = try? JSONSerialization.data(withJSONObject: inner) {
                        tokens += ChatLedger.tokens(String(decoding: data, as: UTF8.self))
                    }
                default: tokens += ChatLedger.tokens(b["text"] as? String ?? "")
                }
            }
            if blocks.isEmpty { tokens += ChatLedger.tokens(m["text"] as? String ?? "") }
            for a in m["attachments"] as? [[String: Any]] ?? [] {
                tokens += ChatLedger.tokens(a["extracted_content"] as? String ?? "")
            }
            // Images and documents are sent as files; a flat allowance per file, since their size isn't reported.
            tokens += max((m["files"] as? [Any])?.count ?? 0, (m["files_v2"] as? [Any])?.count ?? 0) * 1500
            return (tokens, thinking, searches)
        }

        let sizes = byId.mapValues(visible)
        let conversationModel = conversation["model"] as? String
        var context: [String: Int] = [:]
        func contextEnding(at id: String?) -> Int {
            var path: [String] = [], visiting = Set<String>(), next = id
            while let key = next, let message = byId[key], context[key] == nil {
                // A corrupt parent loop has no well-defined branch history.
                guard visiting.insert(key).inserted else {
                    for entry in path { context[entry] = 0 }
                    return 0
                }
                path.append(key)
                next = message["parent_message_uuid"] as? String
            }
            var total = next.flatMap { context[$0] } ?? 0
            for key in path.reversed() {
                total += sizes[key]?.tokens ?? 0
                context[key] = total
            }
            return total
        }

        var out: [Turn] = []
        for (id, m) in byId where m["sender"] as? String == "assistant" {
            guard let stamp = m["created_at"] as? String, let at = OfficialUsage.date(stamp),
                  let reply = sizes[id] else { continue }
            let model = [m["model"] as? String, conversationModel].compactMap { $0 }
                .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? "claude-unknown"
            var turn = Turn(id: id, at: at, model: model)
            turn.output = reply.tokens + reply.thinking
            turn.thinking = reply.thinking
            turn.searches = reply.searches
            let parent = m["parent_message_uuid"] as? String
            if let parent, let prompt = byId[parent] {
                turn.input = sizes[parent]?.tokens ?? 0
                turn.cacheRead = contextEnding(at: prompt["parent_message_uuid"] as? String)
            }
            out.append(turn)
        }
        return out.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
    }

    static func write(conversation: [String: Any], id: String) -> Bool {
        guard UUID(uuidString: id) != nil, conversation["chat_messages"] is [[String: Any]] else { return false }
        let title = conversation["name"] as? String ?? ""
        var body = Data()
        for t in turns(in: conversation) {
            let row: [String: Any] = ["id": t.id, "at": t.at.timeIntervalSince1970, "conv": id, "title": title, "model": t.model,
                                      "in": t.input, "out": t.output, "read": t.cacheRead, "think": t.thinking, "search": t.searches]
            guard let line = try? JSONSerialization.data(withJSONObject: row) else { continue }
            body.append(line)
            body.append(0x0A)
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try body.write(to: directory.appending(path: id + ".jsonl"), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func parse(_ data: Data, into out: inout FileParse) {
        for line in data.split(separator: 0x0A) {
            guard let row = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                  let id = row["id"] as? String, let at = row["at"] as? Double, let conv = row["conv"] as? String else { continue }
            let model = row["model"] as? String ?? "claude-unknown"
            var e = UsageEvent(date: Date(timeIntervalSince1970: at), sessionId: conv, project: "Claude 对话", model: model,
                               vendor: Vendor.detect(model: model, hint: .anthropic), client: .chat,
                               input: row["in"] as? Int ?? 0, output: row["out"] as? Int ?? 0, write5m: 0, write1h: 0,
                               cacheRead: row["read"] as? Int ?? 0, fast: false)
            e.thinking = row["think"] as? Int ?? 0
            e.searches = row["search"] as? Int ?? 0
            e.webCalls = e.searches
            out.events.append(("chat|" + id, e))
            if let title = row["title"] as? String, !title.isEmpty { out.titles[conv] = title }
        }
    }
}

/// One reading of the plan meters from the desktop app's own history (plan-usage-history.json).
struct PlanSample: Sendable {
    let date: Date
    let fiveHour: Double?
    let sevenDay: Double?
    var accountKey: String? = nil
}

enum DesktopPlanHistory {
    private nonisolated(unsafe) static var cached: (modified: Date, organization: String?, samples: [PlanSample])?
    private static let lock = NSLock()
    private static let file = URL(fileURLWithPath: SourceLocator.appSupport + "/plan-usage-history.json")

    static func load() -> [PlanSample] {
        lock.lock()
        defer { lock.unlock() }
        let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard let modified else { return [] }
        let known = ClaudePlan.organizationId()
        if let cached, cached.modified == modified, cached.organization == known { return cached.samples }
        let obj = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let samples: [PlanSample] = (obj?["samples"] as? [[String: Any]] ?? []).compactMap { row in
            guard let t = row["t"] as? Double, let u = row["u"] as? [String: Any], !u.isEmpty else { return nil }
            if let known, let org = row["org"] as? String, org != known { return nil }
            let fiveHour = OfficialUsage.percent(u["fh"]), sevenDay = OfficialUsage.percent(u["sd"])
            guard fiveHour != nil || sevenDay != nil else { return nil }
            return PlanSample(date: Date(timeIntervalSince1970: t / 1000), fiveHour: fiveHour, sevenDay: sevenDay,
                              accountKey: (row["org"] as? String).map(LedgerIndex.key))
        }.sorted { $0.date < $1.date }
        cached = (modified, known, samples)
        return samples
    }
}

/// A rise in the official weekly meter that the records on this machine can't account for.
struct UntrackedQuota: Sendable, Identifiable {
    let from: Date
    let to: Date
    /// Percentage points the meter rose by.
    let rise: Double
    /// Of those, the points local records explain.
    let explained: Double
    var id: Date { from }
    var unexplained: Double { max(0, rise - explained) }
}
