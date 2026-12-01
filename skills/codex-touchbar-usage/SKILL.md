---
name: codex-touchbar-usage
description: Install, test, configure, or troubleshoot AgentBar (codex-touchbar-usage), the native macOS Touch Bar usage monitor for 6 AI coding harnesses.
---

# AgentBar (`codex-touchbar-usage` v0.5.0)

Use this skill when the user wants to install, configure, test, modify, or troubleshoot **AgentBar** (formerly Codex Touch Bar Usage), the native Swift/AppKit macOS Touch Bar helper for AI coding harnesses.

## Architecture

- **Binary & Lifecycle**: Installs a lightweight native Swift/AppKit helper app at `~/Applications/CodexTouchBarHelper.app` launched via `~/Library/LaunchAgents/com.local.codex-touchbar-helper.plist`.
- **6 Supported Harnesses**:
  - `codex` (`com.openai.codex`, `dev.webcodex.desktop`, `Codex`, `ChatGPT`, `WebCodex Desktop`): official Codex app-server `account/rateLimits/read` & `account/usage/read` (using `~/.codex/auth.json`; reset-card fallback `wham/rate-limit-reset-credits`; local `~/.codex/sessions/*.jsonl` fallback only). Never forces `account/read` token refreshes while polling.
  - `antigravity` (`com.google.antigravity`): reads local Cockpit Tools quota caches (`~/.cockpit_tools/`) for Gemini 5h/1W & 3P 5h/1W pools and `~/.gemini/antigravity/brain/` transcripts/summaries. Marks stale if quota cache > 20 min old.
  - `claude` (`com.anthropic.claudefordesktop`): incremental stats from `~/.claude/projects/` JSONL plus custom endpoint/model routing from `~/.claude/settings.json`.
  - `opencode` (`ai.opencode.desktop`): incremental read-only SQLite scan of `~/.local/share/opencode/opencode.db`, model signal from `~/.local/state/opencode/model.json`, and OpenCode Go quota endpoint.
  - `dsh` (`com.deepseek.dsh`): local ledger (`~/.dsh/storages/cost-meter/ledger.json`), request log (`~/.dsh/storages/dsh-opencode/requests.jsonl`), and profile config (`~/.dsh/profiles/desktop/cordis.patch.yml`).
  - `zcode` (`dev.zcode.app`): GLM / OpenCode Go / CommandCode GOAT endpoints, incremental `~/.zcode/` rollout totals, and live pre-send model following via read-only macOS Accessibility observation of the model picker (GPT routes to local Codex Official login, not Sub2API). See `../../docs/zcode-usage.md`.
- **Universal Harness × Subscription Routing (`SubscriptionRouting.swift`)**: decouples the foreground harness from the active subscription pool (`codexOfficial`, `antigravityGemini`, `antigravityThirdParty`, `opencodeGo`, `glmCodingPlan`, `commandCodeGOAT`, `payAsYouGo`). Left quota bars follow the active model's subscription while right summary stays anchored to the foreground harness.
- **Event-Driven UI & Controls**:
  - Foreground switching uses `NSWorkspace.didActivateApplicationNotification`; hides and restores the macOS Control Strip on leave with zero polling while hidden.
  - Single native AppKit `UnifiedTouchBarView` with tap-to-expand 5-column detail mode.
  - `MenuBarController` provides Auto-Follow / Lock Harness / Refresh Now / Accessibility Settings / Open Logs / Quit.
  - Optional config file at `~/.codex/touchbar-usage/config.json` (`enabledHarnesses`, `refreshIntervalSeconds` 10–300, `customAppMatchers`).
  - Codex reset-card drop triggers ~8 s short follow-up checks for up to 3 min without ever fabricating `100%`.

## Common Commands

Build, install, start, or uninstall:

```bash
./scripts/build_touchbar_helper.sh
./scripts/install_touchbar_helper.sh
./scripts/start_touchbar_helper.sh
./scripts/uninstall_touchbar_helper.sh
```

Diagnostic CLI (uses isolated scratch cache directories):

```bash
HELPER=~/Applications/CodexTouchBarHelper.app/Contents/MacOS/CodexTouchBarHelper

# Unified summary across all 6 harnesses, active models, and routed subscription pools
$HELPER --harnesses-json

# Per-harness single-shot diagnostics
$HELPER --once-json                  # Codex (supports --no-remote, --official-only)
$HELPER --antigravity-once-json      # Antigravity
$HELPER --claude-once-json           # Claude Code
$HELPER --opencode-once-json         # OpenCode (supports --no-remote)
$HELPER --dsh-once-json              # DeepSeek Harness (DSH)
$HELPER --zcode-once-json            # ZCode (supports --no-remote)
$HELPER --zcode-selection-json       # ZCode Accessibility trust & picker model (--wait-for-zcode)

# Rebuild Codex local token stats cache
$HELPER --rebuild-token-stats
```

## Troubleshooting

- **Blank Touch Bar**: confirm helper is running (`pgrep -fl CodexTouchBarHelper`) and a supported harness is frontmost (or locked via the menu bar). If macOS Control Strip itself is dead, run `killall ControlStrip` (or `sudo pkill TouchBarServer`).
- **ZCode Accessibility after rebuild**: ad-hoc re-signing invalidates prior macOS Accessibility trust; re-add `~/Applications/CodexTouchBarHelper.app` in Privacy & Security → Accessibility and verify with `--zcode-selection-json`.
- **Stale Codex quota**: check `codex login status`; re-auth with `codex login --device-auth` if needed. Never print or log `~/.codex/auth.json` or any API keys/tokens/emails.
- **Stale Antigravity quota**: confirm Cockpit Tools is running and updating `~/.cockpit_tools/`.
- **Logs**: `~/.codex/touchbar-usage/helper.out.log` and `~/.codex/touchbar-usage/helper.err.log`.
