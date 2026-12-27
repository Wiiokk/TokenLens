import CoreFoundation
import Darwin
import Foundation

/// Account-level inventory from account/rateLimits/read. The backend can supply
/// only a count or a capped detail list. A missing card is not a redemption.
struct CodexResetCredits: Sendable, Codable, Equatable {
    let availableCount: Int
    let credits: [Credit]?

    struct Credit: Sendable, Codable, Equatable, Identifiable {
        let id: String
        let grantedAt: Date
        let expiresAt: Date?
        let status: String
        let resetType: String
        // Older journals omitted this distinction. Only the backend's explicit null means no expiry.
        var neverExpires: Bool? = nil
    }

    static func parse(_ fields: [String: Any]?) -> Self? {
        guard let fields, let count = integer(fields["availableCount"]), count >= 0 else { return nil }
        let details = (fields["credits"] as? [[String: Any]]).flatMap { rows -> [Credit]? in
            var credits: [Credit] = []
            for row in rows {
                guard let id = row["id"] as? String, !id.isEmpty,
                      let granted = date(row["grantedAt"]), let status = row["status"] as? String,
                      let type = row["resetType"] as? String else { return nil }
                let expires = date(row["expiresAt"])
                if row["expiresAt"] != nil && !(row["expiresAt"] is NSNull) && expires == nil { return nil }
                credits.append(Credit(id: LedgerIndex.key(id), grantedAt: granted, expiresAt: expires,
                                      status: status, resetType: type, neverExpires: row["expiresAt"] is NSNull ? true : nil))
            }
            return credits
        }
        return Self(availableCount: count, credits: details)
    }

    private static func integer(_ raw: Any?) -> Int? {
        guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              n.compare(NSNumber(value: n.int64Value)) == .orderedSame else { return nil }
        return Int(exactly: n.int64Value)
    }

    private static func date(_ raw: Any?) -> Date? {
        guard let seconds = integer(raw), (1..<253402300800).contains(seconds) else { return nil }
        return Date(timeIntervalSince1970: Double(seconds))
    }
}

/// An explicit refresh reads a single account through the user's installed Codex client.
/// Keep the buckets together: the legacy projection may duplicate a bucket in the map.
struct CodexAccountLimits: Sendable, Codable, Equatable {
    let root: String
    let observedAt: Date
    let accountKey: String?
    let buckets: [ReportedQuota]
    var resetCredits: CodexResetCredits? = nil
    var ordinaryUsageAllowed: Bool? = nil

    static func decode(_ result: [String: Any], root: String, at date: Date) throws -> Self {
        let account = (result["accountId"] as? String).flatMap {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : LedgerIndex.key($0)
        }
        let legacy = result["rateLimits"] as? [String: Any]
        var rows = result["rateLimitsByLimitId"] as? [String: Any] ?? [:]
        if let legacy {
            let key = legacy["limitId"] as? String ?? "codex"
            // The legacy field can mirror the shared pool under the old Codex ID.
            // An explicit pair in the authoritative map still represents two streams.
            let sharedProjection = key == "codex" && rows["shared"] is [String: Any]
            if rows.isEmpty || (!sharedProjection && legacy["limitId"] is String && rows[key] == nil) { rows[key] = legacy }
        }
        guard !rows.isEmpty || result["rateLimitsByLimitId"] is [String: Any] else { throw LimitReadError.invalid }
        let primary = legacy?["limitId"] as? String ?? "codex"
        let sorted = rows.keys.sorted { ($0 == primary ? 0 : 1, $0) < ($1 == primary ? 0 : 1, $1) }
        let buckets = sorted.compactMap { key -> ReportedQuota? in
            guard let raw = rows[key] as? [String: Any], !key.isEmpty else { return nil }
            // Translate only the transport spelling. Window validation also serves the JSONL reader.
            var fields: [String: Any] = [:]
            fields["limit_id"] = key
            fields["plan_type"] = raw["planType"]
            fields["credits"] = raw["credits"]
            fields["account_id"] = result["accountId"]
            for id in ["primary", "secondary"] where raw[id] != nil {
                if let w = raw[id] as? [String: Any] {
                    var mapped: [String: Any] = [:]
                    mapped["used_percent"] = w["usedPercent"]
                    mapped["window_minutes"] = w["windowDurationMins"]
                    mapped["resets_at"] = w["resetsAt"]
                    fields[id] = mapped
                } else { fields[id] = NSNull() }
            }
            guard let snapshot = CodexQuota.parseReported(fields, at: date) else { return nil }
            let name = (raw["limitName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = (name?.isEmpty == false ? name : nil) ?? Self.displayName(key)
            return ReportedQuota(id: key, label: label, snapshot: snapshot, direct: true)
        }
        guard rows.isEmpty || !buckets.isEmpty else { throw LimitReadError.invalid }
        return Self(root: root, observedAt: date, accountKey: account, buckets: buckets,
                    resetCredits: CodexResetCredits.parse(result["rateLimitResetCredits"] as? [String: Any]),
                    ordinaryUsageAllowed: CodexCreditBalance.jsonFlag(result["ordinaryUsageAllowed"]))
    }

    static func displayName(_ key: String) -> String {
        switch key {
        case "codex": "Codex"
        case "chatgpt": tr("ChatGPT 聊天")
        case "shared": tr("共享")
        default: key
        }
    }

    static func read(root: String, isolated: Bool = false) throws -> Self {
        try readSession(root: root, isolated: isolated, withEmail: false).limits
    }

    /// A display address belongs only to this verified in-memory reply. Keeping
    /// it outside the Codable account model excludes it from both journals.
    static func readSession(root: String, isolated: Bool = false, withEmail: Bool) throws -> (limits: Self, email: String?) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw LimitReadError.directory
        }
        guard let binary = executable() else { throw LimitReadError.missing }
        let args = ["app-server", "--stdio"]
        var address: String?
        let capture: ((String) -> Void)? = withEmail && !isolated ? { address = $0 } : nil
        let result = try request(binary: binary, arguments: args, root: root, isolated: isolated, onEmail: capture)
        return (try decode(result, root: root, at: .now), address)
    }

    private static func executable() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let bundled = ["/Applications", home + "/Applications"].flatMap { base in
            [base + "/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
             base + "/Codex.app/Contents/Resources/codex"]
        }
        let bins = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let cli = (bins + ["/opt/homebrew/bin", "/usr/local/bin", home + "/.local/bin"]).filter { $0.hasPrefix("/") }.map { $0 + "/codex" }
        return (bundled + cli).first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
    }

    /// Run off the main actor. Bound the lifetime and size of the JSONL exchange, even for an
    /// incompatible CLI. No user prompts, workspace context or session commands are sent.
    static func request(binary: URL, arguments: [String], root: String, timeout: TimeInterval = 15,
                        isolated: Bool = false, onEmail: ((String) -> Void)? = nil) throws -> [String: Any] {
        let input = Pipe(), output = Pipe(), child = Process()
        child.executableURL = binary
        child.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        if isolated {
            // The selected home must supply its own login. Don't forward ambient
            // API keys, session overrides, or the current workspace to the client.
            let allowed = ["HOME", "USER", "LOGNAME", "PATH", "TMPDIR", "LANG", "LC_ALL",
                           "HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "NO_PROXY"]
            environment = environment.filter { allowed.contains($0.key.uppercased()) }
        }
        environment["CODEX_HOME"] = root
        child.environment = environment
        child.currentDirectoryURL = URL(fileURLWithPath: "/")
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        child.terminationHandler = { _ in exited.signal() }
        try child.run()
        let writer = input.fileHandleForWriting, reader = output.fileHandleForReading
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        defer {
            try? writer.close()
            try? reader.close()
            // This one-shot helper owns no threads or turns. An unresponsive CLI must not
            // remain alive after the user has received a timeout or an answer.
            if exited.wait(timeout: .now() + .milliseconds(200)) == .timedOut && child.isRunning {
                child.terminate()
                if exited.wait(timeout: .now() + .milliseconds(300)) == .timedOut && child.isRunning {
                    kill(child.processIdentifier, SIGKILL)
                }
            }
            child.waitUntilExit()
        }
        var deadline = ProcessInfo.processInfo.systemUptime + timeout
        var buffer = Data()
        func send(_ object: [String: Any]) throws {
            var line = try JSONSerialization.data(withJSONObject: object)
            line.append(10)
            try writer.write(contentsOf: line)
        }
        func response(_ id: Int) throws -> [String: Any] {
            while ProcessInfo.processInfo.systemUptime < deadline {
                if let newline = buffer.firstIndex(of: 10) {
                    let line = buffer.prefix(upTo: newline)
                    let object = try JSONSerialization.jsonObject(with: line) as? [String: Any]
                    buffer.removeSubrange(...newline)
                    guard object?["id"] as? Int == id, object?["method"] == nil else { continue }
                    if object?["error"] != nil { throw LimitReadError.server }
                    guard let result = object?["result"] as? [String: Any] else { throw LimitReadError.invalid }
                    return result
                }
                var fd = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
                let remaining = max(1, Int32((deadline - ProcessInfo.processInfo.systemUptime) * 1000))
                let ready = poll(&fd, 1, remaining)
                if ready < 0 && errno == EINTR { continue }
                guard ready > 0 else { throw LimitReadError.timeout }
                var bytes = [UInt8](repeating: 0, count: 8192)
                let count = Darwin.read(fd.fd, &bytes, bytes.count)
                if count < 0 && errno == EINTR { continue }
                guard count > 0, buffer.count + count <= 1_048_576 else { throw LimitReadError.invalid }
                buffer.append(contentsOf: bytes.prefix(count))
            }
            throw LimitReadError.timeout
        }
        try send(["method": "initialize", "id": 0, "params": ["clientInfo": ["name": "token_lens", "title": "Token Lens", "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"]]])
        _ = try response(0)
        try send(["method": "initialized", "params": [:] as [String: Any]])
        try send(["method": "account/rateLimits/read", "id": 1])
        let limits = try response(1)
        if let onEmail, !isolated, let accountID = limits["accountId"] as? String, !accountID.isEmpty {
            // A client without account/read must not block or invalidate quota.
            deadline = min(deadline, ProcessInfo.processInfo.systemUptime + 0.35)
            do {
                try send(["method": "account/read", "id": 2, "params": ["refreshToken": false]])
                if let account = try response(2)["account"] as? [String: Any],
                   account["accountId"] == nil || account["accountId"] as? String == accountID,
                   let email = account["email"] as? String,
                   email.utf8.count <= 320, email.split(separator: "@", omittingEmptySubsequences: false).count == 2,
                   !email.hasPrefix("@"), !email.hasSuffix("@"),
                   email.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil {
                    onEmail(email)
                }
            } catch { /* Address display is optional. */ }
        }
        return limits
    }
}

enum LimitReadError: LocalizedError {
    case directory, missing, invalid, server, timeout

    var errorDescription: String? {
        switch self {
        case .directory: tr("所选 Codex 目录不存在")
        case .missing: tr("未找到 Codex 客户端")
        case .invalid: tr("客户端返回的额度格式无法识别")
        case .server: tr("未能读取账户额度，请检查 Codex 登录状态和网络")
        case .timeout: tr("读取账户额度超时，可稍后重试")
        }
    }
}
