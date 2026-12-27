import SwiftUI

/// Only mount the one-second readout for a qualifying long job. This also
/// keeps the hidden rolling summary out of the update path during the import.
struct SidebarReadingSummary: View {
    @Environment(UsageStore.self) private var store
    @AppStorage(HUDOptions.defaultsKey, store: AppPreferences.defaults) private var preferences = Data()

    var body: some View {
        let monitor = store.readMonitor
        if monitor.isShowingProgress {
            let options = HUDOptions.decode(preferences)
            if options.interaction.sidebarImport {
                HUDReadProgressCard(store: store, hideNames: options.hideNames, preferLedger: true, sidebar: true)
            } else {
                SidebarSummary().environment(\.boostCounting, store.boost.enabled)
            }
        } else {
            SidebarSummary().environment(\.boostCounting, store.boost.enabled)
        }
    }
}

extension HUDReadProgress.Snapshot {
    static func rateLabel(_ rate: Double) -> String {
        guard rate > 0, rate.isFinite else { return "—" }
        if rate >= 1_000_000 {
            return String(format: rate >= 100_000_000 ? "%.0f MB/s" : "%.1f MB/s", rate / 1_000_000)
        }
        if rate >= 1_000 { return String(format: "%.0f KB/s", rate / 1_000) }
        return String(format: "%.0f B/s", rate)
    }

    var shortStage: String {
        switch phase {
        case .cached: tr("核对缓存")
        case .checking: tr("核对日志")
        case .merging: tr("汇总用量")
        case .indexing: tr("整理会话")
        case .discovering: tr("查找记录")
        case .organizing: tr("整理请求")
        case .applying: tr("更新费用")
        }
    }
}

struct HUDImportSummary: View {
    let scan: HUDReadProgress.Snapshot
    let now: Date
    let start: Date
    let hideNames: Bool

    private var percentage: Double? { scan.fraction.flatMap { $0 < 1 ? $0 : nil } }
    private var source: String? { scan.source(hideNames: hideNames) }
    private var rate: String? { scan.bytesPerSecond(at: now).map(HUDReadProgress.Snapshot.rateLabel) }
    private var remaining: String? { scan.bytesLeft.map(size) }
    private var eta: String? {
        guard let seconds = scan.remaining(at: now) else { return nil }
        return Fmt.timeRemaining(Int(seconds))
    }
    private var elapsed: String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
    private func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file, spellsOutZero: false).locale(AppLanguage.displayLocale))
    }
    private var detail: String {
        var lines = [scan.shortStage + " · " + elapsed]
        if let percentage { lines.append(String(Int(percentage * 100)) + "%") }
        if let source { lines.append(source) }
        if let rate { lines.append(tr("平均处理速度") + " " + rate) }
        if let remaining { lines.append(tr("剩余") + " " + remaining + " / " + size(scan.bytesTotal)) }
        if let pending = scan.pending { lines.append(tr("剩余 \(pending) 项")) }
        if let eta { lines.append(eta) }
        lines.append(tr("日期按日志修改时间统计，核对大小包含缓存。完成前用量可能不完整。"))
        return lines.joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "tray.and.arrow.down.fill").foregroundStyle(Palette.accent)
                Text(scan.shortStage).fontWeight(.semibold)
                Spacer(minLength: 0)
                if let percentage {
                    Text(verbatim: "\(Int(percentage * 100))%").foregroundStyle(Palette.accent)
                        .font(.mono(13, weight: .semibold)).layoutPriority(1)
                } else { Text(elapsed).font(.mono(10)).foregroundStyle(.secondary) }
            }.font(.system(size: 12))
            HUDReadBar(fraction: percentage, height: 4)
            HStack(spacing: 4) {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(verbatim: source ?? tr("本机用量")).truncationMode(.middle)
            }
            if rate != nil || remaining != nil || scan.pending != nil {
                HStack(spacing: 3) {
                    if let rate { Text(verbatim: rate).fontWeight(.medium) }
                    else if let total = scan.files, let pending = scan.pending {
                        Text(verbatim: "\(max(0, total - pending))/\(total)")
                    } else if percentage != nil { Text(verbatim: elapsed) }
                    Spacer(minLength: 0)
                    if let remaining {
                        Text(tr("剩余") + " " + remaining).foregroundStyle(.secondary)
                    } else if let pending = scan.pending { Text(tr("剩余 \(pending) 项")) }
                }
            }
            HStack(spacing: 4) {
                Image(systemName: "clock")
                Text(eta ?? tr("正在估算剩余时间…"))
                Spacer(minLength: 0)
            }.foregroundStyle(.secondary)
        }
        .font(.system(size: 11, weight: .regular).monospacedDigit())
        .lineLimit(1).minimumScaleFactor(0.8).padding(10)
        .lensSurface(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .help(detail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(detail)
        .transaction { $0.animation = nil }
    }
}
