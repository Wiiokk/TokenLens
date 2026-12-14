import Foundation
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
