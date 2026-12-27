import Foundation

struct HUDLinkedRow: Identifiable, Hashable, Sendable {
    let id: String
    let source: String
    let title: String
    let state: String
    let model: String
    let project: String
    let tokens: Int?
}

/// Typed queries against the in-process, local-only session index.
enum HUDLink {
    enum Failure: Error { case offline, unavailable, invalid }
    private enum Read: String { case sessions, detail = "session_detail" }

    static func sessions(search: String, offset: Int) async throws -> (rows: [HUDLinkedRow], next: Int?) {
        let request = try frame(.sessions, ["scope": "all", "rootsOnly": false, "limit": 100,
                                            "search": search, "offset": max(0, offset)])
        let data = try await SessionCore.shared.query(request)
        return try list(data, offset: offset)
    }

    static func messages(id: String, cursor: Int) async throws -> (rows: [ArchiveMessage], next: Int?) {
        let request = try frame(.detail, ["id": id, "messageCursor": max(0, cursor), "messageLimit": 100, "callLimit": 1])
        let data = try await SessionCore.shared.query(request)
        return try detail(data, cursor: cursor)
    }

    private static func frame(_ method: Read, _ params: [String: Any]) throws -> Data {
        var data = try JSONSerialization.data(withJSONObject: ["id": 1, "method": method.rawValue, "params": params])
        guard data.count < 32_768 else { throw Failure.invalid }
        data.append(10)
        return data
    }

    static func result(_ data: Data) throws -> [String: Any] {
        guard let frame = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              frame["id"] as? Int == 1, frame["error"] == nil,
              let page = frame["result"] as? [String: Any] else { throw Failure.unavailable }
        return page
    }

    static func list(_ data: Data, offset: Int) throws -> (rows: [HUDLinkedRow], next: Int?) {
        let page = try result(data)
        guard let items = page["items"] as? [[String: Any]] else { throw Failure.invalid }
        let rows = items.compactMap { item -> HUDLinkedRow? in
            guard let id = item["id"] as? String, !id.isEmpty else { return nil }
            let folder = item["folder"] as? String ?? item["project"] as? String ?? ""
            return HUDLinkedRow(id: id, source: item["source"] as? String ?? "—",
                title: item["title"] as? String ?? "", state: item["state"] as? String ?? "",
                model: item["modelName"] as? String ?? item["model"] as? String ?? "",
                project: (folder as NSString).lastPathComponent, tokens: item["tokens"] as? Int)
        }
        let next = (page["nextOffset"] as? Int).flatMap { $0 > offset ? $0 : nil }
        return (rows, next)
    }

    static func detail(_ data: Data, cursor: Int) throws -> (rows: [ArchiveMessage], next: Int?) {
        let page = try result(data)
        guard let items = page["messages"] as? [[String: Any]], page["messagesPending"] as? Bool != true
            else { throw Failure.unavailable }
        let rows = items.compactMap { item -> ArchiveMessage? in
            guard let who = item["role"] as? String, let role = ArchiveMessage.Role(rawValue: who),
                  role != .tool, (role != .user || item["isPrompt"] as? Bool != false),
                  item["isThinking"] as? Bool != true, (item["toolCall"] as? [String: Any]) == nil,
                  let text = item["text"] as? String, !text.isEmpty else { return nil }
            return ArchiveMessage(role: role, text: text, date: (item["timestamp"] as? String).flatMap(OfficialUsage.date),
                                  sourceID: item["id"] as? String)
        }
        let next = (page["nextMessageCursor"] as? Int).flatMap { $0 > cursor ? $0 : nil }
        return (rows, page["messagesComplete"] as? Bool == true ? nil : next)
    }
}
