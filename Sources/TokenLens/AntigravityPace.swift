import Foundation
import Observation

extension AntigravityQuota {
    /// Require matching pool identifiers even when a CLI snapshot omits group names.
    func pacePair(for item: Bucket) -> (placement: QuotaPacePlacement, until: Date)? {
        guard accountKey?.isEmpty == false, !item.disabled, let reset = item.reset, reset > observed,
              let fraction = item.fraction, fraction > 0 else { return nil }
        let period = item.window ?? String(item.id.split(separator: "-").last ?? "")
        guard period == "5h" || period == "weekly", item.id.hasSuffix("-" + period) else { return nil }
        let other = period == "5h" ? "weekly" : "5h"
        let id = String(item.id.dropLast(period.count)) + other
        guard let peer = buckets.first(where: { $0.id == id && $0.group == item.group }),
              peer.window == nil || peer.window == other, !peer.disabled,
              let remaining = peer.fraction, remaining > 0,
              let end = peer.reset, end > observed else { return nil }
        return (period == "5h" ? .shortOnly : .longOnly, min(end, reset))
    }
}

/// Only compare observations from the same known account, model pool and reset cycle.
/// A token is not a quota unit. A CLI poll cannot by itself establish recent activity.
struct AntigravityPace: Equatable, Sendable {
    let observed: Date
    let reset: Date
    let remaining: Double
    let lastConsumption: Date
    let pointsPerHour: Double
    let meanError: Double
    let checks: Int
    var comparison: QuotaPaceComparison?

    enum Projection: Equatable {
        case exhausts(Date), remainingAtReset(Double)
    }

    func projection(at now: Date) -> Projection? {
        guard now >= observed, now < reset, StatusDot.isLive(lastConsumption, at: now) else { return nil }
        let end = observed.addingTimeInterval(3600 * remaining / pointsPerHour)
        if end < reset { return .exhausts(end) }
        return .remainingAtReset(max(0, remaining - reset.timeIntervalSince(observed) * pointsPerHour / 3600))
    }

    /// A measured drop can justify a sampling hint before it can justify a prediction.
    /// Both states expire at the same activity boundary, even if the CLI stops polling.
    struct Assessment: Equatable, Sendable {
        let observed: Date
        let reset: Date
        let lastConsumption: Date
        let fit: AntigravityPace?
        let shortComparison: QuotaPaceComparison?
        let horizons: QuotaPaceHorizons

        private func isActive(at now: Date) -> Bool {
            now >= observed && now < reset && StatusDot.isLive(lastConsumption, at: now)
        }

        func isSampling(at now: Date) -> Bool {
            fit == nil && isActive(at: now)
        }

        // Visibility follows measured activity. Keep the independent backtest
        // and its forecast unchanged when the user switches the chart window.
        func displayedComparison(at now: Date, mode: QuotaPaceWindow) -> QuotaPaceComparison? {
            guard isActive(at: now) else { return nil }
            if mode != .long, let shortComparison, shortComparison.current(at: now) { return shortComparison }
            if let comparison = fit?.comparison, comparison.current(at: now) { return comparison }
            guard mode == .automatic else { return nil }
            return [horizons.short, horizons.long].compactMap { $0 }.first { $0.current(at: now) }
        }
    }

    static func fit(_ rows: [AntigravityQuota], bucket: AntigravityQuota.Bucket) -> Self? {
        assess(rows, bucket: bucket)?.fit
    }

    /// Score each prediction before incorporating the next point. Suppress the scenario if
    /// leaving the previous measurement unchanged is as good as predicting a decline.
    static func assess(_ rows: [AntigravityQuota], bucket: AntigravityQuota.Bucket) -> Assessment? {
        guard let current = rows.last, let key = current.accountKey, !key.isEmpty,
              let reset = bucket.reset, reset > current.observed,
              let fraction = bucket.fraction, (0...1).contains(fraction), fraction > 0,
              !bucket.disabled, current.buckets.contains(bucket) else { return nil }
        var start: Date?, previous: Date?, lastChange: Date?
        var level = 0.0, drops = 0, checks = 0
        var rate = 0.0, error = 0.0, frozen = 0.0, mass = 0.0
        var points: [CodexQuotaForecast.Point] = []
        for sample in rows {
            guard sample.observed <= current.observed else { continue }
            guard sample.accountKey == key, sample.tier == current.tier,
                  let item = sample.buckets.first(where: { $0.id == bucket.id }),
                  item.window == bucket.window, !item.disabled,
                  CodexQuota.Window.sameReset(item.reset, reset),
                  let amount = item.fraction, (0...1).contains(amount) else {
                previous = nil
                continue
            }
            let value = amount * 100
            let dt = previous.map { sample.observed.timeIntervalSince($0) } ?? 0
            guard let prior = previous, dt > 0, dt <= 900, value <= level else {
                // A recovery, gap, ambiguous timestamp or intervening login starts a new fit.
                start = sample.observed
                previous = sample.observed
                level = value
                lastChange = nil
                rate = 0
                error = 0
                frozen = 0
                mass = 0
                checks = 0
                drops = 0
                points.removeAll(keepingCapacity: true)
                points.append(.init(date: sample.observed, used: 100 - value))
                continue
            }
            points.append(.init(date: sample.observed, used: 100 - value))
            let change = level - value
            if change > 0 { lastChange = prior; drops += 1 }
            if rate > 0 {
                error = 0.8 * error + abs(rate * dt - change)
                frozen = 0.8 * frozen + change
                mass = 0.8 * mass + 1
                checks += 1
            }
            // Time-weighting prevents a burst of simultaneous callbacks dominating the fit.
            let weight = rate > 0 ? 1 - exp(-dt / 300) : 1
            rate += (change / dt - rate) * weight
            level = value
            previous = sample.observed
        }
        guard let start, let lastChange else { return nil }
        let fit: Self?
        if current.observed.timeIntervalSince(start) >= 120, drops >= 3, checks >= 2,
           rate > 0, rate.isFinite, error < frozen {
            fit = Self(observed: current.observed, reset: reset, remaining: fraction * 100,
                       lastConsumption: lastChange, pointsPerHour: rate * 3600, meanError: error / mass, checks: checks,
                       comparison: QuotaPaceComparison.trend(points))
        } else {
            fit = nil
        }
        return Assessment(observed: current.observed, reset: reset, lastConsumption: lastChange, fit: fit,
                          shortComparison: QuotaPaceComparison.shortTrend(points),
                          horizons: .adaptive(points, now: current.observed))
    }
}

/// The month journals are read once per visible root. Repeated callbacks update a bounded
/// in-memory tail. A root change or login failure discards both the tail and an in-flight read.
@MainActor @Observable
final class AntigravityPaceStore {
    private var assessments: [String: AntigravityPace.Assessment] = [:]
    var values: [String: AntigravityPace] { assessments.compactMapValues(\.fit) }
    @ObservationIgnored private var tail: [AntigravityQuota] = []
    @ObservationIgnored private var loader: Task<[AntigravityQuota], Never>?
    @ObservationIgnored private var root: String?

    /// A new snapshot reaches SwiftUI before its assessment task. Keep only a live hint
    /// across this handoff so the fade can complete. Never carry a prediction forward.
    func assessment(for snapshot: AntigravityQuota, bucket: AntigravityQuota.Bucket) -> AntigravityPace.Assessment? {
        guard let assessment = assessments[bucket.id], let previous = tail.last else { return nil }
        if snapshot == previous { return assessment }
        guard assessment.isSampling(at: snapshot.observed), snapshot.observed > previous.observed,
              previous.accountKey == snapshot.accountKey, previous.tier == snapshot.tier,
              let old = previous.buckets.first(where: { $0.id == bucket.id }), old.window == bucket.window,
              CodexQuota.Window.sameReset(old.reset, bucket.reset), !bucket.disabled,
              let before = old.fraction, let after = bucket.fraction, after > 0, after <= before else { return nil }
        return assessment
    }

    func clear() {
        loader?.cancel()
        loader = nil
        tail = []
        root = nil
        assessments = [:]
    }

    func update(_ current: AntigravityQuota, root: String) async {
        if self.root != root { clear(); self.root = root }
        guard current.accountKey != nil, !current.buckets.isEmpty else { clear(); return }
        if tail.last == current { return }
        if tail.isEmpty {
            let task = loader ?? Task.detached(priority: .utility) {
                let interval = DateInterval(start: current.observed.addingTimeInterval(-21_600), end: current.observed)
                let rows = CLIQuotaJournal.read(AntigravityQuota.self, beside: AntigravityQuota.file(root: root), in: interval)
                return Array(rows.filter { interval.contains($0.observed) && $0.observed < current.observed }
                    .sorted { $0.observed < $1.observed }.suffix(180))
            }
            loader = task
            let samples = await task.value
            guard !Task.isCancelled, !task.isCancelled, self.root == root else { return }
            loader = nil
            if tail.isEmpty { tail = samples }
        }
        guard tail.last.map({ $0.observed < current.observed }) ?? true else { return }
        tail = Array(tail.suffix(179)) + [current]
        var next: [String: AntigravityPace.Assessment] = [:]
        for bucket in current.buckets {
            next[bucket.id] = AntigravityPace.assess(tail, bucket: bucket)
        }
        assessments = next
    }
}
