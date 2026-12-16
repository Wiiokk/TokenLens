<p align="center">
  <img src="docs/images/icon.png" width="88" height="88" alt="">
</p>

<h1 align="center">Token Lens</h1>

<p align="center">
  <strong>Trace AI usage on your Mac, from a weekly limit down to a single request.</strong><br>
  ChatGPT / Codex · Claude · Google Antigravity · DeepSeek
</p>

<p align="center">
  <a href="./README.md">简体中文</a> · <strong>English</strong> · <a href="./README.ko.md">한국어</a> · <a href="./docs/guide.ja.md">日本語</a> · <a href="./docs/guide.es.md">Español</a> · <a href="./docs/guide.fr.md">Français</a> · <a href="./docs/guide.de.md">Deutsch</a> · <a href="./docs/guide.pt-BR.md">Português (Brasil)</a>
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/latest"><strong>Download for Mac ↗</strong></a>　·　<a href="./docs/guide.en.md">User guide</a>　·　<a href="./CHANGELOG.md">Changelog</a>　·　<a href="./SUPPORT.md">Support the project</a>
</p>

<p align="center">
  <img src="docs/images/overview-en.png" width="1120" alt="Token Lens dashboard with sample activity, remaining quota and usage trends">
  <br><sub>macOS 26+ · Apple silicon · Native SwiftUI and Liquid Glass · Sample data</sub>
</p>

## Where did today’s quota go?

Two projects ran all morning and your quota took a dip. Check the pace in the menu bar, then click live usage in the dashboard. Follow the requests through the flow chart to see which model read the most cached tokens and which project sent the most fresh input.

| Question | Where to look |
| --- | --- |
| Will my quota last until reset? | The **quota card** puts the latest reading beside a local estimate. With enough data, check the trend, projected time to exhaustion and calibration history. |
| How much has this task used? | Turn on **Boost** and pick a project. Track new tokens and requests as the client writes them. |
| Why did the task take so long? | **Execution** lines up model responses, tool calls and approval waits so you can spot overlapping work. |
| What would another model cost? | **Model comparison** applies a different model’s known prices to the same mix of input, cache and output. |
| What changed this week? | Compare equal periods and export a **weekly PNG report**. Choose whether to include project names, session titles and amounts. |

## What connects?

| Service | Local records | Account data |
| --- | --- | --- |
| **ChatGPT / Codex** | Codex sessions and archives | Reported quota windows, reset history and weekly estimates |
| **Claude** | Claude Code, Cowork and optional claude.ai chat sync (off by default) | Limits reported by the client or account, plus manual calibration |
| **Google Antigravity** | Desktop, IDE and CLI steps with token counts | Model quotas via a compatible CLI signed in with Google |
| **DeepSeek** | DeepSeek Harness and identifiable DeepSeek requests in other clients | Optional balance check with an API key |

Coverage depends on the fields each client supplies. Codex logs alone cannot tell you how much ChatGPT web chat quota remains. **≈** marks an estimate. API-equivalent cost applies unit prices to observed usage. Check your provider’s bill for actual charges.

## Get started

1. Download the file ending in `macOS-arm64.zip` from [GitHub Releases](https://github.com/Wiiokk/TokenLens/releases/latest). Unzip it and move `Token Lens.app` to Applications. The app is signed locally and has not been notarized by Apple.
2. Open Data Sources and check that your client has readable records. Local usage works without an API key.
3. Select a service and date range on the dashboard. With Token Lens active, press **⌘⇧M** for the menu bar panel or **⌘2** for the request feed.

Token Lens follows your system language by default. Choose English, Simplified Chinese, Korean, Japanese, Spanish, French, German or Brazilian Portuguese (build 66 or later) under Language in Settings → General, then relaunch. Downloads and in-app updates work without a GitHub account.

[Connect clients](./docs/guide.en.md#sources) · [Find missing records](./docs/guide.en.md#troubleshooting) · [Verify updates](./docs/guide.en.md#updates)

## Data and privacy

Token Lens parses logs and stores usage records on your Mac. Automatic Codex quota checks and exchange rate updates are on by default. Account queries, chat sync, price lookups and software updates use the network according to your settings. See [data and network access](./docs/guide.en.md#privacy) for details.

To report an issue, share the app version, steps to reproduce and a redacted screenshot. CSV exports use aliases by default but may retain timestamps, models, costs and usage. Allowing real names can include project names, session titles or the first prompt. Keep raw logs, credentials and unreviewed exports out of public discussions.

## Support and terms

If Token Lens helped you explain a spike in usage, you can [support the project via Alipay or WeChat Pay](./SUPPORT.md). You can also open Help → Support Token Lens in the app.

All rights reserved. The source is available for inspection. Unmodified official releases are for personal, noncommercial use only. Adaptation, redistribution and commercial use require prior written permission. See the [license](./LICENSE).
