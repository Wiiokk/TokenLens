<p align="center">
  <img src="docs/images/banner.png" width="1100" alt="Token Lens">
</p>

<p align="center">
  <a href="./README.md">简体中文</a> · <strong>English</strong> · <a href="./README.ko.md">한국어</a> · <a href="./README.ja.md">日本語</a> · <a href="./README.es.md">Español</a> · <a href="./README.fr.md">Français</a> · <a href="./README.de.md">Deutsch</a> · <a href="./README.pt-BR.md">Português (Brasil)</a>
</p>

<p align="center">
  <strong>Track AI usage on your Mac, from your weekly quota down to a single request.</strong><br>
  Codex · Claude · Antigravity · DeepSeek
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/latest"><strong>↓ Download for Mac</strong></a> · <a href="./docs/guide.en.md">User guide</a> · <a href="./CHANGELOG.md">Changelog</a> · <a href="./SUPPORT.md">Support</a><br>
  <sub>macOS 26+ · Apple silicon · SwiftUI · Liquid Glass</sub>
</p>

<p align="center">
  <img src="docs/images/overview-en.png" width="1120" alt="Token Lens dashboard with sample activity, remaining quota and usage trends">
  <br><sub>Dashboard · Sample data</sub>
</p>

<p align="center">
  <strong>Download</strong> <a href="https://github.com/Wiiokk/TokenLens/releases/tag/v0.24.0">v0.24.0 (65)</a> 简体中文 · English · 한국어<br>
  <strong>Source preview</strong> <a href="./CHANGELOG.md">main (66)</a> Eight languages · Multiple accounts & shared quotas
</p>

## Usage at a glance

<table>
<tr>
<td width="40%" align="center" valign="middle">
  <a href="./docs/images/menu-en-light.png"><picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/images/menu-en-dark.png">
    <img src="./docs/images/menu-en-light.png" width="320" alt="Token Lens · Menu bar · Sample data">
  </picture></a>
  <br><sub>Menu bar · Sample data</sub>
</td>
<td width="60%" valign="middle">
  <p><strong>Will your quota last until reset?</strong><br>Check the pace in the menu bar. Once there’s enough history, compare the projected time left with your provider’s latest reading.</p>
  <p><strong>Which project used the most?</strong><br>Follow a request from the dashboard to its model, cache reads, writes and output. Compare prices using the same requests with another model.</p>
  <p><strong>Switching accounts?</strong><br>Build 66 detects your active Codex account. Assign a local nickname and color, and mark a quota as shared with ChatGPT when you’ve confirmed it.</p>
</td>
</tr>
</table>

<details>
<summary>More ways to use Token Lens</summary>

| Question | Where to look |
| --- | --- |
| How much has this task used? | Turn on **Boost** and pick a project. Track new tokens and requests as the client writes them. |
| Why did the task take so long? | **Execution** lines up model responses, tool calls and approval waits so you can spot overlapping work. |
| What changed this week? | Compare equal periods and export a **weekly PNG report**. Choose whether to include project names, session titles and amounts. |

</details>

## Get started

1. Download the file ending in `macOS-arm64.zip` from [GitHub Releases](https://github.com/Wiiokk/TokenLens/releases/latest). Unzip it and move `Token Lens.app` to Applications. The app is signed locally and has not been notarized by Apple.
2. Open Data Sources and check that your client has readable records. Local usage works without an API key.
3. Select a service and date range on the dashboard. With Token Lens active, press **⌘⇧M** for the menu bar panel or **⌘2** for the request feed.

Token Lens follows your system language by default. Choose English, Simplified Chinese, Korean, Japanese, Spanish, French, German or Brazilian Portuguese (build 66 or later) under Language in Settings → General, then relaunch. Downloads and in-app updates work without a GitHub account.

[Connect clients](./docs/guide.en.md#sources) · [Find missing records](./docs/guide.en.md#troubleshooting) · [Verify updates](./docs/guide.en.md#updates)

## Supported clients

| Service | Local records | Account data |
| --- | --- | --- |
| <img src="Sources/TokenLens/ProviderMarks/chatgpt.png" width="18" height="18" alt=""> **ChatGPT / Codex** | Codex sessions and archives | Reported quota windows, reset history and weekly estimates |
| <img src="Sources/TokenLens/ProviderMarks/claude.png" width="18" height="18" alt=""> **Claude** | Claude Code, Cowork and optional claude.ai chat sync (off by default) | Limits reported by the client or account, plus manual calibration |
| <img src="Sources/TokenLens/ProviderMarks/antigravity.png" width="18" height="18" alt=""> **Google Antigravity** | Desktop, IDE and CLI steps with token counts | Model quotas via a compatible CLI signed in with Google |
| <img src="Sources/TokenLens/ProviderMarks/deepseek.png" width="18" height="18" alt=""> **DeepSeek** | DeepSeek Harness and identifiable DeepSeek requests in other clients | Optional balance check with an API key |

Coverage depends on the fields each client supplies. Codex logs alone cannot tell you how much ChatGPT web chat quota remains. **≈** marks an estimate. API-equivalent cost applies unit prices to observed usage. Check your provider’s bill for actual charges.

## Data and privacy

Token Lens parses logs and stores usage records on your Mac. Automatic Codex quota checks and exchange rate updates are on by default. Account queries, chat sync, price lookups and software updates use the network according to your settings. See [data and network access](./docs/guide.en.md#privacy) for details.

To report an issue, share the app version, steps to reproduce and a redacted screenshot. CSV exports use aliases by default but may retain timestamps, models, costs and usage. Allowing real names can include project names, session titles or the first prompt. Keep raw logs, credentials and unreviewed exports out of public discussions.

## Support and terms

If Token Lens helped you explain a spike in usage, you can [support the project via Alipay or WeChat Pay](./SUPPORT.md). You can also open Help → Support Token Lens in the app.

All rights reserved. The source is available for inspection. Unmodified official releases are for personal, noncommercial use only. Adaptation, redistribution and commercial use require prior written permission. See the [license](./LICENSE).

---

[Report an issue](https://github.com/Wiiokk/TokenLens/issues/new?template=01-bug.yml) · [Request a feature](https://github.com/Wiiokk/TokenLens/issues/new?template=02-feature.yml) · [Report a security issue privately](https://github.com/Wiiokk/TokenLens/security/advisories/new) · [License](./LICENSE)
