# Changelog

All notable changes to Codex Touch Bar Usage are documented here.

## [0.6.0] - 2026-12-03

### Added

- **Antigravity Native Quota Cascade & Missing-Window Retention**: Reads Antigravity quota directly from the local daemon loopback RPC (`daemon/hub_*.json` for 2.37+ and `ls_*.json`, streamed with a 1 MiB cap) with a throttled `agy usage --json` CLI fallback and Cockpit Tools fallback — no longer requiring Cockpit Tools to stay running. Preserves unexpired missing windows across responses with per-window staleness tracking.
- **Claude Official 5h / 7d Quota**: Reads official 5-hour and 7-day utilization directly from local `~/.claude.json` (`cachedUsageUtilization`) or Claude Desktop's Chromium SimpleCache (`Cache_Data/*_0`, read-only, zero cookies/OAuth tokens), upgrading official Claude sessions to native 5h/1周 quota bars while gracefully falling back to metric bars when absent. Filters `<synthetic>` records.
- **ZCode No-Accessibility Local DB Fallback**: When macOS Accessibility permission is not granted, ZCode automatically falls back to reading the latest non-auxiliary request (`model_usage`, filtering `compact`, `session_title`, `goal_completion_verification`) from `~/.zcode/cli/db/db.sqlite`, enabling automatic subscription routing without Accessibility permission while keeping AX live-picker priority when authorized.
- **Live Compact Quota in macOS Menu Bar**: Optional compact quota readout right next to the Menu Bar icon (e.g. `AGY 63%·90%`), with Menu Bar toggles for On/Off and `Remaining % / Used %` persisted atomically to `config.json` (preserving unknown fields), plus critical red (≥95% used) and stale dimming states.
- **Reasoning Effort Badges & Signal Provenance**: Parses reasoning effort (`low`/`medium`/`high`/`xhigh`/`max`/`ultra`) and fast mode across Codex, Claude, DSH, Antigravity, and ZCode; displays a zero-CPU static `Effort` pill in expanded detail views and surfaces both effort and evidence provenance (`liveUI` / `configured` / `recentRequest`) in the Menu Bar and `--harnesses-json`.
- Clarified the Menu Bar Accessibility item copy so users know it is only required for ZCode pre-send live picker following.

## [0.5.1] - 2026-12-01

### Fixed

- Ignore DSH background helper requests (`composer-prediction`, `session-title`, `compaction`) in `requests.jsonl` and rank mixed sessions by token volume so GPT sessions are never hijacked back to OpenCode Go.
- Add `openai-codex` to the official Codex subscription provider whitelist in `SubscriptionRouter`.
- Trigger immediate cross-pool quota refresh and cached official Codex loading in `HarnessCoordinator` when local logs reveal a subscription pool switch.

### Changed

- Rebranded GitHub repository to `Daytimeflow/AgentBar`, streamlined bilingual READMEs, and replaced the legacy demo with a bright 8-scene MacBook Pro hardware `assets/demo.gif`.

## [0.5.0] - 2026-12-01

### Added

- **Universal Harness × Subscription Routing** (`SubscriptionRouting.swift`): every harness (Codex, ZCode, DSH, OpenCode, Claude, Antigravity) now detects its active conversation model/provider and dynamically switches Touch Bar quota gauges to the matching shared subscription pool (`codexOfficial`, `antigravityGemini`, `antigravityThirdParty`, `opencodeGo`, `glmCodingPlan`, `commandCodeGOAT`, or `payAsYouGo`), while keeping right-hand usage summaries anchored to the active harness.
  - **DSH**: watches `cordis.patch.yml` (`agent-default-model`), `requests.jsonl`, and `ledger.json` sessions by newest timestamp; switches seamlessly across Go, Codex, Antigravity, GLM, GOAT, or DeepSeek/API pay-as-you-go balance mode.
  - **Antigravity**: isolates main-conversation transcripts via `conversation_summaries.db` (excluding background subagents) and automatically switches between `Gem 5h/1周` and `3P 5h/1周` buckets when changing between Gemini and third-party models.
  - **Claude**: reads a strict non-secret whitelist from `~/.claude/settings.json` (`ANTHROPIC_BASE_URL` host only + `ANTHROPIC_MODEL`/alias mapping) plus `projects/*.jsonl` to route automatically across GLM, OpenCode Go, GOAT, Codex, or pay-as-you-go API mode.
  - **OpenCode**: prioritizes optional `model.json` over `opencode.db` and merges shared Go quota per-window with fresher DSH `planSamples.go`.
- Two-line stacked Touch Bar identity badge (`Harness` + accented subscription micro-pill such as `DSH / Go`, `DSH / GPT`, `DSH / API`, `AGY / 3P`, `Claude / GLM`) and live route header in the macOS Menu Bar.
- Extended `--harnesses-json` diagnostic output with `activeModel`, `subscriptionPool`, and `subscriptionLabel`.

## [0.4.0] - 2026-12-01

### Added

- Multi-harness architecture (`TouchBarPanelModel`, `HarnessConfig`, `HarnessCoordinator`) with automatic foreground switching across 6 agent harnesses:
  - **Codex** (`ChatGPT.app`, `Codex.app`, `WebCodex Desktop.app`)
  - **ZCode** (`dev.zcode.app`, preserving GLM / OpenCode Go / CommandCode GOAT / GPT routing)
  - **DSH / DeepSeek Harness** (`com.deepseek.dsh`, reading `~/.dsh/storages/cost-meter/ledger.json` with mtime+size cache and FSEvents)
  - **OpenCode** (`ai.opencode.desktop`, read-only SQLite `message`-only aggregation on `opencode.db` + Go usage endpoint)
  - **Claude / Claude Code** (`com.anthropic.claudefordesktop`, bounded incremental JSONL scanner on `~/.claude/projects/` with `message.id` deduplication)
  - **Antigravity** (`com.google.antigravity`, read-only Cockpit Tools quota cache via in-memory SHA256 lookup + SQLite fallback and incremental `transcript.jsonl` `PLANNER_RESPONSE` token accounting)
- Unified 720×30 native AppKit OLED instrument renderer (`TouchBarDesignTokens` + `UnifiedTouchBarView`) with per-harness semantic accent pills, refined 10-segment capsule bars, perforated reset-credit tickets, continuous metric gauges, tap-to-expand 5-column details, and unobtrusive `loading` / `stale` / `error` status indicators.
- Lightweight native macOS Menu Bar status controller (`MenuBarController`) with active harness summary, Auto-Follow vs. Lock-Harness switcher, manual refresh, Accessibility shortcut, logs folder shortcut, and Quit.
- Optional `~/.codex/touchbar-usage/config.json` configuration (`enabledHarnesses`, `refreshIntervalSeconds`, `customAppMatchers`) preserving `CODEX_TOUCHBAR_TARGET_APPS` compatibility.
- Read-only CLI diagnostic flags: `--dsh-once-json`, `--opencode-once-json`, `--claude-once-json`, `--antigravity-once-json`, and `--harnesses-json`.

### Fixed

- Invalidated ephemeral `URLSession` instances in Codex HTTP fallback (`UsageStore.swift`).
- Pruned inactive historical session entries in `TokenStatsStore` into an integrity-checked archive sidecar to stop `token-stats-cache.json` growth and support offline-append recovery.
- Cached `DateFormatter` and `ISO8601DateFormatter` instances behind locks instead of reallocating on hot paths.
- Scoped ZCode GLM key discovery in `v2/provider_config.json` to verified BigModel rules/endpoints only, accepted string/numeric `success` encodings, and switched ZCode remote polling to target the selected provider by default (fetching secondary providers on demand when expanding details).
- Reduced ZCode focus-switch flicker with a brief transient-AX-nil grace period and marked locked offscreen ZCode panels as stale.

## Unreleased (Baseline archived at `ea00339`)

- Drop expired quota windows removed by the official API so retired Spark entries cannot block current cache writes.

- Follow the current ZCode model picker with a foreground-only, read-only native
  Accessibility monitor. Background requests no longer choose the quota source.
- Route ZCode GPT selections to the local Codex login's official account panel,
  without using Sub2API balances or claiming its upstream account identity.
- Discover the updated ChatGPT/Codex packaged CLI locations and wait for the
  app-server initialize response before sending official usage requests.

- Remove TPS collection, its one-second timer, TPS-only JSONL / SQLite readers,
  and diagnostic CLI. Keep Codex's yesterday / cumulative token rows; show today's
  tokens and weekly remaining balance for Go / GOAT, and cumulative tokens for
  GLM / unknown. ZCode detail tap remains available.
- Read Go Responses credentials from the current provider rule and recognize
  both `model-io-sess_*.jsonl` and `model-io-session_*.jsonl` local logs.

- Use foreground-only filesystem notifications for log changes, with bounded
  work queues and 60-second inventory fallback. Reuse statistics in memory,
  batch changed cache writes.
  Release temporary JSON objects per record and send quota refresh failures
  to macOS unified logging instead of growing the helper's stderr file.

- Add CommandCode GOAT in ZCode with five-hour/monthly balance bars, weekly
  balance, reset dates, and expanded details; support provider configuration rules.

- Add a separate ZCode panel for GLM and OpenCode Go quota balances, with
  incremental local token statistics and tap-to-expand details.
- Preserve the existing Codex drawing and quota semantics while routing updates
  by foreground application and rejecting late results from cancelled tasks.
- Debounce brief focus changes and move Codex blocking reads off the UI executor.
- Optimize direct release builds and add native rendering, rapid-switch,
  quota transport, and incremental-log checks.

## [0.3.6] - 2026-07-22

### Added

- Show the available Codex rate-limit reset-card count and earliest expiration on the second Touch Bar row.
- Parse reset-card details from the existing app-server rate-limit response without adding a request on the normal refresh path.
- Use the authenticated `wham/rate-limit-reset-credits` endpoint as a fallback when app-server access is unavailable.

### Changed

- Replace the low-value Spark quota row with compact reset-card ticket indicators, count, and expiration time.
- Cache only the reset-card count and earliest expiration; card IDs and descriptions are discarded.
- Detect reset-card consumption and temporarily refresh official quota about every 8 seconds for up to 3 minutes, stopping when the new quota cycle propagates.

### Fixed

- Accept genuine weekly quota resets whose reset timestamp moves forward by less than one quarter of the full window.
- Give the official app-server enough time to return current rate limits on slower refreshes.
- Prevent overlapping official refresh tasks during reset-card follow-up polling.
- Pin direct Swift builds to the documented macOS 12 deployment target.

## [0.3.5] - 2026-07-13

### Fixed

- Parse the new `rateLimitsByLimitId` and `additional_rate_limits` response shapes.
- Adapt Touch Bar row labels to current main and model-specific windows, including `1周 / Spark`, while preserving legacy `5小时 / 1周` support.
- Accept quota-window identity changes without retaining percentages from a removed window.
- Stop forcing `account/read` token refreshes on every poll, avoiding refresh-token races with Codex Desktop.

## [0.3.4] - 2026-07-11

### Fixed

- Accept a lower quota percentage when a materially later reset timestamp identifies a new quota cycle, even if the previously cached reset time has not passed yet.
- Preserve the last official cache when authenticated refreshes fall back to local session data.
- Report app-server authentication failures instead of silently ignoring session fallback refreshes.

## [0.3.3] - 2026-07-10

### Fixed

- Allow the latest official future reset time to correct an active quota window without allowing the used percentage to regress.
- Format reset times with the Mac's automatically updating local time zone and a fixed Gregorian calendar.

## [0.3.2] - 2026-07-10

### Fixed

- Prevent the installer from racing LaunchAgent startup and leaving two helper processes running.
- Switch the Homebrew Tap package to a prebuilt Cask so installation does not require a current Swift/Xcode toolchain.

## [0.3.1] - 2026-07-10

### Fixed

- Prevent quota percentages and reset times from jumping back to an older snapshot within the same active window.
- Preserve official cache provenance so startup data participates in the same quota-stability checks.
- Accept lower usage normally after the previous quota window has actually expired.

## [0.3.0] - 2026-07-10

### Added

- Official Codex account token totals from `account/usage/read`, matching the profile page.
- Compatibility with the latest Codex / ChatGPT desktop app-server discovery flow.
- Apple Silicon release packaging with an ad-hoc signed app, installer, uninstaller, and SHA-256 checksum.
- Homebrew Tap installation support.
- Bilingual Chinese / English documentation and an animated README demo.

### Changed

- Official quota and token data refresh every 30 seconds while Codex is frontmost.
- Local JSONL token totals remain fallback-only and no longer replace official account totals.
- All-zero and stale snapshots are rejected before they can replace valid quota data.

[0.3.6]: https://github.com/Daytimeflow/codex-touchbar-usage/releases/tag/v0.3.6
[0.3.5]: https://github.com/Daytimeflow/codex-touchbar-usage/releases/tag/v0.3.5
[0.3.4]: https://github.com/Daytimeflow/codex-touchbar-usage/releases/tag/v0.3.4
[0.3.3]: https://github.com/Daytimeflow/codex-touchbar-usage/releases/tag/v0.3.3
[0.3.2]: https://github.com/Daytimeflow/codex-touchbar-usage/releases/tag/v0.3.2
[0.3.1]: https://github.com/Daytimeflow/codex-touchbar-usage/releases/tag/v0.3.1
[0.3.0]: https://github.com/Daytimeflow/codex-touchbar-usage/releases/tag/v0.3.0
