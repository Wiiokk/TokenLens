import SwiftUI
import Testing
@testable import TokenLens

struct FlowGeometryTests {
    /// A realistic difficult shape: one 99.4% path plus six very small paths.
    private var graph: FlowGraph {
        let values = [994.0, 1, 1, 1, 1, 1, 1]
        var graph = FlowGraph(total: 1000)
        for (i, value) in values.enumerated() {
            for (column, prefix) in [(0, "p"), (1, "m")] {
                graph.nodes.append(FlowNode(id: "\(prefix)\(i)", column: column, label: "Long node \(i)",
                    value: value, filter: FlowFilter(), category: nil, members: []))
            }
            graph.links.append(FlowLink(source: "p\(i)", target: "m\(i)", value: value, filter: FlowFilter()))
            graph.links.append(FlowLink(source: "m\(i)", target: "c", value: value, filter: FlowFilter()))
        }
        graph.nodes.append(FlowNode(id: "c", column: 2, label: "Cache", value: 1000,
            filter: FlowFilter(), category: .cacheRead, members: []))
        return graph
    }

    @Test func labelsStaySeparateAndFlowsKeepTrueProportions() throws {
        for width in [650.0, 1000.0] {
            let layout = FlowGeometry(graph: graph, size: CGSize(width: width, height: 320))
            let large = try #require(layout.rects["p0"])
            let small = try #require(layout.rects["p1"])
            #expect(abs(large.height / small.height - 994) < 0.000001)
            for column in 0...2 {
                let nodes = graph.nodes.filter { $0.column == column }
                let labels = nodes.compactMap { layout.labelRects[$0.id] }.sorted { $0.minY < $1.minY }
                for label in labels {
                    #expect(label.minX >= 0 && label.maxX <= width)
                    #expect(label.minY >= 24 && label.maxY <= 320)
                    for ribbon in layout.ribbons {
                        #expect(!label.intersects(ribbon.path.boundingRect))
                    }
                }
                for pair in zip(labels, labels.dropFirst()) { #expect(pair.0.maxY < pair.1.minY) }
                for node in nodes where column == 1 {
                    #expect(layout.rects[node.id]?.height == layout.inlets[node.id]?.height)
                }
            }
        }
    }

    @Test func layoutKeepsNodeLookupAndFullRibbonPathsTogether() {
        let layout = FlowGeometry(graph: graph, size: CGSize(width: 920, height: 310))
        #expect(layout.columnCounts == [7, 7, 1])
        #expect(layout.nodesByID.count == graph.nodes.count)
        for ribbon in layout.ribbons {
            #expect(layout.nodesByID[ribbon.link.source]?.id == ribbon.link.source)
            #expect(layout.nodesByID[ribbon.link.target]?.id == ribbon.link.target)
            #expect(ribbon.path.boundingRect == ribbon.path(fraction: 1).boundingRect)
            #expect(ribbon.path(fraction: 0.25).boundingRect.height < ribbon.path.boundingRect.height)
        }
    }

    @Test func thinRibbonHasIndependentPointerTarget() throws {
        let layout = FlowGeometry(graph: graph, size: CGSize(width: 650, height: 320))
        let tiny = try #require(layout.ribbons.first { $0.link.source == "p6" })
        let bounds = tiny.path.boundingRect
        let point = CGPoint(x: bounds.midX, y: bounds.midY)
        #expect(layout.ribbon(at: point)?.id == tiny.id)
    }
}

extension FlowGeometryTests {
    @Test func gapsPreservePreviewWithoutBecomingClickable() throws {
        let layout = FlowGeometry(graph: graph, size: CGSize(width: 650, height: 310))
        let a = try #require(layout.labelRects["p1"])
        let b = try #require(layout.labelRects["p2"])
        let gap = CGPoint(x: a.midX, y: (a.maxY + b.minY) / 2)
        let first = FlowHoverState().moving(over: layout.target(at: CGPoint(x: a.midX, y: a.midY)))
        #expect(first.target == .node("p1"))
        #expect(layout.target(at: gap) == nil)
        let between = first.moving(over: layout.target(at: gap))
        #expect(layout.clickTarget(at: gap) == nil)
        #expect(between.target == first.target)
        let ticket = try #require(between.pendingExit)
        #expect(between.moving(over: nil) == between)
        #expect(between.expiring(ticket) == FlowHoverState())
        let next = between.moving(over: layout.target(at: CGPoint(x: b.midX, y: b.midY)))
        #expect(next.target == .node("p2"))
        #expect(next.expiring(ticket) == next)
        let ribbon = try #require(layout.ribbons.first { $0.link.source == "p2" })
        let point = CGPoint(x: (ribbon.start.x + ribbon.end.x) / 2,
                            y: (ribbon.start.y + ribbon.end.y + ribbon.height) / 2)
        #expect(next.moving(over: layout.target(at: point)).target == .link(ribbon.id))
    }

    @Test func onlyTheLatestUninterruptedPlotExitCanClearAHover() throws {
        let idle = FlowHoverState()
        #expect(idle.leaving() == idle)
        let first = idle.moving(over: .node("p1"))
        let leaving = first.leaving()
        let ticket = try #require(leaving.pendingExit)
        #expect(leaving.target == first.target)
        #expect(leaving.leaving() == leaving)
        #expect(leaving.expiring(ticket) == idle)
        let backInGap = leaving.moving(over: nil)
        #expect(backInGap == leaving)
        #expect(backInGap.expiring(ticket) == idle)
        let second = backInGap.moving(over: .link("p2→m2")).leaving()
        let secondTicket = try #require(second.pendingExit)
        #expect(second.expiring(ticket) == second)
        #expect(second.expiring(secondTicket) == idle)
        #expect(idle.expiring(secondTicket) == idle)
    }

    @Test func hoverAndClickUseOnlyVisibleLabelAndBarLanes() throws {
        for width in [650.0, 950.0, 1240.0] {
            let layout = FlowGeometry(graph: graph, size: CGSize(width: width, height: 310))
            for node in graph.nodes {
                let label = try #require(layout.labelRects[node.id])
                for x in [label.minX + 1, label.midX, label.maxX - 1] {
                    #expect(layout.target(at: CGPoint(x: x, y: label.midY)) == .node(node.id))
                }
                for rect in [layout.inlets[node.id], layout.rects[node.id]].compactMap({ $0 }) {
                    #expect(layout.target(at: CGPoint(x: rect.midX, y: rect.midY)) == .node(node.id))
                }
                #expect(layout.target(at: CGPoint(x: label.midX, y: label.maxY + 2)) == nil)
            }
            #expect(layout.target(at: CGPoint(x: width / 2, y: 8)) == nil)
        }
    }

    @Test func curvedRibbonsAndThinHitAreasFollowTheDrawnPath() throws {
        let layout = FlowGeometry(graph: graph, size: CGSize(width: 920, height: 310))
        let tiny = try #require(layout.ribbons.first { $0.link.source == "p6" })
        let x = (tiny.start.x + tiny.end.x) / 2
        let y = (tiny.start.y + tiny.end.y + tiny.height) / 2
        #expect(layout.target(at: CGPoint(x: x, y: y + 3)) == .link(tiny.id))
        #expect(layout.clickTarget(at: CGPoint(x: x, y: y + 3)) == nil)
        #expect(layout.clickTarget(at: CGPoint(x: x, y: y)) == .link(tiny.id))
        #expect(layout.target(at: CGPoint(x: x, y: y + 6)) == nil)
        let curved = try #require(layout.ribbons.first { $0.link.source == "m0" })
        for i in 1...9 {
            let x = curved.start.x + (curved.end.x - curved.start.x) * CGFloat(i) / 10
            let y = curved.start.y + (curved.end.y - curved.start.y) * curved.verticalProgress(at: x)
            let point = CGPoint(x: x, y: y + curved.height / 2)
            #expect(curved.path.contains(point))
            #expect(layout.target(at: point) == .link(curved.id))
            #expect(!curved.path(fraction: 0.1).contains(CGPoint(x: x, y: y + 0.25 * curved.height)))
            #expect(curved.path(fraction: 0.1).contains(point))
        }
    }

    @Test func keyboardVisitsEveryVisibleNodeAndRibbonBeforeWrapping() throws {
        let layout = FlowGeometry(graph: graph, size: CGSize(width: 920, height: 310))
        var seen: [FlowGeometry.Target] = []
        for _ in 0..<(graph.nodes.count + graph.links.count) {
            let next = try #require(layout.adjacent(to: seen.last, forward: true))
            #expect(!seen.contains(next))
            seen.append(next)
        }
        #expect(layout.adjacent(to: seen.last, forward: true) == seen.first)
        #expect(layout.adjacent(to: seen.first, forward: false) == seen.last)
        #expect(FlowGeometry(graph: FlowGraph(), size: .zero).adjacent(to: nil, forward: true) == nil)
    }
}
