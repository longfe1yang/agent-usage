# Agent 用量看板（AgentUsage）

原生 macOS（Swift 6 + SwiftUI + Swift Charts）AI Agent Token 消耗总账本与热力图应用。本地日志采集不联网；Codex 官方账户统计通过已登录的 Codex CLI 执行只读网络查询，作为历史总账的 Codex 唯一主数据源。

## 核心能力
- **全机 7 家 Agent 统一统计**：
  - 官方账户日期桶：**Codex**；本地日志 Token：**WorkBuddy**、**Antigravity**、**DeepSeek Harness (DSH)**、**Claude Code**。Codex 本地日志仅用于审计明细，不进入主总量。
  - 可选字符估算（默认关闭，顶部可一键开关）：**千问办公（QwenWorkCN）**
  - 状态如实展示：**豆包工作（DoubaoWork）**
- **GitHub 风格 53 周年度用量热力图**：四分位数自适应色阶（防止单日巨量峰值把平时压成一片浅色）、悬停实时速览、点击任意日期联动展示单日分 Agent 拆解。
- **每日 Token 调用总量趋势图**：支持切换「按 Agent 堆叠」或「按输入 / 缓存命中 / 输出堆叠」。
- **顶部菜单栏速览（MenuBarExtra）**：状态栏常驻显示 `⚡ 昨日总量`，点击展开昨日各 Agent 消耗并一键打开完整看板。
- **文件级增量缓存**：初次全量扫描随本地历史日志规模而变化（v1.1.1 本机 258 个压缩 Codex 归档实测全量约 56 秒、热缓存约 0.5 秒）；SQLite 均只读；Codex 历史索引使用 `mode=ro` 读取实时 WAL（短暂锁等待），其他数据源仍使用 `immutable=1`。不碰任何登录凭据。

## Codex 精度口径（v1.1.1）

- 同一个逻辑会话可能有多个 rollout 文件。以 `session_meta.id` 为主键合并事件、去除重复快照；优先采用 `last_token_usage`，而非把续聊的初始累计值当作新的消耗。
- 支持本机 `.jsonl` 与 `.jsonl.zst` 日志，后者使用已安装的本机 `zstd` 流式解压，不创建解压后的会话文件、不联网。无可用解压器或读取异常时展示「不完整」，可以用历史索引补充尚无日志的会话。
- 对仅有 `state_5.sqlite` 的会话保留明确的历史索引总量；日期按线程最后更新时间归档，并非真实调用日期；输入、缓存、输出及调用次数不可还原。按类型图表单列历史索引，排行显示「索引」或「混合」，热力图及导出注明历史日期口径。
- 额外只读检测 `~/.codex/sqlite/codex.db` 中的桌面云端会话（`source_kind = 'chatgpt'`），仅作为本地日志完整性信息保留，不估算也不混入官方 Token 主统计。
- 扫描缓存已升至 v3；只缓存数字、时间和逻辑会话 ID，不保存对话内容。新缓存独立于旧 v2，不删除用户原始日志。

## 统一历史用量（v1.1.3）

- 主指标、热力图、趋势、排行、菜单栏和分享统一截止本地昨日；近 N 天为截至昨日的 N 个日期，今年从当前自然年 1 月 1 日起。保留今天的本地原始日志，但不计入主统计。
- Codex 通过已登录 CLI 的官方 App Server stdio JSON-RPC `account/usage/read` 查询，仅使用截至昨日的官方每日日期桶，**替换**本地 Codex 主统计，不累加、不用本地日志填补官方的缺失日期。其他 Agent 沿用原有采集来源；账户与本地日期边界可能不同，按各自原始日期汇总。
- 未返回的日期标记未返回（热力图橙框、趋势橙点），已返回的 0 与缺失区分。官方缓存缺失或异常时 Codex 标记待同步；累计和排名只含已记录数据，不伪装完整。官方总量无输入、输出、缓存与调用次数拆分，类型图单列「官方未拆分」。
- 仅选中 Codex 时展示官方来源状态及折叠的本地审计明细（可查看所选范围/热力图日期的本地 Token 类型、调用次数）；其他选择不展示专属面板。排行榜跟随 Agent 筛选。菜单栏展示昨日用量。
- 启动、手工刷新及每 5 分钟自动刷新；与本地扫描分开执行，超时、断连或未返回日期桶时保留最近成功快照并标记缓存和更新时间。缓存仅含规范化统计字段及抓取时间，位于 `~/Library/Application Support/AgentUsage/codex-account-usage-v1.json`。不读取凭据、不创建模型任务、不调用限额重置；切换登录账户后应手工刷新。
- 真实账户已验证官方每日与累计数据可获取，单云端会话查询未返回明细；不承诺昨日数据已完整，无日期边界的假设。

## 看板布局（v1.1.4）

- 首页四张统计卡片顺序：昨日用量、记录日均 / 峰值、所选区间累计 Token、活跃天数。所有 Agent 选择共用这一布局，统计口径不变。

## 构建、测试与运行

```sh
# 1. 运行自动化单元测试
CLANG_MODULE_CACHE_PATH=/tmp/agentusage-modcache swift test --disable-sandbox --cache-path .build-cache --scratch-path .build-native

# 2. 编译打包 dist/Agent用量看板.app（自动生成图标并 ad-hoc 签名）
AGENTUSAGE_DISABLE_BUILD_SANDBOX=1 bash scripts/build-app.sh

# 3. 启动图形界面应用
open dist/Agent用量看板.app

# 4. 命令行快速查看原始本地日志汇总（调试）
dist/Agent用量看板.app/Contents/MacOS/AgentUsage --dump-summary
# 查询历史看板口径（使用官方缓存，不联网）
dist/Agent用量看板.app/Contents/MacOS/AgentUsage --dump-summary --historical
```
