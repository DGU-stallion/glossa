# Glossa 交付与交接文档

更新日期：2026-12-22  
当前阶段：**v0.2.1 正式发布版**（macOS 原生桌面端，31 条核心单元测试通过，透光批注尺新图标已就绪）。

---

## 1. 产品演进脉络

1. **起点**：本项目最初是名为 `Chunkly` 的 Chrome 插件（MV3）与 TypeScript 切分引擎，现已通过 Git 标签 `chunkly-final` 完整归档，不在主干维护。
2. **原生 macOS 端（Glossa）**：应用正式定名为 **Glossa**（Bundle ID：`app.glossa.macos`，打包产物：`apps/macos/dist/Glossa.app`），打通「任意应用划词/划句 → 毫秒级离线词典/免 Key 翻译 → 按 `Tab` 展开长难句板书式拆解 → 双通道英文朗读 → 本地学习记录回顾与 CSV / Anki 导出」闭环。

---

## 2. 快速启动与测试命令

```bash
cd apps/macos
swift test                              # 运行 GlossaCoreTests（31 条 / 7 套件）
bash scripts/build_app.sh               # 编译 release、退出旧进程、签名并启动 dist/Glossa.app
bash scripts/build_dmg.sh               # 生成带 Applications 快捷方式的 dist/Glossa-v0.2.1-macos.dmg
swift run Glossa --export-screenshots ../../docs/images  # 仅 Debug 模式可用，导出真实应用截图
```

---

## 3. 代码结构地图（`apps/macos`）

### 核心层 `Sources/GlossaCore`
| 文件 | 职责 |
|---|---|
| `Models.swift` | 抓词快照 `CaptureSnapshot`、意群 `RuleChunk`、耗时与错误上下文 |
| `AppPolicy.swift` | 安全与平台策略（密码管理器/密码框强拦截、Electron 低副作用 AX 提示、终端剪贴板默认关闭） |
| `TextNormalizer.swift` | PDF 连字、断行连字符合并、代码标识符/URL/角标保护、双栏错行低置信度检测 |
| `RuleChunker.swift` | 规则 + `NLTagger` 串行队列无损意群切分 |
| `ScreenGeometry.swift` | AX 左上角坐标 → AppKit 左下角坐标转换，多屏边界钳制与底部翻转 |
| `OfflineDictionary.swift` | 优先读本地 **ECDICT SQLite**（`SQLITE_TRANSIENT` 安全绑定）；缺失时回落 `DCSCopyTextDefinition` |
| `LocalMemoryStore.swift` | 3 表 SQLite WAL：`word_memory`、`lookup_events`、`analysis_cache`（LRU 上限 1500）；支持跨天/跨应用及累计 ≥ 3 次记忆线索、检索、筛选、排序、静音/恢复、级联删除与 CSV / Anki `.tsv` 导出 |
| `TranslationAvailabilityProbe.swift` | macOS 原生 `Translation` 框架探测与无 UI 离屏调用 |
| `TranslationService.swift` | 免 Key 翻译自动降级（`Apple 离线` → `微软 Edge 直连` → `Google dict-chrome-ex / gtx` → `BYOK 大模型`），缓存 key 含策略与 LLM 信息，正确传递取消 |
| `LongSentenceAnalyzer.swift` | BYOK OpenAI 兼容长难句老师式拆解（`promptVersion = "mvp-v4"`，可选多维度字段、主干一致性约束、严格熟词生义口径、无损 `segments` 校验、`testConnection`） |

### 应用层 `Sources/GlossaApp`
| 文件 | 职责 |
|---|---|
| `main.swift` / `AppDelegate.swift` | 菜单栏常驻（`LSUIElement`，精简 6 项）、主菜单、`⌘L` 学习记录、全窗口锁定浅色外观 `.aqua`、任务取消与生命周期协调 |
| `AccessibilityReader.swift` / `ClipboardFallback.swift` / `CaptureCoordinator.swift` | AX 直取（含 `CFGetTypeID` 安全校验与死 PID 清理）→ 剪贴板安全兜底 → 清洗 → 切分 |
| `HotkeyManager.swift` | Carbon `RegisterEventHotKey`（默认 `⌥ D`，支持自定义 `CustomHotkey`、先注册新键再注销旧键以在冲突时保留原快捷键，签名 `GLS0`），弹窗显示期间拦截 `Esc` / `Tab` |
| `SpeechService.swift` | 默认 `AVSpeechSynthesizer` 离线朗读（优选 `.premium` / `.enhanced` 自然音色）；可选复用 `Google AI Studio` Key 调用 Gemini TTS（`x-goog-api-key` 请求头 + 24kHz PCM 补 WAV 头 + 内存 LRU 缓存 + 失败自动回落离线） |
| `PaperCardPanel.swift` | 非激活无边框 `NSPanel`（锁定浅色 `.aqua` 外观、支持自定义透明度 `78%–100%`、切换卡片自动停播、`WindowDragSurface` 跟手拖动） |
| `PaperCardView.swift` | 单词卡（音标/词性释义/简洁记忆线索，累计 ≥ 3 次高亮琥珀徽章/朗读）；句子默认态（仅中文译文 + 复制 + 朗读）；`Tab` 展开态（固定可拖动顶部栏 + `ViewThatFits` 按需滚动 + 去掉重复原文 + 隐藏空模块） |
| `SettingsWindow.swift` | 三标签设置（`常规` / `翻译` / `AI 模型`，锁定浅色 `.aqua` + 森林绿 `.tint`）；通俗化「增强兼容 / 终端取词」文案、自定义快捷键录制与冲突提示、开机自启默认关闭、透明度滑块、朗读引擎/口音/TTS 模型、底部取词诊断入口 |
| `LearningHistoryWindow.swift` | 学习记录回顾窗口（锁定浅色 `.aqua` + 后台线程词典补全 + 150ms 搜索防抖 + 静音/恢复 + 二次确认删除 + CSV/Anki 导出） |
| `DiagnosticsStore.swift` / `DiagnosticsWindow.swift` | 跨应用取词诊断统计（锁定浅色 `.aqua`、实时刷新权限/翻译状态）与 Markdown 报告导出 |
| `ScreenshotExporter.swift` | 仅 `#if DEBUG` 编译，离屏渲染并导出 README 所需 2× Retina 真实界面截图 |

### 脚本与本地数据
- `scripts/generate_icon.py` → 从 `assets/glossa-icon-source.jpg` 生成 macOS 标准圆角与柔和投影的 `assets/Glossa.icns`（透光批注尺图标）。
- `scripts/import_ecdict.py` → 导入 `skywind3000/ECDICT` 至 `~/Library/Application Support/Glossa/vocab_dict.sqlite`。
- **目录兼容**：`OfflineDictionary` 与 `LocalMemoryStore` 优先读取 `~/Library/Application Support/Glossa/`，缺失时自动回落读取旧目录 `~/Library/Application Support/Chunkly/`。
- **自动安装说明**：`docs/AGENT_INSTALL.md`（供用户 AI Agent 执行安装、清隔离属性与权限引导）。

---

## 4. 关键技术决策与踩坑清单

1. **工具链无 `SwiftUIMacros`**：本地仅 CommandLineTools（无 Xcode.app），禁止使用 `@State` / `@StateObject`，统一使用 `ObservableObject` 的 `@Published`。
2. **API Key 暂存 `UserDefaults`**：本地打包采用 `ad-hoc` 签名，重编译 CDHash 会变，放 Keychain 会反复弹密码框。
3. **免 Key 翻译接口**：微软走免鉴权直连 `POST edge.microsoft.com/translate/translatetext`，Google 优先走 `dict-chrome-ex`。
4. **`LSUIElement` 必须挂载 `NSApp.mainMenu`**：确保设置页/搜索框支持 `⌘C/V/X/A/Z/W`。
5. **SQLite 字符串绑定必须用 `SQLITE_TRANSIENT`**：避免临时桥接 Swift 字符串释放造成悬挂读。
6. **无边框 `NSPanel` 拖动**：`ScrollView` 会拦截鼠标拖拽，需用固定顶部拖动栏 + `ViewThatFits` 按需滚动。

---

## 5. 后续规划

- **已取消**：正式 Developer ID 签名公证 / Keychain / Vision OCR（改为自用与 GitHub Release 包分发）。
- **暂缓**：Windows 薄壳契约（待 macOS 端长期稳定后再评估）。
- **可选演进**：
  - 如确认不再恢复浮窗原文高亮，可进一步从 `LongSentenceAnalyzer` Prompt 中精简 `segments` 输出以节省 token 与延迟。
  - 按需补充「学习记录」的跨天/跨应用出现轨迹时间线与 `analysis_cache` 长难句回顾视图。
