import SwiftUI

/// Synthetic execution metadata, linked to the existing demonstration usage ledger.
enum ExecutionDiagnostics {
    static func fixture(events: inout [UsageEvent]) -> ExecutionLedger {
        var ledger = ExecutionLedger()
        let latest = events.indices.filter { events[$0].client == .codex }.max { events[$0].date < events[$1].date }
        let parents = ["demo-session-2": "demo-session-1", "demo-session-4": "demo-session-1", "demo-session-5": "demo-session-2"]
        for i in events.indices where events[i].client == .codex {
            let e = events[i]
            let turnID = "demo-turn-\(i)"
            let start = e.date.addingTimeInterval(-150)
            events[i].turnID = turnID
            events[i].rootTurnID = turnID
            events[i].contextWindow = 272_000
            ledger.threads[e.sessionId] = ExecutionThread(id: e.sessionId, parentID: parents[e.sessionId],
                label: parents[e.sessionId] == nil ? "主任务" : "协作任务 \(e.sessionId.suffix(1))", model: e.model)
            ledger.turns[turnID] = ExecutionTurnRecord(id: turnID, threadID: e.sessionId, ownerIsExplicit: true,
                rootTurnID: turnID, startedAt: start, endedAt: e.date, observedAt: e.date,
                durationMs: 150_000, firstTokenMs: i % 11 == 0 ? nil : Double(1800 + i % 5 * 700),
                model: e.model, effort: ["medium", "high", "xhigh"][(i / 3) % 3], contextLimit: 272_000, status: "completed")
            for (j, kind) in [ExecutionActivityKind.command, .connector, .edit, .agent].enumerated() {
                let begin = start.addingTimeInterval(Double(20 + j * 24))
                let end = begin.addingTimeInterval(Double(24 + j * 3))
                let id = "demo-activity-\(i)-\(j)"
                ledger.activities[id] = ExecutionActivity(id: id, threadID: e.sessionId, turnID: turnID, kind: kind,
                    startedAt: j == 2 && i % 7 == 0 ? nil : begin, endedAt: end,
                    durationMs: Double(24 + j * 3) * 1000, status: i % 17 == 0 && j == 0 ? "failed" : "completed",
                    exitCode: j == 0 ? (i % 17 == 0 ? 1 : 0) : nil, fileChanges: j == 2 ? 2 : 0)
            }
            if i == latest {
                // The newest demo turn must reach the former clipping boundary
                // even when one edit lacks its start. Keep the image track last.
                let extra: [(ExecutionActivityKind, Double, Double)] = [
                    (.command, 26, 58), (.command, 30, 52), (.search, 45, 67),
                    (.plan, 75, 87), (.other, 91, 118), (.image, 120, 150)
                ]
                for (j, span) in extra.enumerated() {
                    let id = "demo-extra-\(i)-\(j)"
                    ledger.activities[id] = ExecutionActivity(id: id, threadID: e.sessionId, turnID: turnID,
                        kind: span.0, startedAt: start.addingTimeInterval(span.1), endedAt: start.addingTimeInterval(span.2),
                        durationMs: (span.2 - span.1) * 1000, status: "completed")
                }
            }
            if i % 20 == 1 {
                let id = "demo-compact-\(i)"
                ledger.compactions[id] = ExecutionCompaction(id: id, threadID: e.sessionId,
                    turnID: turnID, date: start.addingTimeInterval(80))
            }
        }
        return ledger
    }

    /// Read-only smoke check. Output contains counts and timing only, no transcript text or identifiers.
    @MainActor static func audit() {
        let settings = AppSettings()
        let start = Date()
        let loaded = UsageLoader.load(config: settings.loadConfig, cache: [:])
        let book = settings.priceBook
        let result = ExecutionSnapshot.build(ledger: loaded.execution, events: loaded.events,
            costs: loaded.events.map { book.cost($0) }, interval: DateInterval(start: .distantPast, end: .now), vendor: .openai)
        let c = result.coverage
        print("execution turns=\(c.turns) duration=\(c.timedTurns) firstToken=\(c.firstTokenTurns) responses=\(c.responses) linked=\(c.linkedResponses) activities=\(c.activities) positioned=\(c.positionedActivities) compactions=\(result.compactions.count) agents=\(result.agents.count) matrix=\(result.matrix.count) elapsedMs=\(Int(Date().timeIntervalSince(start) * 1000))")
        let warm = UsageLoader.load(config: settings.loadConfig, cache: loaded.cache)
        print("unchangedReload=\(loaded.execution.fingerprint == warm.execution.fingerprint)")
    }

    @MainActor static func render(to directory: URL) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let now = Date(timeIntervalSince1970: 1_794_636_000)
            var events = ExplorationDiagnostics.fixture(now: now).events
            let ledger = fixture(events: &events)
            let settings = AppSettings(defaults: UserDefaults(suiteName: "local.tokenlens.render.preferences") ?? .standard)
            settings.glassPanels = false
            let store = UsageStore(settings: settings, demo: true)
            let book = settings.priceBook
            let snapshot = ExecutionSnapshot.build(ledger: ledger, events: events, costs: events.map { book.cost($0) },
                interval: DateInterval(start: now.addingTimeInterval(-14 * 86400), end: now), vendor: .openai)
            for section in ["turns", "agents", "tools", "models"] {
                for dark in [false, true] {
                    let view = VStack(alignment: .leading, spacing: 12) {
                        Text("TOKEN LENS / 执行分析 · 合成演示").font(.system(size: 13, weight: .semibold, design: .monospaced))
                        ExecutionPreviewView(snapshot: snapshot, section: section)
                    }.padding(20).frame(width: 1060).environment(settings).environment(store)
                        .environment(\.colorScheme, dark ? .dark : .light).environment(\.motionDisabled, true)
                        .background(dark ? Color(hex: 0x141D2B) : Color(hex: 0xF7F9FC))
                    let renderer = ImageRenderer(content: view); renderer.scale = 2
                    if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                       let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                        try png.write(to: directory.appendingPathComponent(section + (dark ? ".dark.png" : ".light.png")))
                    }
                }
            }
            print("Execution synthetic fixtures rendered.")
        } catch { fputs("Execution render failed: \(error)\n", stderr); exit(1) }
    }
}
