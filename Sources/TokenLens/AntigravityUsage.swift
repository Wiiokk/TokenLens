import Darwin
import Foundation

enum AntigravityFiles {
    static let names = [(tr("桌面"), "antigravity"), ("CLI", "antigravity-cli"), ("IDE", "antigravity-ide")]

    static func products(_ root: String) -> [(label: String, url: URL)] {
        let url = URL(fileURLWithPath: SourceLocator.resolved(root), isDirectory: true)
        if let product = names.first(where: { $0.1 == url.lastPathComponent }) { return [(product.0, url)] }
        if FileManager.default.fileExists(atPath: url.appending(path: "brain").path)
            || FileManager.default.fileExists(atPath: url.appending(path: "tokenlens-usage").path) {
            return [(tr("自定义"), url)]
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

    static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 128 && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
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
    var inputTokens: Int?
    var outputTokens: Int?
    var cacheReadTokens: Int?
    var thinkingTokens: Int?
    var durationSeconds: Double?

    struct ToolCall: Codable { let name: String }
    var toolCalls: [ToolCall]?
    // The capture writes normalized metadata only. Native transcript timestamps denote creation.
    var capturedKind: ExecutionActivityKind?
    var capturedFailure: Bool?
    var capturedInterrupted: Bool?
    var capturedChildren: [String]?
    var observedCompletion: Bool?
    var thinkingLevel: String?
    var reasoningEffort: String?
    var serviceTier: String?
    var speed: String?
    var configuredLevel: String?

    var valid: Bool {
        guard let inputTokens, let outputTokens else { return false }
        let cached = cacheReadTokens ?? 0, thinking = thinkingTokens ?? 0
        let counts = [inputTokens, outputTokens, cached, thinking]
        return stepIndex >= 0 && status == "DONE" && ["PLANNER_RESPONSE", "CHECKPOINT"].contains(type)
            && counts.allSatisfy { (0...Int(Int32.max)).contains($0) } && thinking <= outputTokens
            && inputTokens + outputTokens + cached > 0
    }
}

enum AntigravityParser {
    static let unknownModel = "antigravity-unknown"
    private static let rowTypes = ["PLANNER_RESPONSE", "CHECKPOINT", "USER_INPUT", "TOKENLENS_TOOL", "TOKENLENS_TURN_END"].map { Data(("\"" + $0 + "\"").utf8) }

    /// Only the selector's documented model/level combinations count as evidence.
    static func level(in raw: String?) -> String? {
        guard let raw else { return nil }
        let model = GooglePricing.modelID(raw)
        if GooglePricing.pricingID(model) != model {
            return model.split(separator: "-").last.flatMap { RequestMode.level(String($0)) }
        }
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard GooglePricing.displayName(model) != nil, let opening = name.lastIndex(of: "("), name.last == ")" else { return nil }
        return RequestMode.level(String(name[name.index(after: opening)..<name.index(before: name.endIndex)]))
    }

    static func parse(_ data: Data, into p: inout FileParse) {
        guard let session = p.antigravitySession else { return }
        let sid = AntigravityFiles.ledgerSession(session)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let (frac, plain) = UsageLoader.makeISO()
        for line in data.jsonLines() where rowTypes.contains(where: { line.has($0) }) {
            guard let row = try? decoder.decode(AntigravityStep.self, from: line), row.stepIndex >= 0, row.status == "DONE",
                  let date = frac.date(from: row.createdAt) ?? plain.date(from: row.createdAt) else { continue }
            let key = "\(sid):\(row.stepIndex)"
            let model = GooglePricing.modelID(row.model.flatMap { $0.isEmpty ? nil : $0 } ?? unknownModel)
            if row.type == "USER_INPUT" {
                let turn = "\(sid):turn:\(row.stepIndex)"
                p.antigravityTurnID = turn
                p.execution.turns[turn] = ExecutionTurnRecord(id: turn, threadID: sid, ownerIsExplicit: true,
                    observedAt: date, status: "recorded")
                continue
            }
            if row.type == "TOKENLENS_TURN_END" {
                let id = "\(sid):turn:\(row.stepIndex)"
                if var record = p.execution.turns[id] {
                    let start = record.observedAt
                    record.startedAt = min(start, date)
                    record.endedAt = date
                    // A repeated stream can report a cumulative duration. Use only the observed
                    // input-to-result span for this same input step and conversation.
                    record.durationMs = date > start ? date.timeIntervalSince(start) * 1000 : nil
                    record.status = row.capturedInterrupted == true ? "interrupted" :
                        (row.capturedFailure == true ? "failed" : "completed")
                    p.execution.turns[id] = record
                }
                if p.antigravityTurnID == id { p.antigravityTurnID = nil }
                continue
            }
            let turn = p.antigravityTurnID ?? ("unlinked:" + key)
            let milliseconds = row.durationSeconds.flatMap { (0...Double(Int32.max) / 1000).contains($0) ? $0 * 1000 : nil }
            if row.type == "TOKENLENS_TOOL", let kind = row.capturedKind {
                let start = milliseconds.map { date.addingTimeInterval(-$0 / 1000) }
                if p.execution.activities[key] == nil {
                    p.execution.activities[key] = ExecutionActivity(id: key, threadID: sid, turnID: turn, kind: kind,
                        startedAt: start, endedAt: date, durationMs: milliseconds, status: row.capturedFailure == true ? "failed" : "completed")
                }
                for child in row.capturedChildren ?? [] where AntigravityFiles.validID(child) {
                    let childID = AntigravityFiles.ledgerSession(child)
                    if childID != sid { p.execution.threads[childID] = ExecutionThread(id: childID, parentID: sid, client: .antigravity, label: tr("子代理")) }
                }
            } else if row.type == "CHECKPOINT" {
                p.execution.compactions[key] = ExecutionCompaction(id: key, threadID: sid, turnID: p.antigravityTurnID, date: date)
            }
            if p.execution.threads[sid] == nil {
                p.execution.threads[sid] = ExecutionThread(id: sid, client: .antigravity, model: model == unknownModel ? "" : model)
            }
            guard row.valid, let input = row.inputTokens, let output = row.outputTokens else { continue }
            var event = UsageEvent(date: date, sessionId: sid, project: UsageLoader.projectName(cwd: row.project),
                                   model: model, vendor: Vendor.detect(model: model), client: .antigravity,
                                   input: input, output: output, write5m: 0, write1h: 0,
                                   cacheRead: row.cacheReadTokens ?? 0, fast: false)
            event.turnID = p.antigravityTurnID
            if let level = RequestMode.level(row.thinkingLevel) ?? RequestMode.level(row.reasoningEffort) {
                event.mode.setEffort(level, source: tr("步骤思考档"), at: date)
            } else if let level = RequestMode.level(row.configuredLevel) {
                event.mode.setEffort(level, source: tr("CLI 会话设置"), at: date)
            } else if let level = level(in: row.model) {
                event.mode.setEffort(level, source: tr("步骤模型 ID"), at: date)
            }
            if let speed = RequestMode.tier(row.speed) ?? RequestMode.tier(row.serviceTier) {
                event.mode.speed = speed
                event.mode.speedSource = tr("步骤回执")
            }
            if let id = event.turnID, row.type == "PLANNER_RESPONSE" {
                if model != unknownModel { p.execution.turns[id]?.model = model }
                if let level = event.mode.effort { p.execution.turns[id]?.effort = level }
            }
            if row.type == "CHECKPOINT" { event.kind = .compaction }
            event.thinking = row.thinkingTokens ?? 0
            if event.thinking > 0 { event.mode.thinking = "enabled" }
            event.latencyMs = milliseconds.map { Int($0.rounded()) }
            if row.observedCompletion == true, let milliseconds {
                p.execution.activities[key] = ExecutionActivity(id: key, threadID: sid, turnID: turn,
                    kind: row.type == "CHECKPOINT" ? .compaction : .model,
                    startedAt: date.addingTimeInterval(-milliseconds / 1000), endedAt: date,
                    durationMs: milliseconds, status: "completed")
            }
            if let calls = row.toolCalls {
                var detail = EventDetail()
                for (i, call) in calls.enumerated() {
                    guard AntigravityFiles.validID(call.name) else { continue }
                    if detail.tools.count < 24 { detail.tools.append(call.name) }
                    let id = "\(key):requested:\(i)"
                    // A model request is evidence of intent. The transcript does not give its end time.
                    p.execution.activities[id] = ExecutionActivity(id: id, threadID: sid, turnID: turn,
                        kind: toolKind(call.name), endedAt: date, status: "requested")
                }
                if !detail.tools.isEmpty { event.detail = detail }
            }
            p.events.append((key, event))
        }
    }

    static func toolKind(_ name: String?) -> ExecutionActivityKind {
        switch name {
        case "run_command", "command_status", "send_command_input": .command
        case "write_to_file", "replace_file_content", "multi_replace_file_content", "edit_file", "apply_patch": .edit
        case "grep_search", "find_by_name", "search_web", "read_url_content", "view_search_results": .search
        case "invoke_subagent", "browser_subagent", "send_message": .agent
        case "generate_image", "view_image": .image
        case "task_boundary", "create_plan": .plan
        case "call_mcp_tool", "list_resources", "read_resource": .connector
        default: name?.hasPrefix("mcp_") == true ? .connector : .other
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
        if event.turnID == nil { event.turnID = capture.turnID }
        if event.model == capture.model || GooglePricing.pricingID(event.model) == GooglePricing.pricingID(capture.model) {
            if event.mode.effort == nil, let level = capture.mode.effort {
                event.mode.setEffort(level, source: capture.mode.effortSource ?? tr("CLI 步骤"), at: capture.mode.effortDate)
            }
            if event.mode.speed == nil {
                event.mode.speed = capture.mode.speed
                event.mode.speedSource = capture.mode.speedSource
            }
            if event.thinking > 0 { event.mode.thinking = "enabled" }
        }
    }
}

/// Preserve stdout. Persist compact counters and activity metadata while discarding arguments, text and tool output.
/// Each output row is appended with O_APPEND so concurrent captures cannot overwrite earlier steps.
enum AntigravityCapture {
    private struct Envelope: Decodable {
        let event: String
        var conversationId: String?
        var configuration: Configuration?
        var stepUpdate: Update?
        var result: Result?
        enum CodingKeys: String, CodingKey { case event, conversationId, configuration = "init", stepUpdate, result }
    }
    private struct Result: Decodable {
        let conversationId: String
        var status: String?
    }
    private struct Configuration: Decodable {
        var model: String?
        var cwd: String?
        var thinkingLevel: String?
        var reasoningEffort: String?
    }
    private struct Update: Decodable {
        let conversationId: String
        let stepIndex: Int
        let state, stepType: String
        var model: String?
        var durationSeconds: Double?
        var usage: Usage?
        var toolName: String?
        var toolInfo: ToolInfo?
        var subagentInfo: Subagents?
        var reasoningEffort: String?
        var thinkingLevel: String?
        var serviceTier: String?
        var speed: String?
    }
    private struct ToolInfo: Decodable {
        struct Failure: Decodable {}
        var name: String?
        var error: Failure?
    }
    private struct Subagents: Decodable {
        struct Child: Decodable { var conversationId: String? }
        var subagents: [Child]?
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
        var inputSteps: [String: Int] = [:]
        var pending = Data()
        var discardingLine = false
        var reportedOversize = false
        func append(_ row: AntigravityStep, session id: String) throws {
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
        func record(_ line: Data) throws {
            guard let envelope = try? decoder.decode(Envelope.self, from: line) else { return }
            if envelope.event == "init", let id = envelope.conversationId {
                configuredSession = id
                configuration = envelope.configuration
                return
            }
            if envelope.event == "result", let result = envelope.result,
               let input = inputSteps[result.conversationId], let status = result.status {
                var row = AntigravityStep(stepIndex: input, type: "TOKENLENS_TURN_END", status: "DONE",
                    createdAt: formatter.string(from: clock()))
                // Unknown / retry statuses are not proof that the agent failed.
                switch status.uppercased() {
                case "SUCCESS": row.capturedFailure = false
                case "FAILED", "FAILURE", "ERROR": row.capturedFailure = true
                case "CANCELLED", "CANCELED", "INTERRUPTED", "ABORTED": row.capturedInterrupted = true
                default: return
                }
                try append(row, session: result.conversationId)
                inputSteps[result.conversationId] = nil
                return
            }
            guard envelope.event == "step_update", let step = envelope.stepUpdate, step.state == "DONE",
                  step.stepIndex >= 0, AntigravityFiles.validID(step.conversationId) else { return }
            let id = step.conversationId
            let config = id == configuredSession ? configuration : nil
            let model = (step.model ?? config?.model).flatMap { $0.utf8.count <= 256 ? $0 : nil }
            let project = config?.cwd.map { UsageLoader.projectName(cwd: $0) }.flatMap { $0.utf8.count <= 255 ? $0 : nil }
            var row = AntigravityStep(stepIndex: step.stepIndex, type: "", status: "DONE", createdAt: formatter.string(from: clock()),
                                      model: model, project: project, durationSeconds: step.durationSeconds, observedCompletion: true)
            row.thinkingLevel = RequestMode.level(step.thinkingLevel) ?? RequestMode.level(step.reasoningEffort)
            if step.model == nil {
                row.configuredLevel = RequestMode.level(config?.thinkingLevel) ?? RequestMode.level(config?.reasoningEffort)
                    ?? AntigravityParser.level(in: config?.model)
            }
            row.speed = RequestMode.tier(step.speed) ?? RequestMode.tier(step.serviceTier)
            switch step.stepType {
            case "user_input":
                row.type = "USER_INPUT"
                inputSteps[id] = step.stepIndex
            case "tool", "subagent":
                row.type = "TOKENLENS_TOOL"
                row.capturedKind = step.subagentInfo != nil || step.stepType == "subagent" ? .agent : AntigravityParser.toolKind(step.toolName ?? step.toolInfo?.name)
                row.capturedFailure = step.toolInfo?.error != nil
                row.capturedChildren = step.subagentInfo?.subagents?.compactMap(\.conversationId).filter(AntigravityFiles.validID)
            case "agent_response", "checkpoint":
                row.type = step.stepType == "checkpoint" ? "CHECKPOINT" : "PLANNER_RESPONSE"
                if let usage = step.usage {
                    let cache = usage.cacheReadTokens ?? 0
                    guard (0...Int(Int32.max)).contains(usage.inputTokens), (0...Int(Int32.max)).contains(usage.outputTokens),
                          (0...usage.inputTokens).contains(cache), usage.totalTokens.map({ $0 == usage.inputTokens + usage.outputTokens }) ?? true else { return }
                    row.inputTokens = usage.inputTokens - cache
                    row.outputTokens = usage.outputTokens
                    row.cacheReadTokens = cache
                    row.thinkingTokens = usage.thinkingTokens
                    guard row.valid else { return }
                } else if step.stepType != "checkpoint" { return }
            default: return
            }
            try append(row, session: id)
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
                            try diagnostics.write(contentsOf: Data(tr("Token Lens：超长单行已透传，未采集该行用量。\n").utf8))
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
