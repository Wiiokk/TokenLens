import SwiftUI

/// Kept in Settings so dashboards can show readings and actions without permanent footnotes.
struct UsageGuide: View {
    private struct Topic {
        let title: String
        let symbol: String
        let entries: [(String, String)]
    }

    private static let topics = [
        Topic(title: tr("统计范围"), symbol: "chart.bar", entries: [
            (tr("菜单栏与首页"), tr("菜单面板的品牌图标切换今日、近 7 天、实时速率与额度。系统菜单栏上的用量数字和本月预算汇总全部来源。运行中的会话列表显示所有已接入的会话。")),
            (tr("来源与模型"), tr("Antigravity 按客户端汇总它调用的各家模型。ChatGPT、Claude 和 DeepSeek 按模型厂商筛选。请求详情同时列出客户端和模型。")),
            (tr("Token 构成"), tr("新输入、缓存读取、缓存写入和输出按账本分项统计。缓存读取已从新输入中分出，思考 Token 已包含在输出中。Claude Code 按消息标识、Codex 按响应标识去重。Claude 的压缩和后台用量用累计值与已记录响应的差额补回，缺少下一条累计时暂按上下文与摘要估算。")),
            (tr("区间比较"), tr("变化量与上一等长区间比较。基期为零时显示「新增」。")),
        ]),
        Topic(title: tr("额度与预测"), symbol: "gauge.with.dots.needle.50percent", entries: [
            (tr("实测剩余"), tr("账户返回的额度按窗口和重置时间展示。「账户直读」来自主动核对，「本机快照」来自会话日志。在额度卡点「详情」可核对实测、校准和重置时刻。")),
            (tr("每周剩余"), tr("「实测」表示当前使用账户或会话快照。积累样本时，提示每 12 秒轮换一次，得到结果后淡出。日均或每小时可用的比例按剩余额度和距重置的时间均摊，供安排用量参考。「预估」旁的实测值可用来和当前估算比较，校准段数表示用于估算的有效用量区间数。")),
            (tr("本机估余"), tr("≈ 表示估算。Token Lens 在同一账户和额度周期内，寻找模型、缓存和输出构成相近的用量，用后续实测检验消耗率。近期规律更可靠时会提高它的权重，估算持续偏离时则向实测靠拢。")),
            (tr("小数的精度"), tr("点「每周剩余」可以对照实测和预估，查看计入的请求、校准区间和回测偏差。实测消耗 1 至 2 个百分点、且有足够的同类请求后，估余按已确认的新增用量显示到一位小数。开启 Boost 后，Codex 每周估余可显示两位小数，随可归属的新用量和额度读数重算，可向上或向下修正。小数位数表示显示分辨率，实际误差受官方整数读数限制。相同的整数回报会保留已有校准。后续实测可提高或降低估算权重。切换模型、缓存构成变化或在其他设备上使用，都可能影响误差。")),
            (tr("消耗速度"), tr("「通用 → 首页 → 额度趋势」默认根据请求或额度读数的间隔选择时长。常规短期为 1–5 分钟，长期为 10–60 分钟。同一额度池同时有 5 小时和每周额度时，前者显示短期，后者显示长期。只有一个窗口且两种时段都可用时，每分钟轮换一次。也可固定看短时或长时。图中前 6 根灰柱和后 6 根彩柱分别表示前半段和后半段。悬停或点开可查看实际时长、来源和原值。普通模式至少观察 1 分钟，每分钟更新同一时段的图，Boost 每 5 秒更新。两种模式都每 30 秒逐根扫描一次。有用量的柱子依次压短、弹起、落回原位，不闪白。两侧都有用量的单个零值用浅色短柱标记，连续空档不补，原始用量和预测不变。记录不足时显示沙漏，切换时段不影响用尽时间。")),
            (tr("短任务"), tr("「加快」「平稳」「放缓」比较前后两段的用量，沙漏表示样本还不够。账户额度读数变化不足时，小图先显示同一 Codex 账户已确认的本机 Token 用量。悬停或点开可查看计算依据。预计用尽时间只按实测额度推算。")),
            (tr("约多久后用尽"), tr("Codex 在近两分钟内有已归属账户的用量时，按同一额度周期的实测消耗速度推算。每周额度优先使用近 30 分钟的加权速度。历史较短时，至少有一分钟的连续读数且额度多次明确变化才会提前估时。其他额度池使用近期实测增长作为活动依据。空闲或样本不足时隐藏预测，剩余额度仍可查看。")),
            (tr("重置与累计"), tr("额度时间线按账户、额度池和窗口累计观测到的消耗与补回，单位为百分点。到期换周期和提前恢复分别标示。账户确认提前重置后，旧窗口迟到的日志不再计入新周期。点击额度时间线中的「变动记录」可核对补回量、时间和依据。两次采样之间的消耗可能无法观测。")),
            (tr("重置卡与点数"), tr("官方给出兑换状态时，记录为「官方已兑换」。一张仍有效的卡从库存消失，同时额度在到期前恢复，可记为「疑似用卡」。后续收到回执会更新这张卡的状态。其他恢复按窗口记录，使用点数余额单独统计。")),
            (tr("聊天与 Codex"), tr("在 Codex 中切换登录后，Token Lens 会根据本机活动复核账户。点额度旁的账户名可查看上次实测、修改昵称和颜色。若已确认聊天与 Codex 共用额度，可在该账户的编辑菜单中标记共享。独立上报的额度池始终分开显示。无法用本机请求解释的额外消耗不参与校准。")),
            (tr("Claude 套餐"), tr("展开详情可查看账户单独上报的 Opus 和 Sonnet 周限额。连接 claude.ai 后优先显示返回的官方窗口，其余窗口标出估算或手动校准来源。可从 Claude 的 /usage 或账户用量页读取手动校准值。自动模式读取本机套餐和订阅起始日期，账单周期由账单日划分。实际月费可在「通用」填写。")),
        ]),
        Topic(title: tr("实时速率与 Boost"), symbol: "waveform.path.ecg", entries: [
            (tr("速率箭头"), tr("数字是最近 15 分钟的平均 Token/分钟。与 3 分钟前、6 分钟前的同口径均值比较，两段都上升超过 5% 显示红色 ↑，两段都下降超过 5% 显示绿色 ↓。其余情况显示灰色 →。旁边的小图展示近一小时各分钟的用量。")),
            ("Boost", tr("在首页开启 Boost 可查看新写入的 Token 与最近请求，也可限定项目。客户端写入记录后数字才会增长，部分客户端在请求结束时才写入。")),
            (tr("等待确认"), tr("首页或菜单栏出现「等你确认」时可点开会话。「回到 Codex」打开客户端作答。执行分析里的「提问与审批记录」只收录已结束的区间。Codex 从提问或权限申请计时，直到收到回复或请求结束。Antigravity 使用确认状态回调。Claude 的「至回报」从权限通知计到下一次工具批次或会话回报，可能包含执行时间。可在「通用」开启提醒，在「数据源」接入审批回调。")),
        ]),
        Topic(title: tr("费用、价格与预算"), symbol: "chart.line.uptrend.xyaxis", entries: [
            (tr("API 等价金额"), tr("按模型、Token 分项和适用单价换算本机用量，订阅费单独展示。「已计」表示仅汇总有价格的部分，「未定价」表示金额尚无依据。缓存节省按相应输入与缓存价格之差计算。")),
            (tr("价格与账单"), tr("「价格」中的单价按每百万 Token 计。在线查价更新标准 API 价，本地自定义规则优先。各模型可有独立的长上下文或时段价。缓存写入时长不明且两档都有价格时，请求详情会显示费用范围。")),
            (tr("预算与费用构成"), tr("月预算覆盖全部来源，按录入币种保存，随显示币种换算。费用构成按可核对的收费分项拆分，联网搜索等按次数计价的项目单独列出。")),
            (tr("模型试算"), tr("模型试算沿用所选请求的输入、缓存和输出构成，按目标模型已知单价重算。两边都有报价的实测请求进入比较，工具费和快速模式加价另计。调价影响按两个报价版本及同一汇率重算。")),
        ]),
        Topic(title: tr("分析图与导出"), symbol: "point.3.connected.trianglepath.dotted", entries: [
            (tr("用量流向"), tr("从项目沿流带查看模型及输入、缓存、输出的构成。悬停高亮，点击锁定，清除筛选可返回全部。流带显示选中分项的贡献，关联记录显示整条请求的用量。")),
            (tr("区间用量与额度时间线"), tr("首页「累计用量」同时显示累计曲线和分时新增小柱。点击图表右上角可在累计与每小时或每日新增之间切换。悬停用量构成圆环或对应行可查看各类 Token 占比。累计图、新增图与额度时间线支持悬停查看、单击固定和左右键逐点浏览，Esc 解除固定。")),
            (tr("会话与执行"), tr("展开会话时间轴后，拖选时段可放大，左右键逐请求查看。上下文压缩只标记有记录的事件。并行活动的持续时间可能重叠，执行乐谱按首项活动的开始时间至末项活动的结束时间绘制。轨道空白表示该时段缺少此类活动的记录。首 Token 等待按轮次统计。跨出筛选区间的轮次只统计范围内用量。")),
            (tr("代理与工具"), tr("代理的「含子级」已经包含自己的用量，父子两级的合计会重叠。命令非零退出、编辑活动和缺失记录分别标注。小样本指标只描述本次记录，任务难度也会影响比较。Claude 权限等待从通知计到工具或会话回报，可能包含执行时间。")),
            (tr("项目与回放"), tr("同一仓库的工作树自动合并。星图面积表示 Token，颜色表示主要模型，连线表示同日活跃。活跃时段按本地时间分桶，点击日期可回放当天记录。请求表支持拖动表头边缘调整列宽，右键选择显示列。")),
            (tr("导出"), tr("周报预览可分别开启项目名、会话标题和金额，再保存 PNG。导出的图会附带日期、来源及必要的统计口径，便于独立阅读。")),
        ]),
        Topic(title: tr("数据源与外观"), symbol: "externaldrive", entries: [
            ("Claude", tr("Claude Code 自动发现默认目录、~/.config/claude、CLAUDE_CONFIG_DIR 及 Cowork 任务。网页与 App 对话可在连接 claude.ai 后另行启用，按文字长度估算，只保存数字与标题。此项计数不含系统提示，套餐额度与价值比较只使用 Claude Code。")),
            (tr("Codex、Antigravity 与 DeepSeek"), tr("Codex 可选读压缩日志。Antigravity 扫描桌面端、IDE 和 CLI，只将有明确 Token 读数的请求纳入账本。DeepSeek Harness 支持根目录或 sessions 目录及 DSH_HOME，压缩日志需要 zstd。")),
            (tr("DeepSeek 余额"), tr("本机用量无需密钥。余额查询使用 DeepSeek 的账户接口，密钥保存在 macOS 钥匙串。")),
            (tr("动态效果与材质"), tr("界面默认使用原生 Liquid Glass。在「外观」里可切换到轻量半透明面板。系统「减少透明度」开启时，面板使用实色。窗口通透度控制桌面背景的可见程度。首次切换或展开时播放短动画，连续来回操作同一处直接切换。状态条直接显示最新值。低电量和系统「减少动态效果」会关闭交互动效。")),
        ]),
    ]

    @ViewState private var selected: String? = topics[0].title

    var body: some View {
        HStack(spacing: 0) {
            List(selection: $selected) {
                ForEach(Self.topics, id: \.title) { topic in
                    Label(topic.title, systemImage: topic.symbol).tag(topic.title)
                }
            }
            .listStyle(.sidebar)
            .frame(width: 166)
            .accessibilityLabel(tr("说明主题"))
            Divider()
            let topic = Self.topics.first { $0.title == selected } ?? Self.topics[0]
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(topic.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    ForEach(topic.entries, id: \.0) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.0).font(.headline).accessibilityAddTraits(.isHeader)
                            Text(entry.1).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(22)
                .textSelection(.enabled)
            }
            .id(topic.title)
            .transition(.opacity)
            .interactionMotion(value: topic.title)
        }
    }
}
