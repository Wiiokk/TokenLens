<p align="center">
  <a href="./README.md">English</a> &nbsp;·&nbsp; <strong>简体中文</strong> &nbsp;·&nbsp; <a href="./README.ko.md">한국어</a> &nbsp;·&nbsp; <a href="./README.ja.md">日本語</a> &nbsp;·&nbsp; <a href="./README.es.md">Español</a> &nbsp;·&nbsp; <a href="./README.fr.md">Français</a> &nbsp;·&nbsp; <a href="./README.de.md">Deutsch</a> &nbsp;·&nbsp; <a href="./README.pt-BR.md">Português (Brasil)</a>
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer-zh-CN.mp4"><img src="./docs/images/0.25/cover-zh-CN.jpg" width="1080" alt="Token Lens · 这个月的 Token 都花在哪了？"></a>
</p>

<p align="center">
  <strong><a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip">↓ 下载 Mac 版</a></strong>
  &nbsp; · &nbsp; <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer-zh-CN.mp4">▶ 下载预告片 · 1:00</a>
  &nbsp; · &nbsp; <a href="./docs/guide.zh-CN.md">使用指南</a>
  &nbsp; · &nbsp; <a href="./CHANGELOG.md">更新日志</a>
  <br><sub><a href="https://github.com/Wiiokk/TokenLens/releases/tag/v0.25.0">v0.25.0 (83)</a> &nbsp; / &nbsp; macOS 26+ &nbsp; / &nbsp; Apple silicon &nbsp; / &nbsp; SwiftUI + AppKit</sub>
</p>

# 这个月的 Token 都花在哪了？

Token Lens 在 Mac 上读取本机用量记录，把 **Codex、Claude、Antigravity 和 DeepSeek** 放在同一个控制台。先看哪天用量突然升高，再沿着项目和会话找到那次请求。

<p align="center">
  <a href="#start">安装</a> &nbsp; · &nbsp; <a href="#flow">用量与费用</a> &nbsp; · &nbsp; <a href="#live">实时额度</a> &nbsp; · &nbsp; <a href="#turns">会话</a> &nbsp; · &nbsp; <a href="#work">智能体</a> &nbsp; · &nbsp; <a href="#projects">项目</a> &nbsp; · &nbsp; <a href="#mac">Liquid Glass</a> &nbsp; · &nbsp; <a href="#clients">支持平台</a> &nbsp; · &nbsp; <a href="#help">常见问题</a>
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film-zh-CN.mp4"><picture><source media="(prefers-reduced-motion: reduce) and (prefers-color-scheme: dark)" srcset="./docs/images/0.25/dashboard-zh-CN-dark.png"><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/dashboard-zh-CN-light.png"><img src="./docs/images/0.25/dashboard-operating-zh-CN.gif" alt="Token Lens 控制台，展示双额度窗口、累计用量与缓存构成" width="992"></picture></a>
  <br><sub>原生 macOS 界面 · 截图和短片均使用演示数据</sub>
</p>

<details>
<summary>展开查看控制台原图</summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/images/0.25/dashboard-zh-CN-dark.png">
    <img src="./docs/images/0.25/dashboard-zh-CN-light.png" width="1080" alt="Token Lens 控制台，展示双额度窗口、累计用量与缓存构成">
  </picture>
</p>

</details>

### 在 Mac 上实际操作

[**01:00** · 下载预告片](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer-zh-CN.mp4) &nbsp; / &nbsp; [**03:12** · 功能导览](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film-zh-CN.mp4) &nbsp; / &nbsp; [**06:19** · 完整操作演示](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough-zh-CN.mp4)

[**章节索引**](./docs/watch.zh-CN.md) &nbsp; · &nbsp; 4K / 60 fps / HEVC &nbsp; · &nbsp; [1080p / H.264 ↗](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-1080p-zh-CN.mp4)

<a id="flow"></a>

## 缓存读取占了 61.3% 的 Token，为什么只占 6.4% 的费用？

这个月的演示账本共 **5,930 万 Token**，其中 **3,640 万**来自缓存读取。按模型的 API 单价折算，总计约 **¥701.87**，读取缓存只占 **¥45.18**。这几款模型读取缓存的单价比处理新输入低得多。

<p align="center">
  <a href="./docs/images/0.25/tour/flow-tokens-zh-CN.png"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/flow-tokens-zh-CN.png"><img src="./docs/images/0.25/tour/flow-zh-CN.gif" alt="用量流向中选中缓存读取，同一批 560 条记录从 Token 切换到 API 等价金额" width="992"></picture></a>
  <br><sub><a href="./docs/images/0.25/tour/flow-tokens-zh-CN.png">看 Token 占比 · 61.3%</a> &nbsp; · &nbsp; <a href="./docs/images/0.25/tour/flow-cost-zh-CN.png">看费用占比 · 6.4%</a></sub>
</p>

打开**用量流向**（⌘9），沿着色带从项目看到模型。点右侧的**缓存读取**，保留选中状态，切到 **API 等价金额**。底部一行显示它占全局的比例，图中的百分比则说明选中的这部分是怎么分布的。

想看具体哪几笔请求读了缓存，打开**请求流**（⌘2），搜项目或模型，点开一行就能对比新输入、缓存读取和输出。导出 CSV 时也可以只保留筛选结果。

<details>
<summary>同样的用量，换个模型要花多少？</summary>

在**会话**列表里选中一行，打开**换模型试算**。拿下面这个会话的 160 次请求举例，保持用量不变，套用两套单价，结果分别是 **¥279.70** 和 **¥30.79**。试算不会重发提示词，也无法预判换模型后的回答质量。

<p align="center">
  <a href="./docs/images/0.25/tour/reprice-zh-CN.png"><img src="./docs/images/0.25/tour/reprice-zh-CN.png" width="600" alt="同样的用量，换个模型要花多少？"></a>
</p>

</details>

<a id="live"></a>

## 写代码时，抬眼就能看

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough-zh-CN.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/minutes-zh-CN.png"><img src="./docs/images/0.25/tour/capsule-zh-CN.webp" alt="普通屏幕上的胶囊展开，从 ChatGPT 切换到 Antigravity，再收回" width="307"></picture></a> &nbsp; <a href="./docs/images/0.25/tour/history-zh-CN.png"><img src="./docs/images/0.25/tour/history-zh-CN.png" width="467" alt="额度历史将实测读数、重置时间和同期本机项目活动上下对齐"></a>
</p>

<p><strong>额度够用到重置吗？</strong><br>把指针移到刘海或普通屏幕顶部的胶囊上，点击图标切换平台。先看实测剩余和重置时间，样本足够后还能看到按当前节奏推算的结果。</p>

<p><strong>现在需要我回应吗？</strong><br>新回复、提问和待确认会分开提示。提问和待确认默认常驻，普通回复可以设置停留时长。</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough-zh-CN.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/reply-zh-CN.png"><img src="./docs/images/0.25/tour/reply-zh-CN.webp" alt="新回复从刘海下方弹出，点关闭后收回" width="520"></picture></a><br><sub>× 外圈是倒计时。点它只会收起提醒，待你确认的任务仍然等你处理。</sub>
</p>

### 这次重构，单独计数

动手前开启 **Boost**，选中正在改的项目。其他会话可以照常跑，本次计数从零开始。折线显示最近一分钟的起伏，控制台仍保留今天的总量。关掉 Boost，历史记录也会留下。

<p align="center">
  <a href="./docs/images/0.25/tour/live-zh-CN.png"><img src="./docs/images/0.25/tour/live-zh-CN.png" width="992" alt="Boost 在五小时和每周额度上方显示本次新增用量、最近一次请求和项目筛选"></a>
</p>

<details>
<summary>短期突然加快，长期仍然平稳，应该看哪一个？</summary>

想看刚才那一波请求的影响，点开小柱图看短期。想判断这一阵的用量有没有持续上升，就看长期。两组时间范围会随使用节奏调整。

<p align="center">
  <a href="./docs/images/0.25/tour/pace-zh-CN.png"><img src="./docs/images/0.25/tour/pace-zh-CN.png" width="404" alt="短期还在积累样本，长期已经能看出趋势"></a>
</p>

柱子统计本机确认的 Token，额度预测则会根据账户新读数不断校准。切换 Codex 账户后，每个账户各有一份额度历史。打开时间线，能对照重置前后的项目活动。

</details>

<a id="turns"></a>

## 第 47 轮，究竟新增了多少？

光标停在 **T47**，这轮新增 **12.7k Token**，另外还读了 **7.82k** 缓存。上图看每一轮新增了多少，下图看上下文还剩多少空间。遇到客户端记录的上下文压缩，两张图会在同一处标出虚线。

<p align="center">
  <a href="./docs/images/0.25/tour/timeline-zh-CN.png"><img src="./docs/images/0.25/tour/timeline-zh-CN.png" width="760" alt="选中第 47 轮，上方显示调用明细，下方显示上下文曲线、272k 上限和压缩标记"></a>
</p>

打开 **会话 → 时间线**，点一根柱子，就能对照新增输入、思考、输出、缓存读取和下方的上下文曲线。没有轮次编号时会逐条展示请求。想知道时间花在哪，再去 **执行分析** 看模型响应和工具调用有没有重叠。

<details>
<summary><strong>展开查看会话时间线示例</strong></summary>

![展开查看会话时间线示例](./docs/images/0.25/sessions-zh-CN.png)

把会话标记为归档不会自动保存全文。需要保留对话时，可单独开启本机加密保存，工具输入和输出另有开关。

</details>

<a id="work"></a>

## 三个任务同时跑，先回哪一个？

打开**智能体**（⇧⌘A），这三个会话里有两个正在等你。点进去可以看任务详情、回到原客户端，或给支持的本机命令行工具起草消息。

<p align="center">
  <a href="./docs/images/0.25/tour/task-zh-CN.png"><img src="./docs/images/0.25/tour/task-zh-CN.png" width="860" alt="Atlas Studio 和 Orbit Notes 等待回应，Gallery 仍在工作"></a>
</p>

### 这两分半钟都花在哪了？

这次任务 **4.6 秒**收到首个 Token，工具在 **2 分 30 秒**里共活跃了 **2 分 02 秒**。在**执行分析**（⇧⌘E）里可以看到几条色带同时向前延伸，直接把它们相加会重复计时。还有 **28 秒**，现有记录无法归因。

<p align="center">
  <a href="./docs/images/0.25/tour/execution-zh-CN.png"><img src="./docs/images/0.25/tour/execution-zh-CN.png" width="992" alt="命令、连接器、搜索和子智能体在同一条时间轴上的并行情况"></a>
</p>

<a id="projects"></a>

## 从最忙的一天，看到整个月的项目

在**趋势**（⌘3）里点选某一天，对比两个时间段，再按项目或模型拆开费用差额。瀑布图能看出哪些项目涨了，哪些又抵消了涨幅。客户端有记录时，还可以到**模型**（⌘4）对比速度、延迟和推理强度。

下面这张**月度项目星图**有八个项目。圆越大，用量越高。颜色代表主要模型，连线表示两个项目曾在同一天活跃。想回看其中一个项目，打开**项目**（⌘5）就能按时间找到会话和里程碑。

<p align="center">
  <a href="./docs/images/0.25/tour/atlas-zh-CN.png"><img src="./docs/images/0.25/tour/atlas-zh-CN.png" width="444" alt="月度项目星图，八个圆点按共同活跃日期相连"></a> &nbsp; <a href="./docs/images/0.25/tour/report-zh-CN.png"><img src="./docs/images/0.25/tour/report-zh-CN.png" width="335" alt="共 204 次请求的七天周报，项目名、会话标题和金额均已隐藏"></a>
</p>

给同事发**周报**前，可以分别隐藏项目名、会话标题和金额，先预览再保存为 PNG。分享 CSV 时，即使使用了别名，也记得检查里面的时间、模型和费用。

<details>
<summary>按项目回放一天的工作</summary>

打开**活跃时段**（⌘7），在 Token、请求数和费用之间切换。选一天回放，每个项目占一行，空闲时段会自动跳过。

<p align="center">
  <a href="./docs/images/0.25/tour/heat-zh-CN.png"><img src="./docs/images/0.25/tour/heat-zh-CN.png" width="928" alt="按项目回放一天的工作"></a>
</p>

</details>

<a id="mac"></a>

## Liquid Glass、桌面浮条和小绫

留意窗口滑动时，侧栏透出的桌面颜色也在变。到**设置 → 外观**里调整透明度、开关背景网格。浮条可以单独选材质，分别设置工作和空闲时的灯光，还能调整通知停留多久。

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film-zh-CN.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/glass-zh-CN.png"><img src="./docs/images/0.25/tour/glass-zh-CN.webp" alt="Mac 上的原生 Liquid Glass 窗口移过桌面，侧栏随背景变色" width="351"></picture></a> &nbsp; <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer-zh-CN.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/ling-zh-CN.png"><img src="./docs/images/0.25/tour/ling-zh-CN.webp" alt="预告片结尾，小绫跳进片头的信号环，挤走信号条" width="411"></picture></a><br><sub>预告片 00:15 看 Liquid Glass 实录，00:55 看小绫的片尾彩蛋</sub>
</p>

点侧栏里的**小绫**，可以让她来桌面陪你。开一个专注计时，看看今天的模型用量，或者递给她一块点心。她喜欢的口味旁边会有颗心。

<details>
<summary>看看小绫的 25 分钟专注计时和今日用量</summary>

<p align="center">
  <a href="./docs/images/0.25/tour/companion-zh-CN.png"><img src="./docs/images/0.25/tour/companion-zh-CN.png" width="800" alt="看看小绫的 25 分钟专注计时和今日用量"></a>
</p>

</details>

<a id="start"></a>

## 三步开始

1. 下载上方 ZIP，解压后把 **Token Lens.app** 移入「应用程序」。应用使用本地签名，尚未经过 Apple 公证。已安装的用户可在应用中选择「检查更新」。
2. 打开 **数据源**，确认客户端目录中有可读的用量记录。本机统计无需 API 密钥。
3. 选择平台和日期，按 **⌘2** 查看请求详情。应用默认跟随系统，也可在 **设置 → 通用** 选择八种界面语言之一。

[SHA-256](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sha256) · [Ed25519](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sig) · [使用指南](./docs/guide.zh-CN.md)

<a id="clients"></a>

## 支持的客户端

| 支持的客户端 | 可查看的数据 |
| --- | --- |
| <img src="./Sources/TokenLens/ProviderMarks/chatgpt.png" width="19" height="19" alt=""> **ChatGPT / Codex** | Codex 当前及历史会话、分账户额度和上游明确提供的共享额度。仅凭 Codex 日志无法测出网页聊天用量。 |
| <img src="./Sources/TokenLens/ProviderMarks/claude.png" width="19" height="19" alt=""> **Claude** | Claude Code 和 Cowork 用量、客户端或账户提供的额度。可按需开启 claude.ai 对话同步。 |
| <img src="./Sources/TokenLens/ProviderMarks/antigravity.png" width="19" height="19" alt=""> **Antigravity** | 桌面端、IDE 和 CLI 中带用量的步骤。已登录且兼容的 CLI 可提供模型额度。 |
| <img src="./Sources/TokenLens/ProviderMarks/deepseek.png" width="19" height="19" alt=""> **DeepSeek** | Harness 会话及其他客户端中可识别的 DeepSeek 请求。查询账户余额需要 API 密钥。 |

**≈** 表示估算。API 等价金额只汇总已知单价，未定价的用量照常计入 Token。实际扣费以服务商账单为准。

Antigravity 按客户端归类，同一客户端里可能用到多家模型。它和其他平台的统计会有交集，直接把四个数字相加可能重复计数。

<a id="help"></a>

## 第一次打开，可能遇到这几个问题

<details>
<summary>数据源已经发现文件，为什么控制台是空的？</summary>

先核对平台和日期，再到**数据源**（⌘8）查看最近有没有写入含用量字段的记录。压缩的 Codex 日志需要 **zstd**。等客户端写入完成后，按 **⌘R** 刷新。

</details>

<details>
<summary>本机有 Token，为什么额度显示「—」？</summary>

本机日志可以先记下用量，账户额度还得等服务商返回。先核对当前登录的账户和最近一次读数时间。「—」表示暂时没有可用读数，不能据此判断额度已用尽。

</details>

<details>
<summary>新模型的单价从哪里看？</summary>

到**设置 → 价格**里搜索完整模型 ID，核对报价和本地规则。没有单价的请求仍会计入 Token，金额只汇总能算出价格的部分。

</details>

## 哪些数据留在本机

用量索引保存在 Mac 上。Codex 自动查额和汇率更新默认开启。账户查询、价格查询、可选同步和软件更新会联网。分享前请检查导出内容，按需隐藏项目名。请勿在公开问题中上传凭据、原始日志或对话。

[浮条与会话](./docs/hud.md) · [小绫](./docs/companion.md) · [Skydive 实验接口](./docs/skydive.md)

---

**[支持 Token Lens](./SUPPORT.md)** &nbsp; · &nbsp; [反馈问题或建议](https://github.com/Wiiokk/TokenLens/issues/new/choose) &nbsp; · &nbsp; [私下报告安全问题](./SECURITY.md) &nbsp; · &nbsp; [许可条款](./LICENSE)

官方原版可免费用于个人非商业用途。源码公开供查看，修改、再分发和商用需事先取得书面许可。第三方代码适用各自的许可。 [Agent HUD](./Vendor/SessionCore/ORIGIN.md) · [Apache-2.0](./Vendor/SessionCore/LICENSE)
