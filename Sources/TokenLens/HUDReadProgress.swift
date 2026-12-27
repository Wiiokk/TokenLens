import SwiftUI

/// Warm ledger updates do not touch the view graph. Arm a cancellable delay
/// per job, publish its identity only after it qualifies, then stop polling.
/// Visible surfaces sample counters themselves, without per-file observation.
@MainActor @Observable
final class HUDReadMonitor {
    @ObservationIgnored private var ledgerCheck: Task<Void, Never>?
    @ObservationIgnored private var libraryCheck: Task<Void, Never>?
    @ObservationIgnored var ledger: HUDReadProgress? {
        didSet {
            guard ledger !== oldValue else { return }
            ledgerCheck?.cancel()
            if visibleLedger != nil { visibleLedger = nil }
            ledgerCheck = watch(ledger, ledger: true)
        }
    }
    @ObservationIgnored var library: HUDReadProgress? {
        didSet {
            guard library !== oldValue else { return }
            libraryCheck?.cancel()
            if visibleLibrary != nil { visibleLibrary = nil }
            libraryCheck = watch(library, ledger: false)
        }
    }
    private(set) var visibleLedger: HUDReadProgress?
    private(set) var visibleLibrary: HUDReadProgress?
    var isShowingProgress: Bool { visibleLedger != nil || visibleLibrary != nil }

    private func watch(_ job: HUDReadProgress?, ledger: Bool) -> Task<Void, Never>? {
        guard let job else { return nil }
        return Task { [weak self, weak job] in
            guard let delay = job?.firstCheck else { return }
            do {
                try await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(200), clock: .suspending)
                while !Task.isCancelled, let job {
                    guard self?.publishIfReady(job, ledger: ledger, now: job.workDate) == false else { break }
                    try await Task.sleep(for: .seconds(1), tolerance: .milliseconds(200), clock: .suspending)
                }
            } catch {}
        }
    }

    /// Returns true when there is nothing more to check, including a stale job.
    @discardableResult
    func publishIfReady(_ job: HUDReadProgress, ledger: Bool, now: Date) -> Bool {
        guard job === (ledger ? self.ledger : library) else { return true }
        guard job.forDisplay(at: now) != nil else { return false }
        if ledger { visibleLedger = job } else { visibleLibrary = job }
        return true
    }
}

final class HUDReadProgress: @unchecked Sendable {
    struct Snapshot: Sendable {
        enum Phase { case discovering, cached, checking, merging, indexing, organizing, applying }
        var phase: Phase = .discovering
        var files: Int?
        var pending: Int?
        var bytesDone: Int64 = 0
        var bytesTotal: Int64 = 0
        var client: String?
        var project: String?
        var oldestLog: Date?
        var recentLog: Date?

        var phaseStarted = Date()
        var baseline: Double = 0
        var startingBytes: Int64 = 0

        var bytesLeft: Int64? {
            guard bytesTotal > 0, bytesDone >= 0, bytesDone < bytesTotal else { return nil }
            return bytesTotal - bytesDone
        }

        /// Logical bytes checked per second during this pass. Cached files
        /// count as checked; this is never reported as physical disk I/O.
        func bytesPerSecond(at now: Date) -> Double? {
            guard bytesLeft != nil, bytesDone > startingBytes, startingBytes >= 0 else { return nil }
            let seconds = now.timeIntervalSince(phaseStarted)
            guard seconds >= 0.5, seconds.isFinite else { return nil }
            return Double(bytesDone - startingBytes) / seconds
        }

        /// Time is scoped to this pass. Previously indexed bytes must not be
        /// attributed to this launch, even when the first report is at 90%.
        func remaining(at now: Date) -> TimeInterval? {
            guard let progress = fraction, progress > baseline, progress < 1 else { return nil }
            let elapsed = now.timeIntervalSince(phaseStarted)
            guard elapsed >= 0.5 else { return nil }
            let seconds: TimeInterval
            if let bytesLeft, let rate = bytesPerSecond(at: now) { seconds = Double(bytesLeft) / rate }
            else { seconds = elapsed * (1 - progress) / (progress - baseline) }
            return seconds.isFinite && seconds < 86400 ? max(1, seconds.rounded(.up)) : nil
        }

        var fraction: Double? {
            if bytesTotal > 0 { return min(1, max(0, Double(bytesDone) / Double(bytesTotal))) }
            guard let files, files > 0, let pending else { return nil }
            return Double(files - min(files, max(0, pending))) / Double(files)
        }

        func source(hideNames: Bool) -> String? {
            guard let client else { return nil }
            guard !hideNames, let project, !project.isEmpty, project != "未知项目",
                  !project.contains(where: { "/\\@".contains($0) || $0.isNewline }) else { return client }
            let clean = project.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, clean.utf8.prefix(513).count <= 512,
                  !clean.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
            else { return client }
            return client + " · " + clean
        }
    }

    let started = Date()
    private let timer = LensWorkClock()
    // Phase and job durations must advance on a single time base. Keep the
    // existing Date-based snapshot API for deterministic projections.
    var workDate: Date { started.addingTimeInterval(timer.elapsed()) }
    var elapsedMilliseconds: Int { Int(timer.elapsed() * 1000) }
    let firstCheck: TimeInterval

    // A warm pass may check an enormous *cached* file in one operation.
    // Projecting its bytes from the first few hits would overstate the wait.
    init(incremental: Bool = false) {
        firstCheck = incremental ? LensReadGate.longRead : LensReadGate.firstCheck
    }
    private let lock = NSLock()
    private var state = Snapshot()
    private var gate = LensReadGate()

    /// The decision belongs to this scan, shared by any number of windows.
    /// It cannot accumulate time across repeated warm refreshes.
    func forDisplay(at now: Date) -> Snapshot? {
        lock.withLock {
            let elapsed = now.timeIntervalSince(started)
            guard elapsed >= firstCheck || gate.visible else { return nil }
            let eligible = gate.observe(elapsed: elapsed, remaining: state.remaining(at: now),
                                        finishing: state.phase == .applying || state.fraction == 1)
            return eligible ? state : nil
        }
    }

    func snapshot() -> Snapshot { lock.withLock { state } }

    func discovering(_ client: Client) {
        lock.withLock {
            if state.phase != .discovering { state = Snapshot(phaseStarted: workDate) }
            state.client = client.short
        }
    }

    func beginFiles(count: Int, bytes: Int64, oldestLog: Date?, cached: Bool) {
        lock.withLock {
            state = Snapshot(phase: cached ? .cached : .checking, files: count, pending: count,
                             bytesTotal: bytes, oldestLog: oldestLog, phaseStarted: workDate)
        }
    }

    /// Counts *checked* files, including cache hits and unsuccessful attempts.
    /// Parallel workers finish out of order, so this date belongs to the latest
    /// file checked; it is not a chronological completion watermark.
    func checked(bytes: Int, modified: Date, client: Client, project: String?) {
        lock.withLock {
            guard let pending = state.pending, pending > 0 else { return }
            state.pending = pending - 1
            state.bytesDone += Int64(max(0, bytes))
            state.client = client.short
            state.project = project
            state.recentLog = modified
        }
    }

    func merging(count: Int? = nil) {
        lock.withLock {
            if let count { state = Snapshot(phase: .merging, files: count, pending: count, oldestLog: state.oldestLog, phaseStarted: workDate) }
            else { state.phase = .merging }
        }
    }

    func organizing() { lock.withLock { state = Snapshot(phase: .organizing, phaseStarted: workDate) } }
    func applying() { lock.withLock { state = Snapshot(phase: .applying, phaseStarted: workDate) } }

    func indexing(_ update: SessionCore.Progress) {
        lock.withLock {
            var next = Snapshot(phase: .indexing, pending: update.pending,
                             bytesDone: update.bytesDone, bytesTotal: update.bytesTotal,
                             client: update.recentAgent, oldestLog: update.oldestLog, recentLog: update.readBackTo)
            if state.phase == .indexing, next.bytesTotal == state.bytesTotal, next.bytesDone >= state.bytesDone {
                next.phaseStarted = state.phaseStarted
                next.baseline = state.baseline
                next.startingBytes = state.startingBytes
            } else {
                next.phaseStarted = workDate
                next.baseline = next.fraction ?? 0
                next.startingBytes = next.bytesDone
            }
            state = next
        }
    }
}

/// AppKit's native bar may turn grey in a nonactivating HUD. Use the
/// shared palette for a known fraction, retaining native indeterminate mode.
struct HUDReadBar: View {
    let fraction: Double?
    let height: CGFloat

    var body: some View {
        if let fraction {
            GeometryReader { bounds in
                Capsule().fill(.primary.opacity(0.10))
                    .overlay(alignment: .leading) {
                        Capsule().fill(Palette.accent).frame(width: bounds.size.width * min(1, max(0, fraction)))
                    }
            }.frame(height: height).padding(.vertical, 1)
        } else {
            ProgressView().progressViewStyle(.linear).controlSize(.small)
        }
    }
}

struct HUDReadProgressCard: View {
    let store: UsageStore
    var hideNames = true
    var preferLedger = false
    var compact = false
    var sidebar = false

    var body: some View {
        let monitor = store.readMonitor
        let reading = preferLedger ? monitor.visibleLedger ?? monitor.visibleLibrary
                                   : monitor.visibleLibrary ?? monitor.visibleLedger
        if let reading {
            TimelineView(.periodic(from: reading.started, by: 1)) { _ in
                let snapshot = reading.snapshot()
                let now = reading.workDate
                if sidebar {
                    HUDImportSummary(scan: snapshot, now: now, start: reading.started, hideNames: hideNames)
                } else if compact {
                    compactStatus(snapshot, now: now)
                } else {
                    content(snapshot, elapsed: max(0, Int(now.timeIntervalSince(reading.started))), now: now)
                }
            }
            .id(ObjectIdentifier(reading))
        }
    }

    private func compactStatus(_ scan: HUDReadProgress.Snapshot, now: Date) -> some View {
        let ratio = scan.fraction.flatMap { $0 < 1 ? $0 : nil }
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(scan.shortStage).fontWeight(.medium).layoutPriority(1)
                if let source = scan.source(hideNames: hideNames) {
                    Text(verbatim: source).foregroundStyle(.secondary).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                if let ratio {
                    Text(verbatim: String(Int(ratio * 100)) + "%").foregroundStyle(Palette.accent).layoutPriority(2)
                }
            }
            HUDReadBar(fraction: ratio, height: 3)
            HStack(spacing: 5) {
                if let seconds = scan.remaining(at: now) {
                    Text(Fmt.timeRemaining(Int(seconds)))
                        .layoutPriority(1)
                } else {
                    Text(tr("正在估算剩余时间…")).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let speed = scan.bytesPerSecond(at: now) {
                    Text(verbatim: HUDReadProgress.Snapshot.rateLabel(speed))
                }
                if let left = scan.bytesLeft {
                    Text(tr("剩余") + " " + size(left)).foregroundStyle(.secondary)
                } else if let pending = scan.pending, pending > 0 {
                    Text(tr("剩余 \(pending) 项")).foregroundStyle(.secondary)
                }
            }
        }
        .font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
        .padding(.horizontal, 10).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 14))
        .help(details(scan))
    }

    private func details(_ scan: HUDReadProgress.Snapshot) -> String {
        var lines = [title(scan)]
        if let source = scan.source(hideNames: hideNames) { lines.append(source) }
        if scan.bytesTotal > 0 { lines.append(size(scan.bytesDone) + " / " + size(scan.bytesTotal)) }
        if let pending = scan.pending, pending > 0 { lines.append(tr("剩余 \(pending) 项")) }
        if let oldest = scan.oldestLog { lines.append(tr("最早日志 \(date(oldest))")) }
        return lines.joined(separator: "\n")
    }

    private func content(_ scan: HUDReadProgress.Snapshot, elapsed: Int, now: Date) -> some View {
        // The underlying scan can be finishing deduplication or publishing
        // results after the last byte was read. Do not show a frozen 100%.
        let ratio = scan.fraction.flatMap { $0 < 1 ? $0 : nil }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title(scan)).font(.callout.weight(.semibold))
                Spacer(minLength: 4)
                if let ratio {
                    Text(verbatim: String(Int(100 * ratio)) + "%")
                        .font(.callout.weight(.semibold)).foregroundStyle(Palette.accent)
                }
            }
            HUDReadBar(fraction: ratio, height: 4)
            HStack(spacing: 5) {
                Image(systemName: "clock").foregroundStyle(.secondary)
                if let seconds = scan.remaining(at: now) {
                    Text(Fmt.timeRemaining(Int(seconds)))
                } else {
                    Text(tr("正在估算剩余时间…"))
                }
                Spacer(minLength: 2)
                Text(verbatim: String(format: "%02d:%02d:%02d", elapsed / 3600, elapsed / 60 % 60, elapsed % 60))
                    .foregroundStyle(.secondary)
            }
            if let left = scan.bytesLeft {
                HStack {
                    if let speed = scan.bytesPerSecond(at: now) {
                        Text(tr("平均处理速度") + " " + HUDReadProgress.Snapshot.rateLabel(speed))
                    }
                    Spacer()
                    Text(tr("剩余") + " " + size(left))
                }.foregroundStyle(.secondary)
            }
            if scan.bytesTotal > 0 || scan.pending != nil {
                HStack(spacing: 6) {
                    if scan.bytesTotal > 0 {
                        Text(verbatim: size(scan.bytesDone) + " / " + size(scan.bytesTotal))
                    }
                    Spacer(minLength: 2)
                    if let files = scan.files, let pending = scan.pending {
                        Text("\(files - pending) / \(files)")
                    } else if let pending = scan.pending, pending > 0 {
                        Text(tr("剩余 \(pending) 项"))
                    }
                }.foregroundStyle(.secondary)
            }
            let source = scan.source(hideNames: hideNames)
            if source != nil || scan.oldestLog != nil {
                HStack(spacing: 6) {
                    if let source { Text(verbatim: source).truncationMode(.middle) }
                    Spacer(minLength: 2)
                    if let oldest = scan.oldestLog {
                        Text(tr("最早日志 \(date(oldest))")).foregroundStyle(.secondary).layoutPriority(1)
                    }
                }
            }
        }
        .lineLimit(1).minimumScaleFactor(0.85)
        .font(.caption.monospacedDigit())
        .padding(10)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 11))
        .help(tr("日期按日志修改时间统计，核对大小包含缓存。完成前用量可能不完整。"))
    }

    private func title(_ scan: HUDReadProgress.Snapshot) -> String {
        switch scan.phase {
        case .discovering: return tr("正在查找历史记录")
        case .cached: return tr("正在核对缓存")
        case .checking:
            if let recent = scan.recentLog { return tr("正在核对日志 · \(date(recent))") }
            return tr("正在核对日志")
        case .merging: return tr("正在汇总用量")
        case .organizing: return tr("正在整理请求…")
        case .applying: return tr("正在更新本月费用")
        case .indexing:
            if let recent = scan.recentLog { return tr("历史记录已读至 \(date(recent))") }
            return tr("正在整理会话…")
        }
    }

    private func date(_ value: Date) -> String {
        value.formatted(.dateTime.year().month().day().locale(AppLanguage.displayLocale))
    }

    private func size(_ value: Int64) -> String {
        value.formatted(.byteCount(style: .file, spellsOutZero: false).locale(AppLanguage.displayLocale))
    }
}
