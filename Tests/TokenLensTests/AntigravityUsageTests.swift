import Foundation
import SQLite3
import Testing
@testable import TokenLens

struct AntigravityUsageTests {
    private let row = #"{"step_index":3,"type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-01T12:00:00Z","model":"gemini-demo","input_tokens":40,"cache_read_tokens":60,"output_tokens":20}"#
    private let stream = [
        #"{"event":"init","conversation_id":"demo","init":{"cwd":"/private/place/Studio","model":"gemini-demo"}}"#,
        #"{"event":"step_update","step_update":{"conversation_id":"demo","step_index":3,"state":"ACTIVE","step_type":"agent_response","text_delta":"SECRET","usage":{"input_tokens":99,"output_tokens":1}}}"#,
        #"{"event":"step_update","step_update":{"conversation_id":"demo","step_index":3,"state":"DONE","step_type":"agent_response","text_delta":"SECRET","duration_seconds":1.5,"usage":{"input_tokens":100,"output_tokens":20,"thinking_tokens":8,"cache_read_tokens":60,"total_tokens":120}}}"#,
        #"{"event":"result","result":{"conversation_id":"demo","response":"SECRET","usage":{"input_tokens":100,"output_tokens":20,"thinking_tokens":8,"cache_read_tokens":60,"total_tokens":120}}}"#
    ]

    private func config(_ root: URL) -> LoadConfig {
        LoadConfig(claudeEnabled: false, claudePath: "", codexEnabled: false, codexPath: "",
                   codexArchived: false, harnessEnabled: false, harnessPath: "", chatEnabled: false,
                   antigravityEnabled: true, antigravityPath: root.path)
    }

    private func write(_ contents: String, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: file)
    }

    private func capture(_ rows: [String], at root: URL) throws -> String {
        let source = root.appending(path: UUID().uuidString)
        let output = root.appending(path: UUID().uuidString)
        let contents = rows.joined(separator: "\n") + "\n"
        try write(contents, to: source)
        try write("", to: output)
        let input = try FileHandle(forReadingFrom: source), result = try FileHandle(forWritingTo: output)
        defer { try? input.close(); try? result.close() }
        try AntigravityCapture.run(root: root.path, input: input, output: result, clock: { Date(timeIntervalSince1970: 1_800_000_000) })
        #expect(try String(contentsOf: output, encoding: .utf8) == contents)
        return contents
    }

    @Test func nativeAndLiveShareOneStepAcrossSourcesAndIndex() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try capture(stream, at: root)
        let captureFile = root.appending(path: "antigravity-cli/tokenlens-usage/demo.jsonl")
        let saved = try String(contentsOf: captureFile, encoding: .utf8)
        #expect(!saved.contains("SECRET") && !saved.contains("/private/place") && !saved.contains("text_delta"))
        let fromCLI = UsageLoader.load(config: config(root), cache: [:])
        let live = try #require(fromCLI.events.first)
        #expect(fromCLI.events.count == 1 && live.input == 40 && live.output == 20 && live.cacheRead == 60)
        #expect(live.thinking == 8 && live.latencyMs == 1500 && live.total == 120)
        let logs = root.appending(path: "antigravity-ide/brain/demo/.system_generated/logs")
        try write(row + "\n", to: logs.appending(path: "transcript.jsonl"))
        try write(row + "\n", to: logs.appending(path: "transcript_full.jsonl"))
        try write(row + "\n", to: root.appending(path: "antigravity/brain/other/artifacts/transcript.jsonl"))
        let index = LedgerIndex(directory: root.appending(path: "index"))
        let merged = UsageLoader.load(config: config(root), cache: [:], index: index)
        let restored = UsageLoader.load(config: config(root), cache: [:], index: index, mode: .previous)
        for result in [merged, restored] {
            let e = try #require(result.events.first)
            #expect(result.events.count == 1 && e.recordID == live.recordID && e.total == 120)
            #expect(e.date == ISO8601DateFormatter().date(from: "2026-12-01T12:00:00Z"))
            #expect(e.project == "Studio" && e.thinking == 8 && e.vendor == .google)
            let status = try #require(result.sources.first { $0.client == .antigravity })
            #expect(status.files == 2 && status.locations.reduce(0) { $0 + $1.duplicates } == 1)
        }
    }

    @Test func missingUsageAndPartialRowsStayOutOfLedger() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "antigravity/brain/demo/.system_generated/logs/transcript_full.jsonl")
        let metadata = #"{"step_index":1,"type":"USER_INPUT","created_at":"2026-12-01T12:00:00Z","content":"SECRET"}"#
        let zero = row.replacingOccurrences(of: #""input_tokens":40"#, with: #""input_tokens":-3"#)
        try write([metadata, zero, ""].joined(separator: "\n") + String(row.dropLast()), to: file)
        let first = UsageLoader.load(config: config(root), cache: [:])
        let status = try #require(first.sources.first { $0.client == .antigravity })
        #expect(first.events.isEmpty && status.files == 1 && status.note?.contains("尚无") == true)
        let checkpoint = #"{"step_index":6,"type":"CHECKPOINT","status":"DONE","created_at":"2026-12-01T12:01:00.123Z","input_tokens":10,"output_tokens":5}"#
        let h = try FileHandle(forWritingTo: file)
        try h.seekToEnd()
        try h.write(contentsOf: Data(("}\n" + checkpoint + "\n").utf8))
        try h.close()
        let updated = UsageLoader.load(config: config(root), cache: first.cache)
        #expect(updated.events.count == 2 && updated.events.last?.vendor == .other)
        #expect(updated.events.last?.kind == .compaction && updated.events.last?.total == 15)
        var off = config(root)
        off.antigravityEnabled = false
        #expect(UsageLoader.load(config: off, cache: updated.cache).events.isEmpty)
    }

    @Test func oversizedLinesPassThroughAndCaptureResumesOnNextRow() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let large = String(repeating: "x", count: 130_000)
        let contents = stream[0] + "\n" + large + "\n" + large + "\n" + stream[2]
        let input = root.appending(path: "input"), output = root.appending(path: "output"), diagnostic = root.appending(path: "diagnostic")
        try write(contents, to: input)
        try write("", to: output)
        try write("", to: diagnostic)
        let reader = try FileHandle(forReadingFrom: input), writer = try FileHandle(forWritingTo: output)
        let errors = try FileHandle(forWritingTo: diagnostic)
        defer { try? reader.close(); try? writer.close(); try? errors.close() }
        try AntigravityCapture.run(root: root.path, input: reader, output: writer, diagnostics: errors, maximumLineBytes: 1_024)
        #expect(try String(contentsOf: output, encoding: .utf8) == contents)
        #expect(try String(contentsOf: diagnostic, encoding: .utf8).split(separator: "\n").count == 1)
        let result = UsageLoader.load(config: config(root), cache: [:])
        #expect(result.events.count == 1 && result.events.first?.total == 120)
    }

    @Test func countersMustReconcileAndStepNeedsAnIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let step = stream[2]
        let broken = [
            step.replacingOccurrences(of: #""total_tokens":120"#, with: #""total_tokens":20"#),
            step.replacingOccurrences(of: #""cache_read_tokens":60"#, with: #""cache_read_tokens":150"#),
            step.replacingOccurrences(of: #""thinking_tokens":8"#, with: #""thinking_tokens":22"#),
            step.replacingOccurrences(of: #""demo""#, with: #""../outside""#),
            step.replacingOccurrences(of: #""step_index":3"#, with: #""step_index":false"#)
        ]
        _ = try capture(broken, at: root)
        #expect(UsageLoader.load(config: config(root), cache: [:]).events.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "antigravity-cli/tokenlens-usage").path))
    }
}

extension AntigravityUsageTests {
    @Test func nativeToolRequestsStayUntimedAndBoundToInputStep() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "antigravity/brain/demo/.system_generated/logs/transcript.jsonl")
        let input = #"{"step_index":0,"type":"USER_INPUT","status":"DONE","created_at":"2026-12-01T11:59:00Z","content":"SECRET"}"#
        let calls = row.dropLast() + #", "tool_calls":[{"name":"run_command","args":{"command":"SECRET"}},{"name":"search_web","args":{"query":"SECRET"}}]}"#
        let checkpoint = #"{"step_index":5,"type":"CHECKPOINT","status":"DONE","created_at":"2026-12-01T12:01:00Z"}"#
        try write(input + "\n" + calls + "\n" + checkpoint + "\n", to: file)
        let result = UsageLoader.load(config: config(root), cache: [:])
        let event = try #require(result.events.first)
        #expect(result.events.count == 1 && event.turnID == "antigravity:demo:turn:0")
        #expect(event.detail?.tools == ["run_command", "search_web"])
        let activities = result.execution.activities.values
        #expect(activities.count == 2 && activities.allSatisfy { $0.status == "requested" && $0.startedAt == nil && $0.durationMs == nil && $0.turnID == event.turnID })
        #expect(result.execution.compactions.count == 1 && result.execution.compactions.values.first?.turnID == event.turnID)
        #expect(result.execution.threads["antigravity:demo"]?.client == .antigravity)
    }

    @Test func streamToolOutcomesChildrenAndCompletionsContainOnlyMetadata() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let input = #"{"event":"step_update","step_update":{"conversation_id":"demo","step_index":0,"state":"DONE","step_type":"user_input"}}"#
        let tool = #"{"event":"step_update","step_update":{"conversation_id":"demo","step_index":4,"state":"DONE","step_type":"tool","tool_name":"run_command","duration_seconds":0.75,"tool_info":{"parameters":{"CommandLine":"PRIVATE"},"output":"PRIVATE","error":{"message":"PRIVATE"}}}}"#
        let child = #"{"event":"step_update","step_update":{"conversation_id":"demo","step_index":5,"state":"DONE","step_type":"subagent","duration_seconds":1,"subagent_info":{"subagents":[{"conversation_id":"worker","log_uri":"PRIVATE"},{"conversation_id":"../bad"}]}}}"#
        let end = #"{"event":"result","result":{"conversation_id":"demo","status":"SUCCESS","response":"PRIVATE","duration_seconds":900,"usage":{"total_tokens":98765}}}"#
        _ = try capture([stream[0], input, stream[2], tool, child, end], at: root)
        let saved = try String(contentsOf: root.appending(path: "antigravity-cli/tokenlens-usage/demo.jsonl"), encoding: .utf8)
        for sensitive in ["PRIVATE", "../bad", "98765", "SECRET", "CommandLine", "log_uri"] { #expect(!saved.contains(sensitive)) }
        let result = UsageLoader.load(config: config(root), cache: [:])
        #expect(result.events.count == 1 && result.events.first?.total == 120)
        let command = try #require(result.execution.activities["antigravity:demo:4"])
        #expect(command.durationMs == 750 && command.kind == .command && command.status == "failed")
        #expect(command.startedAt == command.endedAt.addingTimeInterval(-0.75))
        #expect(result.execution.threads["antigravity:worker"]?.parentID == "antigravity:demo")
        let turn = try #require(result.execution.turns["antigravity:demo:turn:0"])
        #expect(turn.status == "completed" && turn.endedAt != nil && turn.durationMs != 900_000)
    }
}

extension AntigravityUsageTests {
    @Test func projectReadsOnlyUniqueLocalWorkspaceFromMatchingSummary() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let product = root.appending(path: "antigravity")
        let file = product.appending(path: "brain/demo/.system_generated/logs/transcript.jsonl")
        try write(row + "\n", to: file)
        #expect(AntigravityWorkspace.directories(for: [file.path]).isEmpty)
        var db: OpaquePointer?
        try #require(sqlite3_open(product.appending(path: "conversation_summaries.db").path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = #"CREATE TABLE conversation_summaries (conversation_id TEXT PRIMARY KEY, workspace_uris TEXT, title TEXT); INSERT INTO conversation_summaries VALUES ('demo','["file:///sample/Studio%20Project"]','PRIVATE'); INSERT INTO conversation_summaries VALUES ('other','["file:///unrelated"]','PRIVATE');"#
        try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        let first = UsageLoader.load(config: config(root), cache: [:])
        #expect(first.events.first?.projectDirectory == "/sample/Studio Project" && first.events.first?.project == "Studio Project")
        let multi = #"UPDATE conversation_summaries SET workspace_uris='["file:///one","file:///two"]' WHERE conversation_id='demo';"#
        try #require(sqlite3_exec(db, multi, nil, nil, nil) == SQLITE_OK)
        let next = UsageLoader.load(config: config(root), cache: first.cache)
        #expect(next.events.count == 1 && next.events.first?.projectDirectory == nil && next.signature != first.signature)
        let remote = #"UPDATE conversation_summaries SET workspace_uris='["file://other-host/one"]' WHERE conversation_id='demo';"#
        try #require(sqlite3_exec(db, remote, nil, nil, nil) == SQLITE_OK)
        #expect(AntigravityWorkspace.directories(for: [file.path]).isEmpty)
    }
}

extension AntigravityUsageTests {
    @Test func retryAndUnknownResultDoNotConsumeThePendingTurnOrReportAnError() throws {
        for (status, expected) in [("SUCCESS", "completed"), ("ERROR", "failed"), ("CANCELLED", "interrupted")] {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let input = #"{"event":"step_update","step_update":{"conversation_id":"demo","step_index":0,"state":"DONE","step_type":"user_input"}}"#
            func end(_ value: String) -> String {
                #"{"event":"result","result":{"conversation_id":"demo","status":"\#(value)"}}"#
            }
            _ = try capture([stream[0], input, stream[2], end("RETRYING"), end("UNKNOWN"), end(status)], at: root)
            let result = UsageLoader.load(config: config(root), cache: [:])
            #expect(result.execution.turns["antigravity:demo:turn:0"]?.status == expected)
        }
    }
}
