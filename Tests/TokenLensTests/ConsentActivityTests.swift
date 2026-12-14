import Foundation
import Testing
@testable import TokenLens

@Suite struct ConsentActivityTests {
    let start = Date(timeIntervalSince1970: 1_798_000_000)

    func signal(_ client: Client = .antigravity, _ id: String = "first", _ phase: AgentSignal.Phase = .waiting,
                _ offset: Double = 0) -> AgentSignal {
        let now = start.addingTimeInterval(offset)
        return AgentSignal(client: client, session: id, project: "Project", phase: phase, agents: 0, observed: now, since: now)
    }

    @MainActor @Test func acknowledgingOneMissingReceiptDoesNotHideAnotherThreadOrItsNextPrompt() throws {
        let suite = "local.tokenlens.tests.wait-receipt." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: prefs)
        let store = UsageStore(settings: settings, demo: true)
        let now = Date.now
        func prompt(_ id: String, _ offset: Double) -> AgentSignal {
            AgentSignal(client: .codex, session: id, project: "fixture", phase: .waiting,
                        agents: 0, observed: now.addingTimeInterval(offset), since: now.addingTimeInterval(-9))
        }
        let first = prompt("one", -5), second = prompt("two", -2), later = prompt("one", -1)
        store.consent.replaceCodex(sessions: [first, second], spans: [])
        store.acknowledgeCodexWait(first)
        #expect(store.waitingAgents.map(\.session) == ["two"])
        let restored = UsageStore(settings: AppSettings(defaults: prefs), demo: true)
        restored.consent.replaceCodex(sessions: [first, second], spans: [])
        #expect(restored.waitingAgents.map(\.session) == ["two"])
        restored.consent.replaceCodex(sessions: [later, second], spans: [])
        restored.acknowledgeCodexWait(first)
        #expect(Set(restored.waitingAgents.map(\.session)) == ["one", "two"])
        #expect(restored.consent.spans.isEmpty)
    }

    @Test func decodeOnlyExplicitStatusAndRetainProjectBasename() throws {
        let agy = Data(#"{"conversation_id":"a-1","workspace":{"current_dir":"/private/work/nested","project_dir":"/secret/Project"},"agent_state":"tool_use","tool_confirmation_pending":true,"subagents":[{"name":"private","status":"running"},{"status":"completed"}]}"#.utf8)
        let value = try #require(AgentSignal.decode(agy, client: .antigravity, now: start))
        #expect(value.phase == .waiting && value.agents == 1 && value.project == "Project")
        #expect(!String(decoding: try JSONEncoder().encode(value), as: UTF8.self).contains("private"))
        let incomplete = Data(#"{"conversation_id":"a-1","quota":{}}"#.utf8)
        #expect(AgentSignal.decode(incomplete, client: .antigravity, now: start) == nil)
        let notification = Data(#"{"session_id":"b","cwd":"/private/P","hook_event_name":"Notification","notification_type":"permission_prompt","message":"very private"}"#.utf8)
        #expect(AgentSignal.decode(notification, client: .claudeCode, now: start)?.phase == .waiting)
        let idle = Data(#"{"session_id":"b","hook_event_name":"Notification","notification_type":"idle_prompt"}"#.utf8)
        #expect(AgentSignal.decode(idle, client: .claudeCode, now: start) == nil)
    }

    @Test func isolatedSessionsAndExactBounds() {
        var ledger = ConsentLedger()
        #expect(ledger.apply(signal()) == true)
        #expect(ledger.apply(signal(.claudeCode)) == true)
        #expect(ledger.apply(signal(.antigravity, "second", .working, 3)) == true)
        #expect(ledger.apply(signal(.antigravity, "first", .waiting, 3)) == false)
        #expect(ledger.apply(signal(.antigravity, "first", .tool, 8)) == true)
        #expect(ledger.apply(signal(.antigravity, "first", .waiting, 7)) == false)
        #expect(ledger.live(at: start.addingTimeInterval(10)).filter { $0.phase == .waiting }.map(\.client) == [.claudeCode])
        #expect(ledger.spans.first?.signal.since == start && ledger.spans.first?.end == start.addingTimeInterval(8))
        #expect(ledger.spans.first?.measured == true)
        #expect(ledger.apply(signal(.claudeCode, "first", .idle, 16)) == true)
        #expect(ledger.spans.last?.measured == false)
        #expect(ledger.spans.count == 2)
    }

    @Test func unknownEndsExpireWithoutInventingDuration() {
        var ledger = ConsentLedger()
        #expect(ledger.apply(signal()) == true)
        let gap = ConsentLedger.freshness + 5
        #expect(ledger.live(at: start.addingTimeInterval(gap)).isEmpty)
        #expect(ledger.apply(signal(.antigravity, "first", .working, gap)) == true)
        #expect(ledger.spans.isEmpty)
        #expect(ledger.apply(signal(.antigravity, "other", .idle, gap)) == true)
        #expect(ledger.apply(signal(.antigravity, "other", .waiting, gap - 1)) == false)
    }

    @Test func hookLifecyclePreservesOtherCallbacksAndStatusLine() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "settings.json")
        let text = #"{"statusLine":{"command":"my-line","type":"command"},"hooks":{"Stop":[{"hooks":[{"type":"command","command":"mine"}]}]}}"#
        try Data(text.utf8).write(to: url)
        let original = try ClaudeUserSettings.read(url)
        let installer = ConsentHookInstaller(file: url, executable: "/Applications/O'Neil.app/Tool", marker: directory.appending(path: "marker").path)
        try installer.setEnabled(true)
        #expect(try installer.installed())
        let installed = try Data(contentsOf: url)
        try installer.setEnabled(true)
        #expect(try installed == Data(contentsOf: url))
        try installer.setEnabled(false)
        #expect(NSDictionary(dictionary: try ClaudeUserSettings.read(url)).isEqual(to: original))
        #expect(try !installer.installed())
    }

    private static var claudeCLI: URL? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        return path.split(separator: ":").map { URL(fileURLWithPath: String($0)).appending(path: "claude") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Exercise the installed Claude binary's strict hooks schema without loading the user's settings or starting a model.
    @Test(.enabled(if: claudeCLI != nil)) func realClaudeValidatorAcceptsInstalledHooks() throws {
        let cli = try #require(Self.claudeCLI)
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: root) }
        let config = root.appending(path: "isolated-config")
        let plugin = root.appending(path: "plugin")
        let manifest = plugin.appending(path: ".claude-plugin")
        let hookFolder = plugin.appending(path: "hooks")
        for dir in [config, manifest, hookFolder] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        try Data(#"{"name":"synthetic-compat-check","version":"1.0.0","description":"Local validation fixture","author":{"name":"Test"}}"#.utf8)
            .write(to: manifest.appending(path: "plugin.json"))
        let file = config.appending(path: "settings.json")
        try ConsentHookInstaller(file: file, executable: "/usr/bin/true", marker: config.appending(path: "marker").path).setEnabled(true)
        var hooks = try #require(ClaudeUserSettings.read(file)["hooks"] as? [String: Any])
        #expect(Set(hooks.keys) == ["Notification", "PermissionRequest", "PreToolUse", "Elicitation", "PostToolUse",
                                    "PostToolUseFailure", "PostToolBatch", "ElicitationResult", "Stop", "UserPromptSubmit", "SessionEnd"])
        func validate(_ hooks: [String: Any]) throws -> Int32 {
            try JSONSerialization.data(withJSONObject: ["hooks": hooks]).write(to: hookFolder.appending(path: "hooks.json"))
            let process = Process()
            process.executableURL = cli
            process.arguments = ["plugin", "validate", "--strict", plugin.path]
            process.environment = ["HOME": root.path, "CLAUDE_CONFIG_DIR": config.path, "PATH": "/usr/bin:/bin",
                                   "DISABLE_AUTOUPDATER": "1", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1"]
            process.currentDirectoryURL = root
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }
        #expect(try validate(hooks) == 0)
        hooks["SyntheticUnsupportedEvent"] = []
        #expect(try validate(hooks) != 0)
    }

    @Test func lateSessionCallbackCleansUpAfterLostTerminal() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try ConsentLedger.capture(signal(.claudeCode), directory: directory)
        try ConsentLedger.capture(signal(.claudeCode, "unrelated", .idle, ConsentLedger.freshness + 1), directory: directory)
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "claude-pending").path))
        #expect(try ConsentLedger.read(directory: directory).spans.isEmpty)
    }

    @Test func concurrentPersistenceKeepsSessionsAndClearsClaudeFastPath() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for id in 0..<12 {
                let value = signal(.antigravity, String(id))
                group.addTask { try ConsentLedger.capture(value, directory: directory) }
            }
            try await group.waitForAll()
        }
        try ConsentLedger.capture(signal(.claudeCode), directory: directory)
        let marker = directory.appending(path: "claude-pending")
        #expect(FileManager.default.fileExists(atPath: marker.path))
        try ConsentLedger.capture(signal(.claudeCode, "first", .idle, 10), directory: directory)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        let ledger = try ConsentLedger.read(directory: directory)
        #expect(ledger.live(at: start.addingTimeInterval(11)).count == 12)
        #expect(ledger.spans.count == 1)
    }
}
