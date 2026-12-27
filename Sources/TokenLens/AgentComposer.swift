import Darwin
import Foundation
import SwiftUI

enum AgentEffort: String, CaseIterable, Sendable {
    case low, medium, high, xhigh, max, ultra

    static func options(_ client: Client) -> [Self] {
        switch client {
        case .codex: allCases
        case .claudeCode: allCases.filter { $0 != .ultra }
        default: []
        }
    }
}

/// A single explicit send. No shell, scripts, prompt arguments, config files,
/// "most recent session" defaults, automatic retries or background deliveries.
struct AgentInvocation: Sendable {
    enum Failure: Error, Equatable {
        case unavailable, folder, model, effort, session, input, failed, timeout, excessive

        var message: String {
            switch self {
            case .unavailable: tr("无法安全直发，请复制消息到原客户端。")
            case .folder: tr("请选择可访问的项目文件夹。")
            case .model: tr("请填写模型 ID，或留空使用默认模型。")
            case .effort: tr("当前工具不支持此推理强度。")
            case .session: tr("继续对话需要完整的会话 UUID。")
            case .input: tr("消息不能为空，且不能超过 64 KB。")
            case .failed: tr("未收到完整回复，请检查 CLI 登录、版本和项目权限。")
            case .timeout: tr("等待回复超时，请先查看原会话。")
            case .excessive: tr("回复过长，已停止接收。请在原会话查看。")
            }
        }
    }

    let client: Client
    let executable: URL
    let directory: URL
    let arguments: [String]
    let environment: [String: String]
    let input: Data
    let session: String?

    /// Foundation's UUID parser can stop at a NUL, ignoring the trailing bytes.
    static func identifier(_ value: String) -> UUID? {
        guard value.utf8.count == 36, let id = UUID(uuidString: value),
              id.uuidString.lowercased() == value.lowercased() else { return nil }
        return id
    }

    static func executable(for client: Client) -> URL? {
        let fm = FileManager.default, home = fm.homeDirectoryForCurrentUser.path
        let name: String
        var candidates = [String]()
        switch client {
        case .codex:
            name = "codex"
            for prefix in ["/Applications", home + "/Applications"] {
                candidates += [prefix + "/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
                               prefix + "/Codex.app/Contents/Resources/codex"]
            }
        case .claudeCode: name = "claude"
        default: return nil
        }
        // Never search the selected workspace or an inherited shell PATH.
        candidates += [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"].map { $0 + "/" + name }
        for candidate in candidates {
            let url = URL(fileURLWithPath: candidate)
            if fm.isExecutableFile(atPath: candidate),
               (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                return url
            }
        }
        return nil
    }

    /// The usage ledger can combine independent homes. A session in another
    /// home must never be silently forwarded to the selected CLI login.
    static func profile(for client: Client, configured: String, sourceFile: String?) -> String? {
        guard !configured.utf8.contains(0), configured.hasPrefix("/") || configured.hasPrefix("~/") else { return nil }
        let path = SourceLocator.resolved(configured)
        guard path != "/" else { return nil }
        if let sourceFile, !sourceFile.isEmpty, !SourceLocator.resolved(sourceFile).hasPrefix(path + "/") { return nil }
        switch client {
        case .codex: return path
        case .claudeCode:
            let projects = URL(fileURLWithPath: path)
            guard projects.lastPathComponent == "projects", projects.deletingLastPathComponent().path != "/" else { return nil }
            return projects.deletingLastPathComponent().path
        default: return nil
        }
    }

    static func prepare(client: Client, binary: URL, profile: String, directory: String,
                        session: String?, model: String, effort: AgentEffort? = nil, message: String) throws -> Self {
        guard !directory.utf8.contains(0) else { throw Failure.folder }
        let root = URL(fileURLWithPath: (directory as NSString).expandingTildeInPath).resolvingSymlinksInPath()
        let fm = FileManager.default
        guard directory.hasPrefix("/") || directory.hasPrefix("~/"),
              root.path != "/", (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
              fm.isReadableFile(atPath: root.path), fm.isExecutableFile(atPath: root.path) else { throw Failure.folder }
        guard profile.hasPrefix("/"), profile != "/", !profile.utf8.contains(0),
              (try? URL(fileURLWithPath: profile).resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        else { throw Failure.unavailable }
        if let session, identifier(session) == nil { throw Failure.session }
        if let effort, !AgentEffort.options(client).contains(effort) { throw Failure.effort }
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !model.isEmpty, model.wholeMatch(of: #/[a-zA-Z0-9][a-zA-Z0-9._:/+\-]{0,159}/#) == nil {
            throw Failure.model
        }
        guard message.utf8.count <= 65_536, !message.utf8.contains(0),
              !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.input }
        let allowed = ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "NO_PROXY"]
        var environment = ProcessInfo.processInfo.environment.filter { allowed.contains($0.key) }
        environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        var args: [String]
        switch client {
        case .codex:
            environment["CODEX_HOME"] = profile
            // Sandbox and working directory are parent exec options, including
            // for resume. The final dash reads the text exclusively from stdin.
            args = ["--ask-for-approval", "on-request", "exec", "--sandbox", "read-only",
                    "--approvals-reviewer", "user", "--ignore-user-config", "--web-search", "disabled",
                    "--color", "never", "--json", "--cd", root.path]
            if session != nil { args.append("resume") }
        case .claudeCode:
            environment["CLAUDE_CONFIG_DIR"] = profile
            // Plan mode alone is insufficient. Restrict the actual tools and
            // exclude project hooks, MCP servers, skills and browser controls.
            args = ["--print", "--output-format", "stream-json", "--verbose", "--permission-mode", "plan",
                    "--setting-sources", "", "--settings", #"{"disableAllHooks":true}"#,
                    "--strict-mcp-config", "--disable-slash-commands", "--no-chrome", "--tools", "Read,Glob,Grep"]
        default: throw Failure.unavailable
        }
        // For Codex, resume has its own model and effort overrides. Place
        // these after the subcommand and before the positional thread UUID.
        if !model.isEmpty { args += ["--model", model] }
        if let effort { args += ["--effort", effort.rawValue] }
        if client == .codex {
            if let session { args.append(session) }
            args.append("-")
        } else if let session {
            args += ["--resume", session]
        }
        return Self(client: client, executable: binary, directory: root, arguments: args, environment: environment,
                    input: Data(message.utf8), session: session)
    }

    /// Call on a worker task. Multiplex the two pipes to avoid blocking the app
    /// when a client exits early or writes a large welcome event before reading.
    func run(timeout: TimeInterval = 600, update: @Sendable (AgentReply) -> Void) throws -> AgentReply {
        try Task.checkCancellation()
        let process = Process(), output = Pipe(), inputPipe = Pipe()
        let writer = inputPipe.fileHandleForWriting, reader = output.fileHandleForReading
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = environment
        process.standardInput = inputPipe
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice  // May contain secrets and local paths.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0,
              fcntl(writer.fileDescriptor, F_SETFL, O_NONBLOCK) == 0 else { throw Failure.failed }
        do { try process.run() } catch { throw Failure.unavailable }
        defer {
            try? writer.close()
            try? reader.close()
            if process.isRunning {
                process.terminate()
                if exited.wait(timeout: .now() + .milliseconds(300)) == .timedOut, process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
            }
            process.waitUntilExit()
        }

        var fds = [pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0),
                   pollfd(fd: writer.fileDescriptor, events: Int16(POLLOUT), revents: 0)]
        var sent = 0, bytes = [UInt8](repeating: 0, count: 16_384)
        var pending = Data(), reply = AgentReply()
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while fds[0].fd >= 0 || process.isRunning {
            try Task.checkCancellation()
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw Failure.timeout }
            let ready = poll(&fds, 2, 100)
            if ready < 0, errno == EINTR { continue }
            guard ready >= 0 else { throw Failure.failed }
            if fds[1].revents != 0 {
                let written = input.withUnsafeBytes { ptr in
                    Darwin.write(fds[1].fd, ptr.baseAddress!.advanced(by: sent), input.count - sent)
                }
                if written > 0 { sent += written }
                else if errno != EAGAIN && errno != EINTR { throw Failure.failed }
                if sent == input.count {
                    try writer.close()
                    fds[1].fd = -1
                }
            }
            if fds[0].revents != 0 {
                let n = Darwin.read(fds[0].fd, &bytes, bytes.count)
                if n < 0, errno == EINTR { continue }
                guard n >= 0 else { throw Failure.failed }
                if n == 0 { fds[0].fd = -1; pending.append(10) }
                else { pending.append(contentsOf: bytes.prefix(n)) }
                guard pending.count <= 4_194_304 else { throw Failure.excessive }
                var changed = false
                while let newline = pending.firstIndex(of: 10) {
                    if try reply.accept(pending.prefix(upTo: newline), client: client, expectedID: session) { changed = true }
                    pending.removeSubrange(...newline)
                }
                if changed { update(reply) }
            }
        }
        try Task.checkCancellation()
        guard process.terminationStatus == 0, sent == input.count, reply.complete,
              !reply.text.isEmpty, reply.session != nil else { throw Failure.failed }
        return reply
    }
}

/// Only display completed assistant text. Never forward reasoning, tool payloads,
/// authentication errors, diagnostic lines or user input echoed by the CLI.
struct AgentReply: Sendable {
    private(set) var session: String?
    private(set) var text = ""
    private(set) var complete = false

    @discardableResult
    mutating func accept(_ line: Data, client: Client, expectedID: String?) throws -> Bool {
        guard !line.isEmpty, let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = obj["type"] as? String else { return false }
        let codex = client == .codex
        guard codex || client == .claudeCode else { return false }
        if let raw = (codex ? (type == "thread.started" ? obj["thread_id"] : nil) : obj["session_id"]) as? String {
            guard let id = AgentInvocation.identifier(raw),
                  (session ?? expectedID).map({ AgentInvocation.identifier($0) == id }) ?? true
            else { throw AgentInvocation.Failure.session }
            session = raw
        }
        let content: String
        switch (client, type) {
        case (.codex, "item.completed"):
            guard let item = obj["item"] as? [String: Any], item["type"] as? String == "agent_message",
                  let value = item["text"] as? String else { return false }
            content = value
        case (.codex, "turn.completed"):
            complete = true
            return false
        case (.codex, "turn.failed"): throw AgentInvocation.Failure.failed
        case (.claudeCode, "assistant"):
            guard obj["error"] == nil, obj["isApiErrorMessage"] as? Bool != true,
                  let message = obj["message"] as? [String: Any],
                  let blocks = message["content"] as? [[String: Any]] else { return false }
            content = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                .joined(separator: "\n")
        case (.claudeCode, "result"):
            guard obj["subtype"] as? String == "success", obj["is_error"] as? Bool != true else {
                throw AgentInvocation.Failure.failed
            }
            complete = true
            guard let final = obj["result"] as? String, !text.hasSuffix(final) else { return false }
            content = final
        default: return false
        }
        guard !content.isEmpty else { return false }
        guard text.utf8.count + content.utf8.count <= 1_048_576 else { throw AgentInvocation.Failure.excessive }
        if !text.isEmpty { text += "\n\n" }
        text += content
        return true
    }
}

/// A handoff is an in-memory draft containing only a completed response.
/// It never carries the original prompt, session, project, model or CLI profile.
struct AgentHandoff: Sendable {
    let target: Client
    let text: String

    init?(from source: Client, reply: AgentReply, currentDraft: String) {
        guard currentDraft.isEmpty, reply.complete, reply.session != nil, !reply.text.isEmpty else { return nil }
        switch source {
        case .codex: target = .claudeCode
        case .claudeCode: target = .codex
        default: return nil
        }
        text = reply.text
    }
}

/// Each form lives only as long as its workbench page. Do not persist or queue
/// drafts in preferences or in the usage/diagnostic log.
struct AgentComposer: View {
    private struct Recent: Identifiable, Sendable {
        let id: String
        let project: String
        let model: String
    }

    @Environment(UsageStore.self) private var store
    @ViewState private var client: Client
    @ViewState private var resume: Bool
    @ViewState private var session: String
    @ViewState private var model: String
    @ViewState private var effort: AgentEffort?
    @ViewState private var directory: String
    @ViewState private var draft = ""
    @ViewState private var binary: URL?
    @ViewState private var recent: [Recent] = []
    @ViewState private var sending: Task<Void, Never>?
    @ViewState private var runningID: UUID?
    @ViewState private var reply = ""
    @ViewState private var finished: AgentReply?
    @ViewState private var transferred = false
    @ViewState private var notice: String?
    @ViewState private var copied = false

    init(client: Client = .codex, session: String = "", model: String = "", directory: String = "") {
        _client = ViewState(initialValue: client)
        _session = ViewState(initialValue: session)
        _resume = ViewState(initialValue: !session.isEmpty)
        _model = ViewState(initialValue: model)
        _directory = ViewState(initialValue: directory)
    }

    /// Prevent simultaneous sends to a known thread from multiple workbench windows.
    @MainActor private static var occupied = Set<ConsentSession>()
    private var target: String? { resume ? session.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : nil }
    private var running: Bool { sending != nil }

    private var profile: String? {
        guard !store.isDemo else { return nil }
        let configured: String
        switch client {
        case .codex where store.settings.codexEnabled: configured = store.settings.codexPath
        case .claudeCode where store.settings.claudeEnabled: configured = store.settings.claudePath
        default: return nil
        }
        return AgentInvocation.profile(for: client, configured: configured,
                                       sourceFile: target.flatMap { store.filePath(for: $0) })
    }

    private var active: Bool {
        guard let target else { return false }
        return store.activeAgents.contains { $0.client == client && $0.session.lowercased() == target && $0.phase != .idle }
    }

    var body: some View {
        GeometryReader { size in
            ScrollView {
                VStack(spacing: 10) {
                    GlassCard(padding: 13, spacing: 11) {
                        destination.disabled(running)
                        Divider()
                        if transferred {
                            Label(tr("已转为草稿。请检查内容并选择目录，确认后再发送。"), systemImage: "doc.text.magnifyingglass")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        editor
                        HStack(spacing: 8) {
                            if running {
                                ProgressView().controlSize(.small)
                                Text(tr("进行中")).foregroundStyle(.secondary)
                                Spacer()
                                Button(tr("取消")) { sending?.cancel() }.buttonStyle(.glass)
                            } else {
                                Button {
                                    NSPasteboard.general.clearContents()
                                    copied = NSPasteboard.general.setString(draft, forType: .string)
                                } label: {
                                    Label(copied ? tr("已复制") : tr("复制消息"), systemImage: copied ? "checkmark" : "doc.on.doc")
                                }
                                .buttonStyle(.glass).disabled(draft.isEmpty)
                                Spacer(minLength: 4)
                                if profile != nil && binary != nil {
                                    Button(action: send) {
                                        Label(tr("发送"), systemImage: "paperplane.fill")
                                    }
                                    .buttonStyle(.glassProminent)
                                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || active ||
                                              directory.isEmpty || (resume && target?.isEmpty != false))
                                }
                            }
                        }
                        if let notice {
                            Text(notice).font(.callout).foregroundStyle(Palette.warning)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    if running || !reply.isEmpty {
                        GlassCard(padding: 13) {
                            CardHeader(title: tr("回复"), subtitle: client.short, symbol: "text.bubble") {
                                if !running, let finished,
                                   let handoff = AgentHandoff(from: client, reply: finished, currentDraft: draft) {
                                    Button {
                                        guard draft.isEmpty, !running else { return }
                                        choose(handoff.target)
                                        directory = ""
                                        draft = handoff.text
                                        transferred = true
                                    } label: {
                                        Label(tr("转为 \(handoff.target.short) 草稿"), systemImage: "arrowshape.turn.up.right")
                                    }.buttonStyle(.glass).controlSize(.small)
                                }
                            }
                            if !reply.isEmpty {
                                Text(verbatim: reply).textSelection(.enabled)
                                    .font(.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .frame(minWidth: 0, maxWidth: 760)
                .frame(width: size.size.width, alignment: .top)
            }
        }
        .task(id: client) {
            let selected = client
            let input = store.liveTaskInput().events
            let worker = Task.detached(priority: .utility) { () -> (URL?, [Recent]) in
                let url = AgentInvocation.executable(for: selected)
                var seen = Set<String>(), rows = [Recent]()
                for event in input.reversed() where event.client == selected {
                    if Task.isCancelled { break }
                    guard seen.insert(event.sessionId).inserted, AgentInvocation.identifier(event.sessionId) != nil else { continue }
                    rows.append(Recent(id: event.sessionId, project: event.project, model: event.model))
                    if rows.count >= 24 { break }
                }
                return (url, rows)
            }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, client == selected else { return }
            (binary, recent) = result
        }
        .onChange(of: draft) { copied = false; if draft.isEmpty { transferred = false } }
        .onDisappear { sending?.cancel() }
    }

    private var destination: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack { clientPicker; Spacer(); mode }
                VStack(alignment: .leading) { clientPicker; mode }
            }
            if resume {
                HStack {
                    TextField(tr("会话 UUID"), text: Binding(get: { session }, set: { value in
                        session = value
                        notice = nil
                        reply = ""
                    }))
                        .font(.system(.body, design: .monospaced))
                    Menu(tr("最近会话")) {
                        ForEach(recent) { row in
                            Button([row.project, row.model, String(row.id.prefix(10))].filter { !$0.isEmpty }.joined(separator: " · ")) {
                                session = row.id
                                reply = ""
                                model = ""
                            }
                        }
                    }
                    .fixedSize().disabled(recent.isEmpty)
                }
            }
            if let binary, let profile {
                HStack {
                    TextField(tr("模型 ID（可选）"), text: $model)
                    Menu(tr("模型")) {
                        Button(tr("默认")) { model = "" }
                        ForEach(Set(recent.map(\.model).filter { !$0.isEmpty }).sorted(), id: \.self) { name in
                            Button(name) { model = name }
                        }
                    }.fixedSize()
                }
                Picker(tr("推理强度"), selection: $effort) {
                    Text(tr("默认")).tag(AgentEffort?.none)
                    ForEach(AgentEffort.options(client), id: \.self) { choice in
                        Text(verbatim: choice.rawValue).tag(AgentEffort?.some(choice))
                    }
                }
                .fixedSize().help(tr("可用强度取决于模型。默认时不覆盖 CLI 设置。"))
                HStack(spacing: 8) {
                    Button {
                        let dialog = NSOpenPanel()
                        dialog.canChooseDirectories = true
                        dialog.canChooseFiles = false
                        dialog.allowsMultipleSelection = false
                        if dialog.runModal() == .OK, let folder = dialog.url {
                            directory = folder.path
                            notice = nil
                        }
                    } label: {
                        Label(tr("选择目录"), systemImage: "folder")
                    }.buttonStyle(.glass)
                    Text(directory.isEmpty ? tr("工作目录") : directory)
                        .lineLimit(1).truncationMode(.middle).help(directory).foregroundStyle(.secondary)
                }
                Label(active ? tr("会话仍在运行，请等它结束后再发送。") :
                        tr("只读工具 · 使用 CLI 当前账户和额度。仅在可信目录发送。"),
                      systemImage: active ? "clock" : "lock.shield")
                    .font(.caption).foregroundStyle(.secondary)
                    .help(binary.path + "\n" + profile)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Label(AgentInvocation.Failure.unavailable.message, systemImage: "doc.on.clipboard")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func choose(_ value: Client) {
        guard client != value else { return }
        client = value
        binary = nil
        recent = []
        model = ""
        effort = nil
        session = ""
        resume = false
        notice = nil
        reply = ""
        finished = nil
    }

    private var clientPicker: some View {
        Picker(tr("工具"), selection: Binding(get: { client }, set: choose)) {
            ForEach([Client.codex, .claudeCode, .antigravity, .harness, .chat], id: \.self) { item in
                Text(item == .chat ? "Claude Chat" : item.short).tag(item)
            }
        }.fixedSize()
    }

    private var mode: some View {
        Picker(tr("会话"), selection: Binding(get: { resume }, set: { value in
            resume = value
            notice = nil
            if !resume { session = ""; reply = "" }
        })) {
            Text(tr("新建会话")).tag(false)
            Text(tr("继续会话")).tag(true)
        }
        .labelsHidden().pickerStyle(.segmented).fixedSize()
    }

    private var editor: some View {
        TextEditor(text: $draft).font(.body).scrollContentBackground(.hidden)
            .padding(7).frame(height: 108).disabled(running)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
            .overlay(alignment: .topLeading) {
                if draft.isEmpty {
                    Text(tr("输入消息")).foregroundStyle(.secondary)
                        .padding(.horizontal, 12).padding(.vertical, 8).allowsHitTesting(false)
                }
            }
            .accessibilityLabel(tr("输入消息"))
    }

    /// This button action is the only launch site. No task, refresh, return key,
    /// deep link or view lifecycle method can implicitly send a message.
    private func send() {
        guard !running, !active, let binary, let profile else { return }
        let command: AgentInvocation
        do {
            command = try AgentInvocation.prepare(client: client, binary: binary, profile: profile,
                                                 directory: directory, session: target, model: model, effort: effort, message: draft)
        } catch {
            notice = (error as? AgentInvocation.Failure ?? .failed).message
            return
        }
        let destination = command.session.map { ConsentSession(client: command.client, session: $0) }
        if let destination, !Self.occupied.insert(destination).inserted {
            notice = tr("会话仍在运行，请等它结束后再发送。")
            return
        }
        let token = UUID()
        runningID = token
        notice = nil
        reply = ""
        finished = nil
        sending = Task { @MainActor in
            defer {
                if let destination { Self.occupied.remove(destination) }
                sending = nil
                runningID = nil
            }
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated) {
                try command.run { partial in
                    Task { @MainActor in
                        guard runningID == token else { return }
                        reply = partial.text
                    }
                }
            }
            do {
                let answer = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                reply = answer.text
                finished = answer
                if let id = answer.session {
                    session = id
                    resume = true
                }
                draft = ""
            } catch is CancellationError {
                notice = tr("已停止本地进程，服务端可能已收到消息。")
            } catch {
                notice = (error as? AgentInvocation.Failure ?? .failed).message
            }
        }
    }
}
