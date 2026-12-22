import Foundation
import Testing
@testable import GlossaCore

@Suite("RuleChunker 无损意群切分")
struct RuleChunkerTests {
    private let chunker = RuleChunker()

    /// 验证切分后的所有 chunk 与其间空白拼接后逐字符等于输入原文。
    private func reconstruct(_ chunks: [RuleChunk], from source: String) -> String {
        guard !chunks.isEmpty else { return "" }
        var rebuilt = ""
        var cursor = 0
        for c in chunks {
            if c.startOffset > cursor {
                let sIdx = source.index(source.startIndex, offsetBy: cursor)
                let eIdx = source.index(source.startIndex, offsetBy: c.startOffset)
                rebuilt.append(contentsOf: source[sIdx..<eIdx])
            }
            rebuilt.append(c.text)
            cursor = c.endOffset
        }
        if cursor < source.count {
            let sIdx = source.index(source.startIndex, offsetBy: cursor)
            rebuilt.append(contentsOf: source[sIdx..<source.endIndex])
        }
        return rebuilt
    }

    @Test("长难句切分后逐字符拼回完全无损，且能在从句与标点处切开")
    func losslessSplitAtClauseBoundaries() {
        let sentence = "The proposal, originally drafted in haste, failed to address the underlying bottleneck that had stalled deployment."
        let (chunks, lemmas) = chunker.chunk(sentence)

        #expect(chunks.count >= 4)
        #expect(reconstruct(chunks, from: sentence) == sentence)
        #expect(chunks.contains { $0.text.hasPrefix("that had") })
        #expect(lemmas.contains("proposal"))
    }

    @Test("受保护的代码标识符不会被介词或长度规则从内部撕裂")
    func keepsProtectedCodeTokensIntact() {
        let text = "Use `DispatchQueue.main.async` or getUserById in the background worker without blocking UI."
        let norm = TextNormalizer.normalize(text, appCategory: .ide, protectCodeTokens: true)
        let (chunks, _) = chunker.chunk(norm.normalizedText, protectedRanges: norm.protectedRanges)

        #expect(reconstruct(chunks, from: norm.normalizedText) == norm.normalizedText)
        #expect(chunks.contains { $0.text.contains("`DispatchQueue.main.async`") && $0.isCodeToken })
        #expect(chunks.contains { $0.text.contains("getUserById") && $0.isCodeToken })
    }

    @Test("短语动词不被拆开成离散动词与小品词")
    func preservesCommonPhrasalVerbs() {
        let text = "We had to put up with the noisy network for weeks."
        let (chunks, _) = chunker.chunk(text)
        #expect(reconstruct(chunks, from: text) == text)
        #expect(!chunks.contains { $0.text.trimmingCharacters(in: .whitespaces) == "up" })
    }

    @Test("全大写强调副词 THAT 和否定后的 that 不被误判为从句引导词切开")
    func avoidsSplittingEmphaticThat() {
        let s1 = "I’m not THAT smart."
        let (c1, _) = chunker.chunk(s1)
        #expect(reconstruct(c1, from: s1) == s1)
        #expect(c1.count == 1)

        let s2 = "It is not that simple."
        let (c2, _) = chunker.chunk(s2)
        #expect(reconstruct(c2, from: s2) == s2)
        #expect(!c2.contains { $0.text.lowercased().hasPrefix("that ") })
    }
}
