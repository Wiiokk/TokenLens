<p align="center">
  <img src="docs/images/banner.png" width="1100" alt="Token Lens">
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="./README.en.md">English</a> · <a href="./README.ko.md">한국어</a> · <a href="./README.ja.md">日本語</a> · <a href="./README.es.md">Español</a> · <a href="./README.fr.md">Français</a> · <a href="./README.de.md">Deutsch</a> · <a href="./README.pt-BR.md">Português (Brasil)</a>
</p>

<p align="center">
  <strong>在 Mac 上查额度、看花费，追踪每笔 AI 请求。</strong><br>
  Codex · Claude · Antigravity · DeepSeek
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/latest"><strong>↓ 下载 Mac 版</strong></a> · <a href="./docs/guide.zh-CN.md">使用指南</a> · <a href="./CHANGELOG.md">更新日志</a> · <a href="./SUPPORT.md">支持项目</a><br>
  <sub>macOS 26+ · Apple silicon · SwiftUI · Liquid Glass</sub>
</p>

<p align="center">
  <img src="docs/images/overview-zh.png" width="1120" alt="使用演示数据的 Token Lens 控制台，显示实时用量、剩余额度与用量趋势">
  <br><sub>控制台 · 演示数据</sub>
</p>

<p align="center">
  <strong>下载版</strong> <a href="https://github.com/Wiiokk/TokenLens/releases/tag/v0.24.0">v0.24.0 (65)</a> 简体中文 · English · 한국어<br>
  <strong>源码预览</strong> <a href="./CHANGELOG.md">main (71)</a> 八种语言 · 多账号 · 共享额度
</p>

## 让小绫留意工作进度

<img src="Sources/TokenLens/PetArt/face.png" width="76" align="left" alt="小绫">

在主窗口左下角点 **小绫**，查看今日消耗、额度和等待回应的会话。可按需开启桌面陪伴、专注倒计时和动作预览。小绫复用本机账本，锁屏时停止绘制。

[桌面伙伴使用指南](docs/companion.md) · 源码构建 71，尚未包含在上方下载版中。

## 在菜单栏掌握用量

<table>
<tr>
<td width="40%" align="center" valign="middle">
  <a href="./docs/images/menu-zh-CN-light.png"><picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/images/menu-zh-CN-dark.png">
    <img src="./docs/images/menu-zh-CN-light.png" width="320" alt="Token Lens · 菜单栏 · 演示数据">
  </picture></a>
  <br><sub>菜单栏 · 演示数据</sub>
</td>
<td width="60%" valign="middle">
  <p><strong>剩余额度够用到重置吗？</strong><br>看最近的消耗速度和实测剩余额度。样本充足后，还能看到预计用尽时间。</p>
  <p><strong>哪个项目花得最多？</strong><br>在用量流向里选中项目，查看请求明细，用同一批请求试算换模型能省多少。</p>
  <p><strong>切换账号后还剩多少？</strong><br>构建 66 能识别 Codex 账号。可设置本机昵称和颜色，标记与 ChatGPT 共享的额度。</p>
</td>
</tr>
</table>

<details>
<summary>更多功能与使用场景</summary>

| 想知道什么 | 去哪里看 |
| --- | --- |
| 眼前这个任务花了多少 Token？ | 在控制台打开 **Boost**，选中项目，跟踪客户端刚刚写入的请求和新增用量。 |
| 为什么这次任务跑得久？ | 在**执行分析**对照模型响应、工具调用和等待确认记录，查看并行任务的时间重叠。 |
| 这周有什么变化？ | 对比等长区间，导出 **PNG 周报**。项目名、会话标题和金额可分别隐藏。 |

</details>

## 第一次使用

1. 在 [GitHub Releases](https://github.com/Wiiokk/TokenLens/releases/latest) 下载以 `macOS-arm64.zip` 结尾的安装包，解压并把 `Token Lens.app` 拖入「应用程序」。应用使用本地签名，尚未经 Apple 公证。
2. 打开「数据源」，检查最近使用的客户端是否有可读记录。查看本地用量无需填写 API Key。
3. 在控制台选择服务和日期。按 **⌘⇧M** 打开菜单栏面板，按 **⌘2** 查看请求流。快捷键在应用内生效。

界面默认跟随系统语言。可在「设置 → 通用 → 语言 → 界面语言」选择简体中文、英语、韩语、日语、西班牙语、法语、德语或巴西葡萄牙语（构建 66 起），重新启动后生效。安装包和应用内更新均无需 GitHub 登录。

[连接客户端与查看额度](./docs/guide.zh-CN.md#sources) · [排查缺失记录](./docs/guide.zh-CN.md#troubleshooting) · [更新与验证](./docs/guide.zh-CN.md#updates)

## 接入哪些客户端？

| 服务 | 本机记录 | 账户信息 |
| --- | --- | --- |
| <img src="Sources/TokenLens/ProviderMarks/chatgpt.png" width="18" height="18" alt=""> **ChatGPT / Codex** | Codex 会话与归档 | 可用的额度窗口、重置记录、每周估余 |
| <img src="Sources/TokenLens/ProviderMarks/claude.png" width="18" height="18" alt=""> **Claude** | Claude Code、Cowork，可选同步 claude.ai 对话（默认关闭） | 客户端或账户返回的限额，支持手动校准 |
| <img src="Sources/TokenLens/ProviderMarks/antigravity.png" width="18" height="18" alt=""> **Google Antigravity** | 桌面端、IDE、CLI 中有 Token 计数的步骤 | 登录 Google 账户后通过兼容的 CLI 查询模型额度 |
| <img src="Sources/TokenLens/ProviderMarks/deepseek.png" width="18" height="18" alt=""> **DeepSeek** | DeepSeek Harness 及其他客户端中可识别的 DeepSeek 请求 | 可选用 API Key 查询余额 |

客户端提供的字段决定能看到哪些数据。只有 Codex 记录时，无法据此判断 ChatGPT 网页聊天还剩多少额度。**≈** 表示估算。API 等价金额按用量和单价折算，实际扣款请核对服务商账单。

## 数据与隐私

Token Lens 在 Mac 上解析日志并维护用量记录。自动核对 Codex 额度和更新汇率默认开启。账户查询、对话同步、价格与软件更新会按设置使用网络。可在[数据与联网说明](./docs/guide.zh-CN.md#privacy)查看各项用途。

反馈问题时，请提供版本、复现步骤和脱敏截图。CSV 默认使用别名，仍可包含时间、模型、费用和用量。允许使用真名时还可能带有项目名、会话标题或首条提示词，请勿将原始日志、凭据或未经检查的导出文件发到公开讨论区。

## 支持与使用范围

如果 Token Lens 帮你找到了用量变化的原因，欢迎[通过支付宝或微信支付支持项目](./SUPPORT.md)。应用内也可从「帮助 → 支持 Token Lens」进入。

保留所有权利。源码公开供查阅，未经修改的官方发行版仅供个人非商业使用。改编、再分发或商用需取得事先书面许可。详见[许可条款](./LICENSE)。

---

[报告问题](https://github.com/Wiiokk/TokenLens/issues/new?template=01-bug.yml) · [功能建议](https://github.com/Wiiokk/TokenLens/issues/new?template=02-feature.yml) · [私下报告安全问题](https://github.com/Wiiokk/TokenLens/security/advisories/new) · [许可条款](./LICENSE)
