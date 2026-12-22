# Glossa

原生 macOS 菜单栏英文阅读辅助工具：任意应用划词 / 划句 → 毫秒级离线词典 / 免 Key 翻译 → 按 `Tab` 展开长难句板书式拆解 → 本地学习记录与导出。

> 原 `Chunkly` Chrome 插件与 TypeScript 切分引擎已完整存档在 Git 标签 [`chunkly-final`](https://github.com/DGU-stallion/glossa/releases/tag/chunkly-final) 中，主干现专注维护原生 macOS 应用。

## 核心能力（v0.2.1）

- **跨应用划词 / 划句**（默认 `⌥ D`，可选 `⌥ Space` / `⌃ ⌥ Space`）：优先 `AXUIElement` 直取，失败时安全回落剪贴板；拦截密码管理器与密码框。
- **单词卡片**：优先读取本地 ECDICT SQLite（考纲标签、音标、词形还原、按词性合并释义），缺失时回落系统词典；跨天 / 跨应用再遇时展示温和记忆线索。
- **极简句子弹窗**：默认首页只显示中文译文、一键复制译文与朗读按钮（翻译失败时兜底展示原文）；按 `Tab` 展开板书式长难句拆解（`mvp-v4`：主干、成分拆解、固定搭配、熟词生义 / 难词，各可选维度按需隐藏）。
- **双通道英文朗读**：默认 `AVSpeechSynthesizer` 离线朗读（自动优选 `.premium` / `.enhanced` 本地音色）；可选复用 `Google AI Studio` Key 调用 Gemini TTS（带内存 LRU 缓存，失败自动回落系统离线），支持 `en-US` / `en-GB`。
- **多源翻译与缓存**：`Apple 离线` → `微软 Edge 直连` → `Google 翻译` → `BYOK 大模型`，SQLite 本地缓存。
- **学习记录与导出**：菜单栏「学习记录...」（`⌘L`）支持检索、筛选（全部 / 学习中 / 已静音）、排序（高频 / 最近）、静音切换、确认删除，以及导出 CSV（UTF-8 BOM）与 Anki `.tsv`。
- **简洁设置**：支持配置多套 OpenAI 兼容供应商（仅接口、Key、模型名与测试联通）、浮窗透明度（`78%–100%`）及可选开机自启（默认关闭）。

## 目录结构

- `apps/macos/Sources/GlossaCore` — 纯逻辑、文本清洗、规则切分、离线词典、SQLite 记忆库、翻译与长难句分析
- `apps/macos/Sources/GlossaApp` — AppKit / SwiftUI 菜单栏应用、全局热键、浮窗、设置页、学习记录与诊断窗口
- `apps/macos/Tests/GlossaCoreTests` — 核心单元测试（30 条 / 7 套件）
- `apps/macos/scripts` — 打包脚本（`build_app.sh`）、图标生成（`generate_icon.py`）、ECDICT 导入（`import_ecdict.py`）
- `docs/` — 交付交接文档、ADR 与历史研究资料

## 本地开发与构建

要求：macOS 14.4+，安装 Xcode Command Line Tools（Swift 6.0+，无需完整 Xcode.app）。

```bash
cd apps/macos
swift test                   # 运行单元测试
bash scripts/build_app.sh    # 编译 release、签名并启动 dist/Glossa.app
```

可选导入本地 ECDICT 离线词典（约 43MB，存入 `~/Library/Application Support/Glossa/vocab_dict.sqlite`）：

```bash
python3 apps/macos/scripts/import_ecdict.py
```

## 说明与限制

- 本地打包使用 `ad-hoc` 签名（未接入 Apple Developer ID 公证），API Key 暂存于 `UserDefaults`，避免每次重编译触发 Keychain 密码框；重编译后系统可能会要求重新勾选「辅助功能」权限。
- 微软 Edge / Google 免 Key 翻译接口属于非官方公开线路，适合个人自用。
- 许可证：MIT（见 [LICENSE](LICENSE)）。
