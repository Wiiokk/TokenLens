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
  <a href="#start">Install</a> &nbsp; · &nbsp; <a href="#flow">Usage &amp; cost</a> &nbsp; · &nbsp; <a href="#live">Live quota</a> &nbsp; · &nbsp; <a href="#turns">Sessions</a> &nbsp; · &nbsp; <a href="#work">Agents</a> &nbsp; · &nbsp; <a href="#projects">Projects</a> &nbsp; · &nbsp; <a href="#mac">Liquid Glass</a> &nbsp; · &nbsp; <a href="#clients">Clients</a> &nbsp; · &nbsp; <a href="#help">FAQ</a>
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4"><picture><source media="(prefers-reduced-motion: reduce) and (prefers-color-scheme: dark)" srcset="./docs/images/0.25/dashboard-en-dark.png"><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/dashboard-en-light.png"><img src="./docs/images/0.25/dashboard-operating-en.gif" alt="Token Lens dashboard with two quota windows, a cumulative chart and a breakdown of cached and new tokens" width="992"></picture></a>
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

<a id="flow"></a>

## Why did 61.3% of the tokens cost just 6.4%?

In this sample month, **36.4 million of 59.3 million tokens** came from cache reads. Those reads cost **USD 6.77 of an estimated USD 105.11** at the models’ API rates. The models in this example charge less for cached input.

<p align="center">
  <a href="./docs/images/0.25/tour/flow-tokens-en.png"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/flow-tokens-en.png"><img src="./docs/images/0.25/tour/flow-en.gif" alt="Usage flow highlights cache reads across eight projects, then switches the same 560 records from tokens to estimated API cost" width="992"></picture></a>
  <br><sub><a href="./docs/images/0.25/tour/flow-tokens-en.png">Token view · 61.3%</a> &nbsp; · &nbsp; <a href="./docs/images/0.25/tour/flow-cost-en.png">Cost view · 6.4%</a></sub>
</p>

Try it in **Usage flow** (⌘9). Follow a ribbon from project to model, select **Cache read** on the right and switch to **API equivalent**. The bottom line shows the selection’s share of the whole. The percentages inside the chart describe the selection itself.

For the individual calls, open **Request Feed** (⌘2). Filter by project or model, expand one response and compare fresh input, cache reads and output. Export just the matching rows to CSV.

<details>
<summary>What would the same usage cost on another model?</summary>

Select a row in **Sessions** and choose **Compare model costs**. In this separate example, the same 160 requests come to **USD 41.89** at one model’s rates and **USD 4.61** at another’s. Only the unit prices change. No prompts are sent, and the comparison makes no prediction about answer quality.

<p align="center">
  <a href="./docs/images/0.25/tour/reprice-en.png"><img src="./docs/images/0.25/tour/reprice-en.png" width="600" alt="What would the same usage cost on another model?"></a>
</p>

</details>

<a id="live"></a>

## A glance above your editor

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/minutes-en.png"><img src="./docs/images/0.25/tour/capsule-en.webp" alt="The capsule on a display without a notch expands, switches from ChatGPT to Antigravity and folds back" width="307"></picture></a> &nbsp; <a href="./docs/images/0.25/tour/history-en.png"><img src="./docs/images/0.25/tour/history-en.png" width="467" alt="Quota history plots reported readings and resets above local project activity"></a>
</p>

<p><strong>Will my quota last?</strong><br>Hover over the notch or the capsule on an external display. Click a provider to see its reported limits, reset times and a forecast when there’s enough history.</p>

<p><strong>Does the agent need me?</strong><br>Replies, questions and approvals have distinct alerts. Questions and approvals stay visible by default.</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/reply-en.png"><img src="./docs/images/0.25/tour/reply-en.webp" alt="A new reply appears under the notch and retracts after dismissal" width="520"></picture></a><br><sub>The ring around × counts down. Closing a notice leaves the approval decision to you.</sub>
</p>

### Count just this run

Start **Boost** before a refactor. Pick its project and let other sessions keep running. The counter starts at zero. A one-minute chart tracks the bursts, and the dashboard keeps the day’s total. Stopping Boost leaves your history intact.

<p align="center">
  <a href="./docs/images/0.25/tour/live-en.png"><img src="./docs/images/0.25/tour/live-en.png" width="992" alt="Boost tracks new tokens and the latest request above the separate five-hour and weekly quota windows"></a>
</p>

<details>
<summary>Read the short and long trends alongside account resets</summary>

A burst of requests can change the short-term bars while the longer trend stays steady. Click the bars to see both time ranges. The windows adapt to recent activity.

<p align="center">
  <a href="./docs/images/0.25/tour/pace-en.png"><img src="./docs/images/0.25/tour/pace-en.png" width="404" alt="Short-term samples are still arriving while the longer window already has a trend"></a>
</p>

The bars count local tokens. The forecast uses account readings and adjusts with new samples. Switch Codex accounts and each keeps its own quota history. Open the history chart to compare a reset with local activity around that time.

</details>

<a id="turns"></a>

## What happened on turn 47?

The selected turn added **12.7k tokens** and read **7.82k** from cache. Read the two charts together. The top shows new work per turn. The lower curve follows the context window, with dashed lines where the client recorded compaction.

<p align="center">
  <a href="./docs/images/0.25/tour/timeline-en.png"><img src="./docs/images/0.25/tour/timeline-en.png" width="760" alt="Turn 47 pinned above a context curve with a 272k limit and five compaction markers"></a>
</p>

Open **Sessions → Timeline** and pick a bar. Compare fresh input, reasoning, output and cache reads with the context window below. If a client omits turn IDs, the chart shows individual requests. **Execution** puts tool calls and model responses on the same clock.

<details>
<summary><strong>Explore a session timeline with sample requests</strong></summary>

![Explore a session timeline with sample requests](./docs/images/0.25/sessions-en.png)

Session grouping and full-text storage are separate controls. Encrypted local chat storage is opt-in, with a separate switch for tool inputs and outputs.

</details>

<a id="work"></a>

## Which agent needs an answer?

Open **Agents** (⇧⌘A). Here, two of three sessions need input. Pick one to inspect the task, return to its client or draft a message for a supported local CLI.

<p align="center">
  <a href="./docs/images/0.25/tour/task-en.png"><img src="./docs/images/0.25/tour/task-en.png" width="860" alt="Atlas Studio and Orbit Notes need input while Gallery is still working"></a>
</p>

### Where did the two and a half minutes go?

In **Execution** (⇧⌘E), the first token arrived after **4.6 seconds**. Tools were active for **2:02** of the **2:30** run. Several bars overlap. Adding their lengths would count the same seconds twice. The trace leaves **28 seconds** unattributed.

<p align="center">
  <a href="./docs/images/0.25/tour/execution-en.png"><img src="./docs/images/0.25/tour/execution-en.png" width="992" alt="Overlapping commands, a connector, search and a subagent on one timeline"></a>
</p>

<a id="projects"></a>

## From one busy day to a month of projects

Pin a day in **Trends** (⌘3), compare two periods, then group the cost change by project or model. The waterfall shows which changes offset one another. In **Models** (⌘4), compare speed, latency and reasoning effort when the client records them.

The **monthly project map** shows eight projects here. Size tracks tokens, color identifies the main model, and a line connects projects active on the same day. Open **Projects** (⌘5) to follow one project through its sessions and milestones.

<p align="center">
  <a href="./docs/images/0.25/tour/atlas-en.png"><img src="./docs/images/0.25/tour/atlas-en.png" width="444" alt="Eight projects on a monthly map, linked by days they were active together"></a> &nbsp; <a href="./docs/images/0.25/tour/report-en.png"><img src="./docs/images/0.25/tour/report-en.png" width="335" alt="Seven-day report with 204 requests and project names, session titles and amounts hidden"></a>
</p>

Before sharing a **weekly report**, choose whether to include project names, session titles and amounts. Preview the PNG first. For a CSV, check timestamps, model names and costs even if you use aliases.

<details>
<summary>Replay a day across projects</summary>

In **Active Hours** (⌘7), switch the heatmap between tokens, requests and cost. Play a day to follow each project on its own lane. Playback skips quiet stretches.

<p align="center">
  <a href="./docs/images/0.25/tour/heat-en.png"><img src="./docs/images/0.25/tour/heat-en.png" width="928" alt="Replay a day across projects"></a>
</p>

</details>

<a id="mac"></a>

## Liquid Glass, the desktop HUD and Ling

Watch the wallpaper move through the sidebar as the window slides. **Settings → Appearance** lets you adjust transparency and the background grid. For the HUD, choose a material, set separate lighting for idle and working states, and decide how long notifications stay.

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/glass-en.png"><img src="./docs/images/0.25/tour/glass-en.webp" alt="A native Liquid Glass window moves across the Mac desktop" width="351"></picture></a> &nbsp; <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/ling-en.png"><img src="./docs/images/0.25/tour/ling-en.webp" alt="Ling jumps into the signal ring in the closing shot of the trailer" width="411"></picture></a><br><sub>Mac recording · Liquid Glass at 00:15 and Ling’s closing scene at 00:55 in the trailer</sub>
</p>

**Ling** lives in the sidebar until you invite her onto the desktop. Start a focus timer, check today’s usage or offer her a snack. A heart marks her favorites.

<details>
<summary>See Ling’s 25-minute focus timer and today’s model breakdown</summary>

<p align="center">
  <a href="./docs/images/0.25/tour/companion-en.png"><img src="./docs/images/0.25/tour/companion-en.png" width="800" alt="See Ling’s 25-minute focus timer and today’s model breakdown"></a>
</p>

</details>

<a id="start"></a>

## Start in three steps

1. Download the ZIP above, unzip it and move **Token Lens.app** to Applications. The app is signed locally and has not been notarized by Apple. Existing users can choose **Check for Updates** in the app.
2. Open **Data Sources** and check that your client’s folder has readable usage records. Local counting needs no API key.
3. Pick a provider and a date range. Press **⌘2** to inspect a request. The app follows your system language or one of eight languages under **Settings → General**.

[SHA-256](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sha256) · [Ed25519](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sig) · [User guide](./docs/guide.en.md)

<a id="clients"></a>

## Supported clients

| Supported clients | What you can see |
| --- | --- |
| <img src="./Sources/TokenLens/ProviderMarks/chatgpt.png" width="19" height="19" alt=""> **ChatGPT / Codex** | Active and archived Codex sessions, account-specific quota history and shared limits where reported. Local Codex records alone cannot measure web chat. |
| <img src="./Sources/TokenLens/ProviderMarks/claude.png" width="19" height="19" alt=""> **Claude** | Claude Code and Cowork usage, reported limits and optional claude.ai chat sync. |
| <img src="./Sources/TokenLens/ProviderMarks/antigravity.png" width="19" height="19" alt=""> **Antigravity** | Desktop, IDE and CLI steps with usage fields. A compatible signed-in CLI can supply model quotas. |
| <img src="./Sources/TokenLens/ProviderMarks/deepseek.png" width="19" height="19" alt=""> **DeepSeek** | Harness sessions and identifiable DeepSeek calls. Checking the account balance requires an API key. |

**≈** marks an estimate. API-equivalent costs use known unit prices. Unpriced usage still counts toward tokens. Your provider’s bill is the authority on charges.

Antigravity groups activity by client and can include several model providers. Its results may overlap other views. Adding all four totals can count a request twice.

<a id="help"></a>

## Common questions

<details>
<summary>Data Sources found files. Why is the dashboard empty?</summary>

Check the selected client and dates, then open **Data Sources** (⌘8). Look for recent records with usage fields. Compressed Codex logs require **zstd**. When the client has finished writing, press **⌘R** to refresh.

</details>

<details>
<summary>I can see tokens. Why is there a dash for quota?</summary>

The local log can contain usage even when the service hasn’t supplied a limit. Check the signed-in account and the time of its last reading. A dash means no reading is available. Your account may still have quota left.

</details>

<details>
<summary>Where does the price for a new model come from?</summary>

Check **Settings → Pricing** for the exact model ID and any local rules. A missing price leaves that usage out of the cost subtotal. Its tokens still appear in the charts.

</details>

## What stays on your Mac

The usage index is local. Automatic Codex quota checks and exchange rates are on by default. Account checks, price lookups, optional sync and app updates use the network. Review exports and hide project names before sharing. Never post credentials, raw logs or conversations in issues.

[HUD and session guide](./docs/guide.en.md#desktop) · [How updates are verified](./docs/guide.en.md#updates)

---

**[Support Token Lens](./SUPPORT.md)** &nbsp; · &nbsp; [Report a bug or suggest a feature](https://github.com/Wiiokk/TokenLens/issues/new/choose) &nbsp; · &nbsp; [Report a security issue privately](./SECURITY.md) &nbsp; · &nbsp; [License](./LICENSE)

Official releases are free for personal, noncommercial use. Source is available for inspection. Modification, redistribution and commercial use require written permission. Third-party code retains its own terms. [Agent HUD](./Vendor/SessionCore/ORIGIN.md) · [Apache-2.0](./Vendor/SessionCore/LICENSE)
