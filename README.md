<p align="center">
  <img src="docs/images/glossa-icon.png" width="112" alt="Glossa Icon" />
</p>

<h1 align="center">Glossa</h1>

<p align="center">
  克制、安静的原生 macOS 菜单栏英文阅读助手。<br />
  任意应用划词查词、先看译文、按 <code>Tab</code> 透视长难句，沉淀属于自己的学习词表。
</p>

<p align="center">
  <img src="https://img.shields.io/badge/platform-macOS%2014.4%2B-2D5A4A?style=flat-square" alt="macOS 14.4+" />
  <img src="https://img.shields.io/badge/Swift-6.0-5C605A?style=flat-square" alt="Swift 6.0" />
  <img src="https://img.shields.io/badge/version-0.2.1-4F5D3E?style=flat-square" alt="v0.2.1" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-2F342E?style=flat-square" alt="GPL-3.0" /></a>
</p>

<p align="center">
  <img src="docs/images/glossa-demo.gif" width="840" alt="Glossa 演示动画" />
</p>

<p align="center">
  <sub>观看高清演示视频：<a href="docs/images/glossa-intro.mp4">glossa-intro.mp4（1080p，38 秒）</a></sub>
</p>

---

## 为什么做 Glossa

1. **任意桌面页面都能查词翻译**：不只局限在浏览器插件里，PDF 阅读器、VS Code、微信、备忘录等任意应用选中英文即可触发。
2. **单词积累与主动提醒**：记录你查过的每个词，跨天、跨应用再遇或累计查询达到 **3 次及以上** 时，浮窗顶部会主动提示，避免查完就忘。
3. **长难句按需拆解**：先看干净译文不打扰阅读，需要深挖时按 `Tab` 拆解主干、句子成分、固定搭配与熟词生义。
4. **数据全部留在本地**：离线词典、查词历史与分析缓存均保存在本地 SQLite，无需注册云端账号。

---

## 界面预览

| 单词卡片（含 3+ 次查词提醒） | 句子默认态（仅显示译文） |
| :---: | :---: |
| <img src="docs/images/word-card.png" width="420" alt="单词卡片" /> | <img src="docs/images/sentence-translation.png" width="420" alt="句子默认译文态" /> |

| `Tab` 展开长难句板书式拆解 | 学习记录（搜索 / 筛选 / 导出） |
| :---: | :---: |
| <img src="docs/images/sentence-breakdown.png" width="420" alt="长难句板书式拆解" /> | <img src="docs/images/learning-history.png" width="420" alt="学习记录窗口" /> |

| 常规设置（快捷键 / 透明度 / 朗读） | 极简 AI 模型设置 |
| :---: | :---: |
| <img src="docs/images/settings-general.png" width="420" alt="常规设置" /> | <img src="docs/images/settings-ai.png" width="420" alt="AI 模型设置" /> |

---

## 核心功能

- **跨应用划词 / 划句**：在浏览器、PDF 阅读器、VS Code 等任意应用中选中英文，按下 `⌥ D`（可在设置中自定义任意组合键，冲突时自动提示）即可唤起非激活浮窗，不打断原窗口焦点与全屏阅读。
- **毫秒级离线单词卡**：优先读取本地 ECDICT 词典（考纲标签、简洁音标、词形还原、按词性合并释义），缺失时自动回落系统词典。同一单词跨天、跨应用再遇或累计查询达到 **3 次及以上** 时，顶部会给出琥珀色记忆线索与「第 N 次」徽章，支持一键「不再提醒」。
- **两段式长难句阅读**：
  - **第一眼**：只展示干净中文译文、一键复制和朗读按钮，不遮挡原文。
  - **按 `Tab` 拆解**：展开板书式结构讲解（主干、成分拆解、修饰指向、固定搭配、熟词生义 / 难词），去掉背后已有的重复英文原文，空模块自动隐藏。
- **免 Key 多源翻译**：自动按优先级降级（`Apple 离线` → `微软 Edge` → `Google 翻译` → `自定义大模型`），本地 SQLite 自动缓存加速。
- **双通道英文朗读**：默认使用 macOS 原生 `AVSpeechSynthesizer` 离线朗读（自动优选已下载的 `.premium` / `.enhanced` 高品质音色）；也支持复用已填的 `Google AI Studio` Key 调用 Gemini TTS（带内存缓存，失败自动回落离线），可切换美音 / 英音。
- **学习记录与 Anki 导出**：菜单栏打开「学习记录...」（`⌘L`），支持搜索、筛选（全部 / 学习中 / 已静音）、排序（高频 / 最近）、静音恢复与确认删除，一键导出 CSV（带 UTF-8 BOM，Excel 直开不乱码）和 Anki `.tsv` 卡片。
- **个性化与隐私保护**：可自由调节浮窗透明度（`78%–100%`）、选择开机自启（默认关闭）；内置密码管理器与密码输入框强拦截。

---

## 安装与使用

### 环境要求

- **macOS 14.4+**（Apple Silicon / Intel）
- 从源码构建需安装 **Xcode Command Line Tools**（Swift 6.0+，无需安装完整 Xcode.app）

### 方式一：下载 DMG 安装包（推荐）

1. 前往 [Releases](https://github.com/DGU-stallion/glossa/releases/latest) 下载 **`Glossa-v0.2.1-macos.dmg`**（也提供 `.zip` 备选包）。
2. 双击打开 `.dmg`，将 `Glossa.app` 拖入右侧 `Applications`（应用程序）快捷方式。
3. 应用使用本地 `ad-hoc` 签名（未经过 Apple 公证），首次打开若提示「无法打开 / 已损坏」，在终端执行：
   ```bash
   xattr -cr /Applications/Glossa.app
   ```
4. 启动后留意**屏幕顶部菜单栏**的放大镜文档图标（Glossa 为纯菜单栏应用，不会占用 Dock 栏）。

<details>
<summary><b>方式二：交给你的 AI Agent 一键安装配置（复制即用）</b></summary>

如果你正在使用 Claude Code、Codex、Cursor 或 Antigravity，直接发送以下 prompt 即可自动下载安装、清除隔离属性并打开权限设置页（不会索取你的任何 API Key）：

```text
请先完整阅读 https://raw.githubusercontent.com/DGU-stallion/glossa/main/docs/AGENT_INSTALL.md ，按其中步骤检查我的 macOS 环境并安装最新 Release 的 Glossa.dmg 到 /Applications，清除隔离属性并验证签名；若需要导入约 43MB 的 ECDICT 离线词典请先向我确认。不要索取或处理任何 API Key，最后启动 Glossa 并打开辅助功能设置页指引我完成授权。
```

完整说明见 [docs/AGENT_INSTALL.md](docs/AGENT_INSTALL.md)。

</details>

### 方式三：从源码本地构建

```bash
git clone https://github.com/DGU-stallion/glossa.git
cd glossa/apps/macos
swift test                   # 运行单元测试（31 条 / 7 套件）
bash scripts/build_app.sh    # 编译 release、签名并启动 dist/Glossa.app
bash scripts/build_dmg.sh    # 生成 dist/Glossa-v0.2.1-macos.dmg
```

---

## 首次配置与系统权限

### 1. 开启辅助功能权限（必选）

- **快速直达**：点击屏幕顶部菜单栏 Glossa 图标 → **「系统权限 · 未开启」**，会自动跳转到对应系统设置页。
- **macOS 14（Sonoma）/ macOS 15（Sequoia）及后续版本**：
  1. 打开左上角  → **系统设置** → **隐私与安全性** → **辅助功能**。
  2. 打开 `Glossa` 右侧开关（若提示需要输入密码或 Touch ID，按提示验证即可）。
  3. 若列表中没有 `Glossa`，点击左下角 **`+`**，选择 `/Applications/Glossa.app` 后开启。
- **较新 macOS 版本路径提示**：若某版本中名称或分组略有差异，直接在「系统设置」左上角搜索框输入 **`辅助功能`** 即可定位。
- **覆盖升级后权限失效排查**：由于采用本地 `ad-hoc` 签名，覆盖安装新版后有时会出现「开关看似打开但仍提示未开启 / 划词无反应」。在「辅助功能」列表中选中 `Glossa` → 点左下角 **`-` 移除** → 点 **`+` 重新添加 `/Applications/Glossa.app`** 并开启即可。

<sub>注：Glossa 最低要求 <strong>macOS 14.4+</strong>，不适用于 macOS 12 及更早使用「系统偏好设置」的版本。</sub>

### 2. （可选）导入离线词典

导入本地 ECDICT SQLite（约 43MB，查词速度与考纲标签排版最佳）：

```bash
python3 apps/macos/scripts/import_ecdict.py
```

### 3. （可选）配置 AI 模型

打开「设置 → AI 模型」，内置 `Google AI Studio`、`DeepSeek`、`OpenAI` 预设，也支持任意 OpenAI 兼容中转站或本地网关（如 Ollama / Magpie）。只需填入接口地址、Key 与模型名，点击「测试联通」即可用于长难句拆解。

---

## 快捷键一览

| 快捷键 | 作用 |
| :--- | :--- |
| `⌥ D` | 触发划词翻译 / 查词（可在「设置 → 常规」中自定义任意组合键，冲突时自动提示并保留原快捷键） |
| `Tab` | 浮窗为句子时，展开 / 收起长难句拆解 |
| `Esc` | 关闭当前浮窗 |
| `⌘ L` | 打开「学习记录」窗口 |
| `⌘ ,` | 打开「设置」窗口（底部可打开「取词诊断」） |

---

## 注意事项与已知限制

- **签名与权限**：目前采用 `ad-hoc` 签名（未接入 Apple Developer ID 公证），覆盖安装新版后 macOS 可能会要求重新移除并添加一次辅助功能权限。
- **API Key 存储**：为避免 `ad-hoc` 重编译后每次弹出 Keychain 密码框，API Key 暂存于本机 `UserDefaults`，不会上传至除你所选模型服务商外的任何服务器。
- **免费翻译线路**：内置微软 Edge 与 Google 免 Key 翻译线路属于非官方公开接口，适合个人日常阅读；高频或商业场景建议切换为自配大模型翻译。
- **终端与特殊应用**：增强取词兼容（模拟复制）和终端内取词均在「设置 → 常规」中配置，终端内取词默认关闭；扫描版 PDF 或纯图片暂不支持 OCR 取词。

---

## 开源协议

本项目基于 [GNU General Public License v3.0（GPL-3.0）](LICENSE) 开源。你可以自由学习、使用、修改和分发本项目，但任何修改后的衍生作品在分发时必须继续以 GPL-3.0 协议开源。
