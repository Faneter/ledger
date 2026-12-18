# Ledger 项目 Agent 工作流与上下文优化约束

## 1. 子代理分工（Subagent Delegation）
- **广度代码调研与审计**：涉及跨目录排查、全仓引用追踪或性能/数据流审计时，优先委派只读 `research` 子代理完成多文件阅读与交叉比对，只向主上下文回传“文件位置 + 关键代码行号 + 结论摘要”。
- **实机巡检与独立测试闭环**：机械且输出冗长的实机部署巡检（`adb install -r`、UI 验证、`logcat` 排查）或独立的纯引擎单元测试编写与修复，优先交给子代理闭环执行并返回精炼验收报告。
- **跨端并行改造**：需求同时涉及 `packages/core-rs`、`apps/web` 与 `apps/mobile` 时，按端拆分给并行子代理执行，主代理负责接口对齐与最终验收。

## 2. 搜索与文件阅读节流（Context & Token Hygiene）
- **限定搜索目录**：执行递归检索时必须显式限定源码目录（如 `apps/mobile/lib`、`apps/mobile/test`、`packages/core-rs`），严禁扫描 `node_modules`、`build`、`.dart_tool`、`target` 等产物与依赖目录。
- **定位后分段阅读**：先用检索工具定位函数或行号，再用带 `StartLine`/`EndLine` 的分段读取；避免整文件读取或反复重读超大文件（如 `apps/mobile/test/widget_test.dart`）。

## 3. 代码编辑与测试规范（Edits & Tests）
- **合并同文件编辑**：同一文件的多处非重叠改动，合并为单次 `edit_file`（使用 `Edits` 数组）完成，减少无谓的工具调用轮次。
- **拆分测试与精准运行**：新增纯引擎或专项回归测试优先独立成轻量文件（`apps/mobile/test/*_test.dart`），不再继续堆叠到单一巨型 `widget_test.dart`。调试期间先只运行目标测试文件或 `-n` 过滤，确认通过后再全量回归。
- **消除时间脆弱性**：编写测试夹具时避免隐式依赖“当前系统月份”或固定 UTC 小时（例如跨月自动切页或 `created_at` 排序边界），应显式对齐当前日期或确保排序时间戳稳健。

## 4. 实机 ADB 验证规范（Device Testing）
- **禁止直接全量读取 UI XML**：禁止 `adb shell cat /sdcard/uidump*.xml` 将整份 15KB+ 的 XML 树拉入上下文；应在命令侧先过滤并仅提取目标节点的 `content-desc`、`text` 与 `bounds` 摘要，验证完毕立即删除设备端临时 `/sdcard/uidump*.xml`。
- **保护用户真实数据**：实机部署必须使用 `adb install -r` 覆盖安装，严禁执行 `adb uninstall` 或 `pm clear` 清空已有账本数据。

## 5. Git 提交规范（Git Commit Discipline）
- **每次改动后必须提交 Git**：每完成一项需求、功能迭代、重构或 Bug 修复并通过对应测试验证后，必须主动检查 `git status` / `git diff --stat`，将本次有效改动按 Conventional Commits 风格提交到 Git（避免遗留未提交的工作区变更，且不要混入无关临时产物）。

## 6. 长会话上下文管理
- 单个阶段性需求（重构、修 Bug、实机验收）完成并提交 Git 后，提醒用户可按需使用 `/compact` 压缩历史或新开会话承接后续独立任务，避免跨阶段历史持续挤占上下文窗口。
