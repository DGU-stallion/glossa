import Foundation
#if canImport(Translation)
import Translation
#endif

public enum TranslationPackStatus: String, Sendable {
    case ready = "已就绪"
    case needsDownload = "未下载离线包"
    case unsupportedOS = "系统版本过低"
    case unsupportedPair = "不支持"
}

public enum TranslationAvailabilityProbe {
    public static func checkEnglishToSimplifiedChinese() async -> TranslationPackStatus {
        #if canImport(Translation)
        if #available(macOS 26.4, *) {
            let availability = LanguageAvailability(preferredStrategy: .lowLatency)
            let status = await availability.status(
                from: Locale.Language(identifier: "en"),
                to: Locale.Language(identifier: "zh-Hans")
            )
            return mapStatus(status)
        } else if #available(macOS 15.0, *) {
            let availability = LanguageAvailability()
            let status = await availability.status(
                from: Locale.Language(identifier: "en"),
                to: Locale.Language(identifier: "zh-Hans")
            )
            return mapStatus(status)
        }
        #endif
        return .unsupportedOS
    }

    /// 绕开 SwiftUI View 的 .translationTask() 生命周期限制，避免在非激活 NSPanel 内抢焦点。
    public static func translateHeadlessIfReady(_ text: String) async throws -> String? {
        #if canImport(Translation)
        let source = Locale.Language(identifier: "en")
        let target = Locale.Language(identifier: "zh-Hans")

        if #available(macOS 26.4, *) {
            let session = TranslationSession(
                installedSource: source,
                target: target,
                preferredStrategy: .lowLatency
            )
            let response = try await session.translate(text)
            return response.targetText
        } else if #available(macOS 26.0, *) {
            let session = TranslationSession(installedSource: source, target: target)
            let response = try await session.translate(text)
            return response.targetText
        }
        #endif
        return nil
    }

    #if canImport(Translation)
    @available(macOS 15.0, *)
    private static func mapStatus(_ status: LanguageAvailability.Status) -> TranslationPackStatus {
        switch status {
        case .installed:
            return .ready
        case .supported:
            return .needsDownload
        case .unsupported:
            return .unsupportedPair
        @unknown default:
            return .unsupportedPair
        }
    }
    #endif
}
