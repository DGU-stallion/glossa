# Agent 约定

本文件给在本 repo 里工作的 agent 看。核心约定不在压缩时丢失。

## 必读

- `docs/Glossa-MVP交付与交接.md` — **Glossa 当前全貌、架构地图、踩坑清单与路线图**（新 session 首读）。
- `GLOSSARY.md` — 领域词汇。测试名、ticket 标题、注释都用这里的措辞。
- `CODING_STANDARDS.md` — 编码标准，`/code-review` 的 Standards 轴来源。
- `docs/agents/issue-tracker.md` — 本地 issue 存放位置。
- `docs/adr/` — 已做出的架构决定。

## 当前状态

- `apps/macos` — **唯一活跃端：Glossa**（原生 macOS SwiftPM 应用，目标 `GlossaCore` / `GlossaApp` / `GlossaCoreTests`）。
- 原 `Chunkly` Chrome 插件与 TypeScript 引擎已存档于 Git 标签 `chunkly-final`，不在主干维护。

## 硬约束

1. **无损**：所有规则 chunk 与长难句 segment 校验契约由 `RuleChunkerTests.swift` 与 `LongSentenceAnalyzerTests.swift` 守着。
2. **macOS 本地无 Xcode.app（仅 CommandLineTools）**：禁止在 SwiftUI 视图中使用 `@State` / `@StateObject` 宏（缺 `SwiftUIMacros`），统一使用 `ObservableObject` 的 `@Published` 属性。
3. **密钥安全**：绝不把真实 API Key 提交进仓库或放进 URL query string；测试/日志中密钥一律脱敏。
4. **本地测试数据目录兼容**：`OfflineDictionary` 与 `LocalMemoryStore` 优先读取 `~/Library/Application Support/Glossa/`，缺失时兼容回落旧目录 `Chunkly/`，避免升级丢历史。

## 常用命令

```bash
cd apps/macos && swift test                    # Glossa 核心测试
cd apps/macos && bash scripts/build_app.sh     # 编译 release、签名并启动 dist/Glossa.app
```
