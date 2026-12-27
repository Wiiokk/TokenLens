import SwiftUI
import UniformTypeIdentifiers

struct WeeklyReportSheet: View {
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @ViewState private var privacy = ReportPrivacy()
    @ViewState private var error: String?
    @ViewState private var saved = false
    @ViewState private var report: WeeklyReport?

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(tr("你的用量周报")).font(.mono(17, weight: .semibold))
                Spacer()
                Button(tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 15) {
                Toggle(tr("项目名称"), isOn: $privacy.projects).interactionMotion(value: privacy.projects)
                Toggle(tr("会话标题"), isOn: $privacy.sessions).interactionMotion(value: privacy.sessions)
                Toggle(tr("金额"), isOn: $privacy.amounts).interactionMotion(value: privacy.amounts)
                Spacer()
                Button(tr("保存 PNG…"), action: save).buttonStyle(.glassProminent).disabled(report == nil)
                    .help(tr("图片保存在本机，不含文件路径或对话正文"))
            }.font(.mono(11)).toggleStyle(.checkbox)
            if let report {
                ScrollView {
                    WeeklyReportCard(presentation: ReportPresentation(report: report, privacy: privacy), dark: scheme == .dark)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .padding(.bottom, 6)
                }
            } else {
                LensLoadingStatus(tr("正在生成周报…")).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if saved {
                Text(tr("已保存")).font(.mono(10)).foregroundStyle(Palette.accent)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(18).frame(width: 780, height: 690)
        .onChange(of: privacy) { _, _ in saved = false }
        .task(id: store.analysisGeneration) {
            guard report == nil, store.appliedRevision == store.revision else { return }
            let loadStarted = LensWorkClock()
            defer { LensLoadClock.finish(tr("正在生成周报…"), since: loadStarted) }
            guard let current = await store.weeklyReport(), !Task.isCancelled else { return }
            report = current
        }
        .alert(tr("无法保存周报"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("好")) { error = nil }
        } message: { Text(error ?? "") }
    }

    private func save() {
        guard let frozen = report else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = tr("TokenLens-周报-\(frozen.generatedAt.formatted(.iso8601.year().month().day().dateSeparator(.dash))).png")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ReportRenderer.png(report: frozen, privacy: privacy, dark: scheme == .dark).write(to: url, options: .atomic)
            saved = true
        } catch { self.error = error.localizedDescription }
    }
}

enum ReportRenderer {
    @MainActor static func png(report: WeeklyReport, privacy: ReportPrivacy, dark: Bool) throws -> Data {
        let presentation = ReportPresentation(report: report, privacy: privacy)
        return try WeeklyReportCard(presentation: presentation, dark: dark)
            .environment(\.colorScheme, dark ? .dark : .light)
            .renderedPNG(opaque: true)
    }
}

struct WeeklyReportCard: View {
    let presentation: ReportPresentation
    let dark: Bool
    private var report: WeeklyReport { presentation.report }
    private var ink: Color { dark ? Color(hex: 0xECF0F8) : Color(hex: 0x182335) }
    private var muted: Color { dark ? Color(hex: 0x9BAAC1) : Color(hex: 0x52637A) }
    private var accent: Color { dark ? Color(hex: 0x78AEFF) : Color(hex: 0x2464D6) }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("TOKEN LENS").font(.system(size: 12, weight: .bold, design: .monospaced)).tracking(3).foregroundStyle(accent)
                    Text(tr("活跃 \(report.days.filter { $0.tokens > 0 }.count) 天 · \(report.milestoneCount) 个项目里程碑"))
                        .font(.system(size: 22, weight: .semibold))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 5) {
                    Text(report.scope).font(.system(size: 12, weight: .semibold, design: .monospaced))
                    Text(report.interval.start.formatted(.dateTime.month().day()) + " — "
                         + report.interval.end.formatted(.dateTime.month().day()))
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(muted)
                }
            }
            Rectangle().fill(accent.opacity(0.35)).frame(height: 1)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("总用量 / TOKENS")).font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(muted)
                    Text(Fmt.tokens(report.totals.total)).font(.system(size: 38, weight: .semibold, design: .monospaced)).tracking(-2)
                    Text(report.comparison).font(.system(size: 11, design: .monospaced)).foregroundStyle(accent)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 9) {
                    reportStat(tr("请求"), tr("\(report.totals.requests) 次"))
                    reportStat(tr("缓存读取占输入"), report.totals.input + report.totals.cacheWrite + report.totals.cacheRead > 0 ? Fmt.percent(report.totals.hitRate) : "—")
                    if report.previous.promptSum > 0 && report.totals.promptSum > 0 {
                        reportStat(tr("命中率变化"), String(format: tr("%+.1f 个百分点"), locale: AppLanguage.displayLocale, 100 * (report.totals.hitRate - report.previous.hitRate)))
                    } else if let hour = report.busiestHour { reportStat(tr("最活跃时段"), String(format: "%02d:00–%02d:00", hour, hour + 1)) }
                    if let money = presentation.money { reportStat(tr("API 等价"), money) }
                }
            }
            dailyChart
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
                    sectionLabel(tr("主要项目"), english: "PROJECTS")
                    if presentation.projectLines.isEmpty { Text(tr("暂无项目记录")).foregroundStyle(muted) }
                    ForEach(Array(presentation.projectLines.enumerated()), id: \.offset) { _, line in
                        Text(line).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 10) {
                    sectionLabel(tr("主要会话"), english: "SESSIONS")
                    if presentation.sessionLines.isEmpty { Text(tr("暂无会话记录")).foregroundStyle(muted) }
                    ForEach(Array(presentation.sessionLines.enumerated()), id: \.offset) { _, line in
                        Text(line).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.font(.system(size: 11, design: .monospaced))
            VStack(alignment: .leading, spacing: 12) {
                sectionLabel(tr("模型构成"), english: "MODELS")
                ForEach(Array(report.models.enumerated()), id: \.offset) { index, model in
                    HStack(spacing: 10) {
                        Text(model.name).frame(width: 190, alignment: .leading).lineLimit(1).truncationMode(.middle)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(ink.opacity(0.05))
                                Capsule().fill(index == 0 ? accent : accent.opacity(0.45))
                                    .frame(width: geo.size.width * Double(model.tokens) / Double(max(1, report.totals.total)))
                            }
                        }.frame(height: 6)
                        Text(Fmt.percent(Double(model.tokens) / Double(max(1, report.totals.total)), digits: 1))
                            .frame(width: 60, alignment: .trailing).foregroundStyle(muted)
                    }.font(.system(size: 10, design: .monospaced))
                }
            }
            Rectangle().fill(ink.opacity(0.1)).frame(height: 1)
            VStack(alignment: .leading, spacing: 5) {
                Text(tr("仅统计本机可读记录 · 用量包含缓存与后台记录 · API 等价金额并非订阅账单"))
                if report.directWebCalls > 0 {
                    let verifiedFee = Fmt.billingMoney(Double(report.directWebCalls) * PriceBook.deepSeekSearchRate, currency: .cny)
                    Text(tr("独立搜索与抓取 · 已核对 \(report.directWebCalls) 次") + (presentation.privacy.amounts ? " · " + verifiedFee : ""))
                }
                Text(tr("生成于 ") + report.generatedAt.formatted(.dateTime.year().month().day().hour().minute())
                     + " · " + TimeZone.current.identifier)
            }.font(.system(size: 9, design: .monospaced)).foregroundStyle(muted)
        }
        .padding(30).frame(width: 730, alignment: .leading)
        .foregroundStyle(ink)
        .background {
            ZStack {
                dark ? Color(hex: 0x111B2C) : Color(hex: 0xF7F9FE)
                LinearGradient(colors: [accent.opacity(0.09), .clear], startPoint: .topTrailing, endPoint: .bottomLeading)
            }
        }
    }

    private var dailyChart: some View {
        let peak = max(1, report.days.map(\.tokens).max() ?? 1)
        return VStack(alignment: .leading, spacing: 10) {
            sectionLabel(tr("每日用量"), english: "DAILY")
            HStack(alignment: .bottom, spacing: 16) {
                ForEach(Array(report.days.enumerated()), id: \.offset) { _, day in
                    VStack(spacing: 8) {
                        Text(Fmt.tokens(day.tokens)).font(.system(size: 9, design: .monospaced)).foregroundStyle(muted)
                        Rectangle().fill(accent.opacity(0.8))
                            .frame(height: Double(day.tokens) / Double(peak) * 88)
                            .frame(height: 88, alignment: .bottom)
                        Text(day.date.formatted(.dateTime.month().day())).font(.system(size: 9, design: .monospaced)).foregroundStyle(muted)
                    }.frame(maxWidth: .infinity)
                }
            }
        }.padding(16).background(ink.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }
    private func reportStat(_ label: String, _ value: String) -> some View {
        HStack(spacing: 14) {
            Text(label).foregroundStyle(muted)
            Text(value).fontWeight(.semibold)
        }.font(.system(size: 11, design: .monospaced))
    }
    private func sectionLabel(_ text: String, english: String) -> some View {
        HStack(spacing: 8) {
            Text(text).fontWeight(.semibold)
            Text(english).tracking(1).foregroundStyle(muted)
        }.font(.system(size: 10, design: .monospaced))
    }
}
