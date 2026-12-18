# Ledger 项目 Agent 工作流与上下文优化约束

## 1. 子代理分工（Subagent Delegation）
- **明确触发阈值，避免小改动过度拆分**：
  - **委派子代理**：全仓广度调研与审计（涉及 `>= 5` 个文件跨目录追踪或性能/数据流审计，优先委派只读 `research` 子代理，仅向主上下文回传“文件位置 + 关键代码行号 + 结论摘要”）、机械且输出冗长的实机 ADB 巡检（`adb install -r`、UI 验证、`logcat` 排查）、或多端**实质性并行开发**（需求同时在 `packages/core-rs`、`apps/client`、`apps/mobile`、`apps/server` 有独立逻辑改造时，按端拆分并行执行，主代理负责接口对齐与最终验收）。
  - **主代理直接闭环**：单点/局部调研、少量文件改动（`<= 3` 个源码文件）、或单文件小体量测试补充，由主代理直接完成，避免子代理冷启动与上下文传递开销。

## 2. 搜索与文件阅读节流（Context & Token Hygiene）
- **限定搜索目录**：执行递归检索时必须显式限定源码子目录（如 `packages/core-rs/src`、`packages/core/src`、`apps/client/src`、`apps/mobile/lib`、`apps/mobile/test`、`apps/server/src`），严禁扫描 `node_modules`、`build`、`.dart_tool`、`target` 等产物与依赖目录。
- **定位后分段阅读**：先用检索工具定位函数或行号，再按需分段读取（`slice` 或带 `StartLine`/`EndLine` 的 `read_file`）；避免整文件读取或反复重读超大文件。

## 3. 代码编辑与测试规范（Edits & Tests）
- **合并批量编辑**：同一文件的多处非重叠改动或关联的多文件改动，优先合并为单次批量编辑（`apply_edits` 或单次 `edit_file` 的 `Edits` 数组），减少无谓的工具调用轮次。
- **拆分测试与精准运行**：新增纯引擎或专项回归测试优先独立成轻量文件（如 `apps/mobile/test/*_test.dart`），避免继续堆叠到单一巨型测试文件。验证时**先跑目标测试文件或 `-n` 过滤**，确认通过后再执行全量回归。
- **消除时间脆弱性**：编写测试夹具时避免隐式依赖“当前系统月份”或固定 UTC 小时（例如跨月自动切页、硬编码历史月份查询或 `created_at` 排序边界），应显式传入 `txDate` 或动态对齐当前日期。

## 4. Rust 内核同步与多端校验（Core-RS Sync & Verification）
- **源码与多端产物保持原子同步**：修改 `packages/core-rs/src` 后，**必须**运行 `node packages/core-rs/build-wasm.mjs`（Windows 下若默认 PATH 不含 Rust 工具链，需前置 `PATH="C:\Users\Faneter\.cargo\bin;$PATH"`）重建全部多端产物：
  - Web/Node WASM：`packages/core/src/wasm/ledger_core_rs.wasm`、`packages/core/src/wasm/wasm-binary.ts`
  - Windows FFI DLL：`apps/mobile/native/win64/ledger_core_rs.dll`（未安装 Visual Studio `link.exe` 时自动回退至 `no_std` + `rust-lld` 构建）
  - Android JNI 库：`apps/mobile/android/app/src/main/jniLibs/*/libledger_core_rs.so`
- **核心改动必跑三套回归**：
  1. 目标 Vitest 用例与一致性测试：`node ./node_modules/vitest/vitest.mjs run packages/core/tests/dsl-parser.test.ts packages/core/tests/golden-unification.test.ts`（按改动模块调整）
  2. Dart-Rust FFI 黄金用例：`dart run apps/mobile/test/golden_test.dart`（注意它是独立 Dart 脚本，不走 `flutter test`）
  3. 移动端目标 Flutter 测试：在 `apps/mobile` 目录运行对应 `flutter test test/<target>_test.dart`

## 5. 实机 ADB 验证规范（Device Testing）
- **禁止直接全量读取 UI XML**：禁止 `adb shell cat /sdcard/uidump*.xml` 将整份 15KB+ 的 XML 树拉入上下文；应在命令侧先过滤并仅提取目标节点的 `content-desc`、`text` 与 `bounds` 摘要，验证完毕立即删除设备端临时 `/sdcard/uidump*.xml`。
- **保护用户真实数据**：实机部署必须使用 `adb install -r` 覆盖安装，严禁执行 `adb uninstall` 或 `pm clear` 清空已有账本数据。

## 6. Git 提交规范（Git Commit Discipline）
- **每次有效改动验证通过后必须提交 Git**：完成需求、功能迭代、重构或 Bug 修复并通过对应测试后，主动检查 `git status` / `git diff --stat`，将本次任务涉及的文件按 Conventional Commits 风格提交到 Git。
- **边界约束**：
  - 纯问答、只读调研、或用户明确要求“先看方案/暂不提交”时不执行提交；
  - 严禁盲目 `git add -A` 混入工作区已有的无关变更或临时产物（如 `.rcgu.o`、日志）；
  - 修改 `packages/core-rs/src` 时，必须将源码与重新编译的多端二进制产物合并在同一原子提交中，防止内核版本漂移。

## 7. 长会话上下文管理
- 单个阶段性需求（重构、修 Bug、实机验收）完成并提交 Git 后，提醒用户可按需使用 `/compact` 压缩历史或新开会话承接后续独立任务，避免跨阶段历史持续挤占上下文窗口。
