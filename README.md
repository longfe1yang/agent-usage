# Agent 用量看板（AgentUsage）

纯本地、零网络请求、原生 macOS（Swift 6 + SwiftUI + Swift Charts）AI Agent Token 消耗总账本与热力图应用。

## 核心能力
- **全机 7 家 Agent 统一统计**：
  - 精确官方 Token：**Codex**、**WorkBuddy**、**Antigravity**、**DeepSeek Harness (DSH)**、**Claude Code**
  - 可选字符估算（默认关闭，顶部可一键开关）：**千问办公（QwenWorkCN）**
  - 状态如实展示：**豆包工作（DoubaoWork）**
- **GitHub 风格 53 周年度用量热力图**：四分位数自适应色阶（防止单日巨量峰值把平时压成一片浅色）、悬停实时速览、点击任意日期联动展示单日分 Agent 拆解。
- **每日 Token 调用总量趋势图**：支持切换「按 Agent 堆叠」或「按输入 / 缓存命中 / 输出堆叠」。
- **顶部菜单栏速览（MenuBarExtra）**：状态栏常驻显示 `⚡ 今日总量`，点击展开今日各 Agent 消耗并一键打开完整看板。
- **文件级增量缓存**：首次全量扫描约 6 秒，后续增量刷新约 0.03 秒；所有 SQLite 均采用只读 `immutable=1` 模式，绝不锁死正在运行的 Agent，不碰任何登录凭据。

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
