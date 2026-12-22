import Carbon
import Foundation

public enum TriggerShortcutPreset: String, CaseIterable, Identifiable, Sendable {
    case optionD = "⌥ D"
    case optionSpace = "⌥ Space"
    case controlOptionSpace = "⌃ ⌥ Space"

    public var id: String { rawValue }

    var keyCode: UInt32 {
        switch self {
        case .optionD: return UInt32(kVK_ANSI_D)
        case .optionSpace, .controlOptionSpace: return UInt32(kVK_Space)
        }
    }

    var modifiers: UInt32 {
        switch self {
        case .optionD, .optionSpace: return UInt32(optionKey)
        case .controlOptionSpace: return UInt32(controlKey | optionKey)
        }
    }
}

/// 使用 Carbon RegisterEventHotKey 注册全局热键，无需额外申请 Input Monitoring 权限。
@MainActor
public final class HotkeyManager {
    private static let signature: OSType = 0x474C5330 // 'GLS0'
    private static let triggerID: UInt32 = 1
    private static let escapeID: UInt32 = 2
    private static let tabID: UInt32 = 3

    nonisolated(unsafe) private var eventHandlerRef: EventHandlerRef?
    nonisolated(unsafe) private var triggerHotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var escapeHotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var tabHotKeyRef: EventHotKeyRef?

    public var onTrigger: (() -> Void)?
    public var onEscape: (() -> Void)?
    public var onTab: (() -> Void)?

    public init() {
        installHandler()
    }

    deinit {
        if let triggerHotKeyRef { UnregisterEventHotKey(triggerHotKeyRef) }
        if let escapeHotKeyRef { UnregisterEventHotKey(escapeHotKeyRef) }
        if let tabHotKeyRef { UnregisterEventHotKey(tabHotKeyRef) }
        if let eventHandlerRef { RemoveEventHandler(eventHandlerRef) }
    }

    @discardableResult
    public func registerTrigger(_ preset: TriggerShortcutPreset) -> Bool {
        if let triggerHotKeyRef {
            UnregisterEventHotKey(triggerHotKeyRef)
            self.triggerHotKeyRef = nil
        }
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: Self.triggerID)
        let status = RegisterEventHotKey(
            preset.keyCode,
            preset.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            self.triggerHotKeyRef = ref
            return true
        }
        return false
    }

    /// 仅在悬浮窗可见期间临时拦截 Esc 和 Tab，防止按 Tab 误向 VS Code 等原软件输入制表符。
    public func setPanelKeysActive(_ active: Bool) {
        if !active {
            if let escapeHotKeyRef {
                UnregisterEventHotKey(escapeHotKeyRef)
                self.escapeHotKeyRef = nil
            }
            if let tabHotKeyRef {
                UnregisterEventHotKey(tabHotKeyRef)
                self.tabHotKeyRef = nil
            }
            return
        }

        if escapeHotKeyRef == nil {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: Self.escapeID)
            if RegisterEventHotKey(UInt32(kVK_Escape), 0, id, GetApplicationEventTarget(), 0, &ref) == noErr {
                escapeHotKeyRef = ref
            }
        }
        if tabHotKeyRef == nil {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: Self.tabID)
            if RegisterEventHotKey(UInt32(kVK_Tab), 0, id, GetApplicationEventTarget(), 0, &ref) == noErr {
                tabHotKeyRef = ref
            }
        }
    }

    private func installHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr, hotKeyID.signature == HotkeyManager.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                let id = hotKeyID.id
                DispatchQueue.main.async {
                    switch id {
                    case HotkeyManager.triggerID:
                        manager.onTrigger?()
                    case HotkeyManager.escapeID:
                        manager.onEscape?()
                    case HotkeyManager.tabID:
                        manager.onTab?()
                    default:
                        break
                    }
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )
    }
}
