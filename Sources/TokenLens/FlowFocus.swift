import Foundation

struct FlowPair: Hashable, Sendable {
    let project: String
    let model: String
}

struct FlowRoute: Sendable {
    var totals: [CostCategory: Double] = [:]
    // Retain the original pairs for a pinned project that moves into “Other” after a refresh.
    var members: [FlowPair: [CostCategory: Double]] = [:]
}

extension FlowFilter {
    func contributes(_ record: AnalysisRecord, to metric: FlowMetric?) -> Bool {
        switch metric {
        case .tokens: return (category?.tokens(record.event) ?? record.event.total) > 0
        case .cost: return record.parts.contains { (category == nil || category == $0.category) && $0.amount > 0 }
        case nil: return true
        }
    }
}

/// Totals of the selected paths projected onto the original nodes and ribbons.
struct FlowFocus {
    var total = 0.0
    var nodes: [String: Double] = [:]
    var links: [String: Double] = [:]

    mutating func add(_ parts: [CostCategory: Double], in pair: FlowPair, category: CostCategory?) {
        var subtotal = 0.0
        for (key, value) in parts where category == nil || key == category {
            let component = "c:" + key.rawValue
            nodes[component, default: 0] += value
            links[pair.model + "→" + component, default: 0] += value
            subtotal += value
        }
        guard subtotal > 0 else { return }
        nodes[pair.project, default: 0] += subtotal
        nodes[pair.model, default: 0] += subtotal
        links[pair.project + "→" + pair.model, default: 0] += subtotal
        total += subtotal
    }
}

extension FlowGraph {
    /// Project, model and category columns each partition the same selection.
    /// Summing all links would count every path twice.
    func contribution(of node: FlowNode, in focus: FlowFocus?) -> FlowContribution {
        FlowContribution(value: focus.map { $0.nodes[node.id] ?? 0 } ?? node.value, denominator: focus?.total ?? total)
    }

    func contribution(of link: FlowLink, in focus: FlowFocus?) -> FlowContribution {
        FlowContribution(value: focus.map { $0.links[link.id] ?? 0 } ?? link.value, denominator: focus?.total ?? total)
    }

    func focus(for filter: FlowFilter) -> FlowFocus {
        var result = FlowFocus()
        let project = filter.projects.flatMap { keys in nodes.first { $0.filter.projects == keys }?.id }
        let model = filter.models.flatMap { keys in nodes.first { $0.filter.models == keys }?.id }
        let requiresMembers = (filter.projects != nil && project == nil) || (filter.models != nil && model == nil)
        // Pointer movement over visible items visits at most 7 × 7 routes, independent of ledger size.
        for (pair, route) in routes {
            if let project, project != pair.project { continue }
            if let model, model != pair.model { continue }
            if requiresMembers {
                for (member, parts) in route.members {
                    if let keys = filter.projects, !keys.contains(member.project) { continue }
                    if let keys = filter.models, !keys.contains(member.model) { continue }
                    result.add(parts, in: pair, category: filter.category)
                }
            } else {
                result.add(route.totals, in: pair, category: filter.category)
            }
        }
        return result
    }
}

struct FlowContribution {
    let value: Double
    let denominator: Double
    var fraction: Double? { denominator > 0 ? min(1, value / denominator) : nil }
}
