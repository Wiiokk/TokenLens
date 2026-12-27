import AppKit
import Foundation
import Darwin

/// Only user-visible state and a project basename leave the callback process.
struct AgentSignal: Codable, Equatable, Sendable, Identifiable {
    enum Phase: String, Codable, Sendable {
        case waiting, working, reviewing, tool, idle
        var label: String {
            switch self {
            case .waiting: tr("等你确认")
            case .working: tr("工作中")
            case .reviewing: tr("审阅中")
            case .tool: tr("调用工具")
            case .idle: tr("已结束")
            }
        }
    }
    let client: Client
    let session: String
    var project: String
    let phase: Phase
    let agents: Int
    let observed: Date
    var since: Date
    var expires: Date? = nil
    var antigravity: AntigravitySessionState? = nil
    var claudePromptKey: String? = nil
    var validThrough: Date { expires ?? observed.addingTimeInterval(ConsentLedger.freshness) }
    var id: String { client.rawValue + "|" + session }

    static func decode(_ data: Data, client: Client, now: Date) -> Self? {
        guard let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let rawID = (client == .antigravity ? fields["conversation_id"] : nil) ?? fields["session_id"]
        guard let session = rawID as? String, !session.isEmpty, session.count <= 160,
              session.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.:")).contains($0) })
        else { return nil }
        let phase: Phase
        var promptKey: String?
        var agents = 0
        var status: AntigravitySessionState?
        var folder: String?
        switch client {
        case .antigravity:
            guard fields["product"] as? String == "antigravity" || fields["product"] == nil else { return nil }
            let workspace = fields["workspace"] as? [String: Any]
            folder = workspace?["project_dir"] as? String ?? workspace?["current_dir"] as? String
            agents = (fields["subagents"] as? [[String: Any]] ?? []).filter { $0["status"] as? String == "running" }.count
            status = AntigravitySessionState(fields)
            if fields["tool_confirmation_pending"] as? Bool == true { phase = .waiting }
            else {
                switch fields["agent_state"] as? String {
                case "working": phase = .working
                case "tool_use": phase = .tool
                case "reviewing": phase = .reviewing
                case "idle": phase = agents > 0 || (status?.tasks ?? 0) > 0 ? .working : .idle
                case "authenticating", "initializing", "error": phase = .idle
                default: return nil
                }
            }
        case .claudeCode:
            folder = fields["cwd"] as? String
            let tool = fields["tool_name"] as? String
            switch fields["hook_event_name"] as? String {
            case "Notification" where fields["notification_type"] as? String == "permission_prompt": phase = .waiting
            case "PermissionRequest":
                phase = .waiting
                promptKey = tool.map(LedgerIndex.key)
            case "PreToolUse" where tool == "AskUserQuestion" || tool == "ExitPlanMode":
                phase = .waiting
                promptKey = tool.map(LedgerIndex.key)
            case "PostToolUse", "PostToolUseFailure":
                guard let tool else { return nil }
                phase = .idle
                promptKey = LedgerIndex.key(tool)
            case "Elicitation", "ElicitationResult":
                phase = fields["hook_event_name"] as? String == "Elicitation" ? .waiting : .idle
                promptKey = LedgerIndex.key("mcp|" + (fields["mcp_server_name"] as? String ?? ""))
            case "PostToolBatch", "Stop", "UserPromptSubmit", "SessionEnd": phase = .idle
            default: return nil
            }
        default: return nil
        }
        let name = folder.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
        let clean = String(name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.prefix(120))
        var signal = Self(client: client, session: session, project: clean == "/" ? "" : clean, phase: phase,
                    agents: agents, observed: now, since: now, antigravity: status)
        signal.claudePromptKey = promptKey
        return signal
    }

    var displayName: String { project.isEmpty ? client.short : project }
    var destination: ConsentSession {
        ConsentSession(client: client, session: session)
    }

}

/// A window identity only contains stable identifiers, so another click brings the same session forward.
struct ConsentSession: Codable, Hashable, Sendable {
    let client: Client
    let session: String

    var ledgerID: String { client == .antigravity ? AntigravityFiles.ledgerSession(session) : session }
}

struct ConsentSpan: Codable, Identifiable, Equatable, Sendable {
    let signal: AgentSignal
    let end: Date
    var episodeID: String? = nil
    var id: String { signal.id + "|" + (episodeID ?? String(signal.since.timeIntervalSince1970)) }
    // Claude tool callbacks can bracket a prompt plus execution; duration is approximate.
    var measured: Bool { signal.client == .antigravity || signal.client == .codex || signal.client == .harness }
}

struct ConsentLedger: Codable, Equatable, Sendable {
    static let freshness: TimeInterval = 30 * 60
    static let retention: TimeInterval = 30 * 86_400
    var sessions: [String: AgentSignal] = [:]
    var spans: [ConsentSpan] = []

    mutating func apply(_ event: AgentSignal) -> Bool {
        let last = sessions[event.id]
        if let last, event.observed <= last.observed { return false }
        if last == nil && event.phase == .idle && event.client == .claudeCode { return false }
        let fresh = last.map { event.observed.timeIntervalSince($0.observed) < Self.freshness } ?? false
        var next = event
        if let last, fresh {
            if event.client == .claudeCode, last.phase == .waiting {
                // A parallel tool may finish before the user answers a question.
                if next.phase == .idle, let key = next.claudePromptKey, let pending = last.claudePromptKey, key != pending { return false }
                if next.phase == .waiting, next.claudePromptKey == nil { next.claudePromptKey = last.claudePromptKey }
            }
            if next.project.isEmpty { next.project = last.project }
            if last.phase == next.phase {
                next.since = last.since
                if last.project == next.project && last.agents == next.agents && last.antigravity == next.antigravity &&
                    last.claudePromptKey == next.claudePromptKey &&
                    (next.phase == .idle || next.observed.timeIntervalSince(last.observed) < 60) { return false }
            } else if last.phase == .waiting {
                spans.append(ConsentSpan(signal: last, end: event.observed))
            }
        }
        sessions[event.id] = next
        // Keep recent terminal states as ordering watermarks, including callbacks from other processes.
        sessions = sessions.filter { next.observed.timeIntervalSince($0.value.observed) < Self.freshness }
        spans = Array(spans.filter { next.observed.timeIntervalSince($0.end) <= Self.retention }
            .sorted { $0.end < $1.end }.suffix(512))
        return true
    }

    func live(at now: Date) -> [AgentSignal] {
        sessions.values.filter { $0.phase != .idle && now >= $0.observed && now < $0.validThrough }
            .sorted {
                if ($0.phase == .waiting) != ($1.phase == .waiting) { return $0.phase == .waiting }
                if $0.since != $1.since { return $0.since < $1.since }
                return $0.id < $1.id
            }
    }

    static let directory = URL.applicationSupportDirectory.appending(
        path: "Token Lens/activity",
        directoryHint: .isDirectory)
    static let notification = Notification.Name("local.tokenlens.activity.changed")

    static func read(directory: URL = directory) throws -> Self {
        do { return try JSONDecoder().decode(Self.self, from: Data(contentsOf: directory.appending(path: "sessions.json"))) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return Self() }
    }

    @discardableResult static func capture(_ signal: AgentSignal, directory: URL = directory) throws -> Bool {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = Darwin.open(directory.appending(path: "write.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        defer { Darwin.close(fd) }
        while flock(fd, LOCK_EX) != 0 { if errno != EINTR { throw POSIXError(.EIO) } }
        var ledger = try read(directory: directory)
        let changed = ledger.apply(signal)
        if changed {
            try JSONEncoder().encode(ledger).write(to: directory.appending(path: "sessions.json"), options: .atomic)
        }
        guard changed || signal.client == .claudeCode else { return false }
        // Also retire a stale marker after an unrelated Claude batch (e.g. the waiting terminal quit).
        let marker = directory.appending(path: "claude-pending")
        let latest = max(signal.observed, ledger.sessions.values.map(\.observed).max() ?? signal.observed)
        let pending = ledger.live(at: latest).contains { $0.client == .claudeCode && $0.phase == .waiting }
        if pending && !fm.fileExists(atPath: marker.path) { try Data().write(to: marker, options: .atomic) }
        if !pending && fm.fileExists(atPath: marker.path) { try fm.removeItem(at: marker) }
        return changed
    }

    static func readPayload(from stream: FileHandle) throws -> Data {
        let limit = 1_048_576
        var result = Data()
        while let chunk = try stream.read(upToCount: min(65_536, limit - result.count + 1)), !chunk.isEmpty {
            result.append(chunk)
            guard result.count <= limit else { throw CocoaError(.fileReadTooLarge) }
        }
        return result
    }

    static func handle(_ data: Data, client: Client, now: Date) throws {
        let key = client == .antigravity ? "antigravityEnabled" : "claudeEnabled"
        guard (UserDefaults.standard.object(forKey: key) as? Bool) != false,
              let signal = AgentSignal.decode(data, client: client, now: now), try capture(signal) else { return }
        DistributedNotificationCenter.default().postNotificationName(notification, object: nil, userInfo: nil, deliverImmediately: true)
    }
}

@MainActor @Observable
final class ConsentMonitor {
    private(set) var sessions: [AgentSignal] = []
    private(set) var spans: [ConsentSpan] = []
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    @ObservationIgnored private var callbackLedger = ConsentLedger()
    @ObservationIgnored private var codexRows: [AgentSignal] = []
    @ObservationIgnored private var codexSpans: [ConsentSpan] = []

    @ObservationIgnored private var permissionRoot: String?
    @ObservationIgnored private var permissionRows: [AgentSignal] = []
    func setPermissionRoot(_ root: String?) {
        guard permissionRoot != root else { return }
        permissionRoot = root
        permissionRows = []
        apply(callbackLedger)
        load()
    }

    @ObservationIgnored private var harnessRows: [AgentSignal] = []
    @ObservationIgnored private var harnessSpans: [ConsentSpan] = []

    func replaceHarness(files: [String: FileParse], at now: Date) {
        let reports = files.values.compactMap { $0.harness?.activity }
        let rows = reports.flatMap { $0.approvalRequests.values }
            .filter { $0.observed <= now && now < $0.validThrough }
            .sorted { ($0.observed, $0.id) < ($1.observed, $1.id) }
        let spans = reports.flatMap(\.approvalSpans)
            .filter { $0.end <= now && now.timeIntervalSince($0.end) <= ConsentLedger.retention }
            .sorted { ($0.end, $0.id) < ($1.end, $1.id) }
        guard harnessRows != rows || harnessSpans != spans else { return }
        harnessRows = rows
        harnessSpans = spans
        apply(callbackLedger, at: now)
    }

    func replaceCodex(sessions: [AgentSignal], spans: [ConsentSpan]) {
        guard codexRows != sessions || codexSpans != spans else { return }
        codexRows = sessions
        codexSpans = spans
        apply(callbackLedger)
    }

    func start() {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(forName: ConsentLedger.notification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.load() }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.load() }
        }
        load()
    }

    private func load() {
        generation += 1
        let expected = generation, root = permissionRoot
        Task {
            let (ledger, permissions) = await Task.detached(priority: .utility) {
                let entries = root.flatMap { try? CodexPermissionHook(root: $0).read() } ?? []
                return ((try? ConsentLedger.read()) ?? ConsentLedger(), entries.map(\.signal))
            }.value
            guard expected == generation else { return }
            permissionRows = permissions
            apply(ledger)
        }
    }

    func apply(_ ledger: ConsentLedger, at now: Date = .now) {
        callbackLedger = ledger
        var combined = ledger
        for row in codexRows + permissionRows + harnessRows where row.observed <= now && now < row.validThrough {
            if let previous = combined.sessions[row.id], previous.phase == .waiting,
               previous.observed <= now, now < previous.validThrough {
                // One session can have both a question and an independent permission
                // prompt. Keep the oldest wait duration and the newest prompt watermark.
                combined.sessions[row.id] = AgentSignal(client: row.client, session: row.session,
                    project: row.project.isEmpty ? previous.project : row.project, phase: .waiting,
                    agents: max(previous.agents, row.agents), observed: max(previous.observed, row.observed),
                    since: min(previous.since, row.since), expires: min(previous.validThrough, row.validThrough))
            } else {
                combined.sessions[row.id] = row
            }
        }
        let next = combined.live(at: now)
        if sessions != next { sessions = next }
        let recent = (ledger.spans + codexSpans + harnessSpans).filter { now.timeIntervalSince($0.end) <= ConsentLedger.retention }.sorted { $0.end < $1.end }
        if spans != recent { spans = recent }
        expiry?.cancel()
        if observer != nil, let earliest = next.map(\.validThrough).min() {
            let delay = max(0, earliest.timeIntervalSince(now))
            expiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay + 0.05)) } catch { return }
                self?.load()
            }
        }
    }

    deinit {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        expiry?.cancel()
    }
}

extension ConsentLedger {
    static func demo(now: Date = .now) -> Self {
        var ledger = Self()
        func signal(_ phase: AgentSignal.Phase, _ seconds: Double, _ session: String, _ project: String, _ client: Client) -> AgentSignal {
            let date = now.addingTimeInterval(seconds)
            return AgentSignal(client: client, session: session, project: project, phase: phase, agents: client == .antigravity ? 2 : 0,
                               observed: date, since: date)
        }
        _ = ledger.apply(signal(.waiting, -450, "demo-gallery", "Gallery", .antigravity))
        _ = ledger.apply(signal(.working, -395, "demo-gallery", "Gallery", .antigravity))
        _ = ledger.apply(signal(.waiting, -80, "demo-orbit", "Orbit Studio", .claudeCode))
        _ = ledger.apply(signal(.waiting, -110, "3ae6dd19-d520-47dd-a607-c4acdde42a76", "Atlas Studio", .codex))
        return ledger
    }
}
