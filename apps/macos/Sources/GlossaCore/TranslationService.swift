import Foundation

public enum TranslationEngineMode: String, CaseIterable, Sendable, Identifiable {
    case auto = "自动"
    case microsoft = "微软翻译"
    case google = "Google 翻译"
    case appleOffline = "Apple 离线"
    case byokLLM = "AI 大模型"

    public var id: String { rawValue }
}

public struct TranslationResult: Sendable, Equatable {
    public let text: String
    public let engineName: String
    public let fromCache: Bool

    public init(text: String, engineName: String, fromCache: Bool = false) {
        self.text = text
        self.engineName = engineName
        self.fromCache = fromCache
    }
}

public enum TranslationServiceError: LocalizedError {
    case allEnginesFailed(String)
    case httpError(String, Int)
    case invalidResponse(String)
    case applePackUnavailable
    case missingLLMConfig

    public var errorDescription: String? {
        switch self {
        case .allEnginesFailed(let detail):
            return detail.isEmpty ? "翻译失败" : detail
        case .httpError(let name, let code):
            return "\(name) HTTP \(code)"
        case .invalidResponse(let name):
            return "\(name) 返回异常"
        case .applePackUnavailable:
            return "离线包未下载"
        case .missingLLMConfig:
            return "未配置 AI Key"
        }
    }
}

/// 统一翻译服务：支持自动降级（Apple 离线 -> 微软 Edge 直连 -> Google 免费 -> BYOK 大模型）。
/// 微软使用免鉴权的 /translate/translatetext 新接口（原 /translate/auth 已下线 404）。
public actor TranslationService {
    public static let shared = TranslationService()

    private let cachePromptVersion = "mt-v3"

    private struct CachedTranslationPayload: Codable {
        let engine: String
        let text: String
    }

    public init() {}

    public func translate(
        _ rawText: String,
        mode: TranslationEngineMode,
        appleStatus: TranslationPackStatus,
        llmConfig: AIProviderConfig,
        cache: LocalMemoryStore?
    ) async throws -> TranslationResult {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw TranslationServiceError.invalidResponse("翻译")
        }

        let cacheModel: String
        switch mode {
        case .byokLLM:
            cacheModel = "mt:\(mode.rawValue)|\(llmConfig.baseURL)|\(llmConfig.model)"
        case .auto:
            cacheModel = "mt:\(mode.rawValue)|appleReady=\(appleStatus == .ready)"
        default:
            cacheModel = "mt:\(mode.rawValue)"
        }
        if let cachedRaw = cache?.getCachedAnalysis(
            normalizedText: text,
            model: cacheModel,
            promptVersion: cachePromptVersion
        ), !cachedRaw.isEmpty {
            if let decoded = Self.decodeCachedPayload(cachedRaw) {
                return TranslationResult(text: decoded.text, engineName: decoded.engine, fromCache: true)
            }
            return TranslationResult(text: cachedRaw, engineName: mode.rawValue, fromCache: true)
        }

        let result: TranslationResult
        switch mode {
        case .auto:
            result = try await translateAuto(text: text, appleStatus: appleStatus, llmConfig: llmConfig)
        case .microsoft:
            result = try await translateMicrosoft(text)
        case .google:
            result = try await translateGoogle(text)
        case .appleOffline:
            guard appleStatus == .ready,
                  let translated = try await TranslationAvailabilityProbe.translateHeadlessIfReady(text),
                  !translated.isEmpty else {
                throw TranslationServiceError.applePackUnavailable
            }
            result = TranslationResult(text: translated, engineName: "Apple 离线")
        case .byokLLM:
            result = try await translateWithLLM(text, config: llmConfig)
        }

        let payloadJSON = Self.encodeCachedPayload(engine: result.engineName, text: result.text)
        cache?.saveCachedAnalysis(
            normalizedText: text,
            model: cacheModel,
            promptVersion: cachePromptVersion,
            resultJSON: payloadJSON
        )
        return result
    }

    public static func encodeCachedPayload(engine: String, text: String) -> String {
        let payload = CachedTranslationPayload(engine: engine, text: text)
        guard let data = try? JSONEncoder().encode(payload),
              let str = String(data: data, encoding: .utf8) else {
            return text
        }
        return str
    }

    public static func decodeCachedPayload(_ raw: String) -> (engine: String, text: String)? {
        guard raw.hasPrefix("{"),
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(CachedTranslationPayload.self, from: data),
              !decoded.text.isEmpty,
              !decoded.engine.isEmpty else {
            return nil
        }
        return (decoded.engine, decoded.text)
    }

    private static func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }

    private func translateAuto(
        text: String,
        appleStatus: TranslationPackStatus,
        llmConfig: AIProviderConfig
    ) async throws -> TranslationResult {
        if appleStatus == .ready {
            try Task.checkCancellation()
            do {
                if let local = try await TranslationAvailabilityProbe.translateHeadlessIfReady(text),
                   !local.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return TranslationResult(text: local, engineName: "Apple 离线")
                }
            } catch {
                if Self.isCancellationError(error) { throw error }
            }
        }

        var errors: [String] = []
        try Task.checkCancellation()
        do {
            return try await translateMicrosoft(text)
        } catch {
            if Self.isCancellationError(error) { throw error }
            errors.append(error.localizedDescription)
        }

        try Task.checkCancellation()
        do {
            return try await translateGoogle(text)
        } catch {
            if Self.isCancellationError(error) { throw error }
            errors.append(error.localizedDescription)
        }

        if llmConfig.isConfigured {
            try Task.checkCancellation()
            do {
                return try await translateWithLLM(text, config: llmConfig)
            } catch {
                if Self.isCancellationError(error) { throw error }
                errors.append(error.localizedDescription)
            }
        }

        throw TranslationServiceError.allEnginesFailed(errors.joined(separator: " / "))
    }

    /// 微软 Edge 免 Key 直连新接口（无需 /translate/auth Bearer token）。
    private func translateMicrosoft(_ text: String) async throws -> TranslationResult {
        let url = URL(string: "https://edge.microsoft.com/translate/translatetext?from=en&to=zh-Hans&isEnterpriseClient=false")!
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 Edg/131.0.0.0",
            forHTTPHeaderField: "User-Agent"
        )
        req.httpBody = try JSONSerialization.data(withJSONObject: [text])

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw TranslationServiceError.httpError("微软翻译", http.statusCode)
        }
        guard let parsed = Self.parseMicrosoftResponse(data) else {
            throw TranslationServiceError.invalidResponse("微软翻译")
        }
        return TranslationResult(text: parsed, engineName: "微软翻译")
    }

    /// Google 翻译优先走 dict-chrome-ex 通道（风控宽松），失败再回落 gtx。
    private func translateGoogle(_ text: String) async throws -> TranslationResult {
        var components1 = URLComponents(string: "https://clients5.google.com/translate_a/t")!
        components1.queryItems = [
            URLQueryItem(name: "client", value: "dict-chrome-ex"),
            URLQueryItem(name: "sl", value: "en"),
            URLQueryItem(name: "tl", value: "zh-CN"),
            URLQueryItem(name: "q", value: text)
        ]

        var components2 = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        components2.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: "en"),
            URLQueryItem(name: "tl", value: "zh-CN"),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: text)
        ]

        var lastError: Error = TranslationServiceError.invalidResponse("Google 翻译")
        for url in [components1.url, components2.url].compactMap({ $0 }) {
            try Task.checkCancellation()
            var req = URLRequest(url: url, timeoutInterval: 8)
            req.setValue(
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
                forHTTPHeaderField: "User-Agent"
            )
            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    lastError = TranslationServiceError.httpError("Google 翻译", http.statusCode)
                    continue
                }
                if let parsed = Self.parseGoogleResponse(data) {
                    return TranslationResult(text: parsed, engineName: "Google 翻译")
                }
                lastError = TranslationServiceError.invalidResponse("Google 翻译")
            } catch {
                if Self.isCancellationError(error) { throw error }
                lastError = error
            }
        }
        throw lastError
    }

    private func translateWithLLM(_ text: String, config: AIProviderConfig) async throws -> TranslationResult {
        guard config.isConfigured else {
            throw TranslationServiceError.missingLLMConfig
        }
        let endpoint = LongSentenceAnalyzer.normalizedChatURL(from: config.baseURL)
        guard let url = URL(string: endpoint) else {
            throw TranslationServiceError.invalidResponse("AI 翻译")
        }

        var payload: [String: Any] = [
            "model": config.model,
            "temperature": 0,
            "messages": [
                ["role": "system", "content": "将用户的英文准确自然地译为简体中文，只输出译文。"],
                ["role": "user", "content": text]
            ]
        ]
        if let effort = LongSentenceAnalyzer.reasoningEffort(for: config.model) {
            payload["reasoning_effort"] = effort
        }

        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw TranslationServiceError.httpError("AI 翻译", http.statusCode)
        }
        guard let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = top["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw TranslationServiceError.invalidResponse("AI 翻译")
        }
        let clean = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            throw TranslationServiceError.invalidResponse("AI 翻译")
        }
        return TranslationResult(text: clean, engineName: "AI 大模型")
    }

    public static func parseMicrosoftResponse(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = root.first,
              let translations = first["translations"] as? [[String: Any]],
              let text = translations.first?["text"] as? String else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 兼容 dict-chrome-ex（["译文"] / [["译文","en"]]）和 gtx（[[["译文",...]]]）三种返回形态。
    public static func parseGoogleResponse(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [Any], !root.isEmpty else {
            return nil
        }
        // dict-chrome-ex with explicit sl: ["译文"]
        if let strArray = root as? [String] {
            let joined = strArray.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        }
        // gtx: [[["译文", "原文", ...], ...], null, "en"]
        if let outer = root.first as? [[Any]] {
            let joined = outer.compactMap { $0.first as? String }.joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        }
        // dict-chrome-ex with sl=auto: [["译文", "en"]]
        if let pairs = root as? [[Any]] {
            let joined = pairs.compactMap { $0.first as? String }.joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        }
        return nil
    }
}
