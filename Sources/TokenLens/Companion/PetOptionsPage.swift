import SwiftUI

/// Keep action frames and the focus clock out of the settings form. Only
/// the login switch needs to follow the asynchronous launch-agent state.
struct PetOptionsPage: View {
    let m: PetModel
    @ObservedObject var p: PetPreferences
    private enum Pane: CaseIterable {
        case life, display, work
        var title: String {
            switch self {
            case .life: tr("陪伴")
            case .display: tr("显示与动作")
            case .work: tr("工作与提醒")
            }
        }
    }
    @ViewState private var pane = Pane.life

    var body: some View {
        VStack(spacing: 0) {
            GlassSegments(tr("小绫"), selection: $pane, values: Pane.allCases) { $0.title }
                .fixedSize().padding(.vertical, 9)
            Form {
                switch pane {
                case .life: life
                case .display: appearance
                case .work: work
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .id(pane)
        }
    }

    @ViewBuilder private var life: some View {
        Section(tr("桌面伙伴")) {
            Toggle(tr("显示小绫"), isOn: Binding(get: { p.enabled }, set: { enabled in
                m.hidden = false
                p.enabled = enabled
                m.presentPet()
            }))
            Toggle(tr("仅在 ChatGPT 位于前台时显示"), isOn: $p.onlyFront)
            Toggle(tr("显示心情气泡"), isOn: $p.bubbles)
            Toggle(isOn: $p.chatter) {
                Text(tr("偶尔说句悄悄话"))
                Text(tr("只在空闲或工作节奏变化时出现。专注和等待确认时保持安静。"))
            }.disabled(!p.bubbles)
            Toggle(isOn: $p.keepsakes) {
                Text(tr("今日贴纸"))
                Text(tr("只在本机记下今天解锁的图案，不保存对话或项目名。"))
            }
        }
        Section(tr("指针互动")) {
            Toggle(tr("鼠标穿透"), isOn: $p.locked)
            Toggle(tr("跟随鼠标看向 16 个方向"), isOn: $p.follow).disabled(p.locked)
            Toggle(tr("扑指针"), isOn: $p.curious).disabled(p.locked)
            Toggle(isOn: $p.tug) {
                Text(tr("允许轻牵系统指针"))
                Text(tr("最多移动 15 点。专注、鼠标穿透或减弱动态效果开启时暂停。"))
            }.disabled(!p.curious || p.locked)
            Button(action: m.resetPosition) {
                Label(tr("恢复桌宠位置和鼠标交互"), systemImage: "scope")
            }
        }
    }

    @ViewBuilder private var appearance: some View {
        Section(tr("桌面显示")) {
            slider(tr("身高"), $p.scale, 90...360, "\(Int(p.scale)) pt")
            slider(tr("不透明度"), $p.alpha, 0.35...1, "\(Int((p.alpha * 100).rounded()))%")
        }
        Section(tr("动作与性能")) {
            Picker(tr("空闲动作"), selection: $p.tempo) {
                Text(tr("仅微动")).tag(0)
                Text(tr("舒缓")).tag(1)
                Text(tr("活泼")).tag(2)
            }
            slider(tr("播放速度"), $p.speed, 0.6...1.6, String(format: "%.1f×", p.speed))
            Toggle(tr("空闲时小步散步"), isOn: $p.wander)
            Toggle(tr("平滑过渡帧"), isOn: $p.inbetweens)
            Toggle(tr("爱心、音符与星光特效"), isOn: $p.fx)
            Toggle(isOn: $p.eco) {
                Text(tr("省电模式"))
                Text(tr("空闲时自动降帧。省电模式下播放动作最高 30 帧/秒。"))
            }
        }
    }

    @ViewBuilder private var work: some View {
        Section(tr("工作联动")) {
            PetLoginOption(m: m)
            Toggle(tr("在桌宠中显示用量和额度"), isOn: $p.lens)
            Toggle(tr("根据本地任务切换动作"), isOn: $p.events)
            Toggle(isOn: $p.prompts) {
                Text(tr("有问题或授权待处理时提醒我"))
                Text(tr("气泡只显示状态，不展示问题正文。"))
            }
        }
        Section {
            choice(tr("喝水提醒"), $p.remind, [0, 20, 30, 45, 60, 90]) { "\($0) " + tr("分钟") }
            choice(tr("低额度"), $p.low, [0, 5, 10, 15, 20, 30]) { "\($0)%" }.disabled(!p.lens)
            choice(tr("今日用量"), $p.budget, [0, 10, 50, 100, 500, 1000, 2500, 5000]) {
                Fmt.tokens($0 * 10_000) + " Token"
            }.disabled(!p.lens)
        } header: {
            Text(tr("提醒"))
        } footer: {
            Text(tr("用量与额度每天各提醒一次，仅在桌面显示。"))
        }
    }
    private func slider(_ label: String, _ data: Binding<Double>, _ limits: ClosedRange<Double>, _ caption: String) -> some View {
        LabeledContent(label) {
            Slider(value: data, in: limits).accessibilityLabel(label).frame(maxWidth: 285)
            Text(caption).monospacedDigit().frame(width: 62, alignment: .trailing)
        }
    }
    private func choice(_ name: String, _ value: Binding<Int>, _ options: [Int], label: @escaping (Int) -> String) -> some View {
        Picker(name, selection: value) {
            ForEach(options, id: \.self) { n in Text(n == 0 ? tr("关闭") : label(n)).tag(n) }
        }
    }
}

private struct PetLoginOption: View {
    @ObservedObject var m: PetModel
    var body: some View {
        Toggle(tr("随 ChatGPT 启动 Token Lens"), isOn: Binding(get: { m.autoStart }, set: { m.changeLogin($0) }))
            .disabled(m.test || m.updatingLogin)
        if !m.error.isEmpty { Text(m.error).foregroundStyle(.secondary) }
    }
}
