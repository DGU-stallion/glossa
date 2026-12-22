import AppKit
import CoreGraphics
import Foundation

public struct ClipboardCopyOutcome: Sendable {
    public let text: String?
    public let diagnosticNote: String
}

/// 安全的剪贴板模拟复制兜底：
/// 1. 使用独立 CGEventSource 并显式设置纯 Cmd 标志位，防止用户残留的 Option/Control 键串扰；
/// 2. 备份仅限轻量类型（单类型 <= 2MB），跳过重型懒加载/文件引用避免卡死；
/// 3. 恢复前校验 changeCount，防止覆盖用户的并发复制内容。
@MainActor
public final class ClipboardFallback {
    private let maxBackupBytesPerType = 2 * 1024 * 1024
    private let maxBackupTotalBytes = 5 * 1024 * 1024

    public init() {}

    public func copySelectionSafely() async -> ClipboardCopyOutcome {
        let canPostEvents = CGPreflightPostEventAccess()
        if !canPostEvents {
            _ = CGRequestPostEventAccess()
        }

        let pasteboard = NSPasteboard.general
        let initialCount = pasteboard.changeCount
        let backup = snapshotLightweightItems(from: pasteboard)

        // 稍微等用户刚按下的修饰键回落，避免 WindowServer 将物理 Option 与合成 Cmd 混叠。
        try? await Task.sleep(for: .milliseconds(35))

        guard postCleanCommandC() else {
            return ClipboardCopyOutcome(
                text: nil,
                diagnosticNote: "剪贴板兜底：CGEvent 创建失败（postEventAccess=\(canPostEvents)）"
            )
        }

        var observedCopyCount: Int?
        var copiedText: String?

        for _ in 0..<35 {
            try? await Task.sleep(for: .milliseconds(10))
            let currentCount = pasteboard.changeCount
            if currentCount != initialCount {
                observedCopyCount = currentCount
                copiedText = pasteboard.string(forType: .string)
                break
            }
        }

        if let expectedCount = observedCopyCount, pasteboard.changeCount == expectedCount {
            restore(backup: backup, to: pasteboard)
        }

        guard let observedCopyCount else {
            return ClipboardCopyOutcome(
                text: nil,
                diagnosticNote: "剪贴板兜底：changeCount 未变化（\(initialCount)→\(pasteboard.changeCount), postEventAccess=\(canPostEvents)）"
            )
        }

        guard let copiedText, !copiedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ClipboardCopyOutcome(
                text: nil,
                diagnosticNote: "剪贴板兜底：changeCount 已变化（\(initialCount)→\(observedCopyCount)），但未读到文本"
            )
        }

        return ClipboardCopyOutcome(
            text: copiedText,
            diagnosticNote: "剪贴板兜底成功（\(initialCount)→\(observedCopyCount)）"
        )
    }

    private struct SavedPasteboardItem {
        let entries: [(NSPasteboard.PasteboardType, Data)]
    }

    private func snapshotLightweightItems(from pasteboard: NSPasteboard) -> [SavedPasteboardItem] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        var totalBytes = 0
        var saved: [SavedPasteboardItem] = []

        let safeTextualTypes: Set<NSPasteboard.PasteboardType> = [
            .string,
            .rtf,
            .html,
            NSPasteboard.PasteboardType("public.utf8-plain-text"),
            NSPasteboard.PasteboardType("public.utf16-external-plain-text")
        ]

        for item in items {
            var entries: [(NSPasteboard.PasteboardType, Data)] = []
            for type in item.types {
                if type.rawValue.contains("file-url") || type.rawValue.contains("promised") {
                    continue
                }
                guard safeTextualTypes.contains(type) || type.rawValue.hasPrefix("public.") else {
                    continue
                }
                if let data = item.data(forType: type),
                   data.count <= maxBackupBytesPerType,
                   totalBytes + data.count <= maxBackupTotalBytes {
                    entries.append((type, data))
                    totalBytes += data.count
                }
            }
            if !entries.isEmpty {
                saved.append(SavedPasteboardItem(entries: entries))
            }
        }
        return saved
    }

    private func restore(backup: [SavedPasteboardItem], to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !backup.isEmpty else { return }
        let items: [NSPasteboardItem] = backup.map { saved in
            let item = NSPasteboardItem()
            for (type, data) in saved.entries {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(items)
    }

    private func postCleanCommandC() -> Bool {
        // 使用 .privateState 独立事件源，并在 .cgSessionEventTap 下发纯 Cmd+C，避免残留物理修饰键干扰。
        guard let source = CGEventSource(stateID: .privateState) else { return false }
        let cKeyCode: CGKeyCode = 8

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: cKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: cKeyCode, keyDown: false) else {
            return false
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cgSessionEventTap)
        keyUp.post(tap: .cgSessionEventTap)
        return true
    }
}
