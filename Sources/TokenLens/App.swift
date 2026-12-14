import SwiftUI
import Charts

@main
struct Entry {
    static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--render-icon"), i + 1 < args.count {
            MainActor.assumeIsolated { IconRenderer.render(to: URL(fileURLWithPath: args[i + 1])) }
            return
        }
        TokenLensApp.main()
    }
}

struct TokenLensApp: App {
    @ViewState private var store = UsageStore()

    var body: some Scene {
        Window("Token Lens", id: "main") {
            RootView().environment(store)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1340, height: 920)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .newItem) {
                Button("刷新数据") { Task { await store.reload() } }
                    .keyboardShortcut("r")
            }
        }

        MenuBarExtra {
            MenuBarPanel().environment(store)
        } label: {
            Image(systemName: "chart.bar.xaxis")
            Text(store.menuBarTitle)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuBarPanel: View {
    @Environment(UsageStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let t = store.today
        let (number, unit) = Fmt.compactParts(Double(t.total))
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                AppIconView().frame(width: 22, height: 22)
                Text("今天").font(.system(size: 13, weight: .semibold))
                Spacer()
                if let u = store.lastUpdated {
                    Text(u.formatted(date: .omitted, time: .shortened)).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(number).font(.system(size: 40, weight: .semibold))
                    .contentTransition(.numericText(value: Double(t.total)))
                Text(unit.isEmpty ? "tokens" : unit).font(.system(size: 18, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("≈ " + Fmt.usd(t.cost)).font(.system(size: 13, weight: .semibold).monospacedDigit())
                    Text("命中率 " + Fmt.percent(t.hitRate)).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("近 7 天").font(.system(size: 11)).foregroundStyle(.secondary)
                Chart(store.lastWeek) { b in
                    BarMark(x: .value("日", b.date, unit: .day), y: .value("Token", b.totals.total), width: .ratio(0.55))
                        .cornerRadius(3)
                        .foregroundStyle(Calendar.current.isDateInToday(b.date) ? Palette.accent : Palette.accent.opacity(0.4))
                }
                .chartYAxis(.hidden)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                    }
                }
                .frame(height: 70)
            }

            HStack(spacing: 8) {
                Button {
                    openWindow(id: "main")
                    NSApp.activate()
                } label: {
                    Label("打开 Token Lens", systemImage: "macwindow").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)

                Button {
                    Task { await store.reload() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .symbolEffect(.rotate, options: .repeat(.continuous), isActive: store.isLoading)
                }
                .buttonStyle(.glass)

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                }
                .buttonStyle(.glass)
                .help("退出")
            }
            .controlSize(.large)
        }
        .padding(16)
        .frame(width: 300)
    }
}
