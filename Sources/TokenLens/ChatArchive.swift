import CryptoKit
import Foundation
import Security
import SwiftUI

struct ArchiveMessage: Equatable, Codable, Sendable {
    enum Role: String, Codable, Hashable, Sendable { case user, assistant, tool }
    let role: Role
    let text: String
    var date: Date? = nil
    var sourceID: String? = nil
}

struct ArchiveEntry: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let client: Client
    let project: String
    let date: Date
    let count: Int
}

/// Progress counts the files checked (including unchanged ones) or conversations
/// searched. Never pass filenames, session IDs or chat text to the progress view.
struct ArchiveWork: Sendable {
    typealias Report = @MainActor @Sendable (ArchiveWork) -> Void
    let total: Int
    private(set) var checked = 0
    private let started: SuspendingClock.Instant
    private var last: SuspendingClock.Instant

    init(total: Int, at start: SuspendingClock.Instant = .now) {
        self.total = total
        started = start
        last = start
    }

    var fraction: Double? { total > 0 ? Double(checked) / Double(total) : nil }
    var remaining: TimeInterval? {
        let elapsed = (last - started) / .seconds(1)
        guard elapsed >= 1, checked >= 2, checked < total else { return nil }
        return elapsed * Double(total - checked) / Double(checked)
    }

    // Throttle main-actor updates during cache-only passes.
    mutating func advance(at now: SuspendingClock.Instant = .now) -> Bool {
        guard checked < total else { return false }
        checked += 1
        guard checked == total || now - last >= .milliseconds(250) else { return false }
        last = now
        return true
    }
}

struct ArchiveWorkStatus: View {
    let title: String
    let progress: ArchiveWork?

    var body: some View {
        HStack(spacing: 12) {
            LensLoadingStatus(title, fraction: progress?.fraction, remaining: progress?.remaining, compact: true)
            if let progress, progress.total > 0 {
                Text("\(progress.checked) / \(progress.total)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
            }
        }
    }
}

/// Never put text in the usage index. Each conversation and the index are
/// authenticated independently. No fallback to plaintext if Keychain is locked.
actor ArchiveVault {
    struct Cursor: Codable {
        var modified: Date
        var size: Int
        var offset: Int
        var stamp: Data?
        var tools: Bool
    }
    struct Catalog: Codable {
        var entries = [String: ArchiveEntry]()
        var files = [String: Cursor]()
        var excluded = Set<String>()
    }
    enum Failure: Error { case locked, invalid, changed }
    private let base: URL
    private let supplied: SymmetricKey?
    private var key: SymmetricKey?
    private var catalog: Catalog?
    private static let service = "local.tokenlens.archive.v1"
    init(base: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: (Bundle.main.bundleIdentifier ?? "local.tokenlens.app") + "/Conversations.v1"),
         testingKey: SymmetricKey? = nil) {
        self.base = base
        supplied = testingKey
    }

    private func keychain(create: Bool) throws -> SymmetricKey {
        if let supplied { return supplied }
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service, kSecAttrAccount as String: Bundle.main.bundleIdentifier ?? "local.tokenlens.app",
            kSecAttrSynchronizable as String: false, kSecReturnData as String: true]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let bytes = item as? Data, bytes.count == 32 { return SymmetricKey(data: bytes) }
        guard create, status == errSecItemNotFound else { throw Failure.locked }
        let secret = SymmetricKey(size: .bits256)
        query.removeValue(forKey: kSecReturnData as String)
        query[kSecValueData as String] = secret.withUnsafeBytes { Data($0) }
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else { throw Failure.locked }
        return secret
    }

    private func location(_ name: String) throws -> URL {
        guard name == "catalog" || (name.count == 64 && name.allSatisfy({ $0.isHexDigit })) else { throw Failure.invalid }
        let url = base.appendingPathComponent(name + ".sealed")
        if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true { throw Failure.invalid }
        return url
    }

    private func open<T: Decodable>(_ name: String) throws -> T {
        guard let key else { throw Failure.locked }
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: location(name)))
        let bytes = try AES.GCM.open(box, using: key, authenticating: Data(name.utf8))
        return try JSONDecoder().decode(T.self, from: bytes)
    }

    private func save<T: Encodable>(_ value: T, to name: String) throws {
        guard let key else { throw Failure.locked }
        let url = try location(name)
        let box = try AES.GCM.seal(JSONEncoder().encode(value), using: key, authenticating: Data(name.utf8))
        guard let bytes = box.combined else { throw Failure.invalid }
        try Task.checkCancellation()
        try bytes.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func unlock() throws {
        guard catalog == nil else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard try base.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw Failure.invalid }
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: base.path)
        var directory = base
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
        let exists = fm.fileExists(atPath: try location("catalog").path)
        key = try keychain(create: !exists)
        if exists { catalog = try open("catalog") }
        else { try save(Catalog(), to: "catalog"); catalog = Catalog() }
    }

    func lock() { key = nil; catalog = nil }

    func list() throws -> [ArchiveEntry] {
        try unlock()
        return catalog!.entries.values.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    func read(_ id: String) throws -> [ArchiveMessage] {
        guard catalog?.entries[id] != nil else { throw Failure.invalid }
        return try open(id)
    }

    func search(_ query: String, report: ArchiveWork.Report? = nil) async throws -> [String: Int] {
        guard let initial = catalog else { throw Failure.locked }
        var progress = ArchiveWork(total: initial.entries.count)
        await report?(progress)
        var hits = [String: Int]()
        for id in initial.entries.keys {
            try Task.checkCancellation()
            if catalog?.entries[id] != nil {
                hits[id] = try read(id).firstIndex { $0.text.localizedCaseInsensitiveContains(query) }
            }
            if progress.advance() { await report?(progress) }
            await Task.yield()
        }
        return hits
    }

    func remove(_ id: String) throws {
        guard var index = catalog, index.entries.removeValue(forKey: id) != nil else { throw Failure.invalid }
        index.excluded.insert(id)
        try save(index, to: "catalog")
        catalog = index
        try FileManager.default.removeItem(at: location(id))
    }

    func erase() throws {
        lock()
        guard FileManager.default.fileExists(atPath: base.path) else { return }
        guard try base.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw Failure.invalid }
        for url in try FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)
            where url.pathExtension == "sealed" {
            let name = url.deletingPathExtension().lastPathComponent
            try FileManager.default.removeItem(at: location(name))
        }
    }

    static func joined(_ old: [ArchiveMessage], _ new: [ArchiveMessage]) -> [ArchiveMessage] {
        var out = old
        var seen = Set(old.compactMap(\.sourceID))
        var exact = Set(old.map { Fingerprint(role: $0.role, date: $0.date, text: $0.text) })
        for item in new where !item.text.isEmpty {
            if let id = item.sourceID, id != "fallback:", !seen.insert(id).inserted { continue }
            let print = Fingerprint(role: item.role, date: item.date, text: item.text)
            if (item.sourceID == nil || item.sourceID == "fallback:") && item.date != nil && exact.contains(print) { continue }
            let mirror = item.sourceID?.hasPrefix("fallback:") == true
            if let index = out.indices.suffix(10).last(where: { i in
                let prior = out[i]
                guard prior.role == item.role, prior.text == item.text,
                      (prior.sourceID?.hasPrefix("fallback:") == true) != mirror,
                      let before = prior.date, let after = item.date else { return false }
                return abs(before.timeIntervalSince(after)) < 3
            }) {
                if !mirror { out[index] = item }
                continue
            }
            exact.insert(print)
            out.append(item)
        }
        return out
    }

    private struct Fingerprint: Hashable { let role: ArchiveMessage.Role; let date: Date?; let text: String }

    func append(_ incoming: [ArchiveMessage], client: Client, session: String, project: String,
                date: Date, source: String? = nil, cursor: Cursor? = nil) throws {
        try unlock()
        guard var index = catalog else { throw Failure.locked }
        let id = LedgerIndex.key(client.rawValue + "|" + session)
        guard !index.excluded.contains(id) else { return }
        if let source, let cursor { index.files[source] = cursor }
        if !incoming.isEmpty {
            let old: [ArchiveMessage] = index.entries[id] == nil ? [] : try read(id)
            let all = Self.joined(old, incoming)
            if all != old {
                try save(all, to: id)
                index.entries[id] = ArchiveEntry(id: id, client: client, project: project.isEmpty ? index.entries[id]?.project ?? "" : project,
                    date: all.compactMap(\.date).max() ?? date, count: all.count)
            }
        }
        try save(index, to: "catalog")
        catalog = index
    }

    private func importFile(_ path: String, _ file: FileParse, tools: Bool) throws {
        guard let index = catalog else { throw Failure.locked }
        let url = URL(fileURLWithPath: path)
        let client: Client
        let session: String?
        let event = file.events.last?.event ?? file.fallback.last?.event
        if let state = file.codex { client = .codex; session = state.sessionId }
        else if let state = file.harness {
            guard !state.isSubagent else { return }
            client = .harness; session = state.sessionId
        } else if let ag = file.antigravitySession {
            client = .antigravity; session = AntigravityFiles.ledgerSession(ag)
        } else if file.claude != nil && !path.contains("/subagents/") {
            client = .claudeCode
            session = event?.sessionId ?? file.prompts.keys.first ?? file.titles.keys.first ?? url.deletingPathExtension().lastPathComponent
        } else { return }
        guard let session, !session.isEmpty else { return }
        let source = LedgerIndex.key(path)
        let previous = index.files[source]
        if previous?.size == file.size, previous?.modified == file.modified, previous?.tools == tools { return }
        guard !index.excluded.contains(LedgerIndex.key(client.rawValue + "|" + session)),
              ReplyReceipt.regular(url), let initial = LedgerFileIdentity(url), initial.bytes >= file.size else { return }
        let compressed = ["zst", "zstd"].contains(url.pathExtension.lowercased())
        var offset = 0
        if !compressed, let previous, previous.tools == tools, previous.size < file.size,
           let stamp = previous.stamp, stamp == UsageLoader.appendWitness(url: url, through: previous.offset) {
            offset = previous.offset
        }
        let project = event?.project ?? UsageLoader.projectName(cwd: file.codex?.cwd ?? file.harness?.cwd)
        var incoming: [ArchiveMessage] = []
        var lineOffset = offset
        func consume(_ chunk: Data) {
            for line in chunk.split(separator: 10, omittingEmptySubsequences: false) {
                if Task.isCancelled { return }
                defer { lineOffset += line.count + 1 }
                guard !line.isEmpty, let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                let rows = client == .codex || client == .claudeCode
                    ? ChatTextParser.parse(obj, client: client, tools: tools)
                    : OtherChatParser.parse(obj, client: client, tools: tools)
                for (n, var row) in rows.enumerated() {
                    if row.sourceID == "fallback:" || (row.sourceID == nil && row.date == nil) {
                        row.sourceID = (row.sourceID ?? "") + "line-" + String(lineOffset) + "-" + String(n)
                    }
                    incoming.append(row)
                }
            }
            lineOffset -= 1
        }
        if compressed {
            guard let zstd = Zstd.binary, Zstd.readLines(url, binary: zstd, consume: consume) else { throw Failure.changed }
        } else {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(offset))
            try JSONLStream.read(handle, consumeFinal: false, byteLimit: file.size - offset, consume: consume)
        }
        try Task.checkCancellation()
        guard let final = LedgerFileIdentity(url), initial.inode == final.inode, initial.device == final.device,
              final.bytes >= initial.bytes else { throw Failure.changed }
        let next = Cursor(modified: file.modified, size: file.size, offset: lineOffset,
                          stamp: compressed ? nil : UsageLoader.appendWitness(url: url, through: lineOffset), tools: tools)
        try append(incoming, client: client, session: session, project: project, date: file.modified, source: source, cursor: next)
    }

    func scan(_ files: [String: FileParse], tools: Bool, report: ArchiveWork.Report? = nil) async throws -> Int {
        try unlock()
        var progress = ArchiveWork(total: files.count)
        await report?(progress)
        var missed = 0
        for (path, file) in files.sorted(by: { $0.value.modified > $1.value.modified }) {
            try Task.checkCancellation()
            do { try importFile(path, file, tools: tools) }
            catch is CancellationError { throw CancellationError() }
            catch { missed += 1 }
            if progress.advance() { await report?(progress) }
            await Task.yield()
        }
        return missed
    }
}

/// A scanner owns at most one in-flight import and the most recent ledger snapshot.
/// Switching off cancels the import and removes the decrypted catalogue from memory.
@MainActor @Observable
final class ChatArchive {
    private(set) var entries: [ArchiveEntry] = []
    private(set) var busy = false
    private(set) var progress: ArchiveWork?
    private(set) var error: String?
    @ObservationIgnored private let vault: ArchiveVault
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var pending: [String: FileParse]?
    @ObservationIgnored private var enabled = false
    @ObservationIgnored private var demo = false
    @ObservationIgnored private var keepTools = false
    @ObservationIgnored private var epoch = 0
    @ObservationIgnored private var examples: [String: [ArchiveMessage]] = [:]
    init(vault: ArchiveVault = ArchiveVault()) { self.vault = vault }

    func refresh(_ files: [String: FileParse], enabled: Bool, tools: Bool, demo: Bool) {
        if !enabled || keepTools != tools || self.demo != demo {
            epoch += 1
            pending = nil
            worker?.cancel()
            let previous = worker
            worker = nil
            busy = false
            progress = nil
            error = nil
            entries = []
            examples = [:]
            if self.enabled && !self.demo {
                let current = epoch
                Task { [weak self, vault] in
                    await previous?.value
                    if self?.epoch == current && self?.enabled == false { await vault.lock() }
                }
            }
        }
        self.enabled = enabled
        self.demo = demo
        keepTools = tools
        guard enabled else { return }
        if worker == nil { epoch += 1 }
        if demo {
            let rows = [ArchiveMessage(role: .user, text: tr("今日用量")), ArchiveMessage(role: .assistant, text: "42,000 Token")]
            examples["example"] = rows
            entries = [ArchiveEntry(id: "example", client: .codex, project: "Token Lens", date: .now, count: rows.count)]
            return
        }
        pending = files
        guard worker == nil else { return }
        busy = true
        let ticket = epoch
        worker = Task(priority: .utility) { [weak self, vault] in
            defer {
                if self?.epoch == ticket { self?.worker = nil; self?.busy = false; self?.progress = nil }
            }
            do {
                let initial = try await vault.list()
                try Task.checkCancellation()
                if self?.entries != initial { self?.entries = initial }
                while let batch = self?.pending {
                    self?.pending = nil
                    let skipped = try await vault.scan(batch, tools: tools) { [weak self] value in
                        guard self?.epoch == ticket, !Task.isCancelled else { return }
                        self?.progress = value
                    }
                    let result = try await vault.list()
                    try Task.checkCancellation()
                    if self?.entries != result { self?.entries = result }
                    self?.error = skipped > 0 ? tr("部分记录暂未归档，下次刷新时重试。") : nil
                }
            } catch {
                if !Task.isCancelled { self?.error = tr("归档暂不可用，请检查钥匙串和磁盘权限。") }
            }
        }
    }

    func read(_ entry: ArchiveEntry) async throws -> [ArchiveMessage] {
        guard enabled else { throw ArchiveVault.Failure.locked }
        if demo { return examples[entry.id] ?? [] }
        let rows = try await vault.read(entry.id)
        guard enabled, entries.contains(where: { $0.id == entry.id }) else { throw ArchiveVault.Failure.locked }
        return rows
    }

    func search(_ query: String, report: ArchiveWork.Report? = nil) async throws -> [String: Int] {
        guard enabled else { throw ArchiveVault.Failure.locked }
        if demo { return examples.compactMapValues { $0.firstIndex { $0.text.localizedCaseInsensitiveContains(query) } } }
        let matches = try await vault.search(query, report: report)
        guard enabled else { throw ArchiveVault.Failure.locked }
        return matches
    }

    func remove(_ entry: ArchiveEntry) async throws {
        guard enabled else { throw ArchiveVault.Failure.locked }
        if demo { examples.removeValue(forKey: entry.id) }
        else { try await vault.remove(entry.id) }
        entries.removeAll { $0.id == entry.id }
    }

    func erase() async throws {
        guard !enabled else { throw ArchiveVault.Failure.invalid }
        if !demo { try await vault.erase() }
        entries = []
        examples = [:]
    }

    nonisolated static func webMessages(_ conversation: [String: Any]) -> [ArchiveMessage] {
        let rows = conversation["chat_messages"] as? [[String: Any]] ?? []
        return rows.compactMap { row -> ArchiveMessage? in
            guard let sender = row["sender"] as? String, ["human", "assistant"].contains(sender) else { return nil }
            let blocks = row["content"] as? [[String: Any]] ?? []
            let content = blocks.compactMap { block in
                (block["type"] as? String) == "text" ? block["text"] as? String : nil
            }.joined(separator: "\n")
            let body = content.isEmpty ? row["text"] as? String ?? "" : content
            guard !body.isEmpty else { return nil }
            return ArchiveMessage(role: sender == "human" ? .user : .assistant, text: body,
                date: (row["created_at"] as? String).flatMap(OfficialUsage.date), sourceID: row["uuid"] as? String)
        }
    }

    func captureWeb(_ messages: [ArchiveMessage], session: String, date: Date) async throws {
        guard enabled && !demo && !messages.isEmpty else { return }
        do {
            try await vault.append(messages, client: .chat, session: session, project: "Claude", date: date)
            let result = try await vault.list()
            if enabled { entries = result }
        } catch {
            if enabled { self.error = tr("部分记录暂未归档，下次刷新时重试。") }
            throw error
        }
    }
}

struct ChatArchiveSettings: View {
    @Environment(UsageStore.self) private var store
    @ViewState private var confirm = false
    @ViewState private var clearing = false
    @ViewState private var failed = false

    var body: some View {
        @Bindable var settings = store.settings
        Section(tr("聊天归档")) {
            Toggle(tr("在本机加密保存聊天全文"), isOn: $settings.archiveEnabled).disabled(clearing)
            Text(tr("开启后导入可读取的历史和新消息。仅保留对话文字，不含附件和隐藏推理。关闭后保留本机副本。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if settings.archiveEnabled {
                Toggle(tr("同时保存工具输入和输出（可能含敏感信息）"), isOn: $settings.archiveTools)
                if store.archive.busy {
                    ArchiveWorkStatus(title: tr("正在加密归档聊天…"), progress: store.archive.progress)
                }
                if let error = store.archive.error { Text(error).foregroundStyle(.secondary) }
            }
            if failed { Text(tr("未能清空归档")).foregroundStyle(.red) }
            Button(tr("清空本机聊天归档"), role: .destructive) { confirm = true }.disabled(clearing)
                .alert(tr("清空本机聊天归档？"), isPresented: $confirm) {
                    Button(tr("取消"), role: .cancel) {}
                    Button(tr("清空本机聊天归档"), role: .destructive) {
                        clearing = true
                        failed = false
                        settings.archiveEnabled = false
                        settings.archiveTools = false
                        Task {
                            defer { clearing = false }
                            do { try await store.archive.erase() } catch { failed = true }
                        }
                    }
                } message: { Text(tr("将关闭归档并删除本机副本，原客户端记录不受影响。")) }
        }
    }
}
