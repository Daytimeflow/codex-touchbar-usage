<div align="center">
  <img src="assets/logo.svg" width="80" alt="AgentBar logo">
  <h1>AgentBar</h1>
  <p><sub>原 Codex Touch Bar Usage</sub></p>
  <p><strong>面向 6 大 AI Coding Agent 的原生 MacBook Pro Touch Bar 额度与 Token 监视器。<br>切应用换面板，切模型换订阅。</strong></p>
  <p><strong>简体中文</strong> · <a href="README.en.md">English</a></p>
  <p>
    <a href="https://github.com/Daytimeflow/AgentBar/releases/latest"><img src="https://img.shields.io/github/v/release/Daytimeflow/AgentBar?style=flat-square&color=6CD438" alt="Release"></a>
    <img src="https://img.shields.io/badge/macOS-12%2B%20Touch%20Bar-111?style=flat-square&logo=apple" alt="macOS 12+ Touch Bar">
    <img src="https://img.shields.io/badge/Swift-AppKit-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift AppKit">
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-111?style=flat-square" alt="License: MIT"></a>
  </p>
</div>

<p align="center">
  <img src="assets/demo.gif" alt="AgentBar MacBook Pro Touch Bar 动态演示">
</p>
<p align="center"><sub>原生 AppKit OLED 渲染：聚焦受支持的 AI 编程客户端自动切换面板，切换模型自动切换订阅额度池，切离后立即恢复系统控制条。</sub></p>

---

## 核心特性

- **前台零延迟自动切换** — 基于 `NSWorkspace` 事件驱动（~0.03 ms），聚焦受支持的 AI Agent 应用立即接管 Touch Bar；切往其他应用自动恢复系统控制条，隐藏期间零后台轮询。
- **切模型自动切换订阅池（v0.5.0）** — 将客户端与订阅解耦：在 DSH / Antigravity / Claude Code / OpenCode / ZCode 内切换模型或端点时，左侧额度条自动切至真实订阅池，右侧保留当前客户端 Token 与费用。
- **菜单栏实时额度 + 原生 OLED 仪表盘（v0.6.0）** — 纯 Swift + AppKit 自绘（稳态 `0.0%` CPU），顶部菜单栏图标旁可直接展示紧凑额度（支持剩余/已用切换，无 Touch Bar 或外接屏同样好用）；轻触 Touch Bar 展开 5 列明细与静态推理档位（`Effort`）微标，严格只读零密钥落盘。

## 支持矩阵

| 客户端 | 默认面板 | 换模型自动切换 |
| --- | --- | --- |
| **Codex** (`ChatGPT / WebCodex`) | 官方周额度 · 重置卡 · 账户 Token | 固定 `Codex 官方` |
| **Antigravity** (`AGY`) | Gemini 5h / 周额度 · 本地 Token | Gemini → `Gem` · 第三方模型 → `3P` |
| **DeepSeek Harness** (`DSH`) | 账本费用 · 实时模型遥测 | GPT → `Codex` · Go / GOAT / GLM → 对应池 · API → 按量视图 |
| **Claude Code** (`Claude`) | 官方 5h / 周额度（回退本地 Token） | 按自定义端点自动切 `Claude 官方` / `GLM` / `Go` / `GOAT` / `Codex` / `API` |
| **OpenCode** (`OpenC`) | OpenCode Go 5h / 月额度 · 周余量 | 按活跃模型跨订阅池自动路由 |
| **ZCode** (`ZCode`) | GLM / Go / GOAT 额度 · 本地统计 | 辅助功能只读跟随选中模型（发消息前即切） |

## 安装

需要带 Touch Bar 的 MacBook Pro（macOS 12+）。

**Homebrew（推荐）**

```bash
brew install --cask daytimeflow/tap/codex-touchbar-usage
```

> <sub>安装后自动注册 LaunchAgent 并立即启动。Cask 沿用原标识符以保证旧用户无痛升级；升级执行 <code>brew upgrade --cask codex-touchbar-usage</code>。</sub>

**GitHub Release（Apple Silicon）**

从 [Releases (v0.6.0)](https://github.com/Daytimeflow/AgentBar/releases/latest) 下载 `CodexTouchBarUsage-v0.6.0-arm64.zip` 与 `.sha256`，校验后解压运行 `./install.sh`。

**源码编译安装**

```bash
git clone https://github.com/Daytimeflow/AgentBar.git
cd AgentBar && ./scripts/install_touchbar_helper.sh
```

---

<details open>
<summary><strong>📸 查看全部 6 大客户端静态总览图</strong></summary>

<br>
<p align="center">
  <img src="assets/multi-harness-showcase.png" alt="AgentBar v0.5.0 全部 6 大客户端静态总览">
</p>
<p align="center"><sub>原生 AppKit 1440×60 @2x OLED 实拍：覆盖 6 大 AI Coding Agent、跨订阅自动路由与轻触 5 列明细视图。</sub></p>

</details>

<details open>
<summary><strong>⚙️ 配置（config.json）、数据来源与隐私说明</strong></summary>

### 配置文件：`~/.codex/touchbar-usage/config.json`

无需配置即可开箱即用；如需按需启停客户端、调整前台刷新间隔（`10`–`300` 秒）或添加改名版 App 匹配，可创建：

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

### 数据来源一览

- **Codex / ChatGPT / WebCodex**：官方 app-server `account/rateLimits/read` & `account/usage/read`（按需短暂拉起、读完即退）；离线回退 `~/.codex/sessions/*.jsonl`。
- **Antigravity**：只读消费本机 Cockpit Tools 缓存 `~/.cockpit_tools/` 与 `~/.gemini/antigravity/brain/`。
- **Claude Code**：读取 `~/.claude/settings.json` 与 `~/.claude/projects/` 增量 JSONL。
- **OpenCode**：读取 `~/.local/share/opencode/auth.json`、`opencode.db` 与 `~/.local/state/opencode/model.json`。
- **DeepSeek Harness (DSH)**：读取 `~/.dsh/profiles/desktop/cordis.patch.yml`、`cost-meter/ledger.json` 与 `requests.jsonl`。
- **ZCode**：读取官方套餐接口、`~/.zcode/` 增量统计（详见 [docs/zcode-usage.md](docs/zcode-usage.md)）及只读辅助功能模型选择器。

### 只读与隐私纪律

- 绝不记录、打印或上传提示词、聊天内容、API Key、Access Token 或账号邮箱。
- 轮询时绝不强制触发 `account/read` token refresh，避免与桌面端发生 refresh-token 竞态。
- 重置卡扣减后仅以约 8 秒短周期追踪真实回包（最长 3 分钟），绝不伪造 `100%`；缓存过期或异常时显式标注。
- 缓存与日志统一存放在 `~/.codex/touchbar-usage/`（通常仅几 MB，自动轮换 >2 MB 日志）。

</details>

<details open>
<summary><strong>🩺 CLI 诊断命令、常见问题与卸载</strong></summary>

### CLI 诊断命令（临时目录只读运行，不污染常驻缓存）

```bash
HELPER=~/Applications/CodexTouchBarHelper.app/Contents/MacOS/CodexTouchBarHelper

$HELPER --harnesses-json          # 汇总查看全部 6 个客户端的面板、模型与订阅路由
$HELPER --once-json               # Codex 快照（支持 --no-remote / --official-only）
$HELPER --antigravity-once-json   # Antigravity 额度与统计
$HELPER --claude-once-json        # Claude Code 统计与路由
$HELPER --opencode-once-json      # OpenCode Go 额度与数据库统计
$HELPER --dsh-once-json           # DSH 费用账本与路由信号
$HELPER --zcode-once-json         # ZCode 套餐快照
$HELPER --zcode-selection-json    # 检查 ZCode 辅助功能权限与当前选中模型
```

查看后台服务与日志：

```bash
launchctl print gui/$(id -u)/com.local.codex-touchbar-helper
tail -f ~/.codex/touchbar-usage/helper.err.log ~/.codex/touchbar-usage/helper.out.log
```

### 常见问题

- **Touch Bar 全黑 / 无显示**：若系统控制条也消失，执行 `killall ControlStrip`（或 `sudo pkill TouchBarServer`）重启系统服务。
- **Gatekeeper 拦截预构建包**：包采用 ad-hoc 签名未做 Apple notarization，校验 SHA-256 后在「系统设置 → 隐私与安全」点击**仍要打开**，或改用源码编译安装。
- **更新后 ZCode 模型跟随失效**：ad-hoc 签名更新后 macOS 会视为新二进制。请从菜单栏点击「打开辅助功能设置」，移除旧条目并重新勾选 `CodexTouchBarHelper.app`。
- **Antigravity 提示配额缓存较旧**：缓存超过 20 分钟未更新会标为 stale，请确认本机 Cockpit Tools 正在运行并刷新一次额度。
- **Codex 额度不更新**：运行 `codex login status` 确认登录态，必要时执行 `codex login --device-auth`。

### 卸载与本地开发

```bash
# 卸载（仅移除 App 与 LaunchAgent，不会删除 ~/.codex 或任何会话记录）
brew uninstall --cask codex-touchbar-usage   # Homebrew 安装
./uninstall.sh                                # Release 解压目录
./scripts/uninstall_touchbar_helper.sh        # 源码目录

# 本地构建与单测
./scripts/build_touchbar_helper.sh
cd helper/CodexTouchBarHelper && swift test
```

</details>

---

<div align="center">
  <h3>支持与赞助</h3>
  <p>如果 AgentBar 帮你省下了反复切页看额度的麻烦，欢迎点个 Star，也欢迎请作者喝杯咖啡。</p>
  <table>
    <tr>
      <th align="center">支付宝</th>
      <th align="center">微信</th>
    </tr>
    <tr>
      <td align="center"><img src="assets/sponsor/alipay.jpeg" alt="支付宝收款码" width="200"></td>
      <td align="center"><img src="assets/sponsor/wechat.jpeg" alt="微信收款码" width="200"></td>
    </tr>
  </table>
  <p><sub>MIT License · 独立开源工具，与 OpenAI / Google / Anthropic / DeepSeek / OpenCode / ZCode 无官方隶属关系 · 使用 macOS 私有 system-modal Touch Bar API，面向本地开发工作流。</sub></p>
</div>
