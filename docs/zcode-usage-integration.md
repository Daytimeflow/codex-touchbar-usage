# ZCode 用量接入 Touch Bar —— 需求文档

> 版本：v1 草案（2026-09-08）
> 目标读者：codex-touchbar-usage 的开发者（Daytimeflow）
> 状态：待评审；数据源均在本机实测通过，实现前无需再调研

## 1. 背景与目标

现状：helper 只在 **Codex 前台**时接管 Touch Bar，显示 Codex 额度 / 重置卡 / token。

本需求增加第二个宿主：**ZCode**（智谱桌面编码助手）。目标形态：

| 前台应用 | Touch Bar 显示 |
| --- | --- |
| Codex / ChatGPT | Codex 面板（现状不变，行为回归零改动） |
| **ZCode** | **ZCode 面板（新增）：GLM 套餐额度 + OpenCode Go 额度 + ZCode 今日 token** |
| 其他应用 | 恢复系统控制条（现状不变） |

设计原则与现有实现一致：原生 AppKit 自绘、前台事件驱动、隐藏时零刷新、**全程不消耗任何模型 token**（所有数据来自公开 HTTP 接口与本机日志文件）。

## 2. ZCode 宿主环境事实（本机实测，2026-09-08）

- 应用：ZCode 桌面版（Electron），bundle id **`dev.zcode.app`**，localizedName `ZCode`。
- 模型接入现状（与本插件相关）：
  - 内置 **BigModel GLM 套餐**（provider id `builtin:bigmodel-coding-plan`，档位 lite），有 5 小时池与周窗口两档额度，ZCode 界面内本身会显示；
  - 自定义 provider **"OpenCode Go"**（id `79161096-516e-4a25-affa-ab73f7f25f0c`），走 `https://opencode.ai/zen/go/v1`，订阅额度**只有本插件这类外部工具能看到**——这是 ZCode 面板的核心增量价值。
- 配置文件：`~/.zcode/v2/config.json`（JSON，provider map）。注意 ZCode 运行中会不定期把内存态写回此文件，**每次使用 key 前都应重新读取，不要长缓存**（历史上有过 baseURL 中间态被回写的先例）。

## 3. 数据源规格

### 3.1 OpenCode Go 额度（在线 API，核心数据源）

- 请求：`GET https://opencode.ai/zen/go/v1/usage`
- Headers：
  - `Authorization: Bearer <key>`
  - `User-Agent: codex-touchbar-usage/<version>` —— **必须带描述性 UA**。实测 `Python-urllib` 这类通用 UA 会被网关 403；`curl/8.x` 与自定义 UA 均 200。
- 实测响应（2026-09-08）：

```json
{
  "usage": {
    "rolling":  { "status": "ok", "percent": 1,  "resetsAt": "2026-09-08T08:25:39.871Z"  },
    "weekly":   { "status": "ok", "percent": 0,  "resetsAt": "2026-09-14T00:00:00.871Z"  },
    "monthly":  { "status": "ok", "percent": 94, "resetsAt": "2026-09-10T01:34:27.871Z"  }
  }
}
```

- 字段映射建议：`rolling`（≈5 小时滚动窗）→ 主胶囊；`monthly` → 次胶囊；`weekly` 触发弹层/下拉时展示。`resetsAt` 为 ISO8601 UTC，转本地时间显示 `HH:mm`（跨天显示 `MM-dd HH:mm`）。
- Key 发现顺序：
  1. `~/.zcode/v2/config.json` → `provider["79161096-516e-4a25-affa-ab73f7f25f0c"].options.apiKey`
  2. 回退 `~/.local/share/opencode/auth.json` → `["opencode-go"].key`
  3. 可选环境变量 `OPENCODE_GO_API_KEY`
  - 按 UUID 找不到 provider 时，可按 `name` 归一化匹配 `"OpenCode Go" / "opencode"` 兜底；都找不到则该胶囊显示 `--`。

### 3.2 GLM 套餐额度（在线 API，P1）

- 请求：`GET https://open.bigmodel.cn/api/monitor/usage/quota/limit`（ZCode 内部同款路径）
- Headers：`Authorization: Bearer <coding-plan-api-key>`
  - key：`~/.zcode/v2/config.json` → `provider["builtin:bigmodel-coding-plan"].options.apiKey`
- 实测响应（2026-09-08，lite 档）：

```json
{
  "code": 200, "msg": "操作成功", "success": true,
  "data": {
    "level": "lite",
    "limits": [
      { "type": "CREDIT_LIMIT", "unit": 3, "number": 5, "usage": 2000,
        "currentValue": 443, "remaining": 1556, "percentage": 22,
        "nextResetTime": 1788929097592 },
      { "type": "CREDIT_LIMIT", "unit": 6, "number": 1, "usage": 10000,
        "currentValue": 7183, "remaining": 2816, "percentage": 71,
        "nextResetTime": 1789106366995 }
    ]
  }
}
```

- 字段说明：`limits` 数组每项为一个窗口；`percentage` 即已用百分比；`nextResetTime` 为**毫秒 epoch**（与 Go 的 ISO8601 不同，注意区分）。`unit`/`number` 的语义（3/5 疑似 5 小时窗、6/1 疑似周窗）**实现时与 ZCode 界面内显示的数值做一次交叉确认**后固化，避免猜错映射。
- 该数据 ZCode 界面内已原生显示，故定为 **P1**：ZCode 面板首发可以只做 Go + 今日 token，GLM 胶囊作为第二期补齐。

### 3.3 ZCode 本地 token 统计（离线，零网络）

- 数据目录：`~/.zcode/cli/rollout/`，文件名 `model-io-sess_<uuid>.jsonl`，一行 = 一次模型请求记录。
- 关键字段（每行 JSON）：
  - `completedAt`（ISO8601，用于按日聚合）
  - `model.modelId` / `model.providerId`（区分 GLM / Go 等来源）
  - `durationMs`
  - `response.usage`（token 用量；内层字段名以实现时实测为准，验收时与 ZCode 会话内统计交叉核对）
- **活跃会话判定**：`mtime` 最新的 jsonl 文件。
- **今日 token** = 当日 `completedAt` 的所有记录 token 求和；**累计** = 全部文件求和（口径与 Codex 面板的昨日/累计对齐）。
- 工程约束：
  - 单文件可达 30–40MB，**必须增量读取**：每个文件记录已解析 offset（持久化到 `touchbar-usage/zcode-stats-cache.json`），下一轮只读追加部分；行解析失败（写入中被截断的尾行）留待下一轮。
  - 隐私红线：rollout 行内含完整对话明文，解析代码**只允许提取上述统计字段，严禁持久化任何消息内容**。

### 3.4 当前源感知（面板跟随用户切换的模型来源）

需求：用户在 ZCode 里把模型从 GLM 套餐切到 OpenCode Go（或反向）后，Touch Bar 面板**跟着切换**——用 GLM 显示 GLM 额度，用 Go 显示 Go 额度。

- **主信号（已验证可得）**：活跃会话 rollout 文件最后一条请求记录的 `model.providerId`。实测值如 `builtin:bigmodel-coding-plan` 或 `79161096-516e-4a25-affa-ab73f7f25f0c`，与 3.3 同源解析，零额外请求。
- **映射规则**：
  - `builtin:bigmodel-*` → 主位显示 GLM 胶囊（5h 池为主、周窗为次，见 3.2）
  - `79161096-…` / 名称含 `opencode-go` → 主位显示 Go 胶囊（rolling 为主、monthly 为次，见 3.1）
  - 其他/未知 provider → 主位显示今日 token，额度胶囊退居次位
- **已知空窗（如实接受）**：ZCode 切换源后、**发出第一条消息前**，信号仍停留在旧源。已探查 `setting.json`（仅记录 bigmodel 家族选择）、`bot-state`、session 目录——自定义 provider 的选择状态不落盘，无即时信号可用。因此跟随延迟 = 用户切换后到发出首条消息的时间 + ≤1 个刷新周期（30s）。面板在空窗期维持旧源显示，不得闪黑。
- **展示语义**：主位大胶囊 = 当前源额度；次位小字 = 另一源百分比（保留对比视野）；面板标识文字从静态 `ZCode` 改为当前源名（`GLM` / `Go`），跟随状态一目了然。

## 4. 架构改动点（对齐现有代码）

| 位置 | 改动 |
| --- | --- |
| `Models.swift` | 新增 `ZCodeUsageSnapshot`（当前源 target / glmPrimary / goRolling / goMonthly / goWeekly / todayTokens / cumulativeTokens / fetchedAt / per-source error）。**不要**复用 `UsageSnapshot`——其 `stabilizingQuota` 等逻辑是按 Codex 窗口语义写的，对 Go 数据会误伤 |
| `CodexTouchBarCore` 新增 | `GoUsageClient`（URLSession，UA、4s 超时）、`GLMQuotaClient`（P1）、`ZCodeTokenStatsStore`（JSONL 增量解析 + offset 缓存） |
| `FrontmostAppMonitor.swift` | 现为 `targetNames: Set<String>` → `onChange(Bool)`。改为返回枚举 `ForegroundTarget { codex, zcode, none }`；目标 token 集合加入 `dev.zcode.app` 与 `ZCode`。匹配逻辑（localizedName / bundleIdentifier / 可执行名 / bundle 目录名四元组）沿用 |
| `TouchBarController.swift` | `update(_ snapshot:)` 改为 `update(_ snapshot:, for target:)`；视图可持有两份（或单视图双布局）；present/dismiss 逻辑不变 |
| `UsageTouchBarView.swift` | 新增 ZCode 布局：720×30 双行。行 1：**当前源名**（`GLM`/`Go`，斜体标识）+ 当前源主额度胶囊条（10 段样式复用）+ 百分比 + 重置时刻；行 2：当前源次窗口胶囊 + 另一源小字百分比 + 今日 token（万/亿格式复用 `Formatting`）。`warning`/`danger` 色板已存在，阈值 ≥80% / ≥95% 与 Codex 面板一致 |
| `AppDelegate.swift` | 按 target 接线：codex → 现有 UsageStore；zcode → 新 store 组合（内部含当前源判定，见 3.4）；**被隐藏的 target 停止轮询**（沿用现策略），回到前台立即刷一次 |

## 5. 刷新与节流

- 常规 30s 一轮（对齐现版本）；ZCode 面板三个来源（Go / GLM / 本地日志）合并为同一 tick，本地日志增量解析可 15s 单独跑（纯本地、零成本）。
- 失败退避：连续失败按 60s → 120s → 300s 退避；**403 优先怀疑 UA/网关**，401 优先怀疑 key 失效，二者都把对应胶囊置 `--` 并在其他胶囊继续刷新。
- 额度周期翻转沿用现有思想：`percent` 突降且 `resetsAt` 前移才认为进入新周期，防止接口抖动导致回跳显示。

## 6. 降级与边界

- 任一数据源失败只影响自己的胶囊，不阻塞整条面板。
- `resetsAt` 解析失败 → 隐藏时刻文本，不显示 `?`。
- ZCode 未运行 / 无 rollout 文件 → token 区显示 0；两小时无新记录可视为"未活跃"。
- 密钥文件被 ZCode 回写导致临时丢失 → 下轮重读自动恢复，无需用户干预。

## 7. 验收清单

- [ ] Codex 前台：面板与现版本逐像素一致（回归零改动）。
- [ ] ZCode 前台：显示 Go 滚动 %、Go 本月 %、今日 token；数值与 `curl /zen/go/v1/usage` 及 `/opencode-usage` 命令结果一致。
- [ ] **源跟随**：在 ZCode 里 GLM→Go 切换并发出首条消息后 ≤30s，面板主位翻转为 Go 胶囊、标识变为 `Go`；反向切换同理。切换后未发消息的空窗期维持旧源显示、不闪黑。
- [ ] P1 后：GLM 两窗口百分比与 ZCode 界面内显示一致（交叉确认 unit 映射）。
- [ ] 前台切换：Codex ↔ ZCode ↔ 其他 app，面板正确切换、系统控制条正常恢复，无残留。
- [ ] 断网 / 403 / 401：对应胶囊 `--`，其余正常，网络恢复后自动复原。
- [ ] 40MB rollout 文件增量解析：CPU/内存无尖峰，账本数值与全量重算一致。
- [ ] 密钥：代码与文档均不落明文 key；进程参数与环境变量中不出现 key。

## 8. 非目标

- 不修改 ZCode 应用本体，不做 ZCode 内嵌 UI（已确认其无 UI 插件挂载点）。
- 不做设置界面；目标 app、刷新间隔走编译期常量 / 环境变量，与现版本一致。
- 不做费用估算（人民币/美元计价需要价格表；后续版本可移植 dsh-cost-meter 的 MIT 价格目录）。
- 不支持 ZCode 的团队套餐、其他厂商 Coding Plan（结构已预留，按需加）。

## 9. 附录：现有代码参照

| 文件 | 行数 | 说明 |
| --- | --- | --- |
| `Models.swift` | 267 | `UsageSnapshot`/`LimitWindow`/稳定化逻辑/`UsageStoreConfiguration` |
| `UsageStore.swift` | 458 | Codex 数据获取 + 缓存 + TTL |
| `FrontmostAppMonitor.swift` | 49 | 前台监控（本次改为三态枚举） |
| `TouchBarController.swift` | 131 | system-modal Touch Bar 接管/恢复 |
| `UsageTouchBarView.swift` | 297 | 720×30 双行自绘布局、胶囊条、色板 |
| `TokenStatsStore.swift` | 145 | token 统计缓存模式（ZCode 版可仿写） |

本机仓库路径：`~/Desktop/codex/plugins/codex-touchbar-usage`。
