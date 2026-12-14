import SwiftUI

/// Entirely synthetic data for reproducible release screenshots and performance checks.
enum ExplorationDiagnostics {
    struct Fixture {
        var events: [UsageEvent]
        var metas: [String: SessionMeta]
        var compactions: [Compaction]
    }
    static func fixture(now: Date, count: Int = 960, allProviders: Bool = false) -> Fixture {
        let projects = ["Atlas Studio", "Token Garden", "Orbit Notes", "Lumen Design", "Cloud Sketch", "Paper Trail", "Project with a deliberately long name for layout verification", "other"]
        let openAI = ["gpt-6.1-sol", "gpt-6.1-terra", "gpt-6.1"]
        let claude = ["claude-sonnet-4-6", "claude-opus-4-6", "claude-haiku-5-5"]
        var events: [UsageEvent] = [], metas: [String: SessionMeta] = [:], compactions: [Compaction] = []
        // Keep a short recent burst so the synthetic dashboard exercises the live strip as well as history.
        let recentCount = min(36, max(1, count / 10))
        let olderCount = count - recentCount
        for i in 0..<count {
            let vendor: Vendor = i % 3 == 0 ? .anthropic : .openai
            var model = vendor == .openai ? openAI[(i / 24) % openAI.count] : claude[(i / 24) % claude.count]
            var client: Client = vendor == .openai ? .codex : .claudeCode
            var session = "demo-session-\(i % 6)"
            if allProviders {
                switch i % 24 {
                case 6, 7:
                    client = .antigravity
                    model = i % 24 == 6 ? "claude-sonnet-4-6" : "gemini-4-argon"
                    session = AntigravityFiles.ledgerSession("demo-gallery")
                case 1:
                    session = "3ae6dd19-d520-47dd-a607-c4acdde42a76"
                case 0:
                    session = "demo-orbit"
                case 8, 9:
                    client = i % 24 == 8 ? .harness : .claudeCode
                    model = "deepseek-v4-pro"
                    session = "demo-deepseek-" + client.rawValue
                default: break
                }
            }
            let age: Double
            if i < olderCount {
                age = 3600 + Double(olderCount - i) / Double(olderCount) * 13 * 86400
            } else {
                let fraction = Double(count - 1 - i) / Double(max(1, recentCount - 1))
                age = 8 + pow(fraction, 1.5) * 3450
            }
            let date = now.addingTimeInterval(-age)
            let phase = i % 80
            let prompt = 18_000 + phase * 1200
            let cached = Int(Double(prompt) * (0.3 + Double(i % 6) * 0.1))
            var e = UsageEvent(date: date, sessionId: session, project: projects[(i / 6) % projects.count],
                model: model, vendor: Vendor.detect(model: model), client: client,
                input: prompt - cached, output: 400 + (i * 71) % 2200, write5m: 0, write1h: 0,
                cacheRead: cached, fast: false)
            if session == "3ae6dd19-d520-47dd-a607-c4acdde42a76" { e.project = "Atlas Studio" }
            if session == "demo-orbit" { e.project = "Orbit Studio" }
            if client == .antigravity { e.project = "Gallery" }
            e.recordID = "demo-response-\(i)"
            e.thinking = e.output / 3
            e.latencyMs = 4500 + i % 12 * 700
            if client == .claudeCode && e.vendor == .anthropic && i % 18 == 0 { e.searches = 2; e.webCalls = 2 }
            if client == .claudeCode && e.vendor == .anthropic && i % 120 == 0 {
                compactions.append(Compaction(date: date, sessionId: session, trigger: "auto",
                                             preTokens: 114_000, postTokens: 18_000, durationMs: 1200))
            }
            metas[session] = SessionMeta(title: ["构建交互原型", "整理项目设计", "分析模型用量", "实现图表探索", "完善原生体验", "验证统计边界"][i % 6])
            events.append(e)
        }
        return Fixture(events: events, metas: metas, compactions: compactions)
    }

    @MainActor static func render(to directory: URL) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let now = Date(timeIntervalSince1970: 1_794_636_000)
            let fixture = fixture(now: now)
            let book = PriceBook(rules: Pricing.defaults, usdToCny: 7, display: .cny)
            var snapshot = ExplorationSnapshot.build(events: fixture.events, costs: fixture.events.map { book.charge($0) },
                metas: fixture.metas, interval: DateInterval(start: now.addingTimeInterval(-14 * 86400), end: now),
                vendor: nil, book: book, now: now)
            snapshot.weekly.scope += " · 合成演示"
            for dark in [false, true] {
                let suffix = dark ? "dark" : "light"
                try ReportRenderer.png(report: snapshot.weekly, privacy: ReportPrivacy(), dark: dark)
                    .write(to: directory.appendingPathComponent("weekly.\(suffix).png"))
                let view = VStack(alignment: .leading, spacing: 20) {
                    HStack {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("TOKEN LENS / 用量流向").font(.system(size: 22, weight: .semibold, design: .monospaced))
                            Text("项目 → 模型 → 用量构成 · 合成演示数据").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Fmt.tokens(Int(snapshot.tokenFlow.total)) + " tok").font(.system(size: 24, weight: .semibold, design: .monospaced))
                    }
                    FlowSankey(graph: snapshot.tokenFlow, metric: .tokens, onSelect: { _ in }).frame(height: 420)
                    Text("本地记录 · Token 包含缓存与输出 · 思考不重复计数").font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                }.padding(28).frame(width: 1100)
                    .background(dark ? Color(hex: 0x141D2B) : Color(hex: 0xF7F9FC))
                    .environment(\.colorScheme, dark ? .dark : .light).environment(\.motionDisabled, true)
                try view.renderedPNG().write(to: directory.appendingPathComponent("flow.\(suffix).png"))
            }
            for count in [10_000, 100_000] {
                let sample = Self.fixture(now: now, count: count)
                let costs = sample.events.map { book.charge($0) }
                let started = Date()
                let result = ExplorationSnapshot.build(events: sample.events, costs: costs, metas: sample.metas,
                    interval: DateInterval(start: now.addingTimeInterval(-14 * 86400), end: now), vendor: nil, book: book, now: now)
                print("synthetic \(count) records: \(Int(Date().timeIntervalSince(started) * 1000)) ms; \(result.tokenFlow.nodes.count) nodes; \(result.tokenFlow.links.count) links")
            }
            print("Synthetic flow and redacted weekly fixtures rendered.")
        } catch {
            fputs("Fixture render failed: \(error)\n", stderr)
            exit(1)
        }
    }
}
