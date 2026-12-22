import Foundation

/// 负责把从 PDF、浏览器或 IDE 抓出的脏文本还原为可阅读、可切分的规范英文，同时保护代码标识符。
public enum TextNormalizer {
    /// 用于避免 re-sign -> resign、co-op -> coop 等连字符误拼的显式前缀保护。
    private static let preserveHyphenPrefixes: Set<String> = [
        "re", "co", "pre", "non", "anti", "sub", "inter", "multi", "semi", "self", "well", "ex"
    ]

    public static func normalize(
        _ raw: String,
        appCategory: AppCategory,
        protectCodeTokens: Bool,
        isValidWord: (String) -> Bool = { _ in false }
    ) -> TextNormalizationResult {
        var ops: [String] = []
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        // Unicode NFKC 归一化：修复学术 PDF 中的 ﬁ/ﬂ/ﬀ 连字及全角字符。
        let nfkc = text.precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{00AD}", with: "")
        if nfkc != text {
            ops.append("Unicode NFKC 连字/空白归一化")
            text = nfkc
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != text {
            text = trimmed
        }

        // 修复 PDF 行尾连字符断词与单换行。
        let (repaired, pdfOps, pdfWarning) = repairPDFLineBreaks(
            text,
            isPDFContext: appCategory == .pdfReader,
            isValidWord: isValidWord
        )
        if repaired != text {
            text = repaired
            ops.append(contentsOf: pdfOps)
        }

        // 压缩连续多余空格（保留双换行分段）。
        let collapsed = collapseInlineSpaces(text)
        if collapsed != text {
            text = collapsed
            ops.append("压缩多余空格")
        }

        let (protectedRanges, protectedTokens) = protectCodeTokens
            ? detectProtectedTokens(in: text)
            : ([], [])

        let (confidence, warning) = assessConfidence(
            raw: raw,
            normalized: text,
            existingWarning: pdfWarning
        )

        return TextNormalizationResult(
            originalText: raw,
            normalizedText: text,
            operations: ops,
            protectedRanges: protectedRanges,
            protectedTokens: protectedTokens,
            confidence: confidence,
            warningMessage: warning
        )
    }

    private static func repairPDFLineBreaks(
        _ input: String,
        isPDFContext: Bool,
        isValidWord: (String) -> Bool
    ) -> (String, [String], String?) {
        var ops: [String] = []
        var result = input

        // 处理 `word-\nnext` 断行连字符。
        if result.contains("-\n") || result.range(of: #"-\s*\n"#, options: .regularExpression) != nil {
            let ns = result as NSString
            let regex = try? NSRegularExpression(pattern: #"([A-Za-z]{2,})-\s*\n\s*([A-Za-z]{2,})"#)
            if let regex {
                let matches = regex.matches(in: result, range: NSRange(location: 0, length: ns.length))
                if !matches.isEmpty {
                    let mutable = NSMutableString(string: result)
                    var mergedCount = 0
                    var keptHyphenCount = 0
                    for match in matches.reversed() {
                        let left = ns.substring(with: match.range(at: 1))
                        let right = ns.substring(with: match.range(at: 2))
                        let combined = left + right
                        let lowerLeft = left.lowercased()
                        let shouldMerge = !preserveHyphenPrefixes.contains(lowerLeft) && isValidWord(combined)
                        if shouldMerge {
                            mutable.replaceCharacters(in: match.range, with: combined)
                            mergedCount += 1
                        } else {
                            mutable.replaceCharacters(in: match.range, with: "\(left)-\(right)")
                            keptHyphenCount += 1
                        }
                    }
                    result = mutable as String
                    if mergedCount > 0 { ops.append("合并 PDF 断行连字符 (\(mergedCount)处)") }
                    if keptHyphenCount > 0 { ops.append("保留复合词连字符 (\(keptHyphenCount)处)") }
                }
            }
        }

        // 双换行保留分段，其余单换行转为空格（避免每行结尾硬换行打碎句子）。
        let lines = result.components(separatedBy: "\n")
        var warning: String? = nil
        if isPDFContext && lines.count >= 6 {
            let shortBrokenLines = lines.filter {
                let t = $0.trimmingCharacters(in: .whitespaces)
                return !t.isEmpty && t.count < 28 && !t.hasSuffix(".") && !t.hasSuffix("?") && !t.hasSuffix("!")
            }
            if Double(shortBrokenLines.count) / Double(lines.count) > 0.65 {
                warning = "检测到多处短行断句，若来自双栏 PDF 请检查文本顺序是否错行"
            }
        }

        if result.contains("\n") {
            let paragraphSentinel = "\u{0000}PARA\u{0000}"
            let withSentinel = result.replacingOccurrences(
                of: #"\n\s*\n+"#,
                with: paragraphSentinel,
                options: .regularExpression
            )
            let singleFixed = withSentinel
                .replacingOccurrences(of: #"\s*\n\s*"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: paragraphSentinel, with: "\n\n")
            if singleFixed != result {
                result = singleFixed
                ops.append("修复段内硬换行")
            }
        }

        return (result, ops, warning)
    }

    private static func collapseInlineSpaces(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                line.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
            }
            .joined(separator: "\n")
    }

    /// 识别驼峰、下划线、URL、版本号、引用角标及行内反引号代码，避免后续拆词与生词误标。
    public static func detectProtectedTokens(in text: String) -> ([Range<String.Index>], [String]) {
        let patterns = [
            #"`[^`\n]+`"#,
            #"https?://\S+"#,
            #"\b[a-z]+(?:[A-Z][a-z0-9]+)+\b"#,
            #"\b[A-Z][a-z0-9]+(?:[A-Z][a-z0-9]+)+\b"#,
            #"\b[A-Za-z0-9]+(?:_[A-Za-z0-9]+)+\b"#,
            #"\bv?\d+\.\d+(?:\.\d+)*\b"#,
            #"\[\d+(?:[\s,\-–]+\d+)*\]"#
        ]
        var ranges: [Range<String.Index>] = []
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in regex.matches(in: text, range: nsRange) {
                if let r = Range(match.range, in: text) {
                    ranges.append(r)
                }
            }
        }
        ranges.sort { $0.lowerBound < $1.lowerBound }

        var merged: [Range<String.Index>] = []
        for r in ranges {
            if let last = merged.last, r.lowerBound < last.upperBound {
                if r.upperBound > last.upperBound {
                    merged[merged.count - 1] = last.lowerBound..<r.upperBound
                }
            } else {
                merged.append(r)
            }
        }
        let tokens = merged.map { String(text[$0]) }
        return (merged, tokens)
    }

    private static func assessConfidence(
        raw: String,
        normalized: String,
        existingWarning: String?
    ) -> (NormalizationConfidence, String?) {
        if let existingWarning {
            return (.low, existingWarning)
        }
        let scalarCount = normalized.unicodeScalars.count
        guard scalarCount > 0 else {
            return (.low, "清洗后文本为空")
        }
        let replacementChars = raw.filter { $0 == "\u{FFFD}" }.count
        if replacementChars > 0 {
            return (.low, "包含乱码字符 (U+FFFD)，可能是字体编码异常的 PDF")
        }
        return (.high, nil)
    }
}
