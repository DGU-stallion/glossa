import Foundation
import NaturalLanguage

/// 从 `packages/engine/src/rules.ts` 迁移并结合本地 NLTagger（串行安全调用）。
/// 保证无损契约：chunks 只在合法词边界切割并附带原文精确 offset，绝不改写原字符。
public final class RuleChunker: @unchecked Sendable {
    private static let subordinators: Set<String> = [
        "who", "whom", "whose", "which", "that",
        "when", "where", "while", "because", "although", "though",
        "if", "unless", "since", "after", "before", "until", "whether",
        "as", "once", "whereas"
    ]

    private static let conjunctions: Set<String> = ["and", "but", "or", "so", "yet", "nor"]

    private static let prepositions: Set<String> = [
        "in", "on", "at", "by", "for", "with", "from", "to", "into",
        "about", "over", "under", "through", "during", "against", "between",
        "among", "without", "within", "across", "along", "beyond", "toward", "towards"
    ]

    private static let commonVerbs: Set<String> = [
        "switch", "turn", "put", "take", "give", "get", "go", "come", "look", "make",
        "pick", "set", "run", "break", "bring", "call", "carry", "cut", "drop", "figure",
        "fill", "find", "focus", "hand", "hold", "keep", "let", "move", "pass", "pay",
        "point", "pull", "push", "reach", "rely", "send", "show", "shut", "sign", "sort",
        "stand", "start", "stay", "stick", "stop", "throw", "try", "use", "wake", "work",
        "write", "end", "check", "think", "talk", "speak", "read", "fail", "meet"
    ]

    private static let phrasalParticles: Set<String> = [
        "on", "off", "in", "out", "up", "down", "away", "back", "over", "through", "by", "for", "with"
    ]

    private static let minWordsBeforePrep = 3
    private static let maxWordsPerChunk = 7
    private static let targetWordsOnFallback = 4

    /// Apple 文档要求 NLTagger 不能并发共享，统一收口到串行队列。
    private let nlQueue = DispatchQueue(label: "app.glossa.nltagger.serial")

    public init() {}

    public func chunk(
        _ text: String,
        protectedRanges: [Range<String.Index>] = []
    ) -> (chunks: [RuleChunk], lemmas: [String]) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ([], [])
        }

        let tokens = tokenize(text, protectedRanges: protectedRanges)
        guard !tokens.isEmpty else {
            return ([RuleChunk(id: 0, text: text, startOffset: 0, endOffset: text.count)], [])
        }

        let posTags: [NLTag?]
        let lemmas: [String]
        (posTags, lemmas) = analyzeTokensWithNLTagger(text: text, tokens: tokens)

        var cutIndices: [Int] = [0]
        var chunkStart = 0

        for i in 1..<tokens.count {
            let len = i - chunkStart
            let prev = tokens[i - 1]
            let curr = tokens[i]
            let lower = curr.word.lowercased()
            let prevLower = prev.word.lowercased()
            let prevTag = posTags[i - 1]

            if endsSentence(prev.word) {
                cutIndices.append(i)
                chunkStart = i
                continue
            }

            if prev.word.hasSuffix(",") || prev.word.hasSuffix(";") || prev.word.hasSuffix(":") || prev.word.hasSuffix("—") {
                if len >= 2 {
                    cutIndices.append(i)
                    chunkStart = i
                    continue
                }
            }

            // 保护短语动词不被强行切开（优先用 NLTagger 动词词性，辅以高频动词表）。
            let prevIsVerb = (prevTag == .verb) || Self.commonVerbs.contains(prevLower)
            if prevIsVerb && Self.phrasalParticles.contains(lower) {
                continue
            }

            if Self.subordinators.contains(lower) && len >= 2 {
                // 避免把全大写强调副词（如 "I'm not THAT smart"）或否定副词后的程度 "that" 误判为从句引导词。
                if lower == "that" {
                    let isAllCapsEmphasis = curr.word.count >= 4 && curr.word == curr.word.uppercased()
                    let isAfterNegationOrDegree = ["not", "isn't", "wasn't", "aren't", "weren't", "don't", "doesn't", "didn't", "never", "all", "hardly"].contains(prevLower)
                    if isAllCapsEmphasis || isAfterNegationOrDegree {
                        continue
                    }
                }
                cutIndices.append(i)
                chunkStart = i
                continue
            }

            if Self.conjunctions.contains(lower) && len >= 2 {
                cutIndices.append(i)
                chunkStart = i
                continue
            }

            if Self.prepositions.contains(lower) && len >= Self.minWordsBeforePrep {
                cutIndices.append(i)
                chunkStart = i
                continue
            }

            if len >= Self.maxWordsPerChunk {
                let target = chunkStart + Self.targetWordsOnFallback
                if target > chunkStart && target < i {
                    cutIndices.append(target)
                    chunkStart = target
                } else {
                    cutIndices.append(i)
                    chunkStart = i
                }
            }
        }

        // 从原文直接按 token 区间切片，保证逐字符无损还原。
        var chunks: [RuleChunk] = []
        for idx in 0..<cutIndices.count {
            let startTok = cutIndices[idx]
            let endTok = (idx + 1 < cutIndices.count) ? cutIndices[idx + 1] - 1 : tokens.count - 1

            let sliceStart = (idx == 0) ? text.startIndex : tokens[startTok].range.lowerBound
            let sliceEnd: String.Index
            if idx + 1 < cutIndices.count {
                sliceEnd = tokens[endTok].range.upperBound
            } else {
                sliceEnd = text.endIndex
            }

            let sliceText = String(text[sliceStart..<sliceEnd])
            let startOffset = text.distance(from: text.startIndex, to: sliceStart)
            let endOffset = text.distance(from: text.startIndex, to: sliceEnd)
            let containsCode = tokens[startTok...endTok].contains { $0.isProtected }

            chunks.append(RuleChunk(
                id: idx,
                text: sliceText,
                startOffset: startOffset,
                endOffset: endOffset,
                isCodeToken: containsCode
            ))
        }

        let uniqueLemmas = Array(Set(lemmas)).sorted()
        return (chunks, uniqueLemmas)
    }

    private struct Token {
        let word: String
        let range: Range<String.Index>
        let isProtected: Bool
    }

    private func tokenize(_ text: String, protectedRanges: [Range<String.Index>]) -> [Token] {
        var tokens: [Token] = []
        var cursor = text.startIndex
        var protectedIdx = 0

        while cursor < text.endIndex {
            while cursor < text.endIndex, text[cursor].isWhitespace {
                cursor = text.index(after: cursor)
            }
            guard cursor < text.endIndex else { break }

            while protectedIdx < protectedRanges.count && protectedRanges[protectedIdx].upperBound <= cursor {
                protectedIdx += 1
            }

            if protectedIdx < protectedRanges.count && protectedRanges[protectedIdx].contains(cursor) {
                let pRange = protectedRanges[protectedIdx]
                var end = pRange.upperBound
                // 粘连紧随代码后的标点（如 `foo()`,）防止标点独立成块。
                while end < text.endIndex, !text[end].isWhitespace {
                    end = text.index(after: end)
                }
                let r = pRange.lowerBound..<end
                tokens.append(Token(word: String(text[r]), range: r, isProtected: true))
                cursor = end
                continue
            }

            var end = cursor
            while end < text.endIndex, !text[end].isWhitespace {
                if protectedIdx < protectedRanges.count && protectedRanges[protectedIdx].lowerBound == end && end != cursor {
                    break
                }
                end = text.index(after: end)
            }
            let r = cursor..<end
            tokens.append(Token(word: String(text[r]), range: r, isProtected: false))
            cursor = end
        }
        return tokens
    }

    private func analyzeTokensWithNLTagger(text: String, tokens: [Token]) -> ([NLTag?], [String]) {
        nlQueue.sync {
            let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma])
            tagger.string = text

            var posList = [NLTag?](repeating: nil, count: tokens.count)
            var extractedLemmas: [String] = []

            for (i, tok) in tokens.enumerated() where !tok.isProtected {
                let (posTag, _) = tagger.tag(at: tok.range.lowerBound, unit: .word, scheme: .lexicalClass)
                posList[i] = posTag

                let (lemmaTag, _) = tagger.tag(at: tok.range.lowerBound, unit: .word, scheme: .lemma)
                let cleaned = tok.word.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols)).lowercased()
                if cleaned.count >= 2 && cleaned.allSatisfy({ $0.isASCII && $0.isLetter }) {
                    let candidate = lemmaTag?.rawValue.lowercased() ?? cleaned
                    if candidate.allSatisfy({ $0.isASCII && $0.isLetter }) {
                        extractedLemmas.append(candidate)
                    } else {
                        extractedLemmas.append(cleaned)
                    }
                }
            }
            return (posList, extractedLemmas)
        }
    }

    private func endsSentence(_ word: String) -> Bool {
        let lower = word.lowercased()
        let abbrevs: Set<String> = ["e.g.", "i.e.", "etc.", "vs.", "dr.", "mr.", "ms.", "prof.", "et al.", "fig.", "eq."]
        if abbrevs.contains(lower) { return false }
        return word.hasSuffix(".") || word.hasSuffix("!") || word.hasSuffix("?")
            || word.hasSuffix(".”") || word.hasSuffix(".\"") || word.hasSuffix(".)")
    }
}
