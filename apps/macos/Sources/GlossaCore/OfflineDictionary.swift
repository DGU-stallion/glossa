import CoreServices
import Foundation
import SQLite3

public struct DictionarySense: Sendable, Equatable, Identifiable {
    public let id: String
    public let partOfSpeech: String?
    public let meaning: String
    public let examples: [String]

    public init(partOfSpeech: String?, meaning: String, examples: [String] = [], id: String? = nil) {
        self.id = id ?? "\(partOfSpeech ?? "x")-\(meaning.prefix(20))-\(examples.count)"
        self.partOfSpeech = partOfSpeech
        self.meaning = meaning
        self.examples = examples
    }
}

public struct DictionaryEntry: Sendable, Equatable {
    public let headword: String
    public let phonetic: String?
    public let inflectionHint: String?
    public let shortMeaning: String
    public let fullMeaning: String
    public let senses: [DictionarySense]
    public let levelTag: String?
    public let source: String

    public init(
        headword: String,
        phonetic: String?,
        inflectionHint: String? = nil,
        shortMeaning: String,
        fullMeaning: String,
        senses: [DictionarySense] = [],
        levelTag: String?,
        source: String
    ) {
        self.headword = headword
        self.phonetic = phonetic
        self.inflectionHint = inflectionHint
        self.shortMeaning = shortMeaning
        self.fullMeaning = fullMeaning
        self.senses = senses
        self.levelTag = levelTag
        self.source = source
    }
}

/// 离线查词：优先读取本地 ECDICT SQLite（结构干净、含考纲标签与词形还原）；
/// 缺失时回落至 macOS 系统词典（过滤汉语词典误命中与冗长排版噪声）。
public final class OfflineDictionary: @unchecked Sendable {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "app.glossa.dictionary.serial")

    public var isSQLiteLoaded: Bool { db != nil }

    public init(sqlitePath: String? = nil) {
        let resolvedPath: String?
        if let sqlitePath {
            resolvedPath = sqlitePath
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            let glossaPath = appSupport?.appendingPathComponent("Glossa/vocab_dict.sqlite").path
            let legacyPath = appSupport?.appendingPathComponent("Chunkly/vocab_dict.sqlite").path
            if let glossaPath, FileManager.default.fileExists(atPath: glossaPath) {
                resolvedPath = glossaPath
            } else if let legacyPath, FileManager.default.fileExists(atPath: legacyPath) {
                resolvedPath = legacyPath
            } else {
                resolvedPath = nil
            }
        }
        if let resolvedPath {
            var handle: OpaquePointer?
            if sqlite3_open_v2(resolvedPath, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK {
                db = handle
            }
        }
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    public func lookup(_ rawTerm: String) -> DictionaryEntry? {
        let cleaned = rawTerm.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        guard !cleaned.isEmpty, cleaned.count <= 60 else { return nil }

        let fromSQLite: DictionaryEntry? = queue.sync {
            guard let db else { return nil }
            if let exact = querySQLiteWithInflection(db: db, word: cleaned) { return exact }
            let lower = cleaned.lowercased()
            if lower != cleaned, let lowerHit = querySQLiteWithInflection(db: db, word: lower) { return lowerHit }
            return nil
        }
        if let fromSQLite {
            return fromSQLite
        }
        return lookupSystemDictionary(cleaned)
    }

    private struct RawSQLiteRow {
        let word: String
        let phonetic: String?
        let shortZh: String?
        let fullZh: String?
        let tags: String?
        let exchange: String?
    }

    private func querySQLiteWithInflection(db: OpaquePointer, word: String) -> DictionaryEntry? {
        guard let row = fetchSQLiteRow(db: db, word: word) else { return nil }

        let inflection = Self.parseInflection(row.exchange)
        // 若当前词是动词/形容词变形（如 immersed -> immerse），展示词形提示并优先补全原形的核心义项与标签
        if let inf = inflection,
           inf.lemma.lowercased() != row.word.lowercased(),
           let baseRow = fetchSQLiteRow(db: db, word: inf.lemma),
           let baseFull = baseRow.fullZh, !baseFull.isEmpty {
            let senses = Self.parseECDICTTranslation(baseFull)
            if !senses.isEmpty {
                let singlePhonetic = Self.compactPhonetic(row.phonetic) ?? Self.compactPhonetic(baseRow.phonetic)
                let primaryTag = Self.nonEmpty(row.tags) ?? Self.nonEmpty(baseRow.tags)
                return DictionaryEntry(
                    headword: row.word,
                    phonetic: singlePhonetic,
                    inflectionHint: "\(baseRow.word) 的\(inf.label)",
                    shortMeaning: senses.first?.meaning ?? baseRow.shortZh ?? "",
                    fullMeaning: baseFull,
                    senses: senses,
                    levelTag: primaryTag,
                    source: "ECDICT"
                )
            }
        }

        let full = row.fullZh ?? row.shortZh ?? ""
        let senses = Self.parseECDICTTranslation(full)
        guard !senses.isEmpty || !full.isEmpty else { return nil }

        let hint: String?
        if let inf = inflection, inf.lemma.lowercased() != row.word.lowercased() {
            hint = "\(inf.lemma) 的\(inf.label)"
        } else {
            hint = nil
        }

        return DictionaryEntry(
            headword: row.word,
            phonetic: Self.compactPhonetic(row.phonetic),
            inflectionHint: hint,
            shortMeaning: senses.first?.meaning ?? row.shortZh ?? full,
            fullMeaning: full,
            senses: senses,
            levelTag: Self.nonEmpty(row.tags),
            source: "ECDICT"
        )
    }

    private func fetchSQLiteRow(db: OpaquePointer, word: String) -> RawSQLiteRow? {
        let sql = "SELECT word, phonetic, short_zh, full_zh, tags, exchange FROM vocab_dict WHERE word = ? LIMIT 1"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: word)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            func col(_ idx: Int32) -> String? {
                sqlite3_column_text(stmt, idx).map { String(cString: $0) }
            }
            return RawSQLiteRow(
                word: col(0) ?? word,
                phonetic: col(1),
                shortZh: col(2),
                fullZh: col(3),
                tags: col(4),
                exchange: col(5)
            )
        }

        // 兼容旧版 5 列 schema（不含 exchange）
        let legacySQL = "SELECT word, phonetic, short_zh, full_zh, tags FROM vocab_dict WHERE word = ? LIMIT 1"
        guard sqlite3_prepare_v2(db, legacySQL, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: word)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        func col(_ idx: Int32) -> String? {
            sqlite3_column_text(stmt, idx).map { String(cString: $0) }
        }
        return RawSQLiteRow(
            word: col(0) ?? word,
            phonetic: col(1),
            shortZh: col(2),
            fullZh: col(3),
            tags: col(4),
            exchange: nil
        )
    }

    private func bindText(_ stmt: OpaquePointer, index: Int32, value: String) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = value.withCString { cStr in
            sqlite3_bind_text(stmt, index, cStr, -1, transient)
        }
    }

    /// 解析 ECDICT `translation` 字段为固定左对齐词性行（同词性多个释义用中文分号合并，最多 3 个词性）。
    public static func parseECDICTTranslation(_ raw: String) -> [DictionarySense] {
        let lines = raw.replacingOccurrences(of: "\\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("[") }

        var groupedOrder: [String] = []
        var groupedMeanings: [String: [String]] = [:]

        for line in lines {
            let (pos, body) = extractPartOfSpeech(line)
            let key = pos ?? ""
            let cleanedBody = cleanECDICTMeaningList(body)
            guard !cleanedBody.isEmpty else { continue }

            if groupedMeanings[key] == nil {
                groupedOrder.append(key)
                groupedMeanings[key] = []
            }
            for item in cleanedBody {
                if !(groupedMeanings[key]?.contains(item) ?? false) {
                    groupedMeanings[key]?.append(item)
                }
            }
        }

        var result: [DictionarySense] = []
        for (idx, key) in groupedOrder.prefix(3).enumerated() {
            let items = Array((groupedMeanings[key] ?? []).prefix(4))
            guard !items.isEmpty else { continue }
            result.append(DictionarySense(
                partOfSpeech: key.isEmpty ? nil : key,
                meaning: items.joined(separator: "；"),
                examples: [],
                id: "ec-\(idx)-\(key)"
            ))
        }
        return result
    }

    private static func cleanECDICTMeaningList(_ body: String) -> [String] {
        body.components(separatedBy: CharacterSet(charactersIn: ",，;；"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("[") }
    }

    /// 解析 ECDICT `exchange` 字段（如 `0:immerse/1:dp` -> `("immerse", "过去式 / 过去分词")`）。
    public static func parseInflection(_ exchange: String?) -> (lemma: String, label: String)? {
        guard let exchange, !exchange.isEmpty else { return nil }
        var lemma: String?
        var formsRaw: String?

        for part in exchange.split(separator: "/") {
            let kv = part.split(separator: ":", maxSplits: 1)
            guard kv.count == 2 else { continue }
            if kv[0] == "0" {
                lemma = String(kv[1]).trimmingCharacters(in: .whitespaces)
            } else if kv[0] == "1" {
                formsRaw = String(kv[1])
            }
        }
        guard let lemma, !lemma.isEmpty else { return nil }

        let labels: [Character: String] = [
            "p": "过去式",
            "d": "过去分词",
            "i": "现在分词",
            "3": "第三人称单数",
            "s": "复数",
            "r": "比较级",
            "t": "最高级"
        ]
        var names: [String] = []
        if let formsRaw {
            for ch in formsRaw {
                if let name = labels[ch], !names.contains(name) {
                    names.append(name)
                }
            }
        }
        let label = names.isEmpty ? "变形" : names.prefix(2).joined(separator: "/")
        return (lemma, label)
    }

    /// 只保留第一个简洁音标，去掉 `BrE ..., AmE ...` 多变体长尾巴。
    public static func compactPhonetic(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "/|").union(.whitespacesAndNewlines))
        // 去掉 BrE / AmE 前缀并只取第一个逗号前的音标
        s = s.replacingOccurrences(of: #"^(BrE|AmE|UK|US)\s+"#, with: "", options: .regularExpression)
        if let commaIdx = s.firstIndex(of: ",") {
            s = String(s[..<commaIdx])
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.count <= 32 else { return nil }
        return "/\(s)/"
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let trimmed = s?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private func lookupSystemDictionary(_ word: String) -> DictionaryEntry? {
        let cfText = word as CFString
        let range = CFRange(location: 0, length: CFStringGetLength(cfText))
        guard let cfDef = DCSCopyTextDefinition(nil, cfText, range) else { return nil }
        let rawDef = cfDef.takeRetainedValue() as String
        let trimmed = rawDef.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 防止 `run` 等英文词被系统汉语词典按拼音劫持（如 `瞤 rún`）。
        let isASCIIWord = word.unicodeScalars.allSatisfy { $0.isASCII }
        if isASCIIWord, let firstScalar = trimmed.unicodeScalars.first, (0x4E00...0x9FFF).contains(firstScalar.value) {
            return nil
        }
        return Self.parseSystemDefinition(trimmed, headword: word)
    }

    /// 兜底：将 macOS 牛津英汉无排版纯文本压成「单音标 + 按词性合并的极简中文释义」。
    public static func parseSystemDefinition(_ raw: String, headword: String) -> DictionaryEntry {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if working.lowercased().hasPrefix(headword.lowercased()) {
            working = String(working.dropFirst(headword.count)).trimmingCharacters(in: .whitespaces)
        }

        // 先提取首个音标，并移除后续可能出现在 `B. noun | ... |` 里的重复音标块
        var phonetic: String?
        if let match = working.range(of: #"\|[^|]+\|"#, options: .regularExpression) {
            phonetic = compactPhonetic(String(working[match]))
        } else if let slashMatch = working.range(of: #"^/[^/]{1,80}/"#, options: .regularExpression) {
            phonetic = compactPhonetic(String(working[slashMatch]))
            working.removeSubrange(slashMatch)
        }
        working = working.replacingOccurrences(of: #"\|[^|]+\|"#, with: " ", options: .regularExpression)

        // 支持无前导空格的 `›B. noun` 与 `›②` 切分
        let majorSections = splitByMajorSections(working)
        var senses: [DictionarySense] = []

        for (idx, section) in majorSections.prefix(3).enumerated() {
            let trimmedSection = section.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedSection.isEmpty else { continue }

            let (sectionPos, body) = extractPartOfSpeech(trimmedSection)
            let subParts = splitByCircledNumbers(body)
            var shortMeanings: [String] = []

            for sub in subParts {
                // 只取例句符号 `▸` 之前的释义核心
                let head = sub.components(separatedBy: CharacterSet(charactersIn: "▸▶•")).first ?? sub
                let clean = stripDictionaryNoise(head)
                if !clean.isEmpty {
                    shortMeanings.append(clean)
                }
            }

            let joined = Array(shortMeanings.prefix(3)).joined(separator: "；")
            guard !joined.isEmpty else { continue }
            senses.append(DictionarySense(
                partOfSpeech: sectionPos,
                meaning: joined,
                examples: [],
                id: "sys-\(idx)"
            ))
        }

        let shortLine = senses.first?.meaning ?? String(working.prefix(48))
        return DictionaryEntry(
            headword: headword,
            phonetic: phonetic,
            shortMeaning: shortLine,
            fullMeaning: senses.map { [$0.partOfSpeech, $0.meaning].compactMap { $0 }.joined(separator: " ") }.joined(separator: "\n"),
            senses: senses,
            levelTag: nil,
            source: "macOS 系统词典"
        )
    }

    private static func splitByMajorSections(_ text: String) -> [String] {
        // 允许 B. / C. 紧跟在 `›`、`)` 或中文后（无空格）
        let pattern = #"(?:^|(?<=[\s›）)]))([A-Z])\.\s+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [text] }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [text] }

        var results: [String] = []
        for idx in matches.indices {
            let start = matches[idx].range.location + matches[idx].range.length
            let end = (idx + 1 < matches.count) ? matches[idx + 1].range.location : ns.length
            if start < end {
                results.append(ns.substring(with: NSRange(location: start, length: end - start)))
            }
        }
        return results.isEmpty ? [text] : results
    }

    private static func splitByCircledNumbers(_ text: String) -> [String] {
        let circled = CharacterSet(charactersIn: "①②③④⑤⑥⑦⑧⑨⑩")
        guard text.unicodeScalars.contains(where: { circled.contains($0) }) else {
            return [text]
        }

        var parts: [String] = []
        var current = ""
        for scalar in text.unicodeScalars {
            if circled.contains(scalar) {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { parts.append(trimmed) }
                current = ""
            } else {
                current.unicodeScalars.append(scalar)
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { parts.append(tail) }
        return parts.isEmpty ? [text] : parts
    }

    private static func extractPartOfSpeech(_ text: String) -> (String?, String) {
        let mappings: [(prefix: String, tag: String)] = [
            ("transitive verb", "vt."),
            ("intransitive verb", "vi."),
            ("reflexive verb", "v."),
            ("auxiliary verb", "aux."),
            ("modal verb", "v."),
            ("adjective attributive", "adj."),
            ("adjective predicative", "adj."),
            ("adjective", "adj."),
            ("adverb", "adv."),
            ("preposition", "prep."),
            ("conjunction", "conj."),
            ("pronoun", "pron."),
            ("interjection", "int."),
            ("exclamation", "int."),
            ("determiner", "det."),
            ("noun", "n."),
            ("verb", "v."),
            ("adj.", "adj."),
            ("adv.", "adv."),
            ("prep.", "prep."),
            ("conj.", "conj."),
            ("pron.", "pron."),
            ("num.", "num."),
            ("art.", "art."),
            ("vt.", "vt."),
            ("vi.", "vi."),
            ("n.", "n."),
            ("v.", "v."),
            ("a.", "adj.")
        ]
        let lower = text.lowercased()
        for item in mappings {
            if lower.hasPrefix(item.prefix + " ") {
                let rest = String(text.dropFirst(item.prefix.count)).trimmingCharacters(in: .whitespaces)
                return (item.tag, rest)
            }
        }
        return (nil, text)
    }

    /// 清理牛津词典的拼音、`‹搭配›` 与英文括注，只留核心中文释义。
    public static func stripDictionaryNoise(_ text: String) -> String {
        var s = stripInlinePinyin(text)
        s = s.replacingOccurrences(of: #"‹[^›]*›"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\([^)]*\)"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\b(figurative|attributive|predicative|informal|formal|Psychology|Mathematics|Computing|Religion)\b"#, with: "", options: [.regularExpression, .caseInsensitive])
        // 取分号前最多 2 个短义
        let chunks = s.components(separatedBy: CharacterSet(charactersIn: ";；"))
            .map { stripInlinePinyin($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return Array(chunks.prefix(2)).joined(separator: "；")
    }

    public static func stripInlinePinyin(_ text: String) -> String {
        let toneChars = CharacterSet(charactersIn: "āáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜĀÁǍÀĒÉĚÈĪÍǏÌŌÓǑÒŪÚǓÙǕǗǙǛ")
        let neutralParticles: Set<String> = [
            "de", "le", "ge", "ma", "ne", "ba", "a", "zi", "zhe", "guo", "shi", "yu"
        ]

        let rawTokens = text.split(omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace }).map(String.init)
        var kept: [String] = []
        var prevWasPinyin = false

        for token in rawTokens {
            let hasTone = token.unicodeScalars.contains { toneChars.contains($0) }
            if hasTone {
                prevWasPinyin = true
                continue
            }
            if prevWasPinyin {
                let lower = token.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,;…"))
                if neutralParticles.contains(lower) {
                    continue
                }
                prevWasPinyin = false
            }
            kept.append(token)
        }

        return kept.joined(separator: " ")
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
