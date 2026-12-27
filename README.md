<p align="center">
  <strong>English</strong> &nbsp;·&nbsp; <a href="./README.zh-CN.md">简体中文</a> &nbsp;·&nbsp; <a href="./README.ko.md">한국어</a> &nbsp;·&nbsp; <a href="./README.ja.md">日本語</a> &nbsp;·&nbsp; <a href="./README.es.md">Español</a> &nbsp;·&nbsp; <a href="./README.fr.md">Français</a> &nbsp;·&nbsp; <a href="./README.de.md">Deutsch</a> &nbsp;·&nbsp; <a href="./README.pt-BR.md">Português (Brasil)</a>
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4"><img src="./docs/images/0.25/cover-en.jpg" width="1080" alt="Token Lens · Where did your tokens go?"></a>
</p>

<p align="center">
  <strong><a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip">↓ Download for Mac</a></strong>
  &nbsp; · &nbsp; <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4">▶ Download trailer · 1:00</a>
  &nbsp; · &nbsp; <a href="./docs/guide.en.md">User guide</a>
  &nbsp; · &nbsp; <a href="./CHANGELOG.md">What’s new</a>
  <br><sub><a href="https://github.com/Wiiokk/TokenLens/releases/tag/v0.25.0">v0.25.0 (83)</a> &nbsp; / &nbsp; macOS 26+ &nbsp; / &nbsp; Apple silicon &nbsp; / &nbsp; SwiftUI + AppKit</sub>
</p>

# Where did your tokens go?

Token Lens reads the usage records your AI tools write on your Mac. Compare **Codex, Claude, Antigravity and DeepSeek**, then follow a spike from a whole month down to the request that caused it.

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4"><img src="./docs/images/0.25/dashboard-operating-en.gif" width="992" alt="Token Lens dashboard with two quota windows, a cumulative chart and a breakdown of cached and new tokens"></a>
  <br><sub>Native macOS interface · Sample data throughout the screenshots and film</sub>
</p>

<details>
<summary>View the dashboard in detail</summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/images/0.25/dashboard-en-dark.png">
    <img src="./docs/images/0.25/dashboard-en-light.png" width="1080" alt="Token Lens dashboard with two quota windows, a cumulative chart and a breakdown of cached and new tokens">
  </picture>
</p>

</details>

### Watch Token Lens in action

[**01:00** · Download trailer](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4) &nbsp; / &nbsp; [**03:12** · Product tour](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4) &nbsp; / &nbsp; [**06:19** · Full walkthrough](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4)

[**Chapter index**](./docs/watch.en.md) &nbsp; · &nbsp; 4K / 60 fps / HEVC &nbsp; · &nbsp; [1080p / H.264 ↗](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-1080p.mp4)

## A glance above your editor

<table>
<tr>
<td width="43%" valign="middle" align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4"><img src="./docs/images/0.25/hud-en.gif" width="400" alt="The HUD expands, changes provider and displays a new reply"></a>
</td>
<td width="57%" valign="middle">
  <p><strong>Will my quota last?</strong><br>Hover over the notch or the capsule on an external display. Click a provider to see its reported limits, reset times and a forecast when there’s enough history.</p>
  <p><strong>How much did this run use?</strong><br>Start <strong>Boost</strong> and pick a project. The counter follows new requests while the minute chart shows when they arrived.</p>
  <p><strong>Does the agent need me?</strong><br>The HUD separates replies, questions and approval requests. Questions and approvals stay visible by default. Ling, an optional desktop companion, can keep you company during a run.</p>
</td>
</tr>
</table>

## Trace an expensive session

Open **Sessions → Timeline** and pick a bar. Compare fresh input, reasoning, output and cache reads with the context window below. If a client omits turn IDs, the chart shows individual requests. **Execution** puts tool calls and model responses on the same clock.

<details>
<summary><strong>Explore a session timeline with sample requests</strong></summary>

![Explore a session timeline with sample requests](./docs/images/0.25/sessions-en.png)

Session grouping and full-text storage are separate controls. Encrypted local chat storage is opt-in, with a separate switch for tool inputs and outputs.

</details>

## Start in three steps

1. Download the ZIP above, unzip it and move **Token Lens.app** to Applications. The app is signed locally and has not been notarized by Apple. Existing users can choose **Check for Updates** in the app.
2. Open **Data Sources** and check that your client’s folder has readable usage records. Local counting needs no API key.
3. Pick a provider and a date range. Press **⌘2** to inspect a request. The app follows your system language or one of eight languages under **Settings → General**.

[SHA-256](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sha256) · [Ed25519](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sig) · [User guide](./docs/guide.en.md)

## Supported clients

| Supported clients | What you can see |
| --- | --- |
| <img src="./Sources/TokenLens/ProviderMarks/chatgpt.png" width="19" height="19" alt=""> **ChatGPT / Codex** | Active and archived Codex sessions, account-specific quota history and shared limits where reported. Local Codex records alone cannot measure web chat. |
| <img src="./Sources/TokenLens/ProviderMarks/claude.png" width="19" height="19" alt=""> **Claude** | Claude Code and Cowork usage, reported limits and optional claude.ai chat sync. |
| <img src="./Sources/TokenLens/ProviderMarks/antigravity.png" width="19" height="19" alt=""> **Antigravity** | Desktop, IDE and CLI steps with usage fields. A compatible signed-in CLI can supply model quotas. |
| <img src="./Sources/TokenLens/ProviderMarks/deepseek.png" width="19" height="19" alt=""> **DeepSeek** | Harness sessions and identifiable DeepSeek calls. Checking the account balance requires an API key. |

**≈** marks an estimate. API-equivalent costs use known unit prices. Unpriced usage still counts toward tokens. Your provider’s bill is the authority on charges.

## What stays on your Mac

The usage index is local. Automatic Codex quota checks and exchange rates are on by default. Account checks, price lookups, optional sync and app updates use the network. Review exports and hide project names before sharing. Never post credentials, raw logs or conversations in issues.

[HUD and session guide](./docs/guide.en.md#desktop) · [How updates are verified](./docs/guide.en.md#updates)

---

**[Support Token Lens](./SUPPORT.md)** &nbsp; · &nbsp; [Report a bug or suggest a feature](https://github.com/Wiiokk/TokenLens/issues/new/choose) &nbsp; · &nbsp; [Report a security issue privately](./SECURITY.md) &nbsp; · &nbsp; [License](./LICENSE)

Official releases are free for personal, noncommercial use. Source is available for inspection. Modification, redistribution and commercial use require written permission. Third-party code retains its own terms. [Agent HUD](./Vendor/SessionCore/ORIGIN.md) · [Apache-2.0](./Vendor/SessionCore/LICENSE)
