import Foundation
import Testing
@testable import GlossaCore

@Suite("LongSentenceAnalyzer 结构校验与模型参数")
struct LongSentenceAnalyzerTests {
    @Test("提示词版本已升级至 mvp-v4")
    func usesPromptVersionV4() {
        #expect(LongSentenceAnalyzer.promptVersion == "mvp-v4")
    }

    @Test("按模型家族自动选择兼容的 reasoning_effort 参数")
    func mapsReasoningEffortByModel() {
        #expect(LongSentenceAnalyzer.reasoningEffort(for: "deepseek-chat") == nil)
        #expect(LongSentenceAnalyzer.reasoningEffort(for: "gemini-2.5-flash") == nil)
        #expect(LongSentenceAnalyzer.reasoningEffort(for: "glm-4-flash") == "low")
    }

    @Test("完整解析 mvp-v4 多维拆解结果并保留超过 3 项的成分、搭配与词汇")
    func parsesFullMultiDimensionalBreakdownWithoutTruncation() {
        let source = "Although the policy, introduced in haste, failed to address the bottleneck, it still reshaped the market over time."
        let validJSON = """
        ```json
        {
          "core_en": "it still reshaped the market over time.",
          "core_zh": "这项政策长期来看依然重塑了市场格局。",
          "segments": [
            {"text": "Although the policy,", "role": "modifier"},
            {"text": "introduced in haste,", "role": "modifier"},
            {"text": "failed to address the bottleneck,", "role": "modifier"},
            {"text": "it still reshaped the market over time.", "role": "core"}
          ],
          "components": [
            {"index": 1, "role": "modifier", "label": "让步状语", "text": "Although the policy", "attaches_to": "修饰主句", "explain": "引导让步背景。"},
            {"index": 2, "role": "modifier", "label": "过去分词定语", "text": "introduced in haste,", "attaches_to": "修饰 the policy", "explain": "后置说明政策仓促出台。"},
            {"index": 3, "role": "modifier", "label": "谓语动作", "text": "failed to address the bottleneck,", "attaches_to": "修饰 the policy", "explain": "交代政策未解决核心问题。"},
            {"index": 4, "role": "core", "label": "主干", "text": "it still reshaped the market over time.", "attaches_to": null, "explain": "给出最终结果。"}
          ],
          "collocations": [
            {"term": "in haste", "meaning": "仓促地", "note": "常见书面语搭配"},
            {"term": "fail to do", "meaning": "未能做到", "note": null},
            {"term": "over time", "meaning": "随着时间推移", "note": null},
            {"term": "reshape the market", "meaning": "重塑市场", "note": "高频商业表达"}
          ],
          "vocabulary": [
            {"term": "address", "category": "polysemy", "common_meaning": "地址；演讲", "context_meaning": "解决、处理"},
            {"term": "policy", "category": "hard", "common_meaning": null, "context_meaning": "政策"},
            {"term": "bottleneck", "category": "hard", "common_meaning": "瓶颈（字面）", "context_meaning": "制约发展的关键障碍"},
            {"term": "haste", "category": "hard", "common_meaning": null, "context_meaning": "仓促、急忙"}
          ]
        }
        ```
        """

        let ok = LongSentenceAnalyzer.parseResponseJSON(validJSON, sourceText: source, fromCache: false)
        #expect(ok != nil)
        #expect(ok?.didVerifyLosslessSegments == true)
        #expect(ok?.coreEn == "it still reshaped the market over time.")
        #expect(ok?.coreZh == "这项政策长期来看依然重塑了市场格局。")
        #expect(ok?.segments.count == 4)
        #expect(ok?.components.count == 4)
        #expect(ok?.components[3].isCore == true)
        #expect(ok?.components[3].attachesTo == nil)
        #expect(ok?.components[1].attachesTo == "修饰 the policy")
        #expect(ok?.collocations.count == 4)
        #expect(ok?.collocations[1].note == nil)
        #expect(ok?.vocabulary.count == 4)
        #expect(ok?.vocabulary[0].isPolysemy == true)
        #expect(ok?.vocabulary[0].commonMeaning == "地址；演讲")
        #expect(ok?.vocabulary[1].isPolysemy == false)
    }

    @Test("动名词主语简单句保持主干与核心成分一致且无损覆盖原文")
    func preservesCoreConsistencyForGerundSubjectSentence() {
        let source = "Leveraging AI to implement WTO agreements presents both opportunities and challenges."
        let json = """
        {
          "core_en": "Leveraging AI presents opportunities and challenges.",
          "core_zh": "利用人工智能会带来机遇与挑战。",
          "segments": [
            {"text": "Leveraging AI", "role": "core"},
            {"text": "to implement WTO agreements", "role": "modifier"},
            {"text": "presents both opportunities and challenges.", "role": "core"}
          ],
          "components": [
            {"index": 1, "role": "core", "label": "动名词主语", "text": "Leveraging AI to implement WTO agreements", "attaches_to": null, "explain": "整个动名词短语作单数主语。"},
            {"index": 2, "role": "core", "label": "谓语+宾语", "text": "presents both opportunities and challenges", "attaches_to": null, "explain": "核心谓宾，both...and... 连接并列宾语。"}
          ],
          "collocations": [{"term": "both ... and ...", "meaning": "既……又……", "note": null}],
          "vocabulary": [{"term": "leverage", "category": "polysemy", "common_meaning": "杠杆、影响力", "context_meaning": "利用、借助"}]
        }
        """

        let parsed = LongSentenceAnalyzer.parseResponseJSON(json, sourceText: source, fromCache: false)
        #expect(parsed?.didVerifyLosslessSegments == true)
        #expect(parsed?.components.allSatisfy(\.isCore) == true)
        #expect(parsed?.vocabulary.count == 1)
        #expect(parsed?.vocabulary.first?.term == "leverage")
    }

    @Test("可选字段缺失、为 null 或包含空白项时安全过滤且不误丢有效内容")
    func handlesOptionalNullFieldsAndFiltersBlankEntries() {
        let source = "The proposal, drafted in haste, failed to address the bottleneck."
        let partialJSON = """
        {
          "core_en": null,
          "core_zh": "提议未能解决瓶颈",
          "segments": [
            {"text": "The proposal", "role": "core"},
            {"text": "failed to fix the bottleneck.", "role": "core"}
          ],
          "components": [
            {"index": 1, "role": "core", "label": " ", "text": "The proposal", "explain": "空白标签应被过滤"},
            {"index": 2, "role": "modifier", "label": "插入语", "text": " ", "explain": "空白文本应被过滤"}
          ],
          "collocations": [
            {"term": "  ", "meaning": "无效"},
            {"term": "in haste", "meaning": "仓促地", "note": "  "}
          ],
          "vocabulary": [
            {"term": "address", "category": "polysemy", "common_meaning": "地址", "context_meaning": " "}
          ]
        }
        """

        let degraded = LongSentenceAnalyzer.parseResponseJSON(partialJSON, sourceText: source, fromCache: true)
        #expect(degraded != nil)
        #expect(degraded?.fromCache == true)
        #expect(degraded?.coreEn == "")
        #expect(degraded?.coreZh == "提议未能解决瓶颈")
        #expect(degraded?.didVerifyLosslessSegments == false)
        #expect(degraded?.segments.isEmpty == true)
        #expect(degraded?.components.isEmpty == true)
        #expect(degraded?.collocations.count == 1)
        #expect(degraded?.collocations.first?.term == "in haste")
        #expect(degraded?.collocations.first?.note == nil)
        #expect(degraded?.vocabulary.isEmpty == true)

        let emptyJSON = """
        {"core_en": "", "core_zh": "  ", "segments": [], "components": [], "collocations": [], "vocabulary": []}
        """
        #expect(LongSentenceAnalyzer.parseResponseJSON(emptyJSON, sourceText: source, fromCache: false) == nil)
    }

    @Test("行内成分框对齐原文字符区间并跳过片段间空白，失配时安全回退为空")
    func alignsSegmentsToExactNSRanges() {
        let source = "Recently, after 150 days, I had a stark realization."
        let segments = [
            LongSentenceSegment(text: "Recently, after 150 days,", role: "modifier"),
            LongSentenceSegment(text: "I had a stark realization.", role: "core")
        ]
        let aligned = LongSentenceAnalyzer.alignSegmentsToRanges(segments: segments, sourceText: source)
        #expect(aligned.count == 2)
        let ns = source as NSString
        #expect(ns.substring(with: aligned[0].range) == "Recently, after 150 days,")
        #expect(ns.substring(with: aligned[1].range) == "I had a stark realization.")

        let mismatch = [LongSentenceSegment(text: "Recently, after 99 days,", role: "modifier")]
        #expect(LongSentenceAnalyzer.alignSegmentsToRanges(segments: mismatch, sourceText: source).isEmpty)
    }
}
