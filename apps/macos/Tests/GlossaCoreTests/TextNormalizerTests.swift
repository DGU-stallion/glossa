import Testing
@testable import GlossaCore

@Suite("TextNormalizer 文本清洗契约")
struct TextNormalizerTests {
    @Test("修复学术 PDF 中的连字 ﬁ ﬂ ﬀ 并将不间断空格转为普通空格")
    func normalizesLigaturesAndNonBreakingSpaces() {
        let raw = "An ef\u{FB01}cient\u{00A0}\u{FB02}ow reduces o\u{FB00}line friction."
        let result = TextNormalizer.normalize(
            raw,
            appCategory: .pdfReader,
            protectCodeTokens: false
        )
        #expect(result.normalizedText == "An efficient flow reduces offline friction.")
        #expect(result.operations.contains { $0.contains("NFKC") })
    }

    @Test("合并合法的 PDF 断行连字符，同时保留带复合前缀的连字符")
    func repairsPDFHyphenationSafely() {
        let validWords: Set<String> = ["implementation", "resign", "wellknown"]
        let raw = "The imple-\nmentation requires you to re-\nsign this well-\nknown form."
        let result = TextNormalizer.normalize(
            raw,
            appCategory: .pdfReader,
            protectCodeTokens: false,
            isValidWord: { validWords.contains($0.lowercased()) }
        )
        #expect(result.normalizedText == "The implementation requires you to re-sign this well-known form.")
    }

    @Test("单换行转为段内空格，双换行分段予以保留")
    func collapsesSingleNewlinesPreservingParagraphs() {
        let raw = "First line of paragraph\ncontinues here.\n\nSecond paragraph starts\nhere."
        let result = TextNormalizer.normalize(
            raw,
            appCategory: .pdfReader,
            protectCodeTokens: false
        )
        #expect(result.normalizedText == "First line of paragraph continues here.\n\nSecond paragraph starts here.")
    }

    @Test("开启代码保护时能识别驼峰、下划线、URL、版本号与论文引用角标")
    func detectsProtectedCodeAndReferenceTokens() {
        let raw = "Call `fetchSession()` via https://example.com/v1 in max_retry_count v2.1.0 [12, 14] and getUserById."
        let result = TextNormalizer.normalize(
            raw,
            appCategory: .ide,
            protectCodeTokens: true
        )
        #expect(result.protectedTokens.contains("`fetchSession()`"))
        #expect(result.protectedTokens.contains("https://example.com/v1"))
        #expect(result.protectedTokens.contains("max_retry_count"))
        #expect(result.protectedTokens.contains("v2.1.0"))
        #expect(result.protectedTokens.contains("[12, 14]"))
        #expect(result.protectedTokens.contains("getUserById"))
    }

    @Test("PDF 中出现大量短行断句时标记低置信度以提示双栏错行风险")
    func flagsLowConfidenceOnBrokenColumns() {
        let raw = "Col A\nCol B\nshort\ntext\nmore\nwords\nhere"
        let result = TextNormalizer.normalize(
            raw,
            appCategory: .pdfReader,
            protectCodeTokens: false
        )
        #expect(result.confidence == .low)
        #expect(result.warningMessage != nil)
    }
}
