# ZCode Touch Bar

This current source checkout includes the ZCode panel and current token layout.
Existing Codex quota interpretation and reset cards are preserved. Codex always
shows yesterday's and cumulative tokens on the right. Go / GOAT show today's
tokens and weekly remaining balance; GLM / unknown shows today's and cumulative
tokens. Previously published release archives do not include the ZCode panel or
this layout.

## Display

- Focus Codex / ChatGPT: the existing Codex panel.
- Focus ZCode (`dev.zcode.app`): follow the visible conversation's model picker.
- Focus another app: the system Touch Bar is restored.
- Tap the ZCode panel to see all five quota windows and today / cumulative tokens.
  Tap again to return.

The native helper reads the current ZCode model picker through macOS
Accessibility. Grant `CodexTouchBarHelper` access under System Settings > Privacy
& Security > Accessibility. Only model-picker labels are read: no conversation
text, screenshots, or session history is collected. The helper does not modify
ZCode or start another background service.
The observer runs only while ZCode is foreground. It caches the picker element;
the fallback checks that label, not complete conversations or log files.

Switching conversations or models updates the selected quota source without
sending a message. Background requests and subagents cannot select the panel.
An unavailable or ambiguous picker leaves quota unknown instead of borrowing a
different conversation's source. Existing local logs still supply token totals,
not the selected provider. The `--zcode-once-json` diagnostic has no UI reader and
continues to describe the latest local request, not the current conversation.

GPT conversations reuse the official account data of the locally signed-in Codex
account and display `GPT` in the same layout. They do not query Sub2API, send
model requests, or infer a proxy's upstream account. A proxy may route to a
different account; the displayed quota belongs to the local Codex login.
This GPT path requests official account data only; it does not scan Codex session
history or fall back to another session's quota when the official query fails.

Go displays rolling and monthly balances; its weekly remaining balance is shown
on the right. GLM displays the five-hour and weekly balances in the main rows.
All percentages are remaining balances. Dates use the Mac's local timezone and
`MM/dd HH:mm`.

## Sources and credentials

### CommandCode GOAT

CommandCode uses the same quota layout as OpenCode Go: five-hour and monthly
balances on the left, today's local tokens and weekly remaining balance on the
right. Tap for all three quota windows and cumulative local tokens. The title is
`GOAT`; selection follows the latest completed request, just like the existing
providers.

Credentials and provider IDs are discovered from `v2/provider_config.json`
(`config.providerConfigRules.providerRules`) or the legacy `v2/config.json`,
matching the exact HTTPS `api.commandcode.ai/provider/v1` service URL.
The helper queries `/alpha/billing/credits` and `/alpha/billing/subscriptions`
on that host with the configured API key; it sends no model requests. These are
unversioned billing endpoints and may change. Requests reject redirects and have
a ten-second timeout; existing foreground-only scheduling remains unchanged.

Rolling balances use the returned `used / cap`. Monthly balance uses GOAT's
verified 70-credit allowance and `monthlyCredits`; purchased/free credits are
not added to that denominator. Monthly reset is the active subscription's
`currentPeriodEnd`. An unavailable subscription or unrecognized plan leaves the
monthly window unknown, while independently available rolling windows remain.
No CommandCode network requests are sent when no matching key is configured.

### OpenCode Go and GLM

- Go: `GET https://opencode.ai/zen/go/v1/usage`.
- GLM: `GET https://open.bigmodel.cn/api/monitor/usage/quota/limit`.
- Credentials are read again for each attempt. Go prefers matching rules in
  `~/.zcode/v2/provider_config.json`, including the built-in
  `opencode-go-responses` rule whose API URL is inherited. Legacy Go / GLM
  credentials remain compatible in `~/.zcode/v2/config.json`. There is no
  installation-specific UUID. Go can fall back to
  `~/.local/share/opencode/auth.json`.
- API keys are never included in process arguments, logs, or helper caches.
- The helper only queries usage endpoints; it never sends model prompts.

GLM's window mapping follows the installed ZCode renderer: `unit=3, number=5`
for five hours and `unit=6` for weekly usage. Both `TOKENS_LIMIT` and
`CREDIT_LIMIT` types are supported.

## Local token statistics

The helper incrementally reads both `model-io-sess_*.jsonl` and
`model-io-session_*.jsonl` under `~/.zcode/cli/rollout/`.
`response.usage.totalTokens` is the request total; cache-read tokens are not
added again. Records are grouped by local completion date. Cumulative tokens
represent retained local logs, not an official account lifetime total.

Initial history loading is split into bounded passes. Until initialization
finishes, token labels show an ellipsis. Filesystem notifications trigger normal
updates, with a 60-second fallback scan while the app is foreground.
Partial trailing records are retried after further data arrives.
Caches contain statistics, request identifiers, and file positions only,
never prompts or response content.
Unchanged statistics do not rewrite their cache. Changed statistics are batched
at 30-second intervals and flushed when switching away from the app. Readers
reuse their in-memory cache and process large logs in bounded passes.
Quota refresh failures use macOS unified logging; duplicate failures are suppressed.

ZCode caches are separate from Codex:

- `~/.codex/touchbar-usage/zcode-stats-cache.json`
- `~/.codex/touchbar-usage/zcode-usage-cache.json`

## Refresh and diagnostics

Inspect the visible model picker (requires Accessibility permission):

```bash
~/Applications/CodexTouchBarHelper.app/Contents/MacOS/CodexTouchBarHelper --zcode-selection-json
```

Add `--wait-for-zcode` to allow 30 seconds to switch back to ZCode before the read.
After an ad-hoc local rebuild, macOS may require removing and re-adding this app
in Accessibility, then enabling its switch. Terminal-launched probes may inherit
the terminal host's permission instead of the background helper's permission.

Remote refresh normally runs every 30 seconds while ZCode is frontmost.
Each source independently backs off after failures: 60, 120, then 300 seconds.
Unavailable quota is shown as `--%`; the other source continues updating.
Zero usage is valid, and rolling-window usage is allowed to decrease.

Switching apps displays cached content immediately. Brief focus changes do not
start new network work. Old tasks are cancelled and late UI results are discarded.

Print a ZCode snapshot:

```bash
~/Applications/CodexTouchBarHelper.app/Contents/MacOS/CodexTouchBarHelper --zcode-once-json
```

Read local data without network:

```bash
~/Applications/CodexTouchBarHelper.app/Contents/MacOS/CodexTouchBarHelper --zcode-once-json --no-remote
```

On a fresh cache, one diagnostic invocation may only complete part of the
initial history scan; inspect `statsReady`. The running helper continues
initialization in the background while ZCode is focused.

## Installation and rollback

Install this source checkout with `./scripts/install_touchbar_helper.sh`.
It uses the existing app path and LaunchAgent. No second helper is installed.
Reinstall the previous release to roll back; Codex's cache format is unchanged.
ZCode caches can remain unused after rollback.
