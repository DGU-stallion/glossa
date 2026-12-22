import AppKit
import Carbon
import Foundation

public struct CustomHotkey: Codable, Equatable, Sendable {
    public let keyCode: UInt32
    public let modifiers: UInt32
    public let displayName: String

    public static let optionD = CustomHotkey(
        keyCode: UInt32(kVK_ANSI_D),
        modifiers: UInt32(optionKey),
        displayName: "⌥ D"
    )
    public static let optionSpace = CustomHotkey(
        keyCode: UInt32(kVK_Space),
        modifiers: UInt32(optionKey),
        displayName: "⌥ Space"
    )
    public static let controlOptionSpace = CustomHotkey(
        keyCode: UInt32(kVK_Space),
        modifiers: UInt32(controlKey | optionKey),
        displayName: "⌃ ⌥ Space"
    )

    public init(keyCode: UInt32, modifiers: UInt32, displayName: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.displayName = displayName
    }

    public static func fromLegacyPreset(_ raw: String) -> CustomHotkey? {
        switch raw {
        case "⌥ D": return .optionD
        case "⌥ Space": return .optionSpace
        case "⌃ ⌥ Space": return .controlOptionSpace
        default: return nil
        }
    }

    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }

    public static func formatDisplay(keyCode: UInt32, modifiers: UInt32, fallbackChars: String? = nil) -> String {
        var parts: [String] = []
        if modifiers & UInt32(controlKey) != 0 { parts.append("⌃") }
        if modifiers & UInt32(optionKey) != 0 { parts.append("⌥") }
        if modifiers & UInt32(shiftKey) != 0 { parts.append("⇧") }
        if modifiers & UInt32(cmdKey) != 0 { parts.append("⌘") }
        parts.append(keyLabel(for: keyCode, fallbackChars: fallbackChars))
        return parts.joined(separator: " ")
    }

    private static func keyLabel(for keyCode: UInt32, fallbackChars: String?) -> String {
        switch Int(keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "Return"
        case kVK_Tab: return "Tab"
        case kVK_Delete: return "Delete"
        case kVK_Escape: return "Esc"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default:
            if let ch = fallbackChars?.trimmingCharacters(in: .whitespacesAndNewlines), !ch.isEmpty {
                return ch.uppercased()
            }
            return "Key(\(keyCode))"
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

    public private(set) var currentHotkey: CustomHotkey?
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

    /// 先尝试注册新热键；仅在成功后才注销旧热键，避免冲突时丢失原有可用快捷键。
    @discardableResult
    public func registerTrigger(_ hotkey: CustomHotkey) -> OSStatus {
        var newRef: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: Self.triggerID)

        if let currentHotkey, currentHotkey == hotkey, triggerHotKeyRef != nil {
            return noErr
        }

        let status = RegisterEventHotKey(
            hotkey.keyCode,
            hotkey.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &newRef
        )
        guard status == noErr else {
            return status
        }

        if let triggerHotKeyRef {
            UnregisterEventHotKey(triggerHotKeyRef)
        }
        self.triggerHotKeyRef = newRef
        self.currentHotkey = hotkey
        return noErr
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
