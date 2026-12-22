import AppKit
import ApplicationServices
import GlossaCore
import Foundation

public struct AXReadOutcome: Sendable {
    public let selectedText: String?
    public let surroundingText: String?
    public let selectionBounds: CGRect?
    public let isSecureAXField: Bool
    public let axErrorCode: Int32
}

/// 负责从目标应用的 AXUIElement 读取当前选区、所在句上下文及屏幕矩形。
/// 对所有跨进程 AX 调用设置 120ms 超时，防止无响应应用拖死主工具。
public final class AccessibilityReader: @unchecked Sendable {
    private let axTimeoutSeconds: Float = 0.12
    private var hintedPIDs: Set<pid_t> = []
    private let lock = NSLock()

    public init() {}

    public func isProcessTrusted(promptIfNeeded: Bool) -> Bool {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: promptIfNeeded] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    public func readSelection(
        pid: pid_t,
        allowManualAXHint: Bool
    ) -> AXReadOutcome {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, axTimeoutSeconds)

        if allowManualAXHint {
            applyManualAXHintOnce(pid: pid, appElement: appElement)
        }

        var focusedRef: CFTypeRef?
        let focusErr = AXUIElementCopyAttributeValue(
            appElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        )
        guard focusErr == .success,
              let focusedRaw = focusedRef,
              CFGetTypeID(focusedRaw) == AXUIElementGetTypeID() else {
            return AXReadOutcome(
                selectedText: nil,
                surroundingText: nil,
                selectionBounds: nil,
                isSecureAXField: false,
                axErrorCode: focusErr.rawValue
            )
        }

        let focusedElement = focusedRaw as! AXUIElement
        AXUIElementSetMessagingTimeout(focusedElement, axTimeoutSeconds)

        if isSecureField(focusedElement) {
            return AXReadOutcome(
                selectedText: nil,
                surroundingText: nil,
                selectionBounds: nil,
                isSecureAXField: true,
                axErrorCode: AXError.success.rawValue
            )
        }

        var selectedRef: CFTypeRef?
        let selErr = AXUIElementCopyAttributeValue(
            focusedElement,
            kAXSelectedTextAttribute as CFString,
            &selectedRef
        )

        let selectedText = (selectedRef as? String)
        var selectedRangeValue: CFRange?
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            focusedElement,
            kAXSelectedTextRangeAttribute as CFString,
            &rangeRef
        ) == .success,
           let rangeRef,
           CFGetTypeID(rangeRef) == AXValueGetTypeID() {
            var cfRange = CFRange()
            if AXValueGetValue(rangeRef as! AXValue, .cfRange, &cfRange) {
                selectedRangeValue = cfRange
            }
        }

        var boundsCocoa: CGRect?
        if let rangeRef {
            var boundsRef: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                focusedElement,
                kAXBoundsForRangeParameterizedAttribute as CFString,
                rangeRef,
                &boundsRef
            ) == .success,
               let boundsRef,
               CFGetTypeID(boundsRef) == AXValueGetTypeID() {
                var axRect = CGRect.zero
                if AXValueGetValue(boundsRef as! AXValue, .cgRect, &axRect), !axRect.isEmpty {
                    let primaryHeight = NSScreen.screens.first?.frame.height ?? 900
                    boundsCocoa = ScreenGeometry.cocoaRectFromAX(
                        axRect: axRect,
                        primaryScreenHeight: primaryHeight
                    )
                }
            }
        }

        let surrounding = extractSurroundingSentence(
            element: focusedElement,
            selectedRange: selectedRangeValue,
            selectedText: selectedText
        )

        return AXReadOutcome(
            selectedText: selectedText,
            surroundingText: surrounding,
            selectionBounds: boundsCocoa,
            isSecureAXField: false,
            axErrorCode: selErr.rawValue
        )
    }

    private func applyManualAXHintOnce(pid: pid_t, appElement: AXUIElement) {
        lock.lock()
        // 清理已退出进程并防止 PID 复用跳过提示或集合无限增长。
        if hintedPIDs.count > 64 {
            let alive = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
            hintedPIDs.formIntersection(alive)
        }
        let alreadyHinted = hintedPIDs.contains(pid)
        if !alreadyHinted {
            hintedPIDs.insert(pid)
        }
        lock.unlock()
        guard !alreadyHinted else { return }

        // 仅尝试 Electron 低副作用开关，避免使用会破坏窗口管理器的 AXEnhancedUserInterface。
        AXUIElementSetAttributeValue(
            appElement,
            "AXManualAccessibility" as CFString,
            kCFBooleanTrue
        )
    }

    private func isSecureField(_ element: AXUIElement) -> Bool {
        var roleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success,
           let role = roleRef as? String,
           role == "AXSecureTextField" {
            return true
        }
        var subroleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef) == .success,
           let subrole = subroleRef as? String,
           subrole == "AXSecureTextField" {
            return true
        }
        return false
    }

    private func extractSurroundingSentence(
        element: AXUIElement,
        selectedRange: CFRange?,
        selectedText: String?
    ) -> String? {
        guard let selectedRange, let selectedText, !selectedText.isEmpty else {
            return nil
        }

        // 先尝试带边界的轻量参数化读取，避免大型文档一次性拉取整篇 kAXValueAttribute。
        let windowStart = max(0, selectedRange.location - 220)
        let windowLength = (selectedRange.location - windowStart) + selectedRange.length + 220
        var contextRange = CFRange(location: windowStart, length: windowLength)
        if let paramRange = AXValueCreate(.cfRange, &contextRange) {
            var strRef: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                element,
                kAXStringForRangeParameterizedAttribute as CFString,
                paramRange,
                &strRef
            ) == .success, let snippet = strRef as? String, !snippet.isEmpty {
                return snippet
            }
        }

        var valueRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
           let fullValue = valueRef as? String, !fullValue.isEmpty {
            let ns = fullValue as NSString
            let safeStart = min(max(0, selectedRange.location - 220), ns.length)
            let safeEnd = min(ns.length, selectedRange.location + selectedRange.length + 220)
            if safeEnd > safeStart {
                return ns.substring(with: NSRange(location: safeStart, length: safeEnd - safeStart))
            }
        }
        return nil
    }
}
