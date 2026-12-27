import SwiftUI

/// Read/import jobs measure work while macOS is awake. Wall dates are
/// reserved for the logged events, not durations, ETA or refresh backoff.
struct LensWorkClock: Sendable {
    let scheduled = Date()
    let start: SuspendingClock.Instant
    init(start: SuspendingClock.Instant = .now) { self.start = start }

    func elapsed(at instant: SuspendingClock.Instant = .now) -> TimeInterval {
        max(0, start.duration(to: instant) / .seconds(1))
    }
}

/// Never promote a short scan just because its first byte is slow. One
/// continuous job must show sustained evidence of a minute of total work.
/// Retain visibility through phase changes and a shrinking ETA.
struct LensReadGate: Equatable, Sendable {
    static let firstCheck: TimeInterval = 9
    static let longRead: TimeInterval = 60
    private var candidate: TimeInterval?
    private(set) var visible = false

    mutating func observe(elapsed: TimeInterval, remaining: TimeInterval?,
                          finishing: Bool = false) -> Bool {
        if visible { return true }
        guard elapsed.isFinite, elapsed >= Self.firstCheck, !finishing else {
            candidate = nil
            return false
        }
        let eta = remaining.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        if elapsed >= Self.longRead {
            visible = eta.map { $0 >= 8 } ?? true
        } else if let eta, eta >= 15, elapsed + eta >= Self.longRead {
            if let since = candidate, elapsed >= since {
                visible = elapsed - since >= 3
            } else { candidate = elapsed }
        } else { candidate = nil }
        return visible
    }
}

/// Use actual work units if available. For opaque jobs the first run records
/// elapsed time only. Subsequent runs can use the last successful durations,
/// explicitly labelled as estimates. A cancelled task never trains the clock.
struct LensLoadEstimate: Equatable {
    let fraction: Double?
    let remaining: TimeInterval?
    let projected: Bool

    init(fraction raw: Double?, elapsed: TimeInterval, remaining eta: TimeInterval?, typical: TimeInterval?) {
        let elapsed = max(0, elapsed)
        let measured = raw.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
        let known = eta.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        projected = measured == nil && typical.map { $0 > elapsed && elapsed >= 0.5 } == true
        if projected, let typical {
            fraction = elapsed / typical
            remaining = known ?? (typical - elapsed)
        } else {
            fraction = measured
            if let known { remaining = known }
            else if let value = measured, value >= 0.01, value < 1, elapsed >= 0.5 {
                let seconds = elapsed * (1 - value) / value
                remaining = seconds < 86400 ? seconds : nil
            } else { remaining = nil }
        }
    }
}

@MainActor
enum LensLoadClock {
    private static var samples: [String: Double] = [:]
    static func typical(_ title: String) -> Double? { samples[title] }
    static func finish(_ title: String, since start: LensWorkClock) {
        guard !Task.isCancelled else { return }
        let duration = start.elapsed()
        guard duration > 0, duration < 3600 else { return }
        samples[title] = samples[title].map { 0.65 * $0 + 0.35 * duration } ?? duration
    }
}

/// Background readers can publish counts without invalidating the SwiftUI tree
/// on each write. Only a visible progress indicator samples the current value.
final class LensUnitCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Double?
    var fraction: Double? { lock.withLock { value } }
    func report(_ completed: Int, of total: Int) {
        lock.withLock { value = total > 0 ? Double(completed) / Double(total) : nil }
    }
}

struct LensLoadingStatus: View {
    let title: String
    let fraction: Double?
    let remaining: TimeInterval?
    let compact: Bool
    var counter: LensUnitCounter?
    @ViewState private var started = LensWorkClock()
    @ViewState private var gate = LensReadGate()

    init(_ title: String, fraction: Double? = nil, remaining: TimeInterval? = nil, compact: Bool = false, counter: LensUnitCounter? = nil) {
        self.counter = counter
        self.title = title
        self.fraction = fraction
        self.remaining = remaining
        self.compact = compact
    }

    var body: some View {
        let since = started
        TimelineView(.periodic(from: since.scheduled.addingTimeInterval(LensReadGate.firstCheck), by: 1)) { tick in
            let elapsed = since.elapsed()
            let value = LensLoadEstimate(fraction: counter?.fraction ?? fraction, elapsed: elapsed, remaining: remaining,
                                         typical: LensLoadClock.typical(title))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(title).font(compact ? .caption : .callout).fontWeight(.medium)
                    Spacer(minLength: 0)
                    if gate.visible, let ratio = value.fraction {
                        Text((value.projected ? "≈" : "") + String(min(99, Int(100 * ratio))) + "%")
                            .font(.caption.weight(.semibold)).monospacedDigit()
                    }
                }
                if gate.visible {
                    ProgressView(value: value.fraction).progressViewStyle(.linear)
                        .controlSize(.small).tint(Palette.accent)
                    HStack(spacing: 5) {
                        Image(systemName: "clock")
                        if let eta = value.remaining, eta.isFinite, eta < 86_400 {
                            Text(Fmt.timeRemaining(Int(max(1, eta.rounded(.up)))))
                        } else {
                            Text(tr("正在估算剩余时间…"))
                        }
                        Spacer(minLength: 1)
                        Text(verbatim: Duration.seconds(Int(elapsed)).formatted(.time(pattern: .minuteSecond)))
                    }.foregroundStyle(.secondary).font(.caption.monospacedDigit())
                }
            }.frame(maxWidth: compact ? 280 : 380)
            .onChange(of: tick.date, initial: true) {
                guard !gate.visible, elapsed >= LensReadGate.firstCheck else { return }
                var next = gate
                _ = next.observe(elapsed: elapsed, remaining: value.remaining, finishing: value.fraction == 1)
                if gate != next { gate = next }
            }
        }
        .onChange(of: title) { started = LensWorkClock(); gate = LensReadGate() }
    }
}
