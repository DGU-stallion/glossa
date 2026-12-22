import GlossaCore
import Foundation

public struct AppDiagnosticSummary: Identifiable, Sendable {
    public var id: String { bundleID }
    public let bundleID: String
    public let appName: String
    public let totalCount: Int
    public let axCount: Int
    public let clipboardCount: Int
    public let failedCount: Int
    public let contextRichCount: Int
    public let medianTotalMs: Double
}

@MainActor
public final class DiagnosticsStore: ObservableObject {
    @Published public private(set) var records: [CaptureSnapshot] = []
    @Published public var isAXTrusted = false
    @Published public var translationStatus: TranslationPackStatus = .unsupportedOS
    private let maxRecords = 200

    public init() {}

    public func append(_ snapshot: CaptureSnapshot) {
        records.insert(snapshot, at: 0)
        if records.count > maxRecords {
            records.removeLast(records.count - maxRecords)
        }
    }

    public func clear() {
        records.removeAll()
    }

    public func summariesByApp() -> [AppDiagnosticSummary] {
        let grouped = Dictionary(grouping: records, by: \.bundleID)
        return grouped.map { bundleID, items in
            let appName = items.first?.appName ?? bundleID
            let axCount = items.filter { $0.channel == .axSelection }.count
            let clipCount = items.filter { $0.channel == .clipboardFallback }.count
            let failCount = items.filter { $0.channel == .failed || $0.channel == .blocked }.count
            let ctxCount = items.filter { $0.didExtractExternalContext }.count
            let sortedMs = items.map(\.timing.totalLocalMs).sorted()
            let median = sortedMs.isEmpty ? 0 : sortedMs[sortedMs.count / 2]
            return AppDiagnosticSummary(
                bundleID: bundleID,
                appName: appName,
                totalCount: items.count,
                axCount: axCount,
                clipboardCount: clipCount,
                failedCount: failCount,
                contextRichCount: ctxCount,
                medianTotalMs: median
            )
        }
        .sorted { $0.totalCount > $1.totalCount }
    }

    public func exportMarkdownReport() -> String {
        var lines: [String] = [
            "# Glossa 跨应用取词实测报告",
            "",
            "总触发次数：\(records.count)",
            "",
            "| 应用 | BundleID | 总次数 | AX 直取 | 剪贴板兜底 | 失败/拦截 | 含句上下文 | 中位本地耗时 |",
            "|---|---|---|---|---|---|---|---|"
        ]
        for s in summariesByApp() {
            lines.append(
                "| \(s.appName) | `\(s.bundleID)` | \(s.totalCount) | \(s.axCount) | \(s.clipboardCount) | \(s.failedCount) | \(s.contextRichCount) | \(String(format: "%.1fms", s.medianTotalMs)) |"
            )
        }
        return lines.joined(separator: "\n")
    }
}
