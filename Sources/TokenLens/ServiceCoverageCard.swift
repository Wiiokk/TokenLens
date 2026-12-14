import SwiftUI

struct AntigravityAllowance: View {
    var showsHistory = true
    @ViewState private var historyVisible = false
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: "gauge.with.dots.needle.50percent").foregroundStyle(Vendor.google.color)
                Text("Antigravity 额度").font(.mono(12, weight: .semibold))
                Spacer(minLength: 4)
                if showsHistory && settings.antigravityEnabled {
                    Button { historyVisible = true } label: { Image(systemName: "clock.arrow.circlepath") }
                        .buttonStyle(.borderless).help("查看额度时间线").accessibilityLabel("额度时间线")
                }
                if settings.antigravityEnabled {
                    Button { Task { await store.refreshAntigravityQuota() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }.buttonStyle(.borderless).disabled(store.readingAntigravityQuota || store.isDemo)
                        .accessibilityLabel("刷新 Antigravity 额度")
                }
            }
            if let snapshot = store.antigravityQuota {
                ForEach(snapshot.buckets) { bucket in
                    HStack {
                        Text(bucket.label).fontWeight(.medium)
                        Spacer()
                        if bucket.isExpired(at: .now) { Text("已过重置时间") }
                        else { RollingNumber(bucket.readout, value: bucket.fraction ?? bucket.amount) }
                    }.font(.mono(11))
                    if !bucket.disabled, !bucket.isExpired(at: .now), let fraction = bucket.fraction {
                        MeterBar(fraction: fraction, color: Vendor.google.color, height: 3)
                    }
                    if let date = bucket.reset {
                        Text("重置 " + date.formatted(.dateTime.month().day().hour().minute()))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if snapshot.buckets.isEmpty { Text("此账户未返回额度窗口").font(.caption) }
                Text([snapshot.sourceLabel, snapshot.observed.formatted(date: .abbreviated, time: .shortened),
                      snapshot.isStale(at: .now) ? "历史读数" : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            } else if store.antigravityQuotaError == nil {
                Text(settings.antigravityEnabled ? "正在读取账户额度…" : "Antigravity 数据源已关闭")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error = store.antigravityQuotaError {
                Text(error).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .lensSheet(isPresented: $historyVisible) { QuotaHistoryView(provider: .antigravity) }
        .task(id: store.antigravityRefreshInput) { await store.observeAntigravityQuota() }
    }
}
