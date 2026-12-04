<div align="center">
  <img src="assets/logo.svg" width="80" alt="AgentBar logo">
  <h1>AgentBar</h1>
  <p><sub>formerly Codex Touch Bar Usage</sub></p>
  <p><strong>Native MacBook Pro Touch Bar quota &amp; token monitor for 6 AI coding agents.<br>Switch apps to switch panels. Switch models to switch subscriptions.</strong></p>
  <p><a href="README.md">简体中文</a> · <strong>English</strong></p>
  <p>
    <a href="https://github.com/Daytimeflow/AgentBar/releases/latest"><img src="https://img.shields.io/github/v/release/Daytimeflow/AgentBar?style=flat-square&color=6CD438" alt="Release"></a>
    <img src="https://img.shields.io/badge/macOS-12%2B%20Touch%20Bar-111?style=flat-square&logo=apple" alt="macOS 12+ Touch Bar">
    <img src="https://img.shields.io/badge/Swift-AppKit-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift AppKit">
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-111?style=flat-square" alt="License: MIT"></a>
  </p>
</div>

<p align="center">
  <img src="assets/demo.gif" alt="AgentBar MacBook Pro Touch Bar live demo">
</p>
<p align="center"><sub>Native AppKit OLED rendering: switches panels automatically on foreground focus, routes quota bars by active model, and restores the macOS Control Strip when you switch away.</sub></p>

---

## Highlights

- **Zero-Latency Focus Switching** — Driven by `NSWorkspace` notifications (~0.03 ms): presents the active agent's Touch Bar panel immediately, restores the macOS Control Strip on leave, and performs zero background polling while hidden.
- **Model-Aware Subscription Routing (v0.5.0)** — Decouples the harness from the quota pool: switch models or custom endpoints in DSH, Antigravity, Claude Code, OpenCode, or ZCode, and the left bars automatically switch to the real subscription pool while the right side stays anchored to the app's own tokens/cost.
- **Live Menu Bar Quota + Native OLED UI (v0.6.0)** — Pure Swift + AppKit (`0.0%` idle CPU) with an optional compact quota readout directly in the macOS Menu Bar (remaining/used toggle — great even without a Touch Bar or in clamshell mode), tap-to-expand 5-column details with static `Effort` badges, and strict read-only privacy.

## Supported Harnesses

| Harness | Default Panel | Model Auto-Routing |
| --- | --- | --- |
| **Codex** (`ChatGPT / WebCodex`) | Official Weekly Quota · Reset Cards · Account Tokens | `Codex Official` |
| **Antigravity** (`AGY`) | Gemini 5h / Weekly Quota · Local Tokens | Gemini → `Gem` · 3rd-party models → `3P` |
| **DeepSeek Harness** (`DSH`) | Cost Ledger · Live Model Telemetry | GPT → `Codex` · Go / GOAT / GLM → matching pool · API → Balance view |
| **Claude Code** (`Claude`) | Official 5h / Weekly Quota (fallback Local Tokens) | Auto-routes to `Claude Official` / `GLM` / `Go` / `GOAT` / `Codex` / `API` |
| **OpenCode** (`OpenC`) | OpenCode Go 5h / Monthly · Weekly Remaining | Cross-subscription routing by active model |
| **ZCode** (`ZCode`) | GLM / Go / GOAT Quotas · Local Rollout Stats | Read-only Accessibility follows visible model picker pre-send |

## Installation

Requires a MacBook Pro with Touch Bar on macOS 12 or later.

**Homebrew (recommended)**

```bash
brew install --cask daytimeflow/tap/codex-touchbar-usage
```

> <sub>Installs the helper app, registers its LaunchAgent, and starts immediately. The cask keeps its legacy identifier for seamless upgrades; update with <code>brew upgrade --cask codex-touchbar-usage</code>.</sub>

**GitHub Release (Apple Silicon)**

Download `CodexTouchBarUsage-v0.6.0-arm64.zip` and its `.sha256` from [Releases (v0.6.0)](https://github.com/Daytimeflow/AgentBar/releases/latest), verify the checksum, unzip, and run `./install.sh`.

**Install from Source**

```bash
git clone https://github.com/Daytimeflow/AgentBar.git
cd AgentBar && ./scripts/install_touchbar_helper.sh
```

---

<details open>
<summary><strong>📸 View all 6 harness panels (static overview)</strong></summary>

<br>
<p align="center">
  <img src="assets/multi-harness-showcase.png" alt="AgentBar v0.5.0 multi-harness static overview">
</p>
<p align="center"><sub>Authentic 1440×60 @2x OLED AppKit captures across all 6 AI coding harnesses, cross-subscription routing, and the tap-to-expand 5-column detail view.</sub></p>

</details>

<details open>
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

<details open>
<summary><strong>🩺 CLI Diagnostics, FAQ &amp; Uninstall</strong></summary>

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

### FAQ

- **Touch Bar is completely black**: If the system Control Strip is also missing, restart macOS services via `killall ControlStrip` (or `sudo pkill TouchBarServer`).
- **Gatekeeper blocks the prebuilt archive**: Releases are ad-hoc signed (not Apple-notarized). Verify the SHA-256, approve **Open Anyway** in System Settings → Privacy & Security, or build locally from source.
- **ZCode model following stops after upgrading**: Rebuilt ad-hoc binaries have a new signature. Open **Accessibility Settings** from the AgentBar menu bar icon, remove the old entry, and re-enable `CodexTouchBarHelper.app`.
- **Antigravity shows a stale cache warning**: Caches older than 20 minutes are marked stale; make sure Cockpit Tools is running and has refreshed recently.
- **Codex quota stops updating**: Run `codex login status` and re-authenticate with `codex login --device-auth` if needed.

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

---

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
