# 领域词汇表（GLOSSARY）

本项目的领域概念。新代码、测试名、ticket 标题都应使用这里的措辞。

## 核心概念

**意群（chunk）**
一组共同构成一个语义单元的英文词，按口语停顿 / 呼吸点划分，不严格等同语法短语。

**无损（lossless）**
切分片段按顺序拼接后与原文一致的校验契约。`RuleChunkerTests.swift` 与 `LongSentenceAnalyzerTests.swift` 守着这条。

**空隙（gap）**
原文中不属于任何 chunk 的空白区间，拼回原文时必须保留。

## 架构

**Glossa**（`apps/macos`）
原生 macOS 菜单栏划词阅读辅助应用，分为纯逻辑与数据层 `GlossaCore`、UI 与系统集成层 `GlossaApp`、核心单测 `GlossaCoreTests`。

**Chunkly（历史归档）**
本项目早期 Chrome 插件与 TypeScript 引擎名称，现已通过 Git 标签 `chunkly-final` 归档，不在主干维护。

**provider**
一个独立的 OpenAI 兼容 LLM 供应商档案：`{ id, name, baseURL, apiKey, model, isBuiltIn }`。

**preset（预设）**
Glossa 内置的供应商快捷档案：`Google AI Studio` | `DeepSeek` | `OpenAI`，另支持用户添加自定义中转站或本地网关（如 Ollama / Magpie）。

**reasoningEffort**
透传给 provider 的 `reasoning_effort`。Glossa 仅对 `glm` 系列发送 `"low"`，其余默认留空。

## 交互与数据

**Paper Card（纸感卡片）**
Glossa 的浮窗与管理窗口统一视觉语言（暖纸底 `#FAF9F5`、森林绿主色 `#2D5A4A`、Georgia 衬线词头、无冗余边框）。

**MemoryCue（记忆线索）**
同一单词跨天或跨应用再次查询时，在单词卡片顶部展示的温和回忆条（支持一键静音，同应用 30 分钟内防抖不计数）。

**熟词生义（polysemy）**
常见英文词在当前语境下出现容易误解的词义偏移（不含不同词性的高频本义，例如 `present` 名词“礼物”与动词“呈现/带来”不算熟词生义）。
