import Foundation
import SQLite3
import SwiftUI

/// An in-memory cursor for the newest turn of each main thread. No prompts or output.
struct WorkReply: Identifiable, Equatable, Sendable {
    enum Outcome: String, Sendable { case completed, failed, interrupted, running }
    let client: Client
    let session: String
    let turn: String
    var project: String
    let date: Date
    let outcome: Outcome
    var unread = false
    var began: Date?
    var observed: Date?
    var orderingDate: Date { began ?? date }
    var issue: Bool { outcome == .failed || outcome == .interrupted }

    /// A parsed stop can be followed by a retry in the next append. Give the
    /// provider a short chance to repair it. Confirmed UI receipts have no
    /// ledger observation. Questions and successful replies never wait here.
    var deliverAt: Date {
        guard issue, observed != nil else { return date }
        return date.addingTimeInterval(8)
    }
    func supersedes(_ old: Self) -> Bool {
        if old.id == id {
            if old.issue {
                // A repeated stale partial scan is not a restart. Explicit
                // completion or a fresh start on the same key can correct it.
                if outcome == .completed { return date >= old.date }
                return outcome == .running && began.map { $0 > old.date } == true
            }
            if old.outcome != .running { return false }
            return outcome != .running || (observed ?? date) > (old.observed ?? old.date)
        }
        if (began == nil) != (old.began == nil) {
            if began == nil && old.outcome == .running { return false }
            if old.began == nil && outcome == .running { return true }
        }
        return (orderingDate, date, turn) > (old.orderingDate, old.date, old.turn)
    }
    var key: String { client.rawValue + "|" + session }
    var id: String { key + "|" + turn }
    var destination: ConsentSession { ConsentSession(client: client, session: session) }
    var label: String {
        switch outcome {
        case .completed: unread ? tr("新回复") : tr("完成")
        case .interrupted: tr("已中断")
        case .failed: tr("失败")
        case .running: tr("工作中")
        }
    }
    static let lifetime: TimeInterval = 6 * 3600

    // Called by the background loader, including scans without a new token record.
    static func recent(_ ledger: ExecutionLedger, events: [UsageEvent], now: Date) -> [Self] {
        let cutoff = now.addingTimeInterval(-lifetime)
        var latest: [String: Self] = [:]
        for row in ledger.turns.values {
            guard let time = row.endedAt ?? row.startedAt, time >= cutoff, time <= now,
                  let thread = ledger.threads[row.threadID], thread.parentID == nil,
                  row.rootTurnID == nil || row.rootTurnID == row.id, !row.threadID.isEmpty else { continue }
            let client = thread.client ?? .codex
            let status: Outcome
            if row.endedAt != nil {
                guard let value = Outcome(rawValue: row.status), value != .running else { continue }
                status = value
            } else {
                guard row.status == "inProgress" || (client == .claudeCode && row.status == "recorded") else { continue }
                status = .running
            }
            let session = client == .antigravity && row.threadID.hasPrefix("antigravity:")
                ? String(row.threadID.dropFirst("antigravity:".count)) : row.threadID
            let item = Self(client: client, session: session, turn: row.id, project: "", date: time, outcome: status,
                            began: row.startedAt, observed: row.observedAt)
            if let old = latest[item.key], !item.supersedes(old) { continue }
            latest[item.key] = item
        }
        if latest.isEmpty { return [] }
        var missing = Set(latest.keys)
        for event in events.reversed() {
            if event.date < cutoff || missing.isEmpty { break }
            let session = event.client == .antigravity && event.sessionId.hasPrefix("antigravity:")
                ? String(event.sessionId.dropFirst("antigravity:".count)) : event.sessionId
            let key = event.client.rawValue + "|" + session
            if !event.project.isEmpty, missing.remove(key) != nil { latest[key]?.project = event.project }
        }
        return Array(latest.values)
    }
}

struct ReplySources: Equatable, Sendable {
    var paths: [Client: String]
    init(paths: [Client: String]) { self.paths = paths }
    @MainActor init(_ s: AppSettings) {
        paths = [:]
        if s.codexEnabled { paths[.codex] = SourceLocator.resolved(s.codexPath) }
        if s.claudeEnabled { paths[.claudeCode] = s.claudePath + "|" + s.claudeExtraPaths.joined(separator: "|") }
        if s.antigravityEnabled { paths[.antigravity] = SourceLocator.resolved(s.antigravityPath) }
        if s.harnessEnabled { paths[.harness] = s.harnessPath }
    }
}

/// Only explicit read receipts may say "unread". Focus/view timestamps are
/// one-way acknowledgements. A missing field or a busy DB proves nothing.
enum ReplyReceipt {
    enum Evidence: Equatable { case seen, unread, unknown }
    static func codex(turn: String, first: String?, last: String?) -> Evidence {
        guard let last, UUID(uuidString: last) != nil, UUID(uuidString: turn) != nil else { return .unknown }
        let id = turn.lowercased()
        func covers(_ newer: String, _ older: String) -> Bool {
            newer == older || (newer.dropFirst(14).first == "7" && older.dropFirst(14).first == "7" &&
                                newer.prefix(13) > older.prefix(13))
        }
        guard covers(last.lowercased(), id) else { return .unknown }
        guard let first else { return .seen }
        guard UUID(uuidString: first) != nil, covers(last.lowercased(), first.lowercased()) else { return .unknown }
        if covers(id, first.lowercased()) { return .unread }
        return covers(first.lowercased(), id) ? .seen : .unknown
    }

    static func codexRows(_ rows: [WorkReply], root: String) -> [String: Evidence] {
        let url = URL(fileURLWithPath: root).appendingPathComponent("state_5.sqlite")
        guard !rows.isEmpty, regular(url) else { return [:] }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { return [:] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let query = "SELECT first_unread_turn,last_published_turn FROM thread_read_receipts WHERE thread_id=? LIMIT 1"
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { return [:] }
        var results: [String: Evidence] = [:]
        for row in rows where UUID(uuidString: row.session) != nil {
            sqlite3_reset(stmt)
            guard sqlite3_bind_text(stmt, 1, row.session, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK,
                  sqlite3_step(stmt) == SQLITE_ROW else { continue }
            func column(_ i: Int32) -> String? { sqlite3_column_text(stmt, i).map { String(cString: $0) } }
            results[row.id] = codex(turn: row.turn, first: column(0), last: column(1))
        }
        return results
    }

    static func regular(_ file: URL, limit: Int? = nil) -> Bool {
        guard let r = try? file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]),
              r.isSymbolicLink != true, r.isRegularFile == true else { return false }
        return limit.map { (r.fileSize ?? Int.max) <= $0 } ?? true
    }

    static func viewTime(_ text: String) -> Date? {
        // Protobuf text can be a single line. A title containing a fake field is not metadata.
        let unquoted = text.replacing(#/"(?:\\.|[^"\\])*"/#, with: "\"\"")
        if let m = unquoted.firstMatch(of: #/(?:^|\s)last_user_view_time\s*:?\s*\{\s*seconds:\s*(\d{9,11})(?:\s+nanos:\s*(\d{1,9}))?\s*\}/#),
           let sec = Double(m.1) {
            return Date(timeIntervalSince1970: sec + (m.2.flatMap { Double($0) } ?? 0) / 1e9)
        }
        if unquoted.contains(#/(?:^|\s)last_user_view_time:\s*""/#),
           let m = text.firstMatch(of: #/(?:^|\s)last_user_view_time:\s*"([^"]{10,40})"/#) {
            let f = ISO8601DateFormatter()
            if let d = f.date(from: String(m.1)) { return d }
            f.formatOptions.insert(.withFractionalSeconds)
            return f.date(from: String(m.1))
        }
        return nil
    }

    static func check(_ rows: [WorkReply], sources: ReplySources, now: Date) -> [String: Evidence] {
        var result: [String: Evidence] = [:]
        if let root = sources.paths[.codex] {
            result = codexRows(rows.filter { $0.client == .codex }, root: root)
        }
        for row in rows {
            var viewed: Date?
            if row.client == .claudeCode, let path = DesktopTitles.uniqueFile(for: row.session) {
                let url = URL(fileURLWithPath: path)
                if regular(url, limit: 2_097_152), let data = try? Data(contentsOf: url),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   obj["cliSessionId"] as? String == row.session, let ms = obj["lastFocusedAt"] as? Double {
                    viewed = Date(timeIntervalSince1970: ms / 1000)
                }
            } else if row.client == .antigravity, let root = sources.paths[.antigravity],
                      let id = UUID(uuidString: row.session) {
                let matches = AntigravityFiles.products(root).map {
                    $0.url.appending(path: "annotations/" + id.uuidString.lowercased() + ".pbtxt")
                }.filter { regular($0, limit: 524288) }
                if matches.count == 1, let data = try? String(contentsOf: matches[0], encoding: .utf8) { viewed = viewTime(data) }
            }
            if let viewed, viewed >= row.date, viewed <= now { result[row.id] = .seen }
        }
        return result
    }
}

@MainActor @Observable final class ReplyCenter {
    private(set) var items: [WorkReply] = []
    // Distinguish an explicit dismissal or source switch from a passive read
    // receipt. A short-lived HUD presentation can outlast inbox membership.
    private(set) var sourceRevision: UInt = 0
    private(set) var lastDismissedID: String?
    private(set) var correctedIssues: [String: Date] = [:]
    private(set) var running: [AgentSignal] = []
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var sources: ReplySources?
    @ObservationIgnored private var since: [Client: Date] = [:]
    @ObservationIgnored private var latest: [String: WorkReply] = [:]
    @ObservationIgnored private var pending: [String: WorkReply] = [:]
    @ObservationIgnored private var monitor: Task<Void, Never>?
    private let start: Date
    init(start: Date = .now) { self.start = start }
    deinit { monitor?.cancel(); expiry?.cancel() }

    func configure(_ next: ReplySources, now: Date = .now) {
        guard sources != next else { return }
        let changed = Set(Client.allCases.filter { sources?.paths[$0] != next.paths[$0] })
        for client in changed { since[client] = sources == nil ? start : now }
        sourceRevision &+= 1
        lastDismissedID = nil
        correctedIssues.removeAll()
        sources = next
        latest = latest.filter { !changed.contains($0.value.client) }
        pending = pending.filter { !changed.contains($0.value.client) }
        items.removeAll { changed.contains($0.client) }
        updateRunning(now: now)
        restart()
    }

    func ingest(_ rows: [WorkReply], sources: ReplySources, now: Date = .now) {
        configure(sources, now: now)
        latest = latest.filter { now.timeIntervalSince($0.value.date) < WorkReply.lifetime }
        if correctedIssues.values.contains(where: { $0 <= now }) {
            correctedIssues = correctedIssues.filter { $0.value > now }
        }
        var changed = false
        for row in rows where sources.paths[row.client] != nil && row.date <= now &&
            now.timeIntervalSince(row.date) < WorkReply.lifetime {
            let old = latest[row.key]
            if let old, !row.supersedes(old) { continue }
            let fixed = old?.id == row.id && old?.issue == true
            if fixed { correctedIssues["reply|" + row.id] = now.addingTimeInterval(WorkReply.lifetime) }
            latest[row.key] = row
            if let old, old.issue, fixed || (pending[old.key] != nil && old.deliverAt > now) {
                AppDiagnostics.standard.reply(client: old.client, outcome: old.outcome, decision: .superseded)
            }
            // A correction cannot resurrect a turn the user has already read.
            if fixed, pending[row.key] == nil, row.outcome == .completed { continue }
            if row.outcome == .running || row.date < (since[row.client] ?? start) {
                if pending.removeValue(forKey: row.key) != nil { changed = true }
            } else {
                pending[row.key] = row
                if row.deliverAt > now { AppDiagnostics.standard.reply(client: row.client, outcome: row.outcome, decision: .checking) }
                changed = true
            }
        }
        updateRunning(now: now)
        guard changed else { return }
        if pending.count > 32 {
            for value in pending.values.sorted(by: { $0.date > $1.date }).dropFirst(32) { pending[value.key] = nil }
        }
        items.removeAll { pending[$0.key]?.id != $0.id || pending[$0.key]?.outcome != $0.outcome }
        restart()
    }

    // The Codex tail and Antigravity callbacks already supply their own live state.
    // Only fill gaps with explicit turn lifecycle evidence. Expire without polling.
    private func updateRunning(now: Date) {
        let active: [AgentSignal] = latest.values.compactMap { item in
            guard item.outcome == .running, item.client == .claudeCode || item.client == .harness,
                  let seen = item.observed, seen <= now, now.timeIntervalSince(seen) < 180 else { return nil }
            return AgentSignal(client: item.client, session: item.session, project: item.project, phase: .working,
                               agents: 0, observed: seen, since: item.date, expires: seen.addingTimeInterval(180))
        }.sorted { $0.id < $1.id }
        guard running != active else { return }
        running = active
        expiry?.cancel()
        if let deadline = active.map(\.validThrough).min() {
            expiry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSince(now))))
                if !Task.isCancelled { self?.updateRunning(now: .now) }
            }
        }
    }

    func dismiss(_ item: WorkReply) {
        guard pending[item.key]?.id == item.id else { return }
        lastDismissedID = item.id
        pending[item.key] = nil
        items.removeAll { $0.id == item.id }
        if pending.isEmpty { monitor?.cancel(); monitor = nil }
    }

    func apply(_ evidence: [String: ReplyReceipt.Evidence], now: Date) {
        for (key, row) in pending {
            if evidence[row.id] == .seen || now.timeIntervalSince(row.date) >= WorkReply.lifetime {
                pending[key] = nil
            } else if evidence[row.id] == .unread && !row.unread {
                pending[key]?.unread = true
            }
        }
        let result = pending.values.filter { $0.deliverAt <= now }.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
        if result != items {
            for row in result where row.issue && !items.contains(where: { $0.id == row.id }) {
                AppDiagnostics.standard.reply(client: row.client, outcome: row.outcome, decision: .confirmed)
            }
            items = result
        }
    }

    private func restart() {
        monitor?.cancel()
        guard !pending.isEmpty, let sources else { monitor = nil; return }
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                guard let batch = self?.pending.values.map({ $0 }), !batch.isEmpty else { return }
                let evidence = await Task.detached(priority: .utility) {
                    ReplyReceipt.check(batch, sources: sources, now: .now)
                }.value
                guard !Task.isCancelled else { return }
                let now = Date.now
                self?.apply(evidence, now: now)
                guard let next = self?.pending.values.map({ $0 }), !next.isEmpty else { return }
                let poll: TimeInterval = next.allSatisfy { $0.client == .harness } ? 300 :
                    (next.contains { now.timeIntervalSince($0.date) < 60 } ? 5 : 30)
                let confirmation = next.lazy.map { $0.deliverAt.timeIntervalSince(now) }.filter { $0 > 0 }.min()
                try? await Task.sleep(for: .seconds(min(poll, max(0.05, confirmation ?? poll))))
            }
        }
    }
}

struct ReplyInbox: View {
    var compact = false
    var onOpen: ((ConsentSession) -> Void)?
    @Environment(UsageStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @ViewState private var expanded = false
    var body: some View {
        let items = store.replies.items
        let limit = compact ? 2 : 4
        if !items.isEmpty {
            GlassCard(padding: compact ? 9 : 14) {
                HStack {
                    Label(tr("任务动态") + " · \(items.count)", systemImage: "tray.full")
                        .font(.system(size: compact ? 11 : 13, weight: .semibold))
                    Spacer()
                    if items.count > limit {
                        Button(expanded ? tr("收起") : tr("全部")) { expanded.toggle() }.buttonStyle(.plain)
                    }
                }
                ForEach(items.prefix(expanded ? items.count : limit)) { item in
                    HStack(spacing: 8) {
                        Button {
                            if let onOpen { onOpen(item.destination) } else { openWindow(value: item.destination) }
                            store.replies.dismiss(item)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: item.client.symbol)
                                Text(item.project.isEmpty ? item.client.short : item.project).lineLimit(1)
                                Spacer()
                                Text(item.label).foregroundStyle(item.outcome == .completed ?
                                    (item.unread ? Color.accentColor : Color.secondary) : Color.orange)
                                Text(item.date, style: .time).foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).help(item.client.short)
                        CodexThreadButton(destination: item.destination, compact: true)
                        Button { store.replies.dismiss(item) } label: {
                            Image(systemName: "xmark.circle").foregroundStyle(.secondary)
                        }.buttonStyle(.plain).accessibilityLabel(tr("收起"))
                    }.font(.system(size: compact ? 11 : 12))
                }
            }
        }
    }
}
