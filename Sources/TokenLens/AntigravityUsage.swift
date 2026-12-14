import Darwin
import Foundation

enum AntigravityFiles {
    static let names = [("桌面", "antigravity"), ("CLI", "antigravity-cli"), ("IDE", "antigravity-ide")]

    static func products(_ root: String) -> [(label: String, url: URL)] {
        let url = URL(fileURLWithPath: SourceLocator.resolved(root), isDirectory: true)
        if let product = names.first(where: { $0.1 == url.lastPathComponent }) { return [(product.0, url)] }
        if FileManager.default.fileExists(atPath: url.appending(path: "brain").path)
            || FileManager.default.fileExists(atPath: url.appending(path: "tokenlens-usage").path) {
            return [("自定义", url)]
        }
        return names.map { ($0.0, url.appending(path: $0.1)) }
    }

    /// Probe known leaves only. An artifact, cache or workspace file may also be named transcript.jsonl.
    static func records(in product: URL) -> [(URL, Date, Int)] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        let resourceKeys = Set(keys)
        func record(_ url: URL) -> (URL, Date, Int)? {
            guard let info = try? url.resourceValues(forKeys: resourceKeys), info.isRegularFile == true,
                  info.isSymbolicLink != true, let size = info.fileSize, let date = info.contentModificationDate else { return nil }
            return (url, date, size)
        }
        let sessions = (try? fm.contentsOfDirectory(at: product.appending(path: "brain"),
                                                     includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        let transcripts = sessions.compactMap { folder -> (URL, Date, Int)? in
            let logs = folder.appending(path: ".system_generated/logs")
            return record(logs.appending(path: "transcript.jsonl")) ?? record(logs.appending(path: "transcript_full.jsonl"))
        }
        let captures = (try? fm.contentsOfDirectory(at: product.appending(path: "tokenlens-usage"),
                                                     includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return transcripts + captures.filter { $0.pathExtension == "jsonl" }.compactMap(record)
    }

    static func isCapture(_ path: String) -> Bool {
        URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent == "tokenlens-usage"
    }

    static func ledgerSession(_ conversation: String) -> String {
        "antigravity:" + (UUID(uuidString: conversation)?.uuidString.lowercased() ?? conversation)
    }

    static func session(for url: URL) -> String {
        if isCapture(url.path) { return url.deletingPathExtension().lastPathComponent }
        return url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
    }
}

/// The compact native transcript reports uncached input separately; stream-json's input includes cache hits.
/// Both formats include reasoning in output. The capture converts to native accounting at the boundary.
struct AntigravityStep: Codable {
    var stepIndex: Int
    var type: String
    var status: String
    var createdAt: String
    var model: String?
    var project: String?
    var inputTokens: Int
    var outputTokens: Int
    var cacheReadTokens: Int?
    var thinkingTokens: Int?
    var durationSeconds: Double?

    var valid: Bool {
        let cached = cacheReadTokens ?? 0, thinking = thinkingTokens ?? 0
        let counts = [inputTokens, outputTokens, cached, thinking]
        return stepIndex >= 0 && status == "DONE" && ["PLANNER_RESPONSE", "CHECKPOINT"].contains(type)
            && counts.allSatisfy { (0...Int(Int32.max)).contains($0) } && thinking <= outputTokens
            && inputTokens + outputTokens + cached > 0
    }
}

enum AntigravityParser {
    static let unknownModel = "antigravity-unknown"
    private static let inputMarker = Data(#""input_tokens""#.utf8)

    static func parse(_ data: Data, into p: inout FileParse) {
        guard let session = p.antigravitySession else { return }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let (frac, plain) = UsageLoader.makeISO()
        for line in data.jsonLines() where line.has(inputMarker) {
            guard let row = try? decoder.decode(AntigravityStep.self, from: line), row.valid,
                  let date = frac.date(from: row.createdAt) ?? plain.date(from: row.createdAt) else { continue }
            let model = GooglePricing.modelID(row.model.flatMap { $0.isEmpty ? nil : $0 } ?? unknownModel)
            let sid = AntigravityFiles.ledgerSession(session)
            var event = UsageEvent(date: date, sessionId: sid, project: UsageLoader.projectName(cwd: row.project),
                                   model: model, vendor: Vendor.detect(model: model), client: .antigravity,
                                   input: row.inputTokens, output: row.outputTokens, write5m: 0, write1h: 0,
                                   cacheRead: row.cacheReadTokens ?? 0, fast: false)
            if row.type == "CHECKPOINT" { event.kind = .compaction }
            event.thinking = row.thinkingTokens ?? 0
            if let seconds = row.durationSeconds, (0...Double(Int32.max) / 1000).contains(seconds) {
                event.latencyMs = Int((seconds * 1000).rounded())
            }
            p.events.append(("\(sid):\(row.stepIndex)", event))
        }
    }

    static func enrich(_ event: inout UsageEvent, from capture: UsageEvent) {
        guard event.input == capture.input, event.output == capture.output, event.cacheRead == capture.cacheRead else { return }
        if event.model == unknownModel {
            event.model = capture.model
            event.vendor = capture.vendor
        }
        if event.project == "未知项目" { event.project = capture.project }
        if event.thinking == 0 { event.thinking = capture.thinking }
        if event.latencyMs == nil { event.latencyMs = capture.latencyMs }
    }
}

/// Pass stdout through unchanged and persist only counters, model, project basename, and observation time.
/// Each output row is appended with O_APPEND so concurrent captures cannot overwrite earlier steps.
enum AntigravityCapture {
    private struct Envelope: Decodable {
        let event: String
        var conversationId: String?
        var configuration: Configuration?
        var stepUpdate: Update?
        enum CodingKeys: String, CodingKey { case event, conversationId, configuration = "init", stepUpdate }
    }
    private struct Configuration: Decodable { var model: String?; var cwd: String? }
    private struct Update: Decodable {
        let conversationId: String
        let stepIndex: Int
        let state, stepType: String
        var model: String?
        var durationSeconds: Double?
        var usage: Usage?
    }
    private struct Usage: Decodable {
        let inputTokens, outputTokens: Int
        var cacheReadTokens, thinkingTokens, totalTokens: Int?
    }

    static func run(root: String, input: FileHandle = .standardInput, output: FileHandle = .standardOutput,
                    diagnostics: FileHandle = .standardError, maximumLineBytes: Int = 8 * 1024 * 1024,
                    clock: () -> Date = Date.init) throws {
        let products = AntigravityFiles.products(root)
        let directory = (products.first { $0.url.lastPathComponent == "antigravity-cli" } ?? products[0]).url.appending(path: "tokenlens-usage")
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let formatter = UsageLoader.makeISO().0
        var configuration: Configuration?
        var configuredSession: String?
        var pending = Data()
        var discardingLine = false
        var reportedOversize = false
        func record(_ line: Data) throws {
            guard let envelope = try? decoder.decode(Envelope.self, from: line) else { return }
            if envelope.event == "init", let id = envelope.conversationId {
                configuredSession = id
                configuration = envelope.configuration
                return
            }
            guard envelope.event == "step_update", let step = envelope.stepUpdate, step.state == "DONE",
                  ["agent_response", "checkpoint"].contains(step.stepType), let usage = step.usage else { return }
            let id = step.conversationId
            guard !id.isEmpty, id.utf8.count <= 128, id.utf8.allSatisfy({ c in
                (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) || c == 45 || c == 95
            }) else { return }
            let cache = usage.cacheReadTokens ?? 0
            guard (0...Int(Int32.max)).contains(usage.inputTokens), (0...Int(Int32.max)).contains(usage.outputTokens),
                  (0...usage.inputTokens).contains(cache),
                  usage.totalTokens.map({ $0 == usage.inputTokens + usage.outputTokens }) ?? true else { return }
            let config = id == configuredSession ? configuration : nil
            let model = (step.model ?? config?.model).flatMap { $0.utf8.count <= 256 ? $0 : nil }
            let project = config?.cwd.map { UsageLoader.projectName(cwd: $0) }.flatMap { $0.utf8.count <= 255 ? $0 : nil }
            let row = AntigravityStep(stepIndex: step.stepIndex, type: step.stepType == "checkpoint" ? "CHECKPOINT" : "PLANNER_RESPONSE",
                                      status: "DONE", createdAt: formatter.string(from: clock()),
                                      model: model, project: project,
                                      inputTokens: usage.inputTokens - cache, outputTokens: usage.outputTokens,
                                      cacheReadTokens: cache, thinkingTokens: usage.thinkingTokens, durationSeconds: step.durationSeconds)
            guard row.valid else { return }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let path = directory.appending(path: id + ".jsonl").path
            let fd = open(path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var bytes = try encoder.encode(row)
            bytes.append(0x0a)
            try file.write(contentsOf: bytes)
            try file.close()
        }
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            // A pipe may stay open while the model works. Forward each available chunk immediately.
            let length = buffer.withUnsafeMutableBytes { Darwin.read(input.fileDescriptor, $0.baseAddress, $0.count) }
            if length == 0 { break }
            if length < 0 {
                if errno == EINTR { continue }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            let chunk = Data(buffer.prefix(length))
            try output.write(contentsOf: chunk)
            var start = chunk.startIndex
            while start < chunk.endIndex {
                let newline = chunk[start...].firstIndex(of: 0x0a)
                let end = newline ?? chunk.endIndex
                if !discardingLine {
                    if end - start <= maximumLineBytes - pending.count {
                        pending.append(chunk[start..<end])
                    } else {
                        pending = Data()
                        discardingLine = true
                        if !reportedOversize {
                            try diagnostics.write(contentsOf: Data("Token Lens：超长单行已透传，未采集该行用量。\n".utf8))
                            reportedOversize = true
                        }
                    }
                }
                guard let newline else { break }
                if !discardingLine && !pending.isEmpty { try record(pending) }
                pending = Data()
                discardingLine = false
                start = newline + 1
            }
        }
        if !pending.isEmpty { try record(pending) }
    }
}
