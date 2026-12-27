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
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film-zh-CN.mp4"><img src="./docs/images/0.25/dashboard-operating-zh-CN.gif" width="992" alt="Token Lens 控制台，展示双额度窗口、累计用量与缓存构成"></a>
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

## 写代码时，抬眼就能看

<table>
<tr>
<td width="43%" valign="middle" align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough-zh-CN.mp4"><img src="./docs/images/0.25/hud-zh-CN.gif" width="400" alt="浮条展开、切换平台和新回复通知的实录"></a>
</td>
<td width="57%" valign="middle">
  <p><strong>额度够用到重置吗？</strong><br>把指针移到刘海或普通屏幕顶部的胶囊上，点击图标切换平台。先看实测剩余和重置时间，样本足够后还能看到按当前节奏推算的结果。</p>
  <p><strong>这一轮用了多少？</strong><br>开启 <strong>Boost</strong>，选中项目。看数字随新请求累加，也可以从近一分钟的折线看出用量集中在哪几秒。</p>
  <p><strong>现在需要我回应吗？</strong><br>新回复、提问、待确认会分开提示。提问和待确认默认常驻。喜欢热闹一点，还可以让小绫在桌面陪你工作。</p>
</td>
</tr>
</table>

## 跟着一次用量高峰往下查

打开 **会话 → 时间线**，点一根柱子，就能对照新增输入、思考、输出、缓存读取和下方的上下文曲线。没有轮次编号时会逐条展示请求。想知道时间花在哪，再去 **执行分析** 看模型响应和工具调用有没有重叠。

<details>
<summary><strong>展开查看会话时间线示例</strong></summary>

![展开查看会话时间线示例](./docs/images/0.25/sessions-zh-CN.png)

把会话标记为归档不会自动保存全文。需要保留对话时，可单独开启本机加密保存，工具输入和输出另有开关。

</details>

## 三步开始

1. 下载上方 ZIP，解压后把 **Token Lens.app** 移入「应用程序」。应用使用本地签名，尚未经过 Apple 公证。已安装的用户可在应用中选择「检查更新」。
2. 打开 **数据源**，确认客户端目录中有可读的用量记录。本机统计无需 API 密钥。
3. 选择平台和日期，按 **⌘2** 查看请求详情。应用默认跟随系统，也可在 **设置 → 通用** 选择八种界面语言之一。

[SHA-256](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sha256) · [Ed25519](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sig) · [使用指南](./docs/guide.zh-CN.md)

## 支持的客户端

| 支持的客户端 | 可查看的数据 |
| --- | --- |
| <img src="./Sources/TokenLens/ProviderMarks/chatgpt.png" width="19" height="19" alt=""> **ChatGPT / Codex** | Codex 当前及历史会话、分账户额度和上游明确提供的共享额度。仅凭 Codex 日志无法测出网页聊天用量。 |
| <img src="./Sources/TokenLens/ProviderMarks/claude.png" width="19" height="19" alt=""> **Claude** | Claude Code 和 Cowork 用量、客户端或账户提供的额度。可按需开启 claude.ai 对话同步。 |
| <img src="./Sources/TokenLens/ProviderMarks/antigravity.png" width="19" height="19" alt=""> **Antigravity** | 桌面端、IDE 和 CLI 中带用量的步骤。已登录且兼容的 CLI 可提供模型额度。 |
| <img src="./Sources/TokenLens/ProviderMarks/deepseek.png" width="19" height="19" alt=""> **DeepSeek** | Harness 会话及其他客户端中可识别的 DeepSeek 请求。查询账户余额需要 API 密钥。 |

**≈** 表示估算。API 等价金额只汇总已知单价，未定价的用量照常计入 Token。实际扣费以服务商账单为准。

## 哪些数据留在本机

用量索引保存在 Mac 上。Codex 自动查额和汇率更新默认开启。账户查询、价格查询、可选同步和软件更新会联网。分享前请检查导出内容，按需隐藏项目名。请勿在公开问题中上传凭据、原始日志或对话。

[浮条与会话](./docs/hud.md) · [小绫](./docs/companion.md) · [Skydive 实验接口](./docs/skydive.md)

---

**[支持 Token Lens](./SUPPORT.md)** &nbsp; · &nbsp; [反馈问题或建议](https://github.com/Wiiokk/TokenLens/issues/new/choose) &nbsp; · &nbsp; [私下报告安全问题](./SECURITY.md) &nbsp; · &nbsp; [许可条款](./LICENSE)

官方原版可免费用于个人非商业用途。源码公开供查看，修改、再分发和商用需事先取得书面许可。第三方代码适用各自的许可。 [Agent HUD](./Vendor/SessionCore/ORIGIN.md) · [Apache-2.0](./Vendor/SessionCore/LICENSE)
