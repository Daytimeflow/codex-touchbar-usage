AgentBar v0.5.0 (formerly Codex Touch Bar Usage · Apple Silicon)

Native MacBook Pro Touch Bar quota, reset-card, and token monitor for 6 AI
coding agent harnesses:
  - Codex / ChatGPT / WebCodex
  - Antigravity (Gemini & 3P quota pools)
  - Claude Code (including custom endpoint auto-routing)
  - OpenCode (OpenCode Go subscription & local SQLite stats)
  - DeepSeek Harness (DSH, subscription auto-routing & API cost telemetry)
  - ZCode (live pre-send model following via read-only Accessibility)

Highlights:
  - Auto-switches Touch Bar panels on foreground focus; restores the macOS
    Control Strip when you switch away (zero background polling while hidden).
  - Universal Harness x Subscription routing: switching models inside a
    harness automatically routes the left quota bars to the matching
    subscription pool while keeping the right summary anchored to the app.
  - Tap any Touch Bar panel to expand the 5-column detail view.
  - Lightweight macOS menu bar status icon: Auto-Follow, Lock Harness,
    Refresh Now, Accessibility Settings shortcut, and Logs folder.

Install:
  ./install.sh

Uninstall:
  ./uninstall.sh

Installed paths:
  Helper app:   ~/Applications/CodexTouchBarHelper.app
  LaunchAgent:  ~/Library/LaunchAgents/com.local.codex-touchbar-helper.plist
  Config/Logs:  ~/.codex/touchbar-usage/

Focus any supported AI coding app (or lock a harness from the menu bar) to
display the Touch Bar panel.

The app is ad-hoc signed and not Apple-notarized. If macOS blocks it, verify
the downloaded archive SHA-256 checksum, then approve it in System Settings >
Privacy & Security > Open Anyway. After upgrading, re-enable Accessibility
permission for CodexTouchBarHelper.app if you use ZCode live model following.

Project:
  https://github.com/Daytimeflow/codex-touchbar-usage
