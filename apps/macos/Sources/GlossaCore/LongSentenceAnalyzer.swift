import Foundation

public struct LongSentenceSegment: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(role)-\(text.prefix(12))-\(text.count)" }
    public let text: String
    public let role: String // "core" | "modifier"

    public var isCore: Bool { role.lowercased() == "core" }

    public init(text: String, role: String) {
        self.text = text
        self.role = role
    }
}

public struct SentenceComponent: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(index)-\(label)-\(text.prefix(12))" }
    public let index: Int
    public let role: String
    public let label: String
    public let text: String
    public let attachesTo: String?
    public let explain: String

    public var isCore: Bool { role.lowercased() == "core" }

    enum CodingKeys: String, CodingKey {
        case index
        case role
        case label
        case text
        case attachesTo = "attaches_to"
        case explain
    }

    public init(
        index: Int,
        role: String,
        label: String,
        text: String,
        attachesTo: String? = nil,
        explain: String
    ) {
        self.index = index
        self.role = role
        self.label = label
        self.text = text
        self.attachesTo = attachesTo
        self.explain = explain
    }
}

public struct CollocationItem: Codable, Sendable, Equatable, Identifiable {
    public var id: String { term }
    public let term: String
    public let meaning: String
    public let note: String?

    public init(term: String, meaning: String, note: String? = nil) {
        self.term = term
        self.meaning = meaning
        self.note = note
    }
}

public struct VocabNote: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(category)-\(term)" }
    public let term: String
    public let category: String
    public let commonMeaning: String?
    public let contextMeaning: String

    public var isPolysemy: Bool { category.lowercased() == "polysemy" }

    enum CodingKeys: String, CodingKey {
        case term
        case category
        case commonMeaning = "common_meaning"
        case contextMeaning = "context_meaning"
    }

    public init(
        term: String,
        category: String,
        commonMeaning: String? = nil,
        contextMeaning: String
    ) {
        self.term = term
        self.category = category
        self.commonMeaning = commonMeaning
        self.contextMeaning = contextMeaning
    }
}

public struct LongSentenceAnalysis: Codable, Sendable, Equatable {
    public let coreEn: String
    public let coreZh: String
    public let segments: [LongSentenceSegment]
    public let components: [SentenceComponent]
    public let collocations: [CollocationItem]
    public let vocabulary: [VocabNote]
    public let didVerifyLosslessSegments: Bool
    public let fromCache: Bool

    public init(
        coreEn: String,
        coreZh: String,
        segments: [LongSentenceSegment],
        components: [SentenceComponent],
        collocations: [CollocationItem],
        vocabulary: [VocabNote],
        didVerifyLosslessSegments: Bool,
        fromCache: Bool
    ) {
        self.coreEn = coreEn
        self.coreZh = coreZh
        self.segments = segments
        self.components = components
        self.collocations = collocations
        self.vocabulary = vocabulary
        self.didVerifyLosslessSegments = didVerifyLosslessSegments
        self.fromCache = fromCache
    }
}

public struct AIProviderConfig: Sendable, Equatable {
    public var baseURL: String
    public var apiKey: String
    public var model: String

    public var isConfigured: Bool {
        !baseURL.trimmingCharacters(in: .whitespaces).isEmpty &&
        !apiKey.trimmingCharacters(in: .whitespaces).isEmpty &&
        !model.trimmingCharacters(in: .whitespaces).isEmpty
    }

    public init(baseURL: String, apiKey: String, model: String) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
    }
}

public enum LongSentenceAnalyzerError: LocalizedError {
    case missingConfig
    case invalidEndpoint
    case httpError(Int, String)
    case invalidJSON

    public var errorDescription: String? {
        switch self {
        case .missingConfig:
            return "尚未配置 AI 模型，请打开「设置 → AI 模型」"
        case .invalidEndpoint:
            return "接口地址格式无效"
        case .httpError(let code, let body):
            return "HTTP \(code)：\(String(body.prefix(90)))"
        case .invalidJSON:
            return "返回格式异常"
        }
    }
}

public enum LongSentenceAnalyzer {
    public static let promptVersion = "mvp-v4"

    private struct RawComponent: Codable {
        let index: Int?
        let role: String?
        let label: String?
        let text: String?
        let attaches_to: String?
        let explain: String?
    }

    private struct RawCollocation: Codable {
        let term: String?
        let meaning: String?
        let note: String?
    }

    private struct RawVocabNote: Codable {
        let term: String?
        let category: String?
        let common_meaning: String?
        let context_meaning: String?
    }

    private struct RawAIResponse: Codable {
        let core_en: String?
        let core_zh: String?
        let segments: [LongSentenceSegment]?
        let components: [RawComponent]?
        let collocations: [RawCollocation]?
        let vocabulary: [RawVocabNote]?
    }

    public static func reasoningEffort(for model: String) -> String? {
        let lower = model.lowercased()
        if lower.contains("glm") {
            return "low"
        }
        return nil
    }

    /// 发送极简请求验证接口地址、密钥与模型名是否联通，返回往返耗时（毫秒）。
    public static func testConnection(config: AIProviderConfig) async throws -> Double {
        guard config.isConfigured else {
            throw LongSentenceAnalyzerError.missingConfig
        }
        let endpoint = normalizedChatURL(from: config.baseURL)
        guard let url = URL(string: endpoint) else {
            throw LongSentenceAnalyzerError.invalidEndpoint
        }

        let payload: [String: Any] = [
            "model": config.model,
            "max_tokens": 8,
            "temperature": 0,
            "messages": [
                ["role": "user", "content": "OK"]
            ]
        ]

        var request = URLRequest(url: url, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let start = CFAbsoluteTimeGetCurrent()
        let (data, response) = try await URLSession.shared.data(for: request)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw LongSentenceAnalyzerError.httpError(http.statusCode, errText)
        }
        guard let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = top["choices"] as? [[String: Any]],
              !choices.isEmpty else {
            throw LongSentenceAnalyzerError.invalidJSON
        }
        return elapsedMs
    }

    public static func analyze(
        sentence: String,
        config: AIProviderConfig,
        cache: LocalMemoryStore?
    ) async throws -> LongSentenceAnalysis {
        guard config.isConfigured else {
            throw LongSentenceAnalyzerError.missingConfig
        }

        if let cachedJSON = cache?.getCachedAnalysis(
            normalizedText: sentence,
            model: config.model,
            promptVersion: promptVersion
        ), let parsed = parseResponseJSON(cachedJSON, sourceText: sentence, fromCache: true) {
            return parsed
        }

        let endpoint = normalizedChatURL(from: config.baseURL)
        guard let url = URL(string: endpoint) else {
            throw LongSentenceAnalyzerError.invalidEndpoint
        }

        let systemPrompt = """
        你是一位严谨、简洁、注重实用阅读理解的英语老师，正在帮读者拆解一个英文句子。
        界面上方已经显示完整中文翻译，禁止原样复述整句翻译！
        请严格输出 JSON（不要 markdown 代码块），包含以下字段：
        - "core_en": 提炼出的主干英文，必须包含完整的【主语 + 谓语 + 宾语/表语】，严禁漏掉主语！若为动名词短语/从句作主语，必须保留核心主语（如 "Leveraging AI presents opportunities and challenges"）。若句子过短或为残句，可输出 ""。
        - "core_zh": 忠实、自然、无语病地仅译出 core_en 主干句（必须保留主谓宾关系，如“利用人工智能会带来机遇与挑战”，严禁译成“利用人工智能既有机遇也有挑战”这种主宾搭配错误）。
        - "segments": 把原句按顺序无损切成数组，每项 {"text": "原文片段", "role": "core" 或 "modifier"}。务必覆盖原句全部单词，绝不改写、绝不漏词。注意：主语核心词、谓语动词、宾语/表语核心词均标为 "core"，只有真正的状语、定语、插入语、从句等修饰成分标为 "modifier"。
        - "components": 可选的按顺序排列的句子成分拆解数组，每项 {"index": 1, "role": "core" 或 "modifier", "label": "让步状语"|"非限定语"|"主干"|"结果状语"|..., "text": "对应的精确英文片段", "attaches_to": "修饰 the policy" 或 null, "explain": "简洁准确的老师讲解"}。
          一致性约束："role": "core" 必须覆盖完整主干（含主语核心与谓语宾语），严禁把主语标为 "modifier" 却只把谓宾标为 "core"！如果原句本质上是单主谓宾简单句（即使主语稍长），仅在确有阅读难点时输出 1~2 条必要说明，或直接输出 []，不要强拆。
        - "collocations": 可选数组，每项 {"term": "固定搭配/习语/短语动词", "meaning": "在本句中的中文含义", "note": "可选补充说明或 null"}。仅收录真正有价值的固定搭配，没有则输出 []。
        - "vocabulary": 可选数组，每项 {"term": "词或词组", "category": "polysemy" 或 "hard", "common_meaning": "熟词常见义或 null", "context_meaning": "在本句中的含义"}。
          严格口径：仅收录真正容易在语境下误解的【熟词生义】（polysemy）或【难词】（hard）。严禁把不同词性的高频本义误判为熟词生义！
          反例：present 作名词意为“礼物”、作动词意为“呈现/带来”，二者均是各自词性的常见本义，不算熟词生义，不应收录。
          正例：address 常见义为“地址/演讲”，本句中作“解决/处理”，属于熟词生义，应收录。
          没有则输出 []。

        参考示例（简单句，动名词短语作主语）：
        输入："Leveraging AI to implement WTO agreements presents both opportunities and challenges."
        输出：
        {
          "core_en": "Leveraging AI presents opportunities and challenges.",
          "core_zh": "利用人工智能会带来机遇与挑战。",
          "segments": [
            {"text": "Leveraging AI", "role": "core"},
            {"text": "to implement WTO agreements", "role": "modifier"},
            {"text": "presents both opportunities and challenges.", "role": "core"}
          ],
          "components": [
            {"index": 1, "role": "core", "label": "动名词主语", "text": "Leveraging AI to implement WTO agreements", "attaches_to": null, "explain": "整个动名词短语作单数主语（谓语用 presents），其中 to implement... 说明利用 AI 的目的。"},
            {"index": 2, "role": "core", "label": "谓语+宾语", "text": "presents both opportunities and challenges", "attaches_to": null, "explain": "核心谓宾，both...and... 连接两个并列宾语。"}
          ],
          "collocations": [{"term": "both ... and ...", "meaning": "既……又……", "note": null}],
          "vocabulary": [{"term": "leverage", "category": "polysemy", "common_meaning": "杠杆、影响力", "context_meaning": "利用、借助"}]
        }

        重要原则：每个可选字段都可以为空或省略，宁缺毋滥，只输出真正准确且对理解当前句子有帮助的内容。
        """

        var payload: [String: Any] = [
            "model": config.model,
            "temperature": 0,
            "response_format": ["type": "json_object"],
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": sentence]
            ]
        ]
        if let effort = reasoningEffort(for: config.model) {
            payload["reasoning_effort"] = effort
        }

        var (data, response) = try await sendChatRequest(url: url, apiKey: config.apiKey, payload: payload)
        if let http = response as? HTTPURLResponse,
           http.statusCode == 400,
           payload["response_format"] != nil,
           (String(data: data, encoding: .utf8) ?? "").localizedCaseInsensitiveContains("response_format") {
            payload.removeValue(forKey: "response_format")
            (data, response) = try await sendChatRequest(url: url, apiKey: config.apiKey, payload: payload)
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw LongSentenceAnalyzerError.httpError(http.statusCode, errText)
        }

        guard let top = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = top["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw LongSentenceAnalyzerError.invalidJSON
        }

        let cleanJSON = stripCodeFences(content)
        guard let parsed = parseResponseJSON(cleanJSON, sourceText: sentence, fromCache: false) else {
            throw LongSentenceAnalyzerError.invalidJSON
        }

        cache?.saveCachedAnalysis(
            normalizedText: sentence,
            model: config.model,
            promptVersion: promptVersion,
            resultJSON: cleanJSON
        )
        return parsed
    }

    public static func parseResponseJSON(
        _ jsonText: String,
        sourceText: String,
        fromCache: Bool
    ) -> LongSentenceAnalysis? {
        let stripped = stripCodeFences(jsonText)
        guard let data = stripped.data(using: .utf8),
              let raw = try? JSONDecoder().decode(RawAIResponse.self, from: data) else {
            return nil
        }

        let coreEn = (raw.core_en ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let coreZh = (raw.core_zh ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let candidateSegments = raw.segments ?? []
        let isLossless = verifyLossless(segments: candidateSegments, sourceText: sourceText)
        let safeSegments = isLossless ? candidateSegments : []

        let components: [SentenceComponent] = (raw.components ?? []).enumerated().compactMap { offset, item in
            let label = (item.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let text = (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty, !text.isEmpty else { return nil }
            let roleRaw = (item.role ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let attachesRaw = item.attaches_to?.trimmingCharacters(in: .whitespacesAndNewlines)
            let explain = (item.explain ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return SentenceComponent(
                index: item.index ?? (offset + 1),
                role: roleRaw.isEmpty ? "modifier" : roleRaw,
                label: label,
                text: text,
                attachesTo: (attachesRaw?.isEmpty == false) ? attachesRaw : nil,
                explain: explain
            )
        }

        let collocations: [CollocationItem] = (raw.collocations ?? []).compactMap { item in
            let term = (item.term ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let meaning = (item.meaning ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty, !meaning.isEmpty else { return nil }
            let noteRaw = item.note?.trimmingCharacters(in: .whitespacesAndNewlines)
            return CollocationItem(
                term: term,
                meaning: meaning,
                note: (noteRaw?.isEmpty == false) ? noteRaw : nil
            )
        }

        let vocabulary: [VocabNote] = (raw.vocabulary ?? []).compactMap { item in
            let term = (item.term ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let contextMeaning = (item.context_meaning ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty, !contextMeaning.isEmpty else { return nil }
            let categoryRaw = (item.category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let commonRaw = item.common_meaning?.trimmingCharacters(in: .whitespacesAndNewlines)
            return VocabNote(
                term: term,
                category: categoryRaw.isEmpty ? "hard" : categoryRaw,
                commonMeaning: (commonRaw?.isEmpty == false) ? commonRaw : nil,
                contextMeaning: contextMeaning
            )
        }

        guard !coreEn.isEmpty ||
                !coreZh.isEmpty ||
                !safeSegments.isEmpty ||
                !components.isEmpty ||
                !collocations.isEmpty ||
                !vocabulary.isEmpty else {
            return nil
        }

        return LongSentenceAnalysis(
            coreEn: coreEn,
            coreZh: coreZh,
            segments: safeSegments,
            components: components,
            collocations: collocations,
            vocabulary: vocabulary,
            didVerifyLosslessSegments: isLossless,
            fromCache: fromCache
        )
    }

    public static func verifyLossless(segments: [LongSentenceSegment], sourceText: String) -> Bool {
        guard !segments.isEmpty else { return false }
        let stripWS: (String) -> String = { s in
            s.filter { !$0.isWhitespace }
        }
        let rebuilt = stripWS(segments.map(\.text).joined())
        let original = stripWS(sourceText)
        return !rebuilt.isEmpty && rebuilt == original
    }

    /// 将无损切分的语义片段对齐到原文的 UTF-16 NSRange（跳过片段首尾空白），供行内高亮渲染。
    public static func alignSegmentsToRanges(
        segments: [LongSentenceSegment],
        sourceText: String
    ) -> [(range: NSRange, segment: LongSentenceSegment)] {
        guard !segments.isEmpty, !sourceText.isEmpty else { return [] }
        var cursor = sourceText.startIndex
        var result: [(range: NSRange, segment: LongSentenceSegment)] = []

        for segment in segments {
            let chars = segment.text.filter { !$0.isWhitespace }
            guard !chars.isEmpty else { continue }

            while cursor < sourceText.endIndex, sourceText[cursor].isWhitespace {
                cursor = sourceText.index(after: cursor)
            }
            let segStart = cursor

            for ch in chars {
                while cursor < sourceText.endIndex, sourceText[cursor].isWhitespace {
                    cursor = sourceText.index(after: cursor)
                }
                guard cursor < sourceText.endIndex, sourceText[cursor] == ch else {
                    return []
                }
                cursor = sourceText.index(after: cursor)
            }

            let nsRange = NSRange(segStart..<cursor, in: sourceText)
            result.append((range: nsRange, segment: segment))
        }

        while cursor < sourceText.endIndex {
            if !sourceText[cursor].isWhitespace {
                return []
            }
            cursor = sourceText.index(after: cursor)
        }
        return result
    }

    private static func sendChatRequest(
        url: URL,
        apiKey: String,
        payload: [String: Any]
    ) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return try await URLSession.shared.data(for: request)
    }

    private static func stripCodeFences(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.hasPrefix("```") else { return s }
        s = String(s.dropFirst(3))
        if let firstNewline = s.firstIndex(of: "\n") {
            let header = s[..<firstNewline].trimmingCharacters(in: .whitespacesAndNewlines)
            if header.isEmpty || header.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) {
                s = String(s[s.index(after: firstNewline)...])
            }
        } else {
            let trimmed = s.trimmingCharacters(in: .whitespaces)
            if let range = trimmed.range(of: #"^(?i:json)\b\s*"#, options: .regularExpression) {
                s = String(trimmed[range.upperBound...])
            } else {
                s = trimmed
            }
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasSuffix("```") {
            s = String(s.dropLast(3))
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func normalizedChatURL(from base: String) -> String {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.hasSuffix("/chat/completions") {
            return trimmed
        }
        return "\(trimmed)/chat/completions"
    }
}
