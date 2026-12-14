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

    @Test func thinRibbonHasIndependentPointerTarget() throws {
        let layout = FlowGeometry(graph: graph, size: CGSize(width: 650, height: 320))
        let tiny = try #require(layout.ribbons.first { $0.link.source == "p6" })
        let bounds = tiny.path.boundingRect
        let point = CGPoint(x: bounds.midX, y: bounds.midY)
        #expect(layout.ribbon(at: point)?.id == tiny.id)
    }
}
