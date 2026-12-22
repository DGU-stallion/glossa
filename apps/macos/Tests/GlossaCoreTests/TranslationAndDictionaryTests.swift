import Foundation
import Testing
@testable import GlossaCore

@Suite("TranslationService 与 OfflineDictionary 解析")
struct TranslationAndDictionaryTests {
    @Test("正确解析微软翻译与 Google 翻译（gtx 与 dict-chrome-ex）JSON 响应")
    func parsesMicrosoftAndGooglePayloads() {
        let msJSON = """
        [{"detectedLanguage":{"language":"en","score":1.0},"translations":[{"text":"这项提议未能解决瓶颈。","to":"zh-Hans"}]}]
        """.data(using: .utf8)!
        #expect(TranslationService.parseMicrosoftResponse(msJSON) == "这项提议未能解决瓶颈。")

        let googleGtxJSON = """
        [[["这项提议未能解决瓶颈。","The proposal failed to address the bottleneck.",null,null,10],["第二句。","Second.",null,null,10]],null,"en"]
        """.data(using: .utf8)!
        #expect(TranslationService.parseGoogleResponse(googleGtxJSON) == "这项提议未能解决瓶颈。第二句。")

        let googleChromeExtJSON = """
        ["最近，在沉浸于学习数学 150 天后，我有了一个深刻的认识。"]
        """.data(using: .utf8)!
        #expect(TranslationService.parseGoogleResponse(googleChromeExtJSON) == "最近，在沉浸于学习数学 150 天后，我有了一个深刻的认识。")

        let encoded = TranslationService.encodeCachedPayload(engine: "微软翻译", text: "你好")
        let decoded = TranslationService.decodeCachedPayload(encoded)
        #expect(decoded?.engine == "微软翻译")
        #expect(decoded?.text == "你好")
        #expect(TranslationService.decodeCachedPayload("旧格式纯文本译文") == nil)
    }

    @Test("解析 ECDICT 多词性释义时按词性合并并以分号隔开，提取简洁单音标与词形变化")
    func parsesECDICTStructuredFields() {
        let zh = "adj. 复杂的, 难懂的, 复合的\nn. 建筑群, 情结, 综合体, 复合词, 冗余项\n[计] 复数"
        let senses = OfflineDictionary.parseECDICTTranslation(zh)
        #expect(senses.count == 2)
        #expect(senses[0].partOfSpeech == "adj.")
        #expect(senses[0].meaning == "复杂的；难懂的；复合的")
        #expect(senses[1].partOfSpeech == "n.")
        #expect(senses[1].meaning == "建筑群；情结；综合体；复合词")

        #expect(OfflineDictionary.compactPhonetic("BrE ˈkɒmplɛks, AmE ˌkɑmˈplɛks") == "/ˈkɒmplɛks/")

        let inf = OfflineDictionary.parseInflection("p:immersed/d:immersed/0:immerse/1:dp")
        #expect(inf?.lemma == "immerse")
        #expect(inf?.label == "过去分词/过去式")
    }

    @Test("牛津兜底解析能处理无空格的 ›B. 粘连和重复音标块，并去除拼音与角括号噪声")
    func parsesComplexOxfordFallbackCleanly() {
        let raw = "complex A. adjective | BrE ˈkɒmplɛks, AmE ˌkɑmˈplɛks, kəmˈplɛks | ① (intricate) 复杂的 fùzá de ‹structure, life›▸ complex number Mathematics 复数 ② (complicated) 难懂的 nán dǒng de ‹theory, person, situation›B. noun | BrE ˈkɒmplɛks, AmE ˈkɑmˌplɛks | ① (buildings) 建筑群 jiànzhùqún▸ an industrial complex 大型工业中心 ② Psychology 情结 qíngjié"
        let entry = OfflineDictionary.parseSystemDefinition(raw, headword: "complex")

        #expect(entry.phonetic == "/ˈkɒmplɛks/")
        #expect(entry.senses.count == 2)
        #expect(entry.senses[0].partOfSpeech == "adj.")
        #expect(entry.senses[0].meaning == "复杂的；难懂的")
        #expect(entry.senses[1].partOfSpeech == "n.")
        #expect(entry.senses[1].meaning == "建筑群；情结")
    }
}
