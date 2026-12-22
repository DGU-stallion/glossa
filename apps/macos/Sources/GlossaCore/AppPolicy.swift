import Foundation

public enum AppCategory: String, Sendable, Codable {
    case sensitiveBlocked = "敏感安全应用"
    case terminal = "终端"
    case ide = "代码编辑器"
    case pdfReader = "PDF 阅读器"
    case browser = "浏览器"
    case electron = "Electron 应用"
    case nativeCocoa = "原生通用应用"
}

public struct AppAccessDecision: Sendable, Equatable {
    public let category: AppCategory
    public let allowAX: Bool
    /// 仅在 Electron 类应用中尝试低副作用的 AXManualAccessibility，绝不全局注入 AXEnhancedUserInterface。
    public let allowManualAXHint: Bool
    public let allowClipboardFallback: Bool
    public let enableCodeTokenProtection: Bool
    public let blockReason: String?

    public init(
        category: AppCategory,
        allowAX: Bool,
        allowManualAXHint: Bool,
        allowClipboardFallback: Bool,
        enableCodeTokenProtection: Bool,
        blockReason: String?
    ) {
        self.category = category
        self.allowAX = allowAX
        self.allowManualAXHint = allowManualAXHint
        self.allowClipboardFallback = allowClipboardFallback
        self.enableCodeTokenProtection = enableCodeTokenProtection
        self.blockReason = blockReason
    }
}

/// 按前台应用 BundleID 划分安全与清洗策略；通用取词代码本身无需按软件重写。
public enum AppPolicy {
    private static let sensitiveBundles: Set<String> = [
        "com.agilebits.onepassword7",
        "com.1password.1password",
        "com.bitwarden.desktop",
        "com.apple.keychainaccess",
        "org.keepassxc.keepassxc",
        "com.dashlane.dashlanephone",
        "com.lastpass.LastPass"
    ]

    private static let terminalBundles: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "net.kovidgoyal.kitty",
        "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable",
        "org.alacritty",
        "com.github.wez.wezterm"
    ]

    private static let ideBundles: Set<String> = [
        "com.microsoft.VSCode",
        "com.microsoft.VSCodeInsiders",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.exafunction.windsurf",
        "com.apple.dt.Xcode",
        "com.jetbrains.intellij",
        "com.jetbrains.pycharm",
        "dev.zed.Zed"
    ]

    private static let pdfReaderBundles: Set<String> = [
        "com.apple.Preview",
        "com.adobe.Reader",
        "com.adobe.Acrobat.Pro",
        "com.readdle.PDFExpert-Mac",
        "org.zotero.zotero",
        "net.sourceforge.skim-app.skim"
    ]

    private static let browserBundles: Set<String> = [
        "com.apple.Safari",
        "com.google.Chrome",
        "com.microsoft.edgemac",
        "org.mozilla.firefox",
        "company.thebrowser.Browser", // Arc
        "com.brave.Browser",
        "ai.perplexity.comet"
    ]

    private static let electronBundles: Set<String> = [
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92",
        "com.tinyspeck.slackmacgap",
        "notion.id",
        "md.obsidian",
        "com.hnc.Discord",
        "com.electron.lark"
    ]

    public static func evaluate(
        bundleID: String,
        isSecureInputEnabled: Bool,
        isSecureAXField: Bool,
        userAllowClipboardFallback: Bool,
        userAllowTerminalClipboard: Bool
    ) -> AppAccessDecision {
        if sensitiveBundles.contains(bundleID) {
            return AppAccessDecision(
                category: .sensitiveBlocked,
                allowAX: false,
                allowManualAXHint: false,
                allowClipboardFallback: false,
                enableCodeTokenProtection: false,
                blockReason: "当前位于敏感安全应用内，已禁止取词与剪贴板读取"
            )
        }

        if isSecureInputEnabled || isSecureAXField {
            return AppAccessDecision(
                category: terminalBundles.contains(bundleID) ? .terminal : .nativeCocoa,
                allowAX: false,
                allowManualAXHint: false,
                allowClipboardFallback: false,
                enableCodeTokenProtection: false,
                blockReason: "检测到系统安全输入保护（密码输入态），已自动跳过取词"
            )
        }

        let category = classify(bundleID: bundleID)
        let isTerminal = (category == .terminal)
        let clipboardAllowed = userAllowClipboardFallback && (!isTerminal || userAllowTerminalClipboard)

        return AppAccessDecision(
            category: category,
            allowAX: true,
            allowManualAXHint: electronBundles.contains(bundleID),
            allowClipboardFallback: clipboardAllowed,
            enableCodeTokenProtection: (category == .ide || category == .terminal || category == .browser),
            blockReason: nil
        )
    }

    public static func classify(bundleID: String) -> AppCategory {
        if sensitiveBundles.contains(bundleID) { return .sensitiveBlocked }
        if terminalBundles.contains(bundleID) { return .terminal }
        if ideBundles.contains(bundleID) { return .ide }
        if pdfReaderBundles.contains(bundleID) { return .pdfReader }
        if browserBundles.contains(bundleID) { return .browser }
        if electronBundles.contains(bundleID) { return .electron }
        return .nativeCocoa
    }
}
