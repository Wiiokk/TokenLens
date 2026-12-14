import CryptoKit
import Darwin
import Foundation

/// A successful independent call explicitly linked by the user. No HAR headers,
/// queries, result content or file paths are retained after the picker closes.
struct SearchReceipt: Codable, Identifiable, Sendable {
    enum Operation: String, Codable { case search, fetch }
    let id: String
    let operation: Operation
    let date: Date
    var label: String { operation == .search ? tr("独立搜索") : tr("独立抓取") }

    static func candidates(from file: URL) throws -> [SearchReceipt] {
        guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 32 * 1_024 * 1_024 else {
            throw ReceiptError(tr("请选择小于 32 MB 的 HAR 文件"))
        }
        return try candidates(in: Data(contentsOf: file))
    }

    static func candidates(in data: Data) throws -> [SearchReceipt] {
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let log = root?["log"] as? [String: Any], let entries = log["entries"] as? [[String: Any]] else {
            throw ReceiptError(tr("这个文件没有标准 HAR 请求记录"))
        }
        let (frac, plain) = UsageLoader.makeISO()
        var result: [SearchReceipt] = []
        var seen = Set<String>()
        for entry in entries {
            guard let request = entry["request"] as? [String: Any], request["method"] as? String == "POST",
                  let link = request["url"] as? String, let url = URL(string: link), url.scheme == "https",
                  url.host?.lowercased() == "api.deepseek.com", url.port == nil || url.port == 443,
                  url.user == nil, url.password == nil,
                  let operation = Operation(rawValue: url.lastPathComponent), url.path == "/v1/tools/" + operation.rawValue,
                  let response = entry["response"] as? [String: Any], response["status"] as? Int == 200,
                  let content = response["content"] as? [String: Any], let body = content["text"] as? String,
                  let dateString = entry["startedDateTime"] as? String, let date = frac.date(from: dateString) ?? plain.date(from: dateString)
            else { continue }
            let bytes = content["encoding"] as? String == "base64" ? Data(base64Encoded: body) : Data(body.utf8)
            guard let bytes, let payload = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] else { continue }
            switch operation {
            case .search:
                guard let results = payload["results"] as? [[String: Any]], !results.isEmpty else { continue }
            case .fetch:
                guard let text = payload["content"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            }
            // Prefer the upstream id. Without it, hash the timestamp and payloads to
            // recognize a repeat import without persisting any request/response text.
            let headers = response["headers"] as? [[String: Any]] ?? []
            let serverID = headers.first { ["x-request-id", "x-ds-trace-id"].contains(($0["name"] as? String)?.lowercased() ?? "") }?["value"] as? String
            var digest = SHA256()
            digest.update(data: Data(operation.rawValue.utf8))
            if let serverID, !serverID.isEmpty { digest.update(data: Data(serverID.utf8)) }
            else {
                let post = request["postData"] as? [String: Any]
                digest.update(data: Data(String(date.timeIntervalSince1970).utf8))
                digest.update(data: Data((post?["text"] as? String ?? "").utf8))
                digest.update(data: bytes)
            }
            let id = digest.finalize().map { String(format: "%02x", $0) }.joined()
            if seen.insert(id).inserted { result.append(Self(id: id, operation: operation, date: date)) }
        }
        return result
    }
}

struct ReceiptError: LocalizedError {
    var errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct SearchReceiptStore {
    struct Link: Codable { let receipt: SearchReceipt; let recordID: String }
    let file: URL
    static var standard: Self {
        Self(file: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "TokenLens/deepseek-search-receipts.json"))
    }

    func links() throws -> [String: Link] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [:] }
        return try JSONDecoder().decode([String: Link].self, from: Data(contentsOf: file))
    }

    /// Updates never overwrite unreadable data or transfer a receipt to another record.
    func link(_ receipt: SearchReceipt, to recordID: String) throws {
        try updateLinks { rows in
            if let previous = rows[receipt.id], previous.recordID != recordID {
                throw ReceiptError(tr("这条回执已经关联到另一条记录"))
            }
            rows[receipt.id] = Link(receipt: receipt, recordID: recordID)
        }
    }

    func unlink(_ receipt: SearchReceipt, from recordID: String) throws {
        try updateLinks { rows in
            guard rows[receipt.id]?.recordID == recordID else { return }
            rows.removeValue(forKey: receipt.id)
        }
    }

    private func updateLinks(_ update: (inout [String: Link]) throws -> Void) throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lock = Darwin.open(file.path + ".lock", O_RDWR | O_CREAT, 0o600)
        guard lock >= 0 else { throw ReceiptError(tr("无法打开本地回执文件")) }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw ReceiptError(tr("无法保存回执，请重试")) }
        defer { flock(lock, LOCK_UN) }
        var rows = try links()
        try update(&rows)
        try JSONEncoder().encode(rows).write(to: file, options: .atomic)
    }
}
