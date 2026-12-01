<div align="center">
  <img src="assets/logo.svg" width="112" alt="AgentBar logo">
  <h1>AgentBar</h1>
  <p><sub>原 <strong>Codex Touch Bar Usage</strong> · 仓库与 Homebrew 标识符保持向后兼容</sub></p>
  <p>
    <strong>面向 6 大 AI Coding Agent 的原生 MacBook Pro Touch Bar 额度、重置卡与 Token 监视器。</strong>
  </p>
  <p>
    支持 <strong>Codex / ChatGPT / WebCodex</strong>、<strong>Antigravity</strong>、<strong>Claude Code</strong>、<strong>OpenCode</strong>、<strong>DeepSeek Harness (DSH)</strong> 与 <strong>ZCode</strong>——<br>
    前台切换 App 自动切换面板，会话内切换模型自动切换对应订阅额度池。
  </p>
</div>

<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English</a>
</p>

<div align="center">

[![License: MIT](https://img.shields.io/badge/license-MIT-111?style=flat-square)](LICENSE)
[![Release](https://img.shields.io/github/v/release/Daytimeflow/codex-touchbar-usage?style=flat-square&color=8DFF55)](https://github.com/Daytimeflow/codex-touchbar-usage/releases/latest)
[![macOS](https://img.shields.io/badge/macOS-12%2B%20Touch%20Bar-111?style=flat-square&logo=apple)](#系统要求)
[![Swift](https://img.shields.io/badge/Swift-Native%20AppKit-F05138?style=flat-square&logo=swift&logoColor=white)](helper/CodexTouchBarHelper)
[![Harnesses](https://img.shields.io/badge/AI%20Harnesses-6%20Supported-8DFF55?style=flat-square)](#支持矩阵与数据来源)
[![Homebrew](https://img.shields.io/badge/Homebrew-Tap-FBB040?style=flat-square&logo=homebrew&logoColor=111)](#安装)

</div>

<p align="center">
  <img src="assets/multi-harness-showcase.png" alt="AgentBar v0.5.0 多客户端原生 Touch Bar 实拍总览">
</p>
<p align="center"><sub>原生 AppKit 1440×60 @2x OLED 渲染实拍：覆盖 6 大 AI Agent 客户端、跨订阅自动路由与轻触 5 列明细视图。</sub></p>

<p align="center">
  <img src="assets/demo.gif" alt="AgentBar Touch Bar 前台自动切换动态演示">
</p>
<p align="center"><sub>动态效果：聚焦受支持的 AI Agent 应用时自动接管 Touch Bar；切走到其他 App 后自动隐藏并恢复系统控制条。</sub></p>

---

## 核心亮点

### 1. 6 大 AI Coding Agent 前台零延迟感知
基于 `NSWorkspace.didActivateApplicationNotification` 事件驱动，前台焦点分发耗时约 **0.03 ms**。聚焦 **Codex / ChatGPT / WebCodex**、**Antigravity**、**Claude Code**、**OpenCode**、**DeepSeek Harness (DSH)** 或 **ZCode** 时立即显示对应面板；切出后自动退让并恢复亮度、音量等系统 Control Strip，隐藏期间**零后台轮询、零网络请求**。

### 2. Universal Harness × Subscription 自动路由（v0.5.0）
如今很多开发者会在同一个客户端内混用多个模型与订阅套餐。AgentBar v0.5.0 将「**客户端（Harness）**」与「**订阅池（Subscription Pool）**」彻底解耦：
- 在 **DSH / Antigravity / Claude Code / OpenCode / ZCode** 中切换模型或自定义端点时，**左侧额度胶囊条自动切换到该模型对应的真实订阅池**（`Codex 官方`、`Antigravity Gemini`、`Antigravity 3P`、`OpenCode Go`、`GLM 套餐`、`CommandCode GOAT`，或按量计费 `API` 遥测视图）；
- **右侧统计区始终锚定当前客户端本身的 Token / 费用汇总**，做到「切应用换面板，切模型换订阅」，一眼看清真正消耗的额度。

### 3. 原生 OLED 仪表盘 + 轻触展开 5 列明细 + 轻量菜单栏入口
- **纯 Swift + AppKit 自绘 `NSTouchBar` Custom View**：无 Electron、无 WebView，部分填充胶囊条与重置卡清晰锐利；
- **轻触任意面板展开 5 列明细**：一键查看多窗口（5h / 周 / 月 / Gem / 3P / GLM / 最近模型 / 缓存命中率）完整数据，再触即收；
- **macOS 菜单栏状态入口**：支持**自动跟随前台**、**手动锁定任意客户端面板**、**立即刷新**、一键跳转**辅助功能设置**与打开诊断日志目录。

### 4. 只读与隐私纪律
- **零内容采集**：绝不记录、打印或上传聊天提示词、API Key、Access Token 或账号邮箱；
- **零凭据抢占**：只读本地既有配置与会话日志，绝不在轮询时强制触发 `account/read` token refresh（避免与桌面端发生 refresh-token 竞态）；
- **绝不伪造数据**：重置卡扣减后仅以短周期（约 8 秒，最长 3 分钟）追踪真实接口回包，绝不伪造 `100%`；状态异常或缓存过期时显式标注，不静默冻结。

---

## 支持矩阵与数据来源

| 客户端 (Harness) | 默认识别 Bundle ID / 名称 | 额度 / 订阅来源 | 本地 Token / 费用来源 | 活跃模型路由信号 |
| --- | --- | --- | --- | --- |
| **Codex / ChatGPT / WebCodex** | `com.openai.codex`<br>`dev.webcodex.desktop`<br>`Codex` / `ChatGPT` / `WebCodex Desktop` | 官方 app-server `account/rateLimits/read`（重置卡回退 `wham/rate-limit-reset-credits`） | 官方 `account/usage/read`；离线降级 `~/.codex/sessions/*.jsonl` | `~/.codex/sessions/*.jsonl`（`turn_context`）→ 固定 `Codex 官方` |
| **Antigravity (`AGY`)** | `com.google.antigravity`<br>`Antigravity` | 本机 Cockpit Tools 缓存 `~/.cockpit_tools/cache/quota_api_v1_desktop/` 与 `platform-quota-history-v1.sqlite`（Gemini 5h/周 & 3P 5h/周） | `~/.gemini/antigravity/brain/` 对话记录与 `conversation_summaries.db` | 最新会话 transcript 模型（Gemini → `Gem` 池；第三方模型 → `3P` 池） |
| **Claude Code (`Claude`)** | `com.anthropic.claudefordesktop`<br>`Claude` | 按自定义 Base URL / 模型自动路由至 `GLM 套餐`、`OpenCode Go`、`GOAT`、`Codex 官方` 或按量 `API` 视图 | `~/.claude/projects/` 会话 JSONL 增量统计（含缓存命中率） | `~/.claude/settings.json` 自定义端点与最新 `projects/` JSONL 模型 |
| **OpenCode (`OpenC`)** | `ai.opencode.desktop`<br>`OpenCode` | OpenCode Go 官方额度接口（读取 `~/.local/share/opencode/auth.json` 或 ZCode Go 凭据）及其他订阅自动路由 | `~/.local/share/opencode/opencode.db` SQLite 只读增量统计 | `~/.local/state/opencode/model.json` 与 `opencode.db` 最新消息模型/Provider |
| **DeepSeek Harness (`DSH`)** | `com.deepseek.dsh`<br>`DeepSeek Harness` / `DSH` | 按当前模型/Provider 自动路由（GPT → `Codex 官方`、Go → `OpenCode Go`、GOAT → `GOAT`、GLM → `GLM`，DeepSeek/OpenRouter 等 → `API` 按量遥测） | `~/.dsh/storages/cost-meter/ledger.json` 与 `~/.dsh/storages/dsh-opencode/requests.jsonl` | `~/.dsh/profiles/desktop/cordis.patch.yml` 与 `requests.jsonl` |
| **ZCode (`ZCode`)** | `dev.zcode.app`<br>`ZCode` | `GLM 套餐` / `OpenCode Go` / `CommandCode GOAT` 官方接口；GPT 会话路由至本机 Codex 官方登录账号（不查 Sub2API） | `~/.zcode/` 增量 rollout 统计（详见 [docs/zcode-usage.md](docs/zcode-usage.md)） | 只读 macOS 辅助功能监听当前可见模型选择器（无需先发送消息） |

> 缓存目录统一位于 `~/.codex/touchbar-usage/`；Codex 官方 app-server 仅在需要刷新时短暂拉起、读完即退，不增加常驻进程。

---

## 系统要求

- 带 Touch Bar 的 MacBook Pro
- macOS 12 或更新版本
- 至少安装以上 6 款受支持 AI Coding Agent 中的任意一款（使用 Codex 官方额度需本机存在 `~/.codex/auth.json`）
- Homebrew / GitHub Release 安装无需 Swift 环境；源码安装需要完整 Xcode 或 Command Line Tools

> 说明：本项目使用 macOS 私有的 system-modal Touch Bar 能力，面向本机开发工作流与开源学习，不以 App Store 分发为目标。

---

## 安装

### Homebrew（推荐）

为保持旧用户升级路径无缝兼容，Homebrew Cask 沿用原标识符：

```bash
brew install --cask daytimeflow/tap/codex-touchbar-usage
```

Cask 会自动安装 `CodexTouchBarHelper.app`、注册 LaunchAgent 并立即启动，无需再执行 `brew services start`。

升级：

```bash
brew update
brew upgrade --cask codex-touchbar-usage
```

### GitHub Release（Apple Silicon）

从 [Releases](https://github.com/Daytimeflow/codex-touchbar-usage/releases/latest) 下载 `CodexTouchBarUsage-v0.5.0-arm64.zip` 及对应的 `.sha256`：

```bash
shasum -a 256 -c CodexTouchBarUsage-v0.5.0-arm64.zip.sha256
unzip CodexTouchBarUsage-v0.5.0-arm64.zip
cd CodexTouchBarUsage-v0.5.0-arm64
./install.sh
```

> 预构建包采用 ad-hoc 签名，暂未经过 Apple notarization。请先校验 SHA-256；若 Gatekeeper 拦截，请在「系统设置 → 隐私与安全」中点击**仍要打开**后重新启动 helper，或直接采用下方源码安装在本机编译。

### 源码安装

```bash
git clone https://github.com/Daytimeflow/codex-touchbar-usage.git
cd codex-touchbar-usage
./scripts/install_touchbar_helper.sh
```

安装脚本会：
- 编译原生 Swift helper 并安装到 `~/Applications/CodexTouchBarHelper.app`；
- 注册登录自启动 LaunchAgent：`~/Library/LaunchAgents/com.local.codex-touchbar-helper.plist`；
- 自动启动后台 helper 并在菜单栏显示状态图标。

### 卸载

```bash
# Homebrew 安装
brew uninstall --cask codex-touchbar-usage

# Release 安装（在解压目录中执行）
./uninstall.sh

# 源码安装（在仓库目录中执行）
./scripts/uninstall_touchbar_helper.sh
```

卸载只会移除 `~/Applications/CodexTouchBarHelper.app`、LaunchAgent 与运行中进程，**不会**删除你的 `~/.codex`、登录凭据或任何 Agent 的历史会话。

---

## 配置与 CLI 诊断

### 配置文件：`~/.codex/touchbar-usage/config.json`

无需配置即可开箱即用；如需定制启用的客户端、刷新间隔或自定义改名版 App 匹配规则，可创建 `~/.codex/touchbar-usage/config.json`：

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

- `enabledHarnesses`：按需启用或禁用任意客户端（默认启用全部 6 个）。
- `refreshIntervalSeconds`：前台刷新间隔（秒），有效范围 `10`–`300`，默认 `30`。
- `customAppMatchers`：追加自定义 Bundle ID 或进程名（同时向下兼容 LaunchAgent 中的旧环境变量 `CODEX_TOUCHBAR_TARGET_APPS`）。

### 常用诊断命令

所有诊断命令均采用临时隔离目录只读运行，不会污染常驻进程缓存：

```bash
HELPER=~/Applications/CodexTouchBarHelper.app/Contents/MacOS/CodexTouchBarHelper

# 一次性汇总查看全部 6 个客户端的面板、活跃模型与订阅路由结果
$HELPER --harnesses-json

# 单独检查各客户端快照
$HELPER --once-json                  # Codex 官方快照（可加 --no-remote 或 --official-only）
$HELPER --antigravity-once-json      # Antigravity 额度与本地统计
$HELPER --claude-once-json           # Claude Code 本地统计与活跃路由
$HELPER --opencode-once-json         # OpenCode Go 额度与数据库统计（可加 --no-remote）
$HELPER --dsh-once-json              # DeepSeek Harness 费用账本与路由信号
$HELPER --zcode-once-json            # ZCode 套餐快照（可加 --no-remote）
$HELPER --zcode-selection-json       # 检查 ZCode 辅助功能权限与当前选中模型（可加 --wait-for-zcode）

# 重建 Codex 本地 token 统计缓存
$HELPER --rebuild-token-stats
```

检查后台服务与日志：

```bash
launchctl print gui/$(id -u)/com.local.codex-touchbar-helper
tail -f ~/.codex/touchbar-usage/helper.err.log ~/.codex/touchbar-usage/helper.out.log
```

如果 Codex 额度长期不更新，请确认 Codex CLI 登录态有效：

```bash
codex login status
codex login --device-auth
```

---

## 常见问题

### Touch Bar 全黑 / 没有亮？
先确认系统 Touch Bar 自身是否正常（亮度、音量键是否可见）。若系统控制条也消失，可重启系统服务：

```bash
killall ControlStrip
# 若仍全黑，再重启系统级 TouchBarServer：
sudo pkill TouchBarServer
```

### 更新或重新编译后，ZCode 模型跟随失效？
ZCode 的「未发送消息即跟随模型选择器」依赖 macOS **辅助功能（Accessibility）**只读权限。由于预构建包与源码编译采用 ad-hoc 签名，**每次更新或重新安装 `CodexTouchBarHelper.app` 后，macOS 会判定二进制签名变化**。请点击菜单栏图标中的「打开辅助功能设置」，移除旧条目并重新勾选 `CodexTouchBarHelper.app`（可用 `--zcode-selection-json` 验证 `permissionRequired: false`）。

### Antigravity 面板提示「配额缓存较旧」？
AgentBar 以只读方式消费本机 Cockpit Tools 写入的 `~/.cockpit_tools/` 配额缓存，不直接替你发起 Google 账号认证请求。当配额缓存超过 20 分钟未更新时，面板会自动进入 stale 提示状态，请确认 Cockpit Tools 正在运行并刷新了一次额度。

### Token 数值为什么不是逐字实时跳动？
- **Codex** 优先展示官方个人资料页同口径账户统计，默认约每 30 秒刷新一次（可在 `config.json` 中调整为 10–300 秒）；检测到重置卡减少后会自动切入约 8 秒一次的短时追踪（最长 3 分钟），直至官方新周期生效。
- **Antigravity / Claude Code / OpenCode / DSH / ZCode** 通过只读增量扫描本地数据库或 JSONL 日志更新，仅在当前客户端位于前台或菜单栏锁定时触发，避免后台空耗 CPU 与磁盘 IO。

### 会占用多少磁盘空间？需要清理吗？
AgentBar 自身只在 `~/.codex/touchbar-usage/` 保存小型统计缓存与日志，通常仅占几 MB；安装脚本会自动轮换超过 2 MB 的日志文件。`~/.codex/sessions/` 等目录属于各 AI 客户端自身的任务历史，**切勿**为了清理插件而删除。

```bash
du -sh ~/.codex/touchbar-usage ~/.codex/sessions
```

### 这是某家 AI 厂商的官方插件吗？
不是。AgentBar 是社区/个人维护的开源工具，与 OpenAI / Google / Anthropic / DeepSeek / OpenCode / ZCode 等厂商均无隶属、授权或官方背书关系。各客户端内部接口、日志格式与 macOS system-modal Touch Bar API 均可能随版本演进变化，请自行评估后使用。

---

## 开发与测试

```bash
# 构建 .app（仅安装 Command Line Tools 时会自动回退到 swiftc 编译）
./scripts/build_touchbar_helper.sh

# 运行单元测试
cd helper/CodexTouchBarHelper && swift test
```

关键词：`AgentBar`、`MacBook Pro Touch Bar`、`Codex`、`Claude Code`、`Antigravity`、`OpenCode`、`DeepSeek Harness`、`ZCode`、`AI coding quota monitor`、`token tracker`、`Codex Touch Bar Usage`。

---

## 支持与赞助

如果这个小工具减轻了你的负担，欢迎点一个 Star，也欢迎扫码请作者喝杯咖啡。

| 支付宝 | 微信 |
| --- | --- |
| <img src="assets/sponsor/alipay.jpeg" alt="支付宝收款码" width="220"> | <img src="assets/sponsor/wechat.jpeg" alt="微信收款码" width="220"> |
