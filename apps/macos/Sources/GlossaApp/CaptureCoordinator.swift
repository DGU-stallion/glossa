import AppKit
import Carbon
import GlossaCore
import Foundation

@MainActor
public final class CaptureCoordinator {
    private let axReader = AccessibilityReader()
    private let clipboardFallback = ClipboardFallback()
    private let chunker = RuleChunker()
    private var currentSessionId: UInt64 = 0

    public var allowClipboardFallback = true
    public var allowTerminalClipboard = false

    public init() {}

    public func isAccessibilityTrusted(promptIfNeeded: Bool) -> Bool {
        axReader.isProcessTrusted(promptIfNeeded: promptIfNeeded)
    }

    public func nextSessionId() -> UInt64 {
        currentSessionId &+= 1
        return currentSessionId
    }

    public func latestSessionId() -> UInt64 {
        currentSessionId
    }

    public func captureCurrentSelection(sessionId: UInt64) async -> CaptureSnapshot {
        let frontApp = NSWorkspace.shared.frontmostApplication
        let appName = frontApp?.localizedName ?? "Unknown App"
        let bundleID = frontApp?.bundleIdentifier ?? "unknown.bundle"
        let pid = frontApp?.processIdentifier ?? 0

        let secureInputActive = IsSecureEventInputEnabled()

        var axOutcome: AXReadOutcome?
        let tAcquireStart = CFAbsoluteTimeGetCurrent()

        let initialDecision = AppPolicy.evaluate(
            bundleID: bundleID,
            isSecureInputEnabled: secureInputActive,
            isSecureAXField: false,
            userAllowClipboardFallback: allowClipboardFallback,
            userAllowTerminalClipboard: allowTerminalClipboard
        )

        if let blockReason = initialDecision.blockReason {
            let acquireMs = (CFAbsoluteTimeGetCurrent() - tAcquireStart) * 1000
            return buildFailureSnapshot(
                sessionId: sessionId,
                appName: appName,
                bundleID: bundleID,
                category: initialDecision.category,
                channel: .blocked,
                axErrorCode: nil,
                acquireMs: acquireMs,
                errorHint: blockReason
            )
        }

        if pid != 0 && initialDecision.allowAX {
            axOutcome = axReader.readSelection(
                pid: pid,
                allowManualAXHint: initialDecision.allowManualAXHint
            )
        }

        // 二次检查焦点元素是否为 AXSecureTextField（如浏览器或原生密码输入框）。
        if axOutcome?.isSecureAXField == true {
            let acquireMs = (CFAbsoluteTimeGetCurrent() - tAcquireStart) * 1000
            return buildFailureSnapshot(
                sessionId: sessionId,
                appName: appName,
                bundleID: bundleID,
                category: initialDecision.category,
                channel: .blocked,
                axErrorCode: axOutcome?.axErrorCode,
                acquireMs: acquireMs,
                errorHint: "检测到当前光标位于密码框内，已拒绝取词"
            )
        }

        var rawText = axOutcome?.selectedText?.trimmingCharacters(in: .whitespacesAndNewlines)
        var channel: CaptureChannel = (rawText != nil && !(rawText?.isEmpty ?? true)) ? .axSelection : .failed

        if channel == .failed && initialDecision.allowClipboardFallback {
            let outcome = await clipboardFallback.copySelectionSafely()
            if let copied = outcome.text {
                rawText = copied
                channel = .clipboardFallback
            }
        }

        let acquireMs = (CFAbsoluteTimeGetCurrent() - tAcquireStart) * 1000

        guard let captured = rawText, !captured.isEmpty else {
            let trusted = axReader.isProcessTrusted(promptIfNeeded: false)
            let hint: String
            if !trusted {
                hint = "请在「系统设置 → 隐私与安全性 → 辅助功能」（新版系统为「系统与 App 保护覆盖」）中添加本应用"
            } else if axOutcome?.axErrorCode == -25211 {
                hint = "请在「系统设置 → 辅助功能 / 系统与 App 保护覆盖」中勾选「\(appName)」"
            } else if initialDecision.category == .terminal && !allowTerminalClipboard {
                hint = "终端已跳过模拟复制（可在菜单栏开启）"
            } else {
                hint = "未读取到选中文字"
            }
            return buildFailureSnapshot(
                sessionId: sessionId,
                appName: appName,
                bundleID: bundleID,
                category: initialDecision.category,
                channel: .failed,
                axErrorCode: axOutcome?.axErrorCode,
                acquireMs: acquireMs,
                errorHint: hint
            )
        }

        // 阶段 2：文本清洗（利用系统拼写检查器辅助验证 PDF 连字符拼接）。
        let tNormStart = CFAbsoluteTimeGetCurrent()
        let spellChecker = NSSpellChecker.shared
        let spellTag = NSSpellChecker.uniqueSpellDocumentTag()
        defer { spellChecker.closeSpellDocument(withTag: spellTag) }

        let norm = TextNormalizer.normalize(
            captured,
            appCategory: initialDecision.category,
            protectCodeTokens: initialDecision.enableCodeTokenProtection,
            isValidWord: { word in
                let range = spellChecker.checkSpelling(
                    of: word,
                    startingAt: 0,
                    language: "en",
                    wrap: false,
                    inSpellDocumentWithTag: spellTag,
                    wordCount: nil
                )
                return range.location == NSNotFound
            }
        )
        let normalizeMs = (CFAbsoluteTimeGetCurrent() - tNormStart) * 1000

        // 阶段 3：意群规则切分 + 词元还原。
        let tChunkStart = CFAbsoluteTimeGetCurrent()
        let (chunks, lemmas) = chunker.chunk(norm.normalizedText, protectedRanges: norm.protectedRanges)
        let chunkMs = (CFAbsoluteTimeGetCurrent() - tChunkStart) * 1000

        let contextLevel = determineContextLevel(
            normalized: norm.normalizedText,
            surrounding: axOutcome?.surroundingText
        )

        let hasExternalContext = !(axOutcome?.surroundingText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return CaptureSnapshot(
            sessionId: sessionId,
            appName: appName,
            bundleID: bundleID,
            appCategory: initialDecision.category,
            channel: channel,
            axErrorCode: axOutcome?.axErrorCode,
            contextLevel: contextLevel,
            didExtractExternalContext: hasExternalContext,
            surroundingContext: axOutcome?.surroundingText?.trimmingCharacters(in: .whitespacesAndNewlines),
            normalization: norm,
            chunks: chunks,
            detectedLemmas: lemmas,
            timing: CaptureTiming(acquireMs: acquireMs, normalizeMs: normalizeMs, chunkMs: chunkMs),
            selectionBounds: axOutcome?.selectionBounds,
            errorHint: nil
        )
    }

    private func determineContextLevel(normalized: String, surrounding: String?) -> ContextLevel {
        let wordCount = normalized.split { $0.isWhitespace }.count
        let sentenceEnds = normalized.filter { $0 == "." || $0 == "?" || $0 == "!" }.count
        if sentenceEnds >= 2 || wordCount >= 18 {
            return .multiSentence
        }
        if wordCount >= 4 || (surrounding != nil && !(surrounding?.isEmpty ?? true)) {
            return .sentenceWithContext
        }
        if wordCount >= 2 {
            return .phraseOnly
        }
        return .wordOnly
    }

    private func buildFailureSnapshot(
        sessionId: UInt64,
        appName: String,
        bundleID: String,
        category: AppCategory,
        channel: CaptureChannel,
        axErrorCode: Int32?,
        acquireMs: Double,
        errorHint: String
    ) -> CaptureSnapshot {
        CaptureSnapshot(
            sessionId: sessionId,
            appName: appName,
            bundleID: bundleID,
            appCategory: category,
            channel: channel,
            axErrorCode: axErrorCode,
            contextLevel: .wordOnly,
            surroundingContext: nil,
            normalization: TextNormalizationResult(
                originalText: "",
                normalizedText: "",
                operations: [],
                protectedRanges: [],
                protectedTokens: [],
                confidence: .high,
                warningMessage: nil
            ),
            chunks: [],
            detectedLemmas: [],
            timing: CaptureTiming(acquireMs: acquireMs, normalizeMs: 0, chunkMs: 0),
            selectionBounds: nil,
            errorHint: errorHint
        )
    }
}
