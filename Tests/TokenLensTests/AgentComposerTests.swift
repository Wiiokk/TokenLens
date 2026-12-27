import Foundation
import Testing
@testable import TokenLens

struct AgentComposerTests {
    private let id = "0199a213-81c0-7800-8aa1-bbab2a035a53"
    private let text = "示例\n--model bad; $(echo injected)\n/command"
    private let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()

    /// Command construction is pure with respect to the CLI. No installed
    /// client, credentials, original project or actual chat is used in tests.
    private func command(_ client: Client, session: String? = nil, model: String = "", effort: AgentEffort? = nil,
                         message: String? = nil, directory: String? = nil) throws -> AgentInvocation {
        try AgentInvocation.prepare(client: client, binary: URL(fileURLWithPath: "/bin/cat"),
                                    profile: folder.path, directory: directory ?? folder.path,
                                    session: session, model: model, effort: effort, message: message ?? text)
    }

    @Test func codexKeepsSandboxFlagsOnTheParentCommandAndUsesExactSession() throws {
        let fresh = try command(.codex)
        let existing = try command(.codex, session: id, model: "model-name-v2")
        #expect(fresh.arguments.last == "-")
        #expect(!fresh.arguments.contains("resume"))
        #expect(existing.arguments.suffix(5) == ["resume", "--model", "model-name-v2", id, "-"])
        #expect(existing.arguments.prefix(5) == ["--ask-for-approval", "on-request", "exec", "--sandbox", "read-only"])
        #expect(existing.arguments.contains("--ignore-user-config"))
        #expect(existing.arguments.contains("--json"))
        #expect(existing.arguments.contains("model-name-v2"))
        #expect(existing.environment["CODEX_HOME"] == folder.path)
        #expect(existing.environment["CLAUDE_CONFIG_DIR"] == nil)
    }

    @Test func effortIsOptionalAndPassedToTheCorrectSubcommand() throws {
        for client in [Client.codex, .claudeCode] {
            let original = try command(client, session: id)
            #expect(!original.arguments.contains("--effort"))
            let fresh = try command(client, effort: .medium)
            let options = try #require(fresh.arguments.firstIndex(of: "--effort"))
            #expect(fresh.arguments[options + 1] == "medium")
        }
        let codex = try command(.codex, session: id, effort: .ultra)
        #expect(codex.arguments.suffix(5) == ["resume", "--effort", "ultra", id, "-"])
        let claude = try command(.claudeCode, session: id, effort: .max)
        #expect(claude.arguments.suffix(4) == ["--effort", "max", "--resume", id])
        #expect(throws: AgentInvocation.Failure.effort) { try command(.claudeCode, effort: .ultra) }
        #expect(AgentEffort.options(.antigravity).isEmpty)
    }

    @Test func handoffOnlyAcceptsCompletedRepliesAndNeverReplacesAnUnsentDraft() throws {
        var reply = AgentReply()
        let initial = #"{"type":"thread.started","thread_id":"\#(id)"}"#
        let message = #"{"type":"item.completed","item":{"type":"agent_message","text":"review me"}}"#
        let done = #"{"type":"turn.completed"}"#
        for raw in [initial, message] { try reply.accept(Data(raw.utf8), client: .codex, expectedID: id) }
        #expect(AgentHandoff(from: .codex, reply: reply, currentDraft: "") == nil)
        try reply.accept(Data(done.utf8), client: .codex, expectedID: id)
        #expect(AgentHandoff(from: .codex, reply: reply, currentDraft: "unsent") == nil)
        #expect(AgentHandoff(from: .harness, reply: reply, currentDraft: "") == nil)
        let draft = try #require(AgentHandoff(from: .codex, reply: reply, currentDraft: ""))
        #expect(draft.target == .claudeCode && draft.text == "review me")
        let reverse = AgentHandoff(from: .claudeCode, reply: reply, currentDraft: "")
        #expect(reverse?.target == .codex)
    }

    @Test func claudeUsesPlanModeAndOnlyReadTools() throws {
        let fresh = try command(.claudeCode)
        let existing = try command(.claudeCode, session: id, model: "sonnet")
        #expect(!fresh.arguments.contains("--resume"))
        #expect(existing.arguments.suffix(2) == ["--resume", id])
        #expect(existing.arguments.contains("--print"))
        #expect(existing.arguments.contains("--strict-mcp-config"))
        #expect(existing.arguments.contains("--disable-slash-commands"))
        #expect(existing.arguments.contains(#"{"disableAllHooks":true}"#))
        let mode = try #require(existing.arguments.firstIndex(of: "--permission-mode"))
        let tools = try #require(existing.arguments.firstIndex(of: "--tools"))
        #expect(existing.arguments[mode + 1] == "plan")
        #expect(existing.arguments[tools + 1] == "Read,Glob,Grep")
        #expect(existing.environment["CLAUDE_CONFIG_DIR"] == folder.path)
        #expect(existing.environment["CODEX_HOME"] == nil)
    }

    @Test func noShellPromptOrUnrequestedPermissions() throws {
        for client in [Client.codex, .claudeCode] {
            let invocation = try command(client, session: id)
            #expect(invocation.input == Data(text.utf8))
            #expect(!invocation.arguments.joined().contains("injected"))
            #expect(!invocation.environment.values.contains(text))
            for key in ["ANTHROPIC_API_KEY", "OPENAI_API_KEY", "CODEX_API_KEY", "NODE_OPTIONS", "BASH_ENV"] {
                #expect(invocation.environment[key] == nil)
            }
            let forbidden = ["--last", "--continue", "--allow", "--trust", "--auto", "bypassPermissions",
                             "--dangerously", "--approve-for-me", "workspace-write", "--remote"]
            #expect(invocation.arguments.allSatisfy { arg in !forbidden.contains(where: arg.hasPrefix) })
        }
    }

    @Test func invalidTargetNeverFallsBackToNewOrMostRecent() throws {
        for client in [Client.codex, .claudeCode] {
            for invalid in ["", "recent", "--last", id + "\n-x", id + "\u{0}xyz"] {
                #expect(throws: AgentInvocation.Failure.session) { try command(client, session: invalid) }
            }
            for invalid in ["--resume", "model\n--option", "$(example)", "a b", String(repeating: "x", count: 161)] {
                #expect(throws: AgentInvocation.Failure.model) { try command(client, model: invalid) }
            }
            #expect(throws: AgentInvocation.Failure.folder) { try command(client, directory: "../folder") }
            #expect(throws: AgentInvocation.Failure.input) { try command(client, message: " \n ") }
            #expect(throws: AgentInvocation.Failure.input) { try command(client, message: String(repeating: "安", count: 22_000)) }
        }
        for client in [Client.antigravity, .harness, .chat] {
            #expect(AgentInvocation.executable(for: client) == nil)
            #expect(throws: AgentInvocation.Failure.unavailable) { try command(client) }
        }
    }

    @Test func profilesStayIsolatedEvenWithSimilarNames() {
        let base = folder.appendingPathComponent("profile").path
        #expect(AgentInvocation.profile(for: .codex, configured: base, sourceFile: base + "/sessions/one") == base)
        #expect(AgentInvocation.profile(for: .codex, configured: base, sourceFile: base + "-two/sessions/one") == nil)
        #expect(AgentInvocation.profile(for: .claudeCode, configured: base + "/projects",
                                        sourceFile: base + "/projects/folder/file.jsonl") == base)
        #expect(AgentInvocation.profile(for: .claudeCode, configured: base, sourceFile: nil) == nil)
        #expect(AgentInvocation.profile(for: .chat, configured: base, sourceFile: nil) == nil)
    }

    @Test func onlyAssistantTextIsDisplayedAndErrorsCannotBeSuccessfulReplies() throws {
        var result = AgentReply()
        let records = [
            #"{"type":"system","subtype":"init","session_id":"\#(id)"}"#,
            #"{"type":"user","message":{"content":"secret prompt"}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"thinking","text":"hidden"},{"type":"text","text":"ok"},{"type":"tool_use","text":"hidden"}]}}"#,
            #"{"type":"result","subtype":"success","result":"ok","is_error":false}"#
        ]
        for row in records { try result.accept(Data(row.utf8), client: .claudeCode, expectedID: nil) }
        #expect(result.session == id && result.text == "ok" && result.complete)
        var invalid = AgentReply()
        let failed = Data(#"{"type":"result","subtype":"error_during_execution","result":"private details","is_error":true}"#.utf8)
        #expect(throws: AgentInvocation.Failure.failed) {
            try invalid.accept(failed, client: .claudeCode, expectedID: nil)
        }
        #expect(invalid.text.isEmpty && !invalid.complete)
    }

    @Test func differentReplySessionIsRejected() {
        var result = AgentReply()
        let event = Data(#"{"type":"thread.started","thread_id":"\#(id)"}"#.utf8)
        #expect(throws: AgentInvocation.Failure.session) {
            try result.accept(event, client: .codex, expectedID: UUID().uuidString)
        }
        #expect(result.session == nil)
    }

    /// Stand-ins only. cat echoes a synthetic JSONL stream including a long line
    /// across pipe boundaries; sleep cannot send anything or read a credential.
    private func fake(_ path: String, args: [String] = [], stdin: String = "x") -> AgentInvocation {
        AgentInvocation(client: .codex, executable: URL(fileURLWithPath: path), directory: folder,
                        arguments: args, environment: [:], input: Data(stdin.utf8), session: id)
    }

    @Test func readsSplitEventsAndFinalLineWithoutNewline() throws {
        let events = [
            String(repeating: "x", count: 60_000),
            #"{"type":"thread.started","thread_id":"\#(id)"}"#,
            #"{"type":"item.completed","item":{"type":"reasoning","text":"hidden"}}"#,
            #"{"type":"item.completed","item":{"type":"command_execution","text":"hidden"}}"#,
            #"{"type":"item.completed","item":{"type":"agent_message","text":"第一段"}}"#,
            #"{"type":"item.completed","item":{"type":"agent_message","text":"第二段"}}"#,
            #"{"type":"turn.completed"}"#
        ]
        let answer = try fake("/bin/cat", stdin: events.joined(separator: "\n")).run(timeout: 5) { _ in }
        #expect(answer.text == "第一段\n\n第二段")
        #expect(answer.complete && answer.session == id)
        #expect(throws: AgentInvocation.Failure.failed) {
            try fake("/bin/cat", stdin: events.dropLast().joined(separator: "\n")).run(timeout: 5) { _ in }
        }
    }

    @Test func processExitTimeoutAndCancellation() async throws {
        #expect(throws: AgentInvocation.Failure.failed) { try fake("/usr/bin/false").run(timeout: 5) { _ in } }
        let sleeper = fake("/bin/sleep", args: ["8"])
        #expect(throws: AgentInvocation.Failure.timeout) { try sleeper.run(timeout: 0.1) { _ in } }
        let worker = Task.detached { try sleeper.run(timeout: 4) { _ in } }
        try await Task.sleep(for: .milliseconds(150))
        worker.cancel()
        await #expect(throws: CancellationError.self) { try await worker.value }
    }
}
