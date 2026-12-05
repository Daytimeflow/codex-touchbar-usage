<div align="center">
  <img src="assets/logo.svg" width="80" alt="AgentBar logo">
  <h1>AgentBar</h1>
  <p><sub>formerly Codex Touch Bar Usage</sub></p>
  <p><strong>See your AI quota and tokens at a glance while you code.<br>Switch apps to switch panels. Switch models to switch subscriptions.</strong></p>
  <p><a href="README.md">简体中文</a> · <strong>English</strong></p>
  <p>
    <a href="https://github.com/Daytimeflow/AgentBar/releases/latest"><img src="https://img.shields.io/github/v/release/Daytimeflow/AgentBar?style=flat-square&color=6CD438" alt="Release"></a>
    <img src="https://img.shields.io/badge/macOS-12%2B-111?style=flat-square&logo=apple" alt="macOS 12+">
    <img src="https://img.shields.io/badge/Swift-AppKit-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift AppKit">
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-111?style=flat-square" alt="License: MIT"></a>
  </p>
  <p><a href="#what-problem-does-it-solve">The problem</a> · <a href="#how-to-install-the-easiest-way">Install</a> · <a href="#6-supported-ai-tools">Supported tools</a> · <a href="#who-its-for--not-for">Who it's for</a> · <a href="#faq">FAQ</a> · <a href="#-about">About</a></p>
</div>

<p align="center">
  <img src="assets/demo.gif" alt="AgentBar MacBook Pro Touch Bar live demo">
</p>
<p align="center"><sub>Native AppKit OLED rendering: switches panels automatically on foreground focus, routes quota bars by active model, and restores the macOS Control Strip when you switch away.</sub></p>

## What problem does it solve?

When you're coding with several AI tools open, checking how much quota is left means switching windows and visiting account pages. It's easy to worry about hitting a limit halfway through. That Touch Bar above your MacBook Pro keyboard has a better job: keeping the numbers in sight.

- **Switch apps, switch panels**: focus a supported client to see its panel; the macOS Control Strip returns when you switch away.
- **Switch models, switch subscription pools**: in supported clients, the quota bars follow the model or endpoint while tokens and cost stay tied to the current client.
- **Keep an eye on the menu bar too**: choose a compact remaining or used quota readout, even without a Touch Bar or when using an external display.
- **Native Swift + AppKit**: tap for five columns of details and static `Effort` badges. `NSWorkspace` events drive switching (about 0.03 ms), with no polling while hidden; the original idle CPU measurement was `0.0%`.

<!-- Add a link here when a hands-on article or video is published. -->

## How to install (the easiest way)

You'll need macOS 12 or later. The Touch Bar panel needs a MacBook Pro with a Touch Bar; the menu bar readout also works without one or with an external display.

**Homebrew (recommended)**

```bash
brew install --cask daytimeflow/tap/codex-touchbar-usage
```

This registers a LaunchAgent and starts the helper immediately. The cask keeps its original identifier; update with `brew upgrade --cask codex-touchbar-usage`.

**GitHub Release (Apple Silicon)**: Download `CodexTouchBarUsage-v0.6.0-arm64.zip` and its `.sha256` from [Releases (v0.6.0)](https://github.com/Daytimeflow/AgentBar/releases/latest), verify the checksum, unzip, and run `./install.sh`.

**What should you see on first run?** Find the AgentBar status icon in the macOS menu bar and click it to check status. Switch to an installed and signed-in supported client: on a MacBook Pro with a Touch Bar, its panel should appear. Menu bar quota depends on available client data; a blank readout is not a quota value. See the FAQ below if you need help.

<details>
<summary><strong>Source install, diagnostics, uninstall, and development</strong></summary>

### Install from source

```bash
git clone https://github.com/Daytimeflow/AgentBar.git
cd AgentBar && ./scripts/install_touchbar_helper.sh
```

### Diagnostic CLI (isolated temporary cache, safe to run alongside the helper)

```bash
HELPER=~/Applications/CodexTouchBarHelper.app/Contents/MacOS/CodexTouchBarHelper

$HELPER --harnesses-json          # All 6 harnesses, active models & resolved subscription routes
$HELPER --once-json               # Codex snapshot (supports --no-remote / --official-only)
$HELPER --antigravity-once-json   # Antigravity quota pools & local stats
$HELPER --claude-once-json        # Claude Code stats & active route
$HELPER --opencode-once-json      # OpenCode Go quota & SQLite stats
$HELPER --dsh-once-json           # DSH ledger & routing signal
$HELPER --zcode-once-json         # ZCode subscription snapshot
$HELPER --zcode-selection-json    # Check ZCode Accessibility trust & picker model
```

Inspect service status and logs:

```bash
launchctl print gui/$(id -u)/com.local.codex-touchbar-helper
tail -f ~/.codex/touchbar-usage/helper.err.log ~/.codex/touchbar-usage/helper.out.log
```

### Uninstall & Development

```bash
# Uninstall (removes only the app & LaunchAgent; never touches ~/.codex or agent history)
brew uninstall --cask codex-touchbar-usage   # Homebrew
./uninstall.sh                                # Extracted release directory
./scripts/uninstall_touchbar_helper.sh        # Source checkout

# Build & unit tests
./scripts/build_touchbar_helper.sh
cd helper/CodexTouchBarHelper && swift test
```

</details>

<details>
<summary><strong>⚙️ Configuration (config.json), Data Sources &amp; Privacy</strong></summary>

### Configuration: `~/.codex/touchbar-usage/config.json`

Works out of the box with zero configuration. Optionally customize enabled harnesses, foreground refresh interval (`10`–`300` s), or custom app matchers:

```json
{
  "enabledHarnesses": ["codex", "antigravity", "claude", "opencode", "dsh", "zcode"],
  "refreshIntervalSeconds": 30,
  "customAppMatchers": {
    "codex": ["MyCustomCodex"],
    "claude": ["com.example.claude-wrapper"]
  }
}
```

### Data Sources

- **Codex / ChatGPT / WebCodex**: Official app-server `account/rateLimits/read` & `account/usage/read` (spawned briefly on refresh, exits immediately); offline fallback `~/.codex/sessions/*.jsonl`.
- **Antigravity**: Read-only local Cockpit Tools cache `~/.cockpit_tools/` and `~/.gemini/antigravity/brain/`.
- **Claude Code**: `~/.claude/settings.json` and incremental JSONL under `~/.claude/projects/`.
- **OpenCode**: `~/.local/share/opencode/auth.json`, `opencode.db`, and `~/.local/state/opencode/model.json`.
- **DeepSeek Harness (DSH)**: `~/.dsh/profiles/desktop/cordis.patch.yml`, `cost-meter/ledger.json`, and `requests.jsonl`.
- **ZCode**: Official plan endpoints, incremental `~/.zcode/` stats (see [docs/zcode-usage.md](docs/zcode-usage.md)), and read-only Accessibility observation of the model picker.

### Privacy & Read-Only Discipline

- Prompts, chat transcripts, API keys, access tokens, and account emails are never logged, uploaded, or stored.
- Polling never forces `account/read` token refreshes, preventing refresh-token races with desktop clients.
- After spending a reset card, AgentBar polls at ~8 s intervals (up to 3 min) until upstream updates — never fabricating `100%`, and explicitly surfacing stale or error states.
- Caches and logs live exclusively in `~/.codex/touchbar-usage/` (typically a few MB; logs >2 MB auto-rotate).

</details>

## 6 supported AI tools

| Harness | Default Panel | Model Auto-Routing |
| --- | --- | --- |
| **Codex** (`ChatGPT / WebCodex`) | Official Weekly Quota · Reset Cards · Account Tokens | `Codex Official` |
| **Antigravity** (`AGY`) | Gemini 5h / Weekly Quota · Local Tokens | Gemini → `Gem` · 3rd-party models → `3P` |
| **DeepSeek Harness** (`DSH`) | Cost Ledger · Live Model Telemetry | GPT → `Codex` · Go / GOAT / GLM → matching pool · API → Balance view |
| **Claude Code** (`Claude`) | Official 5h / Weekly Quota (fallback Local Tokens) | Auto-routes to `Claude Official` / `GLM` / `Go` / `GOAT` / `Codex` / `API` |
| **OpenCode** (`OpenC`) | OpenCode Go 5h / Monthly · Weekly Remaining | Cross-subscription routing by active model |
| **ZCode** (`ZCode`) | GLM / Go / GOAT Quotas · Local Rollout Stats | Read-only Accessibility follows visible model picker pre-send |

<details>
<summary><strong>📸 View all 6 harness panels (static overview)</strong></summary>

<br>
<p align="center">
  <img src="assets/multi-harness-showcase.png" alt="AgentBar v0.5.0 multi-harness static overview">
</p>
<p align="center"><sub>Authentic 1440×60 @2x OLED AppKit captures across all 6 AI coding harnesses, cross-subscription routing, and the tap-to-expand 5-column detail view.</sub></p>

</details>

## Who it's for / not for

**A good fit** if you use AI coding tools often on macOS and want your quota visible in the Touch Bar or menu bar.

**Not a fit** for Windows or Linux, or if you want to enter an API key into a third-party cloud service that manages your usage. AgentBar doesn't ask for an API key or upload prompts, chats, API keys, access tokens, or account emails. It reads existing local client data and, for some tools, their official quota endpoints. See the expandable data and privacy notes above for details.

## FAQ

- **Touch Bar completely black?** If the system Control Strip is missing too, restart the macOS service with `killall ControlStrip` (or `sudo pkill TouchBarServer`).
- **Gatekeeper blocks the prebuilt archive?** Releases are ad-hoc signed and not Apple-notarized. Verify the SHA-256, choose **Open Anyway** in System Settings → Privacy & Security, or build from source.
- **ZCode stops following the model after an update?** Open Accessibility Settings from the menu bar, remove the old entry, and re-enable `CodexTouchBarHelper.app`; macOS treats an updated ad-hoc signed binary as new.

<details>
<summary>Quota data not updating?</summary>

- **Antigravity cache is stale**: Data older than 20 minutes is marked stale; check that Cockpit Tools is running and refresh its quota.
- **Codex quota stops updating**: Check `codex login status` and run `codex login --device-auth` if needed.

</details>

For anything else, please open an [issue](https://github.com/Daytimeflow/AgentBar/issues).

## 🌟 About

Daytimeflow built this little tool for everyday use and shared it as open source. If it saves you a few trips to a quota page too, a ⭐ is always appreciated.

[More of my open-source tools → Daytimeflow](https://github.com/Daytimeflow)

<!-- Add a link here when a hands-on article or video is published. -->

<details>
<summary>Support and sponsorship</summary>

<div align="center">
  <h3>Support</h3>
  <p>If AgentBar saves you a few profile-page checks, a Star or a coffee is always appreciated.</p>
  <table>
    <tr>
      <th align="center">Alipay</th>
      <th align="center">WeChat</th>
    </tr>
    <tr>
      <td align="center"><img src="assets/sponsor/alipay.jpeg" alt="Alipay QR code" width="200"></td>
      <td align="center"><img src="assets/sponsor/wechat.jpeg" alt="WeChat Pay QR code" width="200"></td>
    </tr>
  </table>
  <p><sub>MIT License · Independent open-source utility, not affiliated with OpenAI, Google, Anthropic, DeepSeek, OpenCode, or ZCode · Uses macOS private system-modal Touch Bar APIs for local developer workflows.</sub></p>
</div>

</details>
