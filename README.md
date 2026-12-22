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

| 单词卡片（含跨天记忆线索） | 句子默认态（仅显示译文） |
| :---: | :---: |
| <img src="docs/images/word-card.png" width="420" alt="单词卡片" /> | <img src="docs/images/sentence-translation.png" width="420" alt="句子默认译文态" /> |

| `Tab` 展开长难句板书式拆解\* | 极简 AI 模型设置 |
| :---: | :---: |
| <img src="docs/images/sentence-breakdown-prototype.png" width="420" alt="长难句拆解原型" /> | <img src="docs/images/settings-ai.png" width="420" alt="AI 模型设置" /> |

<sub>* 界面图基于设计原型；<code>v0.2.1</code> 展开态已进一步精简，不再重复显示背后页面本来就有的英文原文与冗长提示。</sub>

---

## 核心功能

- **跨应用划词 / 划句**：在浏览器、PDF 阅读器、VS Code 等任意应用中选中英文，按下 `⌥ D`（可在设置中自定义任意组合键，冲突时自动提示）即可唤起非激活浮窗，不打断原窗口焦点与全屏阅读。
- **毫秒级离线单词卡**：优先读取本地 ECDICT 词典（考纲标签、简洁音标、词形还原、按词性合并释义），缺失时自动回落系统词典。同一单词跨天、跨应用再遇或累计查询达到 **3 次及以上** 时，顶部会给出一条记忆线索，支持一键「不再提醒」。
- **两段式长难句阅读**：
  - **第一眼**：只展示干净中文译文、一键复制和朗读按钮，不遮挡原文。
  - **按 `Tab` 拆解**：展开板书式结构讲解（主干、成分拆解、修饰指向、固定搭配、熟词生义 / 难词），各可选模块按句子实际价值展示，空模块自动隐藏。
- **免 Key 多源翻译**：自动按优先级降级（`Apple 离线` → `微软 Edge` → `Google 翻译` → `自定义大模型`），本地 SQLite 自动缓存加速。
- **双通道英文朗读**：默认使用 macOS 原生 `AVSpeechSynthesizer` 离线朗读（自动优选已下载的 `.premium` / `.enhanced` 高品质音色）；也支持复用已填的 `Google AI Studio` Key 调用 Gemini TTS（带内存缓存，失败自动回落离线），可切换美音 / 英音。
- **学习记录与 Anki 导出**：菜单栏打开「学习记录...」（`⌘L`），支持搜索、筛选（全部 / 学习中 / 已静音）、排序（高频 / 最近）、静音恢复与确认删除，一键导出 CSV（带 UTF-8 BOM，Excel 直开不乱码）和 Anki `.tsv` 卡片。
- **个性化与隐私保护**：可自由调节浮窗透明度（`78%–100%`）、选择开机自启（默认关闭）；内置密码管理器与密码输入框强拦截。

---

## 安装与使用

### 环境要求

- **macOS 14.4+**（Apple Silicon / Intel）
- 从源码构建需安装 **Xcode Command Line Tools**（Swift 6.0+，无需安装完整 Xcode.app）

### 方式一：下载安装包（Release）

1. 在 [Releases](https://github.com/DGU-stallion/glossa/releases) 下载最新压缩包，解压后将 `Glossa.app` 拖入「应用程序（`/Applications`）」。
2. 应用使用本地签名（未经过 Apple 公证），首次打开若提示「无法打开 / 已损坏」，在终端执行：
   ```bash
   xattr -cr /Applications/Glossa.app
   ```
3. 启动后留意**屏幕顶部菜单栏**的放大镜文档图标（Glossa 为纯菜单栏应用，不会占用 Dock 栏）。

### 方式二：从源码本地构建

```bash
git clone https://github.com/DGU-stallion/glossa.git
cd glossa/apps/macos
swift test                   # 运行单元测试（31 条 / 7 套件）
bash scripts/build_app.sh    # 编译 release、签名并启动 dist/Glossa.app
```

### 首次配置（推荐 2 分钟完成）

1. **开启系统权限**：在菜单栏点击「系统权限 · 未开启」，前往 `系统设置 → 隐私与安全性 → 辅助功能` 勾选 `Glossa`（部分较新 macOS 版本可能显示为「系统与 App 保护覆盖」）。
2. **（可选）导入离线词典**：导入本地 ECDICT SQLite（约 43MB，查词速度和排版效果最佳）：
   ```bash
   python3 apps/macos/scripts/import_ecdict.py
   ```
3. **（可选）配置 AI 模型**：打开「设置 → AI 模型」，内置 `Google AI Studio`、`DeepSeek`、`OpenAI` 预设，也支持任意 OpenAI 兼容中转站或本地网关（如 Ollama / Magpie）。只需填入接口地址、Key 与模型名，点击「测试联通」即可用于长难句拆解。

---

## 快捷键一览

| 快捷键 | 作用 |
| :--- | :--- |
| `⌥ D` | 触发划词翻译 / 查词（可在设置中自定义任意组合键，冲突时会自动提示并保留原快捷键） |
| `Tab` | 浮窗为句子时，展开 / 收起长难句拆解 |
| `Esc` | 关闭当前浮窗 |
| `⌘ L` | 在菜单栏或主菜单打开「学习记录」窗口 |
| `⌘ ,` | 打开「设置」窗口 |

---

## 注意事项与已知限制

- **签名与权限**：目前采用 `ad-hoc` 签名（未接入 Apple Developer ID 公证），覆盖安装新版后 macOS 可能会要求重新开关一次辅助功能权限。
- **API Key 存储**：为避免 `ad-hoc` 重编译后每次弹出 Keychain 密码框，API Key 暂存于本机 `UserDefaults`，不会上传至除你所选模型服务商外的任何服务器。
- **免费翻译线路**：内置微软 Edge 与 Google 免 Key 翻译线路属于非官方公开接口，适合个人日常阅读；高频或商业场景建议切换为自配大模型翻译。
- **终端与特殊应用**：默认关闭终端类应用的剪贴板模拟复制兜底（可在菜单栏手动开启）；扫描版 PDF 或纯图片暂不支持 OCR 取词。

---

## 开源协议

本项目基于 [GNU General Public License v3.0（GPL-3.0）](LICENSE) 开源。你可以自由学习、使用、修改和分发本项目，但任何修改后的衍生作品在分发时必须继续以 GPL-3.0 协议开源。
