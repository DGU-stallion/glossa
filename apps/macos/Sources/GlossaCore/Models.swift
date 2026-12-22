import Foundation

/// 取词通道来源，用于阶段 0 统计各应用的真实采集成功率。
public enum CaptureChannel: String, Sendable, Codable {
    case axSelection = "AXUIElement 直取"
    case clipboardFallback = "Cmd+C 剪贴板兜底"
    case blocked = "安全拦截"
    case failed = "取词失败"
}

/// 文本上下文完整度等级，避免只拿到单词时误判语境。
public enum ContextLevel: String, Sendable, Codable {
    case wordOnly = "L0 · 仅单词"
    case phraseOnly = "L1 · 仅短语"
    case sentenceWithContext = "L2 · 含所在句上下文"
    case multiSentence = "L3 · 多句段落"
}

/// 文本清洗后的置信度与异常标记。
public enum NormalizationConfidence: String, Sendable, Codable {
    case high = "高"
    case low = "低（疑似双栏错行或异常格式）"
}

public struct TextNormalizationResult: Sendable, Equatable {
    public let originalText: String
    public let normalizedText: String
    public let operations: [String]
    public let protectedRanges: [Range<String.Index>]
    public let protectedTokens: [String]
    public let confidence: NormalizationConfidence
    public let warningMessage: String?

    public init(
        originalText: String,
        normalizedText: String,
        operations: [String],
        protectedRanges: [Range<String.Index>],
        protectedTokens: [String],
        confidence: NormalizationConfidence,
        warningMessage: String?
    ) {
        self.originalText = originalText
        self.normalizedText = normalizedText
        self.operations = operations
        self.protectedRanges = protectedRanges
        self.protectedTokens = protectedTokens
        self.confidence = confidence
        self.warningMessage = warningMessage
    }
}

public struct RuleChunk: Sendable, Equatable, Identifiable {
    public let id: Int
    public let text: String
    public let startOffset: Int
    public let endOffset: Int
    public let isCodeToken: Bool

    public init(id: Int, text: String, startOffset: Int, endOffset: Int, isCodeToken: Bool = false) {
        self.id = id
        self.text = text
        self.startOffset = startOffset
        self.endOffset = endOffset
        self.isCodeToken = isCodeToken
    }
}

public struct CaptureTiming: Sendable, Equatable {
    public let acquireMs: Double
    public let normalizeMs: Double
    public let chunkMs: Double

    public var totalLocalMs: Double {
        acquireMs + normalizeMs + chunkMs
    }

    public init(acquireMs: Double, normalizeMs: Double, chunkMs: Double) {
        self.acquireMs = acquireMs
        self.normalizeMs = normalizeMs
        self.chunkMs = chunkMs
    }
}

public struct CaptureSnapshot: Sendable, Identifiable {
    public let id: UUID
    public let sessionId: UInt64
    public let timestamp: Date
    public let appName: String
    public let bundleID: String
    public let appCategory: AppCategory
    public let channel: CaptureChannel
    public let axErrorCode: Int32?
    public let contextLevel: ContextLevel
    public let didExtractExternalContext: Bool
    public let surroundingContext: String?
    public let normalization: TextNormalizationResult
    public let chunks: [RuleChunk]
    public let detectedLemmas: [String]
    public let timing: CaptureTiming
    public let selectionBounds: CGRect?
    public let errorHint: String?

    public init(
        id: UUID = UUID(),
        sessionId: UInt64,
        timestamp: Date = Date(),
        appName: String,
        bundleID: String,
        appCategory: AppCategory,
        channel: CaptureChannel,
        axErrorCode: Int32?,
        contextLevel: ContextLevel,
        didExtractExternalContext: Bool = false,
        surroundingContext: String?,
        normalization: TextNormalizationResult,
        chunks: [RuleChunk],
        detectedLemmas: [String],
        timing: CaptureTiming,
        selectionBounds: CGRect?,
        errorHint: String?
    ) {
        self.id = id
        self.sessionId = sessionId
        self.timestamp = timestamp
        self.appName = appName
        self.bundleID = bundleID
        self.appCategory = appCategory
        self.channel = channel
        self.axErrorCode = axErrorCode
        self.contextLevel = contextLevel
        self.didExtractExternalContext = didExtractExternalContext
        self.surroundingContext = surroundingContext
        self.normalization = normalization
        self.chunks = chunks
        self.detectedLemmas = detectedLemmas
        self.timing = timing
        self.selectionBounds = selectionBounds
        self.errorHint = errorHint
    }
}
