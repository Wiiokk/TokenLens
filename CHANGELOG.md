# Token Lens · 0.25.0

[English](#en) · [简体中文](#zh) · [한국어](#ko) · [日本語](docs/guide.ja.md) · [Español](docs/guide.es.md) · [Français](docs/guide.fr.md) · [Deutsch](docs/guide.de.md) · [Português (Brasil)](docs/guide.pt-BR.md)

[Download 0.25.0](https://github.com/Wiiokk/TokenLens/releases/tag/v0.25.0) · [Video chapters](docs/watch.en.md) · [视频章节](docs/watch.zh-CN.md)

<a id="en"></a>
## Changelog

### 0.25.0 · Build 83 · 2026-12-27

- **On your desktop** the HUD opens from the notch or a capsule. Set Liquid Glass, lighting and alert duration in Settings. Ling has a permanent home in the sidebar.
- **In your ledger** follow usage through sessions, turns and tools. Compare model prices without resending a request. Encrypted local chat retention is optional.
- **In Usage Flow** pinning cache reads could stall the whole window. The graph now has a stable layout and a regression test that loads the graph into a native Mac panel and changes its selection.
- **Across eight languages** Ling’s controls, quota pace, session charts and cost comparisons have clearer labels and more room. We refreshed the guides and added a chapter index to the Mac recordings.

#### Changes included since 0.24.0

##### Build 82

- Import and analysis timers pause while the Mac sleeps. Time asleep no longer triggers a long-import notice or inflates the next scan interval.
- Quota calculations reuse the sorted receipts for each account in a ledger snapshot. Live corrections, expiry and attribution are checked on every update.
- Local diagnostics use stable quota state codes across languages, distinguishing sampling, shared usage and retained estimates.

##### Build 81

- Restored build 76’s black notch, opening and closing curves, text movement, and return bounce. Reversals continue from the visible shape. Floating capsules keep their separate transition.
- The edge glow and quota chart scan vary their speed gently. Progress and countdowns still reflect actual values.

##### Build 80

- The notch stretches into the panel and springs back when you move the pointer away. The dark edge follows the camera outline and stays off displays without a notch.
- The lower edge springs back as the panel opens. Text and buttons stay in place. Turn off **Stronger panel rebound** in Settings → Desktop HUD → Appearance for the gentler motion from build 78.
- The light returns from left to right after the panel closes. Adjust the 1.8-second default in Settings → Desktop HUD → Lighting.

##### Build 79

- **Notifications**. A child session replaying its parent’s history could interrupt the parent or count its requests twice. Token Lens now skips that history and gives failures and interruptions eight seconds to recover. Questions, approvals and completed replies still arrive immediately.
- **Glass pill**. Alerts widen to fit the project name before the close button and its timer separate. Opening the panel or returning from Show Desktop preserves the active notification.
- **Desktop HUD**. Configure idle and active lighting separately. A rolling 60-second cumulative line sits beside today’s total, newly recorded tokens and the 15-minute average. Small incremental reads stay in the background.
- **Workspace**. Find tasks and messages under Agents, and the timeline, usage table and chat archive under Sessions. Configure the HUD and companion in Settings. The companion can now collect daily stickers and react to changes in your work.
- **Boost**. Kept amber readings and a brief pulse. The total switches format without overlapping digits. Other controls keep the system accent. Reduced repeated sorting, merging and view updates.

##### Build 76

- The HUD opens from its dock and folds back into it. Click a provider to switch. The glow stops while open and lights up from the centre once the panel settles.
- Replies, failures, interruptions, pending actions and low quotas appear as a small pill that flows out of the edge light. Hover to pause dismissal and click for details.
- Live usage shares the dashboard’s normal and Boost listeners. The panel separates rates, recent requests, daily usage, costs and available quota estimates by provider.
- Removed the budget page and its alerts. Unpriced usage is retained and totals include known charges only.
- Browsing sources no longer reads the DeepSeek key. Fixed detection of the current OpenAI Standard tables. Automatic price checks run sooner for new models. Fast multipliers must match across all published rates.

##### Build 75

- Fixed the clipped Retina glow. Colors glide and breathe while the HUD is closed. The expanded panel removes the halo and reuses the dashboard’s controls, icons and charts.
- Long-running tasks show the current step, percentage and estimated time left when measurable. Short jobs skip the extra detail.
- Standard and Boost quota charts update the bars, direction and sweep together on a 30-second cycle. The sweep only runs for new readings or a change of time span. A single window rotates between available spans every 60 seconds. When space and data allow, the chart shows the relative change in consumption rate between halves. Boost quota figures still update live.
- Standard mode can estimate weekly quota after the first measured point and comparable requests. Boost can start earlier with similar usage from the same account’s previous cycle. The meter shows one guide at a time, at 20% or 5%, only when 35% or less remains.
- The pinned live strip keeps its rounded glass when scrolling. Removed the rectangular backdrop and the gap that exposed clipped text.
- Rapid switches between the dashboard, request feed, trends and sessions reuse tables and pause hidden animations. Boost updates live counters immediately, batches ledger reconciliation and prioritizes missed events. The HUD and glow pause when the screen locks or sleeps.

##### Build 74

- The menu bar ring opens quick settings. The notch or floating capsule shows one provider at a time, with scan progress, quotas, rates and costs.
- Browse recent or archived sessions. Hover over a turn to compare new tokens with context usage, or click to inspect its calls. Recorded compactions and possible resends have distinct markers.
- Charts render in pages. The halo stops during display sleep. Email display and local chat retention are opt-in.

##### Build 72

- **Desktop companion**　Open Ling from the sidebar to check today’s usage, provider limits and pending replies. Focus, animation previews and settings share the main window. You can preview moves with the desktop pet turned off. The initial companion controls were in Simplified Chinese.
- **Performance**　Reuse daily totals and small thumbnails. Suspend rendering on lock or sleep, and release closed previews.
- **Startup**　Optional launch with ChatGPT. Login item changes run off the main thread with recovery on failure.

##### Build 66

- **Multiple accounts**　Token Lens checks the current account after a Codex sign-in change. Click the account name beside the quota to see each account’s last reading and reset time or to choose a local nickname and color.
- **Shared usage**　If ChatGPT and Codex share a limit but the client reports only Codex, mark the account as shared. A large drop that local requests cannot explain pauses estimates. Separate limits stay separate.
- **Eight languages**　Added Japanese, Spanish, French, German and Brazilian Portuguese. Menu bar and table layouts adapt to longer labels. Relaunch after changing languages.

### 0.24.0 · Build 65 · 2026-12-14

- **Three interface and guide languages**　Token Lens follows the system language by default. Choose English, Simplified Chinese or Korean under Language in Settings → General, then relaunch.
- **Public downloads and in-app updates**　No GitHub sign-in or command-line tools are required. Before installing an update, Token Lens verifies the SHA-256 digest, Ed25519 release signature and app code signature.
- **Claude chat sync**　Sync is off by default. You can sign in to check quota separately. Web and app chats sync only when you enable chat tracking in Settings → Data Sources.
- **Help menu**　Open the project page, support options and terms of use directly from the app.

[User guide](docs/guide.en.md) · [Tags](https://github.com/Wiiokk/TokenLens/tags) preserve the 49 earlier versions from v0.1 through v0.23.1 as source snapshots only.

<a id="zh"></a>
## 更新日志

### 0.25.0 · 构建 83 · 2026-12-27

- **桌面速览**　从刘海或胶囊展开面板，Liquid Glass、光效和通知时间统一在设置中调整。侧栏可直接打开小绫。
- **会话分析**　沿会话、轮次和工具调用查看用量，也可以用同一批 Token 比较模型价格，无需重发请求。聊天全文的本机加密保存可按需开启。
- **用量流向**　修复点选缓存读取后窗口可能卡住的问题。新增回归测试，在原生 Mac 面板里反复切换缓存与项目筛选。
- **八种语言**　调整小绫的控件、额度趋势、会话图表和换模型试算的文案与布局。补充 Mac 实录和中英文章节索引。

#### 自 0.24.0 以来并入的改动

##### 构建 82

- 导入和分析计时会在 Mac 睡眠时暂停，唤醒后继续计算剩余时间。休眠不会触发长任务提示，也不会拉长后续扫描间隔。
- 同一份账本的额度计算复用已排序的记录。新请求和修正按账户合并，预估仍逐次检查有效期和归属。
- 本机诊断日志使用固定的额度状态码，区分样本积累、共享额度扣减和暂时沿用估值，切换语言也能查到原因。

##### 构建 81

- 刘海恢复构建 76 的黑色过渡、面板行程、文字位移和收起回弹。快速折返时从当前轮廓接续。普通屏幕的胶囊保持独立。
- 彩色光带和额度柱图的扫光轻缓变速，进度条与通知倒计时仍跟随实际进度。

##### 构建 80

- 鼠标移入和离开刘海时，黑色下沿随面板一起展开和回弹。黑色沿着真实轮廓过渡，普通屏幕保持透明。
- 面板展开到位时，下沿轻弹，文字和按钮保持原位。在「设置 → 桌面浮条 → 外观」关闭「增强面板下沿回弹」即可使用构建 78 的原始幅度。
- 收起后，跑马灯从左向右渐次点亮。可在「设置 → 桌面浮条 → 光效」调节点亮时长，默认 1.8 秒。

##### 构建 79

- **通知**　修复子任务重放历史导致主任务被判中断、请求重复记账的问题。日志中的失败或中断先核对 8 秒。提问、确认与正常回复仍可立即显示。
- **玻璃胶囊**　通知从浮条边缘舒展开，随后分出带倒计时的关闭按钮。长名称按字宽延展。展开面板、暂停计时和点击桌面后恢复窗口时保持当前提醒。
- **桌面浮条**　空闲与工作状态可分别设置光效。近一分钟改用累计折线，旁边显示今日总量、最新增量和 15 分钟均速。常规小批量读取不再反复弹出进度。
- **工作区**　智能体专注任务和发消息。会话集中时间线、用量表与聊天归档。桌面浮条和小绫的偏好统一放在设置中。小绫新增今日贴纸和随工作节奏触发的短句。
- **Boost**　保留暖橙色读数与开启动效。切换时总数不再重叠，其他按钮、日期选择和菜单使用系统强调色。减少重复日志的合并、排序和界面刷新。

##### 构建 76

- **刘海与胶囊**　面板从停靠处展开，沿原路收回。指针经过图标保留选择，点击才切换。彩色光晕在展开期间停止，回弹结束后从中央向两边渐亮。
- **提醒**　新回复、失败、中断、待确认和低额度提醒从浮条边缘析出，收在一行小胶囊里。停留可暂停倒计时，点击内容可查看详情。
- **实时用量**　浮条与控制台共享普通和 Boost 监听，分来源显示速率、最近请求、当日用量、费用及可用的额度预测。
- **费用**　移除预算页、月度预警和金额待核提示。费用复盘保留月费对比，未公布单价的记录保留用量，金额只合计已知分项。
- **数据源与报价**　查看数据源无需读取 DeepSeek 密钥。修复 OpenAI 公开价表的长上下文规则和分区识别。开启自动查价后，检测到新模型会提前检查。Fast 各项报价比例一致时自动匹配倍率。

##### 构建 75

- **桌面浮条**　修正 Retina 屏幕光晕底边被截断的问题。收起时颜色沿轮廓移动、亮度缓慢起伏，展开后光晕完全隐藏。面板沿用控制台的分段控件、额度条、图标和用量环图。
- **加载进度**　读取日志、合并账本、整理会话和加密聊天归档时显示当前任务、进度和剩余估时。短任务略过进度详情，未知工作量时避免虚报百分比。
- **额度趋势**　普通模式和 Boost 的小图都按 30 秒节拍同步更新柱子、方向和扫光。没有新读数也没切换长短期时，扫光不重播。单窗口两档都就绪时每 60 秒翻牌。空间和数据充足时，方向旁显示前后半段消耗速率的相对变化。Boost 额度数字仍实时更新。
- **每周额度**　普通模式在首次扣掉 1 个百分点且请求可核对时即可估算。Boost 可先用同账号上周期的相似用量做初估，新读数允许双向修正。剩余超过 35% 时隐藏刻度，之后依次提示 20% 和 5%。
- **控制台**　滚动吸顶时保留实时用量卡片自身的圆角玻璃，移除整行矩形底色和漏字的顶部间隙。
- **切页与能耗**　快速切换控制台、请求流、趋势和会话时复用表格，暂停隐藏页面的动效。Boost 实时显示新请求，合并已经读取成功的后台核账任务，遇到缺口优先补扫。锁屏或息屏时暂停浮条和光晕。

##### 构建 74

- **[桌面浮条](docs/hud.md)**　刘海和普通屏幕自动适配。菜单栏圆环提供快捷设置，浮条按来源展示读取进度、额度、速率和费用。可选 Liquid Glass、静态光晕或彩色跑马灯。
- **会话分析**　按日期、活跃状态或归档筛选。每轮新增 Token 和上下文同步显示，点击柱子查看调用。明确区分日志压缩记录与疑似缓存重发。
- **性能与隐私**　按需汇总，按页绘图，睡眠时停止光晕。默认隐藏账户邮箱，聊天全文保存单独开启。

##### 构建 72

- **[桌面伙伴小绫](docs/companion.md)**　保留侧栏左下角的小绫卡片。陪伴、用量、动作、日常和设置统一在主窗口打开。关闭桌宠后也能在动作页预览，无需移动系统指针。
- **性能**　按可见性切换绘制频率，锁屏和睡眠时停绘。缓存今日汇总，缩小动作缩略图，关闭预览后释放视图。
- **启动**　可选择跟随 ChatGPT 启动。变更登录项时保持界面响应，出错时尝试恢复原配置。

##### 构建 66

- **多账号**　切换 Codex 登录后自动核对当前账号。点击额度旁的账号名即可查看各账号最近的实测值、重置时间，并设置本机昵称和颜色。
- **共享额度**　若已确认 ChatGPT 与 Codex 共用额度，而客户端只返回 Codex，可在账号编辑页标记共享。无法用本机请求解释的大幅消耗会暂停预估，单独上报的额度仍分开显示。
- **八种界面语言**　新增日语、西班牙语、法语、德语和巴西葡萄牙语。菜单栏和表格为较长的标签留出空间。更改语言后请重新启动。

### 0.24.0 · 构建 65 · 2026-12-14

- **三语界面与指南**　默认跟随系统语言。可在「设置 → 通用 → 语言 → 界面语言」选择简体中文、英语或韩语，重启后生效。
- **公开下载与应用内更新**　无需登录 GitHub 或安装命令行工具。应用在安装更新前校验 SHA-256 摘要、Ed25519 发行签名和应用代码签名。
- **Claude 对话同步**　默认关闭。登录后可单独查询额度。只有在「设置 → 数据源」开启对话统计才会同步网页和 App 对话。
- **帮助菜单**　可直接查看项目主页、支持方式与使用条款。

[使用指南](docs/guide.zh-CN.md) · [历史标签](https://github.com/Wiiokk/TokenLens/tags)收录 v0.1 至 v0.23.1 共 49 个旧版本，仅提供源码快照。

<a id="ko"></a>
## 변경 내역

### 0.25.0 · 빌드 83 · 2026-12-27

- 노치나 캡슐에서 데스크탑 상태 막대를 열 수 있습니다. 설정에서 Liquid Glass, 조명과 알림 시간을 바꾸고 사이드바에서 링을 만나세요.
- 세션, 턴, 도구 호출별 사용량을 살펴보세요. 요청을 다시 보내지 않고 모델별 비용을 비교할 수 있습니다. 대화 전문의 로컬 암호화 저장은 선택 사항입니다.
- 캐시 읽기를 선택할 때 창이 멈추던 문제를 수정하고 실제 macOS 패널에서 동작을 확인하는 회귀 테스트를 추가했습니다.
- 8개 언어에서 링의 설정, 한도 추세, 세션 차트와 비용 비교 문구 및 배치를 다듬었습니다. Mac 녹화 영상과 영어 및 중국어 챕터 목록을 제공합니다.

#### 0.24.0 이후 포함된 변경 사항

##### 빌드 82

- Mac이 잠자기 상태일 때는 가져오기와 분석 시간을 세지 않습니다. 잠자기 때문에 장시간 가져오기 알림이 뜨거나 다음 스캔이 늦어지는 문제를 수정했습니다.
- 같은 사용 기록을 다시 계산할 때 계정별로 정렬해 둔 내역을 활용합니다. 새 요청과 수정 내역을 합치고 매번 유효 기간과 사용 계정을 확인합니다.
- 로컬 진단 로그에 언어와 관계없이 동일한 상태 코드를 기록합니다. 표본 수집, 공유 한도 차감, 이전 추정치 유지 상태를 구분할 수 있습니다.

##### 빌드 81

- 노치의 검은색 전환과 패널 이동 거리, 글자 움직임, 닫힐 때의 반동을 빌드 76과 동일하게 복원했습니다. 도중에 방향을 바꾸면 현재 위치에서 이어집니다. 일반 화면의 캡슐은 기존 동작을 유지합니다.
- 가장자리 조명과 한도 차트의 스캔 속도가 부드럽게 변합니다. 진행률과 알림 타이머는 실제 수치를 표시합니다.

##### 빌드 80

- 포인터를 노치에 올리면 검은 테두리가 패널과 함께 늘어나고, 포인터를 빼면 부드럽게 돌아옵니다. 노치가 없는 화면에서는 검은 테두리가 나타나지 않습니다.
- 패널이 다 열리면 아래쪽 가장자리만 가볍게 튕기고 글자와 버튼은 제자리에 머뭅니다. 설정 → 데스크탑 상태 막대 → 모양에서 **패널 아래쪽 반동 강화**를 끄면 빌드 78의 부드러운 움직임으로 돌아갑니다.
- 패널을 접으면 조명이 왼쪽에서 오른쪽으로 서서히 켜집니다. 기본 점등 시간은 1.8초이며 설정에서 조절할 수 있습니다.

##### 빌드 79

- **알림**　하위 세션의 이전 기록 때문에 상위 작업이 중단으로 표시되거나 사용량이 중복 집계되는 문제를 수정했습니다. 실패와 중단은 8초 동안 복구 여부를 확인합니다. 질문과 승인 요청, 완료된 답변은 바로 표시합니다.
- **알림 캡슐**　프로젝트 이름에 맞춰 캡슐이 펼쳐진 뒤 타이머가 있는 닫기 버튼이 분리됩니다. 패널을 열거나 데스크탑 보기에서 돌아와도 알림이 유지됩니다.
- **데스크탑 HUD**　대기 중과 작업 중의 조명 효과를 따로 설정할 수 있습니다. 최근 60초 누적 그래프, 오늘의 합계, 새 사용량과 15분 평균을 함께 표시합니다. 짧은 동기화는 백그라운드에서 진행합니다.
- **작업 공간**　작업과 메시지는 에이전트에서, 타임라인과 사용량 표, 대화 보관함은 세션에서 확인하세요. HUD와 데스크탑 친구의 옵션을 설정에 모았습니다. 오늘의 스티커와 작업 흐름에 맞춘 짧은 인사도 추가했습니다.
- **Boost**　주황색 수치와 짧은 시작 효과를 유지했습니다. 모드를 전환할 때 숫자가 겹치지 않고 다른 버튼은 시스템 강조 색상을 유지합니다. 불필요한 정렬과 병합, 화면 갱신도 줄였습니다.

##### 빌드 76

- HUD가 원래 위치에서 펼쳐졌다가 다시 접힙니다. 아이콘을 클릭해야 서비스가 바뀝니다. 펼쳐진 동안 빛 효과를 멈추고 접힌 후 중앙부터 천천히 다시 켭니다.
- 새 답변, 실패, 중단, 확인 요청과 한도 부족 알림이 가장자리 빛에서 한 줄짜리 캡슐로 펼쳐집니다. 포인터를 올리면 알림이 유지되고 클릭하면 세부 정보를 볼 수 있습니다.
- 대시보드의 일반 모드와 Boost 감시 기능을 공유하며 서비스별 속도, 최근 요청, 오늘 사용량, 비용과 가능한 한도 추정치를 표시합니다.
- 예산 페이지와 알림을 제거했습니다. 가격이 없는 기록도 사용량에 포함하며 확인된 비용만 합산합니다.
- 데이터 소스를 열어도 DeepSeek 키를 읽지 않습니다. OpenAI 표준 가격표 인식을 수정하고 새 모델을 감지하면 자동 가격 확인을 앞당깁니다. 모든 항목의 가격 비율이 같을 때만 Fast 배수를 자동으로 적용합니다.

##### 빌드 75

- Retina 화면에서 잘리던 빛 효과를 수정했습니다. 접힌 상태에서 색상과 밝기가 부드럽게 변하고, 펼치면 빛 효과가 사라집니다. 패널에 대시보드의 컨트롤과 차트를 적용했습니다.
- 오래 걸리는 작업은 현재 단계와 측정 가능한 진행률, 예상 남은 시간을 표시합니다.
- 일반 모드와 Boost 모두 한도 차트의 막대와 방향, 빛 효과를 30초 주기로 함께 갱신합니다. 새 측정값이나 기간 전환이 없으면 효과를 반복하지 않습니다. 한도가 하나이고 단기와 장기 추세가 모두 준비되면 60초마다 전환합니다. 공간과 데이터가 충분하면 전반부 대비 후반부의 소비 속도 변화율도 표시합니다. Boost의 한도 수치는 계속 실시간으로 갱신합니다.
- 일반 모드에서는 주간 한도가 1%p 줄고 유사한 요청이 확인되면 잔량을 추정합니다. Boost는 같은 계정의 이전 주기에서 비슷한 요청을 찾아 더 일찍 추정할 수 있습니다. 잔량이 35% 이하일 때만 20% 또는 5% 기준선 하나를 표시합니다.
- 스크롤할 때 실시간 사용량 카드의 둥근 유리 효과를 유지하고 직사각형 배경과 글자가 비치던 상단 틈을 없앴습니다.
- 대시보드, 요청 내역, 추세, 세션을 빠르게 오갈 때 표를 재사용하고 보이지 않는 화면의 애니메이션을 멈춥니다. Boost는 사용량을 즉시 표시하고 장부 대조는 모아서 처리하며 누락된 항목을 먼저 확인합니다. 화면이 잠기거나 꺼지면 HUD와 빛 효과를 일시 중지합니다.

##### 빌드 74

- 메뉴 막대의 원형 표시를 누르면 빠른 설정이 열립니다. 노치나 캡슐에서 선택한 서비스의 읽기 진행률, 한도, 속도와 비용을 확인할 수 있습니다.
- 날짜, 최근 활동, 보관 상태로 세션을 찾고 턴별 신규 토큰과 컨텍스트 사용량을 함께 볼 수 있습니다. 막대를 클릭하면 해당 호출만 표시됩니다.
- 차트를 페이지 단위로 그리며 화면이 꺼지면 빛 효과를 중지합니다. 이메일 표시와 대화 전문 저장은 직접 켤 수 있습니다.

##### 빌드 72

- **데스크톱 친구**　사이드바에서 링을 열어 오늘의 사용량, 서비스별 한도와 응답을 기다리는 세션을 확인할 수 있습니다. 집중 타이머와 설정, 동작 미리 보기를 모두 기본 창에서 사용할 수 있습니다. 데스크톱 친구를 꺼도 동작을 미리 볼 수 있습니다. 이 빌드에서는 세부 항목이 중국어 간체로 표시되었습니다.
- **성능**　일일 집계와 작은 미리 보기를 재사용하고, 화면 잠금 및 잠자기 중에는 그리기를 중지합니다.
- **시작 옵션**　ChatGPT와 함께 시작할 수 있습니다. 로그인 항목 변경은 백그라운드에서 처리하며 실패 시 이전 설정으로 복구를 시도합니다.

##### 빌드 66

- **여러 계정**　Codex에서 계정을 전환하면 현재 계정을 다시 확인합니다. 한도 옆의 계정 이름을 클릭하면 계정별 최근 측정값과 초기화 시각을 보고 이 Mac에서 쓸 별명과 색상을 지정할 수 있습니다.
- **공유 한도**　ChatGPT와 Codex의 한도가 통합되었는데 클라이언트가 Codex 한도만 표시한다면 계정 편집 화면에서 공유로 설정하세요. 로컬 요청으로 설명하기 어려운 큰 감소가 감지되면 추정을 일시 중지합니다. 별도로 보고된 한도는 각각 표시합니다.
- **8개 언어**　일본어, 스페인어, 프랑스어, 독일어, 포르투갈어(브라질)를 추가했습니다. 메뉴 막대와 표에서 긴 문구가 잘리지 않도록 조정했습니다. 언어를 변경한 뒤 앱을 다시 여세요.

### 0.24.0 · 빌드 65 · 2026-12-14

- **세 가지 언어로 제공되는 인터페이스와 설명서**　기본 언어는 시스템 설정을 따릅니다. 설정 → 일반 → 언어 → 표시 언어에서 한국어, 중국어 간체 또는 영어를 선택한 뒤 앱을 다시 여세요.
- **공개 다운로드 및 앱 내 업데이트**　GitHub 로그인이나 명령줄 도구 설치가 필요 없습니다. 업데이트를 설치하기 전에 SHA-256 해시, Ed25519 배포 서명 및 앱 코드 서명을 확인합니다.
- **Claude 대화 동기화**　기본값은 꺼짐입니다. 로그인한 뒤 한도만 따로 확인할 수 있습니다. 설정 → 데이터 소스에서 채팅 포함 옵션을 켜야 웹 및 앱 대화가 동기화됩니다.
- **도움말 메뉴**　앱에서 프로젝트 홈페이지, 후원 방법 및 이용 약관을 바로 확인할 수 있습니다.

[사용 설명서](docs/guide.ko.md) · [태그](https://github.com/Wiiokk/TokenLens/tags)에는 v0.1부터 v0.23.1까지 이전 49개 버전의 소스 스냅샷만 보관합니다.
