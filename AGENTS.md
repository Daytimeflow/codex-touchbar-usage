# Codex Touch Bar Usage 插件规则

## 项目与入口

本仓库包含本机原生 Touch Bar helper 和配套 Skill。安装、测试或排障时按需读取 [codex-touchbar-usage Skill](skills/codex-touchbar-usage/SKILL.md) 和 [README](README.md)。

## 项目特有规则

1. 区分源码、构建的 App、已安装 helper 和 LaunchAgent 运行状态；源码构建成功不证明宿主已更新，须按实际任务核验安装位置、服务状态和数据读取结果。
2. Codex 凭据文件内容不得打印或写入日志；不得为轮询用量而强制刷新登录令牌。官方账户数据、缓存数据和本地会话回退数据必须标明来源，不以回退估值覆盖有效官方数据。
3. 只有任务明确涉及安装、修改或卸载 helper 时才执行对应操作；卸载或撤回后不自动重装。
4. 配额、重置时间和 token 用量只按实际可读取的数据报告；缺失、过期或仅有本地回退时说明该限制，不编造真实账户数字。
