# Agent 用量看板（AgentUsage）

纯本地、零网络请求、原生 macOS（Swift 6 + SwiftUI + Swift Charts）AI Agent Token 消耗总账本与热力图应用。

## 核心能力
- **全机 7 家 Agent 统一统计**：
  - 官方日志 Token：**Codex**、**WorkBuddy**、**Antigravity**、**DeepSeek Harness (DSH)**、**Claude Code**。Codex 仅历史索引的总量单独标识，不视为精确的逐日或输入/输出明细。
  - 可选字符估算（默认关闭，顶部可一键开关）：**千问办公（QwenWorkCN）**
  - 状态如实展示：**豆包工作（DoubaoWork）**
- **GitHub 风格 53 周年度用量热力图**：四分位数自适应色阶（防止单日巨量峰值把平时压成一片浅色）、悬停实时速览、点击任意日期联动展示单日分 Agent 拆解。
- **每日 Token 调用总量趋势图**：支持切换「按 Agent 堆叠」或「按输入 / 缓存命中 / 输出堆叠」。
- **顶部菜单栏速览（MenuBarExtra）**：状态栏常驻显示 `⚡ 今日总量`，点击展开今日各 Agent 消耗并一键打开完整看板。
- **文件级增量缓存**：初次全量扫描随本地历史日志规模而变化（v1.1.1 本机 258 个压缩 Codex 归档实测全量约 56 秒、热缓存约 0.5 秒）；SQLite 均只读；Codex 历史索引使用 `mode=ro` 读取实时 WAL（短暂锁等待），其他数据源仍使用 `immutable=1`。不碰任何登录凭据。

## Codex 精度口径（v1.1.1）

- 同一个逻辑会话可能有多个 rollout 文件。以 `session_meta.id` 为主键合并事件、去除重复快照；优先采用 `last_token_usage`，而非把续聊的初始累计值当作新的消耗。
- 支持本机 `.jsonl` 与 `.jsonl.zst` 日志，后者使用已安装的本机 `zstd` 流式解压，不创建解压后的会话文件、不联网。无可用解压器或读取异常时展示「不完整」，可以用历史索引补充尚无日志的会话。
- 对仅有 `state_5.sqlite` 的会话保留明确的历史索引总量；日期按线程最后更新时间归档，并非真实调用日期；输入、缓存、输出及调用次数不可还原。按类型图表单列历史索引，排行显示「索引」或「混合」，热力图及导出注明历史日期口径。
- 额外只读检测 `~/.codex/sqlite/codex.db` 中的桌面云端会话（`source_kind = 'chatgpt'`），在看板、热力图与菜单栏中单独提示“无本地 Token 日志”，不估算也不混入 Token 总量。
- 扫描缓存已升至 v3；只缓存数字、时间和逻辑会话 ID，不保存对话内容。新缓存独立于旧 v2，不删除用户原始日志。

## 构建、测试与运行

```sh
# 1. 运行自动化单元测试
CLANG_MODULE_CACHE_PATH=/tmp/agentusage-modcache swift test --disable-sandbox --cache-path .build-cache --scratch-path .build-native

# 2. 编译打包 dist/Agent用量看板.app（自动生成图标并 ad-hoc 签名）
AGENTUSAGE_DISABLE_BUILD_SANDBOX=1 bash scripts/build-app.sh

# 3. 启动图形界面应用
open dist/Agent用量看板.app

# 4. 命令行快速查看本机汇总（可选）
dist/Agent用量看板.app/Contents/MacOS/AgentUsage --dump-summary
```
