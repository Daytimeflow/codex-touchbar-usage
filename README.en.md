<div align="center">
  <img src="assets/logo.svg" width="112" alt="AgentBar logo">
  <h1>AgentBar</h1>
  <p><sub>formerly <strong>Codex Touch Bar Usage</strong> · repository URL &amp; Homebrew Tap kept intact for compatibility</sub></p>
  <p>
    <strong>Native MacBook Pro Touch Bar quota, reset-card &amp; token monitor for 6 AI Coding Agent Harnesses.</strong>
  </p>
  <p>
    Built for <strong>Codex / ChatGPT / WebCodex</strong>, <strong>Antigravity</strong>, <strong>Claude Code</strong>, <strong>OpenCode</strong>, <strong>DeepSeek Harness (DSH)</strong>, and <strong>ZCode</strong> —<br>
    auto-switches panels by foreground app, and auto-switches quota subscriptions by the active model in your conversation.
  </p>
</div>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong>
</p>

<div align="center">

[![License: MIT](https://img.shields.io/badge/license-MIT-111?style=flat-square)](LICENSE)
[![Release](https://img.shields.io/github/v/release/Daytimeflow/codex-touchbar-usage?style=flat-square&color=8DFF55)](https://github.com/Daytimeflow/codex-touchbar-usage/releases/latest)
[![macOS](https://img.shields.io/badge/macOS-12%2B%20Touch%20Bar-111?style=flat-square&logo=apple)](#requirements)
[![Swift](https://img.shields.io/badge/Swift-Native%20AppKit-F05138?style=flat-square&logo=swift&logoColor=white)](helper/CodexTouchBarHelper)
[![Harnesses](https://img.shields.io/badge/AI%20Harnesses-6%20Supported-8DFF55?style=flat-square)](#supported-harnesses--data-sources)
[![Homebrew](https://img.shields.io/badge/Homebrew-Tap-FBB040?style=flat-square&logo=homebrew&logoColor=111)](#installation)

</div>

<p align="center">
  <img src="assets/multi-harness-showcase.png" alt="AgentBar v0.5.0 multi-harness native Touch Bar showcase">
</p>
<p align="center"><sub>Authentic 1440×60 @2x OLED AppKit captures across 6 AI coding harnesses, cross-subscription auto-routing, and the tap-to-expand 5-column detail view.</sub></p>

<p align="center">
  <img src="assets/demo.gif" alt="AgentBar animated Touch Bar focus switching demo">
</p>
<p align="center"><sub>Live focus switching: appears automatically when a supported AI coding harness is frontmost; hides and restores the macOS Control Strip when you switch away.</sub></p>

---

## Why AgentBar

### 1. Focus-Aware Across 6 AI Coding Harnesses
Driven directly by `NSWorkspace.didActivateApplicationNotification` (~**0.03 ms** dispatch). Focusing **Codex / ChatGPT / WebCodex**, **Antigravity**, **Claude Code**, **OpenCode**, **DeepSeek Harness (DSH)**, or **ZCode** presents its Touch Bar strip immediately. Switching to any other app restores macOS brightness, volume, and system controls — with **zero background polling and zero network traffic while hidden**.

### 2. Universal Harness × Subscription Auto-Routing (v0.5.0)
Modern coding workflows routinely mix multiple models and subscriptions inside a single desktop client. AgentBar v0.5.0 decouples the **active harness** from the **active subscription pool**:
- Whenever you switch models or custom endpoints inside **DSH**, **Antigravity**, **Claude Code**, **OpenCode**, or **ZCode**, the **left quota bars automatically route to the matching subscription pool** (`Codex Official`, `Antigravity Gemini`, `Antigravity 3P`, `OpenCode Go`, `GLM Coding Plan`, `CommandCode GOAT`, or `Pay-as-you-go API` telemetry);
- Meanwhile, the **right-side summary stays anchored to the active harness's own token / cost totals** — so switching apps switches panels, and switching models switches subscriptions.

### 3. Native OLED Instrument UI · Tap-to-Expand · Menu Bar Control
- **Pure Swift + AppKit `NSTouchBar` Custom View**: no Electron, no WebView; crisp partial-fill capsules, warning thresholds, and reset-card slots rendered natively at @2x OLED sharpness.
- **Tap Any Panel for 5-Column Details**: tap anywhere on the Touch Bar to expand full multi-window & multi-subscription breakdowns (5h / weekly / monthly / Gem / 3P / GLM / latest model / cache hit ratio), and tap again to collapse.
- **Lightweight macOS Menu Bar Status Entry**: switch between **Auto-Follow Frontmost App** and **Lock Harness**, trigger **Refresh Now**, jump straight to **Accessibility Settings**, or open diagnostic logs.

### 4. Privacy & Read-Only Discipline
- **Zero content collection**: prompts, chat transcripts, API keys, access tokens, and account emails are never logged, uploaded, or persisted.
- **Zero credential races**: strictly read-only over existing local configs and session logs; never forces `account/read` token refreshes while polling (avoiding refresh-token races with desktop apps).
- **Never fabricates quota**: after a reset card is spent, AgentBar polls at ~8 s intervals (up to 3 min) until the upstream cycle genuinely updates — never faking `100%`, and surfacing stale/error states explicitly.

---

## Supported Harnesses & Data Sources

| Harness | Default Bundle IDs / Names | Quota / Subscription Source | Local Token / Cost Source | Active-Model Routing Signal |
| --- | --- | --- | --- | --- |
| **Codex / ChatGPT / WebCodex** | `com.openai.codex`<br>`dev.webcodex.desktop`<br>`Codex` / `ChatGPT` / `WebCodex Desktop` | Official app-server `account/rateLimits/read` (reset-card fallback `wham/rate-limit-reset-credits`) | Official `account/usage/read`; offline fallback `~/.codex/sessions/*.jsonl` | `~/.codex/sessions/*.jsonl` (`turn_context`) → `Codex Official` |
| **Antigravity (`AGY`)** | `com.google.antigravity`<br>`Antigravity` | Local Cockpit Tools cache `~/.cockpit_tools/cache/quota_api_v1_desktop/` & `platform-quota-history-v1.sqlite` (Gemini 5h/1W & 3P 5h/1W) | `~/.gemini/antigravity/brain/` transcripts & `conversation_summaries.db` | Latest transcript model (Gemini → `Gem` pool; third-party models → `3P` pool) |
| **Claude Code (`Claude`)** | `com.anthropic.claudefordesktop`<br>`Claude` | Auto-routes by custom endpoint / model (`GLM Coding Plan`, `OpenCode Go`, `GOAT`, `Codex Official`, or `Pay-as-you-go API`) | `~/.claude/projects/` incremental JSONL stats (with cache hit ratio) | `~/.claude/settings.json` custom base URL + latest `projects/` JSONL model |
| **OpenCode (`OpenC`)** | `ai.opencode.desktop`<br>`OpenCode` | Official OpenCode Go endpoint (`~/.local/share/opencode/auth.json` or ZCode Go credentials) + cross-pool routing | `~/.local/share/opencode/opencode.db` read-only incremental SQLite scan | `~/.local/state/opencode/model.json` + newest `opencode.db` message model/provider |
| **DeepSeek Harness (`DSH`)** | `com.deepseek.dsh`<br>`DeepSeek Harness` / `DSH` | Auto-routes by active model/provider (GPT → `Codex Official`, Go → `OpenCode Go`, GOAT → `GOAT`, GLM → `GLM`, DeepSeek/OpenRouter/API → `API` telemetry) | `~/.dsh/storages/cost-meter/ledger.json` & `~/.dsh/storages/dsh-opencode/requests.jsonl` | `~/.dsh/profiles/desktop/cordis.patch.yml` & `requests.jsonl` |
| **ZCode (`ZCode`)** | `dev.zcode.app`<br>`ZCode` | Official `GLM Coding Plan`, `OpenCode Go`, `CommandCode GOAT` endpoints; GPT routes to local Codex Official login (not Sub2API) | `~/.zcode/` incremental rollout totals (see [docs/zcode-usage.md](docs/zcode-usage.md)) | Read-only macOS Accessibility observation of the visible model picker (follows selection before sending) |

> Caches and logs live in `~/.codex/touchbar-usage/`. The Codex app-server is launched briefly only when refreshing official Codex data and exits immediately afterward.

---

## Requirements

- MacBook Pro with Touch Bar
- macOS 12 or later
- Any one or more of the 6 supported AI Coding Agent Harnesses installed (official Codex quota requires a local `~/.codex/auth.json`)
- Homebrew / GitHub Release installs require no Swift toolchain; source builds require Xcode or Command Line Tools

> Note: AgentBar uses macOS private system-modal Touch Bar capabilities. It is designed for local developer workflows and open-source use, not App Store distribution.

---

## Installation

### Homebrew (recommended)

The Homebrew Cask retains the original package identifier for seamless upgrades:

```bash
brew install --cask daytimeflow/tap/codex-touchbar-usage
```

The cask installs `CodexTouchBarHelper.app`, registers its LaunchAgent, and starts it immediately — no `brew services start` required.

Upgrade:

```bash
brew update
brew upgrade --cask codex-touchbar-usage
```

### GitHub Release (Apple Silicon)

Download `CodexTouchBarUsage-v0.5.0-arm64.zip` and its `.sha256` checksum from [Releases](https://github.com/Daytimeflow/codex-touchbar-usage/releases/latest):

```bash
shasum -a 256 -c CodexTouchBarUsage-v0.5.0-arm64.zip.sha256
unzip CodexTouchBarUsage-v0.5.0-arm64.zip
cd CodexTouchBarUsage-v0.5.0-arm64
./install.sh
```

> Prebuilt archives are ad-hoc signed and not yet Apple-notarized. Verify the SHA-256 first. If Gatekeeper blocks launch, approve **Open Anyway** in System Settings → Privacy & Security and restart the helper — or compile locally from source below.

### Install from Source

```bash
git clone https://github.com/Daytimeflow/codex-touchbar-usage.git
cd codex-touchbar-usage
./scripts/install_touchbar_helper.sh
```

The installer builds the native Swift helper to `~/Applications/CodexTouchBarHelper.app`, registers `~/Library/LaunchAgents/com.local.codex-touchbar-helper.plist` for login startup, and launches it immediately.

### Uninstall

```bash
# Homebrew
brew uninstall --cask codex-touchbar-usage

# Release archive (from extracted directory)
./uninstall.sh

# Source checkout
./scripts/uninstall_touchbar_helper.sh
```

Uninstall removes only `~/Applications/CodexTouchBarHelper.app`, the LaunchAgent plist, and the running helper process. It never deletes `~/.codex`, credentials, or any agent conversation history.

---

## Configuration & CLI Diagnostics

### Config File: `~/.codex/touchbar-usage/config.json`

Works out of the box with zero configuration. To customize enabled harnesses, refresh cadence, or renamed app matchers, create `~/.codex/touchbar-usage/config.json`:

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

- `enabledHarnesses`: choose which of the 6 harnesses to monitor (defaults to all 6).
- `refreshIntervalSeconds`: foreground refresh interval in seconds, clamped to `10`–`300` (default `30`).
- `customAppMatchers`: add custom bundle IDs or process names (legacy `CODEX_TOUCHBAR_TARGET_APPS` in LaunchAgent remains supported).

### Diagnostic CLI Commands

Diagnostic commands run against an isolated temporary scratch cache so they never interfere with the resident helper:

```bash
HELPER=~/Applications/CodexTouchBarHelper.app/Contents/MacOS/CodexTouchBarHelper

# Inspect all 6 harnesses, active models, and resolved subscription routes in one JSON report
$HELPER --harnesses-json

# Per-harness single-shot diagnostics
$HELPER --once-json                  # Codex official snapshot (supports --no-remote, --official-only)
$HELPER --antigravity-once-json      # Antigravity quota pools & local stats
$HELPER --claude-once-json           # Claude Code local stats & active route
$HELPER --opencode-once-json         # OpenCode Go quota & DB stats (supports --no-remote)
$HELPER --dsh-once-json              # DeepSeek Harness ledger & routing signal
$HELPER --zcode-once-json            # ZCode subscription snapshot (supports --no-remote)
$HELPER --zcode-selection-json       # Verify ZCode Accessibility trust & picker model (supports --wait-for-zcode)

# Rebuild the Codex local token stats cache
$HELPER --rebuild-token-stats
```

Inspect service status and logs:

```bash
launchctl print gui/$(id -u)/com.local.codex-touchbar-helper
tail -f ~/.codex/touchbar-usage/helper.err.log ~/.codex/touchbar-usage/helper.out.log
```

If Codex quota stops updating, verify your Codex CLI session:

```bash
codex login status
codex login --device-auth
```

---

## FAQ & Troubleshooting

### The Touch Bar is completely black
Confirm whether the system Control Strip (brightness/volume) is visible. If macOS Touch Bar services are stuck, restart them:

```bash
killall ControlStrip
# If still black:
sudo pkill TouchBarServer
```

### ZCode model following stopped working after an upgrade or rebuild
ZCode's pre-send model following relies on read-only macOS **Accessibility** permission. Because prebuilt and local builds are ad-hoc signed, macOS treats a rebuilt `CodexTouchBarHelper.app` as a new binary signature. Open **Accessibility Settings** from the AgentBar menu bar item, remove the old entry, and re-enable `CodexTouchBarHelper.app` (confirm with `--zcode-selection-json` returning `"permissionRequired": false`).

### Antigravity shows a stale quota cache warning
AgentBar reads local quota snapshots maintained by Cockpit Tools under `~/.cockpit_tools/` without initiating its own Google OAuth requests. If the cache is older than 20 minutes, the panel marks itself stale — make sure Cockpit Tools is running and has refreshed recently.

### Why don't token totals tick character by character?
- **Codex** prioritizes official account-level totals matching your profile page, refreshing every ~30 s (configurable 10–300 s). When a reset card is spent, AgentBar enters a short ~8 s follow-up loop (up to 3 min) until the new quota cycle propagates.
- **Antigravity / Claude Code / OpenCode / DSH / ZCode** use incremental read-only scans over local databases and JSONL logs, triggered only while the harness is frontmost or locked via the menu bar.

### How much disk space does AgentBar use?
Only small caches and logs under `~/.codex/touchbar-usage/` (typically a few MB); the installer automatically rotates logs larger than 2 MB. Directories like `~/.codex/sessions/` belong to the AI agents themselves — do not delete them to clean up AgentBar.

```bash
du -sh ~/.codex/touchbar-usage ~/.codex/sessions
```

### Is AgentBar officially affiliated with any AI provider?
No. AgentBar is an independent open-source utility and is not affiliated with, authorized by, or endorsed by OpenAI, Google, Anthropic, DeepSeek, OpenCode, or ZCode. Upstream endpoints, local log schemas, and macOS system-modal Touch Bar APIs may change across releases.

---

## Development

```bash
# Build the .app bundle (automatically falls back to direct swiftc if only CLT is installed)
./scripts/build_touchbar_helper.sh

# Run unit tests
cd helper/CodexTouchBarHelper && swift test
```

Keywords: `AgentBar`, `MacBook Pro Touch Bar`, `Codex`, `Claude Code`, `Antigravity`, `OpenCode`, `DeepSeek Harness`, `ZCode`, `AI coding quota monitor`, `token tracker`, `Codex Touch Bar Usage`.

---

## Support

If this little tool saves you a few profile-page checks, a Star is appreciated. Sponsorship is also welcome.

| Alipay | WeChat |
| --- | --- |
| <img src="assets/sponsor/alipay.jpeg" alt="Alipay QR code" width="220"> | <img src="assets/sponsor/wechat.jpeg" alt="WeChat Pay QR code" width="220"> |
