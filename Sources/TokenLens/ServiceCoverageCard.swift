import SwiftUI

struct ServiceCoverageCard: View {
    let provider: HomeProvider
    let showSources: () -> Void
    @Environment(UsageStore.self) private var store

    var body: some View {
        let google = provider == .antigravity
        let source = store.sources.first { $0.client == (google ? .antigravity : .harness) }
        GlassCard(padding: 10, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: google ? Client.antigravity.symbol : Vendor.deepseek.symbol)
                    .foregroundStyle(google ? Vendor.google.color : Vendor.deepseek.color)
                Text(google ? "Antigravity 客户端" : "DeepSeek 模型").font(.mono(12, weight: .semibold))
                Spacer(minLength: 4)
                Button(action: showSources) { Label("数据源", systemImage: "folder") }
                    .controlSize(.small)
            }
            if google, let snapshot = store.antigravityQuota, !snapshot.buckets.isEmpty {
                AntigravityQuotaRows(snapshot: snapshot)
            } else if google {
                Text(source?.enabled == false ? "本地扫描已关闭，可在数据源中启用。" :
                    source?.events == 0 ? "尚未读到有 Token 计数的请求。可在数据源中查看扫描位置和 CLI 记录方法。" :
                    "汇总此客户端调用的所有模型；下方金额为 API 等价估算。")
                    .font(.mono(10.5)).foregroundStyle(.secondary)
            } else {
                Text("汇总 Harness、Claude Code 等客户端调用的 DeepSeek 模型。账户余额可在数据源中查询。")
                    .font(.mono(10.5)).foregroundStyle(.secondary)
            }
        }
    }
}


struct AntigravityQuotaRows: View {
    let snapshot: AntigravityQuota
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(snapshot.buckets.prefix(compact ? 2 : snapshot.buckets.count)) { bucket in
                HStack(spacing: 6) {
                    Text(bucket.id).lineLimit(1).truncationMode(.middle)
                    RollingNumber(bucket.readout, value: bucket.fraction ?? bucket.amount).fontWeight(.semibold)
                    Spacer(minLength: 0)
                    if !compact, let date = bucket.reset {
                        Text("重置 " + date.formatted(.dateTime.month().day().hour().minute())).foregroundStyle(.secondary)
                    }
                }.font(.mono(11))
            }
            Text("CLI 官方快照 · " + snapshot.observed.formatted(date: .abbreviated, time: .shortened))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
