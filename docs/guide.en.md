[← Token Lens](../README.md) · **English** · [简体中文](guide.zh-CN.md) · [한국어](guide.ko.md) · [日本語](guide.ja.md) · [Español](guide.es.md) · [Français](guide.fr.md) · [Deutsch](guide.de.md) · [Português (Brasil)](guide.pt-BR.md)

# Token Lens user guide

[Get started](#start)　[Connect clients](#sources)　[Quota and trends](#quota)　[Usage and cost](#cost)　[Desktop HUD, sessions and Ling](#desktop)　[Privacy](#privacy)　[Updates](#updates)　[Troubleshooting](#troubleshooting)

<a id="start"></a>
## Get started

On an Apple silicon Mac running macOS 26 or later, download the file ending in `macOS-arm64.zip` from the [latest release](https://github.com/Wiiokk/TokenLens/releases/latest). Unzip it and move `Token Lens.app` to Applications. The release is signed locally and has not been notarized by Apple. Check the source first. If macOS displays a warning, see [updates and verification](#updates).

Open Settings → General → Language. Follow the system language or choose English, Simplified Chinese, Korean, Japanese, Spanish, French, German or Brazilian Portuguese, then relaunch the app. The first scan of compressed logs can take time. Open Data Sources to see discovered folders, record counts and recent activity. The dashboard follows the selected service and date range. With the desktop HUD enabled, hover over the notch or capsule and choose a service using its circular icon. The menu bar quota ring follows the dashboard selection. Moving the pointer across the icons keeps your selection. Click an icon to switch agents.

| With Token Lens active | Action |
| --- | --- |
| ⌘1 / ⌘2 / ⌘3 | Dashboard, request feed, trends |
| ⌘4 / ⌘5 / ⌘6 | Models, projects, sessions |
| ⌘7 / ⌘8 | Active hours, data sources |
| ⌘9 / ⌘⇧E | Usage flow, execution analysis |
| ⌘⇧A | Agents |
| ⌘⇧M / ⌘R | Toggle the menu bar panel, refresh data |
| ← / → / Esc | Step through pinned chart readings, release the pin |

<a id="sources"></a>
## Connect clients

Enable each client and set its path in Settings → Data Sources. Open Data Sources in the sidebar to inspect scan results and optional integrations. Local counts advance when the client writes usage records.

### ChatGPT / Codex

Token Lens scans `sessions` and `archived_sessions` under `~/.codex` or `$CODEX_HOME`. Response IDs prevent double counting. Enable compressed sessions and install `zstd` to read `.zst` or `.zstd` files. These local records come from Codex. Separate chat quota appears only when the client explicitly reports a separate pool.

Quota readings come from session snapshots or the signed-in Codex account. Turn off automatic account checks in Settings → General if you prefer. For approval reminders, connect the relevant callback in Data Sources and enable alerts in General. When a session needs your input, open it and respond in the original client.

**Switching accounts**　Sign in to the other account in Codex. With automatic checks enabled, changes to sign-in file metadata or new activity from a different account trigger verification. Token Lens hides the previous reading while checking. If verification fails, click Refresh to retry. Click the account name beside the quota on the dashboard to see the last reading, observation time and reset time for each account. Use the pencil to choose a local nickname and color. Viewing history does not sign you in to other accounts.

**Shared usage**　An explicit shared quota appears once. If the client only reports Codex and you confirmed sharing in ChatGPT, edit that account and choose “Treat ChatGPT and Codex as sharing a quota”. This does not change your subscription. Separately reported pools stay separate. When the measured drop exceeds what local requests can explain, Token Lens shows the measurement, excludes that interval from calibration and resumes forecasting with new evidence. It cannot identify whether the extra usage came from chat or another device. [How OpenAI counts shared usage](https://help.openai.com/en/articles/20001625-understanding-chatgpt-and-codex-shared-usage-limits)

### Claude

Token Lens looks for Claude Code records in `~/.claude/projects`, `~/.config/claude/projects`, `$CLAUDE_CONFIG_DIR/projects` and Cowork tasks. You can add extra folders. Message and request identifiers help merge duplicate records. Connect the Claude Code status line in Data Sources for any five-hour or weekly limits the client reports.

Connect claude.ai for account-reported quota windows. Chat sync is off by default. Even after sign-in, sync starts only when you turn on **Include chats from claude.ai and the app** in Settings → Data Sources. Token Lens then estimates chat usage from text length, excluding system prompts. The synced ledger stores metadata such as titles and counts. You can also calibrate manually using Claude’s `/usage` or your account usage page.

### Google Antigravity

Token Lens checks `antigravity`, `antigravity-ide` and `antigravity-cli` under `~/.gemini` for transcripts with token counts. The Antigravity filter groups work by client and can include different model providers. Other services filter by model provider. Adding the results of those views can count some requests twice.

With a default data folder and Antigravity CLI 1.5.22 or later signed in to Google, Token Lens can read model quotas through `agy usage --json`. For Gemini API key usage, check Google AI Studio.

<details>
<summary>Optional CLI step counts and session status</summary>

This command runs a real task. Replace the text in quotes with your task. The original output stays visible in your terminal. Token Lens merges a captured step with a matching native transcript.

```sh
agy -p 'your task' --output-format stream-json | '/Applications/Token Lens.app/Contents/MacOS/TokenLens' --capture-antigravity
```

For session status and quota snapshots, merge the following field into `~/.gemini/antigravity-cli/settings.json`. If you already have a `statusLine` script, keep it and forward the same JSON input to the command below.

```json
{
  "statusLine": {
    "type": "command",
    "command": "'/Applications/Token Lens.app/Contents/MacOS/TokenLens' --antigravity-statusline"
  }
}
```

</details>

### DeepSeek

Harness scans `$DSH_HOME/sessions` or `~/.dsh/sessions` by default. Select either the root folder or the `sessions` folder. Compressed logs require `zstd`. Token Lens takes the latest generation of each session, skips inherited branch history and links subagents to the parent session.

Local usage works without a key. For balance checks, save a DeepSeek API key in Settings → Data Sources. After relaunching, click Refresh to read the key from Keychain for the current app session. Browsing sources does not read the key. Balances distinguish paid and granted credits by currency. Account balances, API-equivalent costs and concurrency limits measure different things.

<a id="quota"></a>
## Understand quota and trends

**Measured quota** comes from an account reading or local snapshot. Check the observation and reset times. **≈** marks a local estimate. Click the weekly quota to inspect the included requests, calibration intervals, past errors and personalization weight when available.

For example, your account might still report 19% while new requests move the estimate from 18.91% to 18.87%. Both values display as 18.9% in standard mode. Boost can show two decimals with enough evidence. Later measurements may revise the estimate in either direction.

- **Standard mode** can show tenths after the first measured one-point drop and subsequent comparable requests. An observation close to the first receipt helps exclude idle time. The app keeps the measured value when evidence is insufficient.
- **Early Boost estimates** can use at least two comparable intervals from the preceding cycle within the last 48 hours. The account, pool and window must match. Only confirmed work since the new reading counts. The first measured change retires the previous rate. Estimates can move in either direction.
- **Calibration**　With at least four comparable one-point drops over the last 48 hours in the same account, pool and cycle, Token Lens predicts each next interval from earlier data and scores it against the measurement. It compares total tokens, fresh input, cache reads, output and request count. Recent performance counts more. Personalization can contribute up to 80% and only applies when it beats the baseline.
- **Concurrent requests** sometimes produce a late receipt. If a single receipt arrives up to five seconds late, represents at most 3% of tokens in that interval and at least three others arrived on time, the on-time share can still calibrate the estimate. Identical readings do not add training samples. The quota timeline distinguishes scheduled resets from early refills. A reset card can be marked as a possible redemption until a receipt confirms it.
- **The trend chart** divides the observed period into 12 intervals. Six gray bars and six colored bars share a square-root scale. Request or reading intervals determine the time span, usually 1–5 minutes for short and 10–60 minutes for long. A single window alternates every 60 seconds if both are ready. With two windows, the five-hour limit shows short and the weekly limit shows long. Pin either span in General.
- **Chart refreshes**　Standard mode and Boost update the bars, direction and sweep together on a 30-second cycle. The sweep only runs when a new reading arrives or the time span changes. Boost quota figures still update live.
- **Rate change**　A +25% label means the average consumption rate in the second half was 25% higher than in the first. The percentage appears only when the comparison is reliable and space allows. Hover or click for the time span, source and underlying values. When quota barely changes, the chart can use confirmed local tokens for the same Codex account. The hourglass means it needs more samples.
- **Time to exhaustion** uses changes in measured quota. The forecast disappears during idle periods or when evidence is too sparse. Other devices, model changes and the share of cached input can all affect forecasts.

<a id="cost"></a>
## Check usage and cost

1. Enable Boost on the dashboard and select a project. Live rate averages tokens per minute over the last 15 minutes. The arrow compares rolling averages now, three minutes ago and six minutes ago. The quota card uses its own short and long trends.
2. Click live usage to open the request feed. Click a row for details and click it again to close. Fresh input excludes cache reads. Output includes reasoning tokens. Claude Code’s cumulative totals can fill gaps for compaction and background work. Compaction figures can be estimates until the next total arrives.
3. In usage flow, hover over a project and click a band to pin the filter. Each band shows the selected component’s contribution. Related records show the entire request. Execution lanes can overlap, so summing their durations can overstate elapsed time.
4. Prices are per million tokens. Local rules take priority. If cache write duration is unknown and both prices are available, request details show a range. Priced subtotals cover only known rates. Missing prices stay unpriced. Review subscription fees, account balance and API-equivalent cost separately.

When you switch quickly between the dashboard, request feed, trends and sessions, Token Lens reuses tables and pauses animations on hidden pages. It batches costly scans while the main window is hidden. The HUD and glow pause when the screen locks or sleeps. The HUD returns collapsed when you resume your session.

<a id="desktop"></a>
## Desktop HUD, sessions and Ling

**Look up from your editor.** Open Settings → Desktop HUD. Choose the notch, capsule or a screen edge. Hover to expand, click a provider to change it and pin the panel to keep it open. Pick separate lighting for active work and idle time. Set the dismissal interval under notifications, or keep questions and approvals until you respond.

**See what changed.** The line covers the last minute. Today’s total includes all recorded usage for the selected provider. Boost counts new usage since you started the run. In Sessions → Timeline, click a bar to inspect the calls in that turn. A dashed line marks a recorded context compaction.

**Make it yours.** Settings → Appearance includes Liquid Glass, transparency and the background grid. Open Ling from the sidebar to choose a snack or start a focus timer. Settings → Ling controls interactions, reminders and power saving.

**Choose what to keep.** Archiving a session changes its place in the list. Saving full messages requires a separate opt-in under General. The local chat archive is encrypted. Tool inputs and outputs have their own switch. Review any exported file before sharing it.

[▶ 06:19 · English](watch.en.md)

<a id="privacy"></a>
## Data and network access

| Feature | What it uses |
| --- | --- |
| Local scans | Session files stay in the client folders. The usage index is in `~/Library/Caches/local.tokenlens.app/LedgerIndex`. Local records and quota history can be written to `~/Library/Application Support/Token Lens` and `~/Library/Application Support/TokenLens`. |
| Account checks | Automatic Codex quota checks are enabled by default. Antigravity uses the signed-in local CLI. Claude web data requires an account connection. DeepSeek balance checks access the account API with a key stored in macOS Keychain. |
| Prices and exchange rates | Automatic checks download the [public OpenAI price list](https://developers.openai.com/api/docs/pricing/) daily and sooner when a recent request uses an unpriced new model. Model names and logs stay local. If verification fails, Token Lens keeps the last valid prices. Totals include known charges only. Automatic USD/CNY updates are on by default and use `open.er-api.com`. Adjust these in Prices and General respectively. |
| Updates and diagnostics | Update checks use the GitHub Releases API. Local diagnostics in `~/Library/Logs/Token Lens/TokenLens.log` include scan counts, timestamps and quota changes. |

Preview a weekly report before sharing. Hide project names, session titles and amounts as needed. CSV exports use aliases by default but may retain timestamps, models, costs and usage. Allowing real names can include project names, branches, session titles or the first prompt. Review the exported file before sharing. Keep full ledgers, session logs, credentials and unredacted screenshots private.

<a id="updates"></a>
## Updates and verification

Check for updates from the Token Lens menu or Settings → General. Confirm to start downloading. The panel shows progress, speed and estimated time left. You can cancel the download. The updater checks size, SHA-256 and the Ed25519 release signature before extraction. It then verifies the app identifier, version, system requirements and code signature. Verification and installation continue after the download reaches 100%.

For a manual download, save the ZIP and its matching `.zip.sha256` file together. Open that folder in Terminal and run the following command with the filename for your version.

```sh
shasum -a 256 -c Token-Lens-v0.25.0-macOS-arm64.zip.sha256
```

If the checksum fails, stop and download a fresh copy from the release page. The checksum compares file contents. Release signing and Apple notarization serve separate purposes.

<a id="troubleshooting"></a>
## Troubleshooting

| Symptom | Check first |
| --- | --- |
| Files found, zero usage | Check the service and date range. Make sure the client finished writing records with usage fields. Compressed files require `zstd`. With Homebrew, run `brew install zstd`. |
| Local usage appears but quota is missing | Confirm the account, sign-in status and data folder. The client must report the relevant window. |
| Animations seem less frequent | Check Low Power Mode and Reduce Motion. Rapid repeated navigation can also skip duplicate animations. |
| Update failed | Check your connection, write access to the installation folder and available space. If an older version cannot reach the new releases, install manually. |
| Need more detail | Open the diagnostic log in Settings → General. When reporting a problem, include app and macOS versions, the client, steps to reproduce and only the relevant redacted lines. |

[Back to the overview](../README.en.md)　·　[Changelog](../CHANGELOG.md)　·　[Support the project](../SUPPORT.md)　·　[License](../LICENSE)
