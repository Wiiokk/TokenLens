import Foundation
import Testing
@testable import TokenLens

struct FlowFocusTests {
    private func record(_ project: String, _ model: String, input: Int, output: Int,
                        read: Int, cost: Double? = nil, searches: Double = 0) -> AnalysisRecord {
        let event = UsageEvent(date: .now, sessionId: "session", project: project, model: model,
                               vendor: .openai, client: .codex, input: input, output: output,
                               write5m: 0, write1h: 0, cacheRead: read, fast: false)
        let parts = cost.map { [CostPart(category: .output, amount: $0 - searches), CostPart(category: .search, amount: searches)] } ?? []
        return AnalysisRecord(id: project + model, event: event, charge: LedgerCharge(cost), parts: parts, title: "")
    }

    private var sample: [AnalysisRecord] {
        [
            record("Studio", "Alpha", input: 30, output: 20, read: 0, cost: 8, searches: 2),
            record("Studio", "Beta", input: 10, output: 0, read: 40),
            record("Other", "Alpha", input: 0, output: 300, read: 900, cost: 32)
        ]
    }

    @Test func projectRevealsItsOwnBreakdownThroughASharedModel() throws {
        let graph = FlowGraph.build(records: sample, metric: .tokens)
        let project = try #require(graph.nodes.first { $0.label == "Studio" })
        let other = try #require(graph.nodes.first { $0.label == "Other" })
        let alpha = try #require(graph.nodes.first { $0.label == "Alpha" })
        let beta = try #require(graph.nodes.first { $0.label == "Beta" })
        let focus = graph.focus(for: project.filter)
        #expect(focus.total == 100)
        #expect(focus.nodes[other.id] == nil)
        #expect(focus.nodes[alpha.id] == 50 && focus.nodes[beta.id] == 50)
        #expect(focus.nodes["c:input"] == 40 && focus.nodes["c:output"] == 20 && focus.nodes["c:cacheRead"] == 40)
        #expect(focus.links[alpha.id + "→c:cacheRead"] == nil)
        #expect(focus.links[alpha.id + "→c:output"] == 20)
        let edge = try #require(graph.links.first { $0.source == project.id && $0.target == alpha.id })
        let edgeFocus = graph.focus(for: edge.filter)
        #expect(edgeFocus.total == 50)
        #expect(edgeFocus.nodes["c:output"] == 20 && edgeFocus.nodes["c:input"] == 30)
        #expect(edgeFocus.nodes["c:cacheRead"] == nil)
        #expect(edgeFocus.nodes[beta.id] == nil)
        #expect(graph.contribution(of: edge, in: focus).fraction == 0.5)
        #expect(graph.contribution(of: alpha, in: focus).denominator == 100)
        #expect(graph.contribution(of: other, in: focus).fraction == 0)
        #expect(graph.contribution(of: alpha, in: nil).denominator == graph.total)
        #expect(graph.contribution(of: alpha, in: FlowFocus()).fraction == nil)
    }

    @Test func reverseFocusPreservesTrueContributionsAndMonetaryCoverage() throws {
        let graph = FlowGraph.build(records: sample, metric: .tokens)
        let project = try #require(graph.nodes.first { $0.label == "Studio" })
        let other = try #require(graph.nodes.first { $0.label == "Other" })
        let focus = graph.focus(for: FlowFilter(category: .output))
        #expect(focus.total == 320)
        #expect(focus.nodes[project.id] == 20 && focus.nodes[other.id] == 300)
        let costs = FlowGraph.build(records: sample, metric: .cost)
        let search = costs.focus(for: FlowFilter(category: .search))
        #expect(search.total == 2 && search.nodes[project.id] == 2 && search.nodes[other.id] == nil)
        let costFocus = costs.focus(for: project.filter)
        #expect(costFocus.total == 8 && costFocus.nodes["c:output"] == 6)
        let rows = try #require(FlowRecordIndex(records: sample, matching: project.filter, metric: .cost))
        #expect(rows.count == 1)
        for graph in [graph, costs] {
            for filter in graph.nodes.map(\.filter) + graph.links.map(\.filter) {
                let focus = graph.focus(for: filter)
                for column in 0...2 {
                    let subtotal = graph.nodes.filter { $0.column == column }.reduce(0) { $0 + (focus.nodes[$1.id] ?? 0) }
                    #expect(subtotal == focus.total)
                }
                #expect(focus.links.values.reduce(0,+) == 2 * focus.total)
            }
        }
    }

    @Test func collapsedProjectsRetainExactContributionsAfterReranking() throws {
        let rows = (1...10).map { record("p\($0)", "m\($0)", input: $0, output: 0, read: 10 * $0) }
        let graph = FlowGraph.build(records: rows, metric: .tokens)
        let other = try #require(graph.nodes.first { $0.id == "p:other" })
        let aggregate = graph.focus(for: other.filter)
        #expect(aggregate.total == 110 && aggregate.nodes["m:other"] == 110)
        let pinned = graph.focus(for: FlowFilter(projects: ["p2"]))
        #expect(pinned.total == 22 && pinned.nodes["p:other"] == 22)
        #expect(pinned.nodes["m:other"] == 22 && pinned.nodes["c:cacheRead"] == 20)
        #expect(graph.focus(for: FlowFilter(projects: ["missing"])).total == 0)
    }

    @Test func largeLedgerUsesBoundedRoutesForHover() throws {
        let rows = (0..<32_032).map { i in
            record("p\(i % 35)", "m\(i % 7)", input: i % 90, output: 20, read: 19)
        }
        let graph = FlowGraph.build(records: rows, metric: .tokens)
        #expect(graph.routes.count <= 49)
        let other = try #require(graph.nodes.first { $0.id == "p:other" })
        let focused = graph.focus(for: other.filter)
        #expect(focused.total == rows.filter(other.filter.matches).reduce(0.0) { $0 + Double($1.event.total) })
    }
}
