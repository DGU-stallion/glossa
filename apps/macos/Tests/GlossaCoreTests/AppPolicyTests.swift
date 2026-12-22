import Testing
@testable import GlossaCore

@Suite("AppPolicy 应用安全与权限策略")
struct AppPolicyTests {
    @Test("敏感密码管理软件一律禁止 AX 取词与剪贴板兜底")
    func blocksSensitivePasswordApps() {
        let decision = AppPolicy.evaluate(
            bundleID: "com.1password.1password",
            isSecureInputEnabled: false,
            isSecureAXField: false,
            userAllowClipboardFallback: true,
            userAllowTerminalClipboard: true
        )
        #expect(decision.category == .sensitiveBlocked)
        #expect(decision.allowAX == false)
        #expect(decision.allowClipboardFallback == false)
        #expect(decision.blockReason != nil)
    }

    @Test("系统处于安全密码输入态时无论前景是什么应用都立即拦截")
    func blocksWhenSecureInputEnabled() {
        let decision = AppPolicy.evaluate(
            bundleID: "com.apple.Terminal",
            isSecureInputEnabled: true,
            isSecureAXField: false,
            userAllowClipboardFallback: true,
            userAllowTerminalClipboard: true
        )
        #expect(decision.allowAX == false)
        #expect(decision.allowClipboardFallback == false)
        #expect(decision.blockReason != nil)
    }

    @Test("终端类应用默认关闭剪贴板模拟复制，除非用户显式允许")
    func protectsTerminalsByDefault() {
        let defaultDecision = AppPolicy.evaluate(
            bundleID: "com.googlecode.iterm2",
            isSecureInputEnabled: false,
            isSecureAXField: false,
            userAllowClipboardFallback: true,
            userAllowTerminalClipboard: false
        )
        #expect(defaultDecision.category == .terminal)
        #expect(defaultDecision.allowAX == true)
        #expect(defaultDecision.allowClipboardFallback == false)

        let optedInDecision = AppPolicy.evaluate(
            bundleID: "com.googlecode.iterm2",
            isSecureInputEnabled: false,
            isSecureAXField: false,
            userAllowClipboardFallback: true,
            userAllowTerminalClipboard: true
        )
        #expect(optedInDecision.allowClipboardFallback == true)
    }

    @Test("Electron 应用仅允许低副作用 AXManualAccessibility，通用应用保持关闭")
    func enablesManualAXHintOnlyForElectron() {
        let vsCode = AppPolicy.evaluate(
            bundleID: "com.microsoft.VSCode",
            isSecureInputEnabled: false,
            isSecureAXField: false,
            userAllowClipboardFallback: true,
            userAllowTerminalClipboard: false
        )
        let preview = AppPolicy.evaluate(
            bundleID: "com.apple.Preview",
            isSecureInputEnabled: false,
            isSecureAXField: false,
            userAllowClipboardFallback: true,
            userAllowTerminalClipboard: false
        )
        #expect(vsCode.allowManualAXHint == true)
        #expect(vsCode.enableCodeTokenProtection == true)
        #expect(preview.allowManualAXHint == false)
        #expect(preview.category == .pdfReader)
    }
}
