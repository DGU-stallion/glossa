import AppKit
import Carbon
import Foundation
import GlossaCore
import ServiceManagement
import SwiftUI

public enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "常规"
    case translation = "翻译"
    case ai = "AI 模型"

    public var id: String { rawValue }
    public var iconName: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .translation: return "globe"
        case .ai: return "sparkles"
        }
    }
}

public struct AIProviderProfile: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var baseURL: String
    public var apiKey: String
    public var model: String
    public var isBuiltIn: Bool

    public init(
        id: String,
        name: String,
        baseURL: String,
        apiKey: String,
        model: String,
        isBuiltIn: Bool
    ) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.isBuiltIn = isBuiltIn
    }

    public var isConfigured: Bool {
        !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var asConfig: AIProviderConfig {
        AIProviderConfig(baseURL: baseURL, apiKey: apiKey, model: model)
    }
}

@MainActor
public final class SettingsStore: ObservableObject {
    public static let googleAIStudioID = "google-ai-studio"
    private static let launchAtLoginApprovalMessage = "请在「系统设置 → 通用 → 登录项」中允许 Glossa"

    private let defaults: UserDefaults
    private let translationModeKey = "glossa.translation.mode"
    private let shortcutKey = "glossa.capture.shortcut"
    private let customHotkeyKey = "glossa.capture.customHotkey.v1"
    private let clipboardFallbackKey = "glossa.capture.clipboardFallback"
    private let terminalClipboardKey = "glossa.capture.terminalClipboard"
    private let launchAtLoginKey = "glossa.general.launchAtLogin"
    private let panelOpacityKey = "glossa.ui.panelOpacity"
    private let speechEngineKey = "glossa.speech.engine"
    private let speechAccentKey = "glossa.speech.accent"
    private let googleTTSModelKey = "glossa.speech.googleTTSModel"
    private let providersKey = "glossa.ai.providers.v1"
    private let activeProviderIDKey = "glossa.ai.activeProviderID"
    private var isSyncingLaunchAtLogin = false
    private var testTokensByProvider: [String: UUID] = [:]

    // Ad-hoc 签名每次重编译都会改变 CDHash，使用 UserDefaults 避免 Keychain 反复弹系统密码框。
    @Published public var selectedTab: SettingsTab = .general

    @Published public var translationMode: TranslationEngineMode {
        didSet {
            defaults.set(translationMode.rawValue, forKey: translationModeKey)
            onSettingsChanged?()
        }
    }

    @Published public var triggerHotkey: CustomHotkey = .optionD
    @Published public var isRecordingHotkey = false
    @Published public var hotkeyConflictMessage: String?

    @Published public var allowClipboardFallback: Bool {
        didSet {
            defaults.set(allowClipboardFallback, forKey: clipboardFallbackKey)
            onSettingsChanged?()
        }
    }

    @Published public var allowTerminalClipboard: Bool {
        didSet {
            defaults.set(allowTerminalClipboard, forKey: terminalClipboardKey)
            onSettingsChanged?()
        }
    }

    @Published public var launchAtLogin: Bool {
        didSet {
            guard !isSyncingLaunchAtLogin, launchAtLogin != oldValue else { return }
            applyLaunchAtLoginChange(enabled: launchAtLogin)
        }
    }

    @Published public var launchAtLoginStatus: String?

    @Published public var panelOpacity: Double {
        didSet {
            let clamped = min(max(panelOpacity, 0.78), 1.0)
            if clamped != panelOpacity {
                panelOpacity = clamped
                return
            }
            defaults.set(clamped, forKey: panelOpacityKey)
            onSettingsChanged?()
        }
    }

    @Published public var speechEngine: SpeechEngineMode {
        didSet {
            defaults.set(speechEngine.rawValue, forKey: speechEngineKey)
            onSettingsChanged?()
        }
    }

    @Published public var speechAccent: SpeechAccent {
        didSet {
            defaults.set(speechAccent.rawValue, forKey: speechAccentKey)
            onSettingsChanged?()
        }
    }

    @Published public var googleTTSModel: String {
        didSet {
            defaults.set(googleTTSModel, forKey: googleTTSModelKey)
            onSettingsChanged?()
        }
    }

    @Published public var providers: [AIProviderProfile] {
        didSet { persistProviders() }
    }

    @Published public var activeProviderID: String {
        didSet {
            defaults.set(activeProviderID, forKey: activeProviderIDKey)
            onSettingsChanged?()
        }
    }

    @Published public var editingProviderID: String = SettingsStore.googleAIStudioID
    @Published public var isAPIKeyVisible = false
    @Published public var testingProviderIDs: Set<String> = []
    @Published public var testStatusByProvider: [String: (succeeded: Bool, message: String)] = [:]

    @Published public var isAXTrusted = false
    @Published public var appleTranslationStatus: TranslationPackStatus = .unsupportedOS
    @Published public var isDictionarySQLiteLoaded = false

    public var onShortcutChanged: ((CustomHotkey) -> OSStatus)?
    public var onSettingsChanged: (() -> Void)?
    public var onOpenAccessibilitySettings: (() -> Void)?
    public var onRefreshPermissions: (() -> Void)?
    public var onOpenDiagnostics: (() -> Void)?

    public static let defaultProviders: [AIProviderProfile] = [
        AIProviderProfile(
            id: SettingsStore.googleAIStudioID,
            name: "Google AI Studio",
            baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
            apiKey: "",
            model: "gemini-2.5-flash",
            isBuiltIn: true
        ),
        AIProviderProfile(
            id: "deepseek",
            name: "DeepSeek",
            baseURL: "https://api.deepseek.com/v1",
            apiKey: "",
            model: "deepseek-chat",
            isBuiltIn: true
        ),
        AIProviderProfile(
            id: "openai",
            name: "OpenAI",
            baseURL: "https://api.openai.com/v1",
            apiKey: "",
            model: "gpt-4o-mini",
            isBuiltIn: true
        )
    ]

    public var activeProvider: AIProviderProfile? {
        providers.first { $0.id == activeProviderID }
    }

    public var providerConfig: AIProviderConfig {
        activeProvider?.asConfig ?? AIProviderConfig(baseURL: "", apiKey: "", model: "")
    }

    public var googleAPIKey: String {
        providers
            .first { $0.id == Self.googleAIStudioID }?
            .apiKey
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    public var editingProviderIndex: Int? {
        providers.firstIndex { $0.id == editingProviderID }
    }

    public var editingProvider: AIProviderProfile? {
        editingProviderIndex.map { providers[$0] }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let legacy = UserDefaults(suiteName: "dev.chunkly.stage0")

        let savedMode = defaults.string(forKey: translationModeKey)
            ?? legacy?.string(forKey: "chunkly.translation.mode")
        translationMode = savedMode.flatMap(TranslationEngineMode.init(rawValue:)) ?? .auto

        if let data = defaults.data(forKey: customHotkeyKey),
           let decoded = try? JSONDecoder().decode(CustomHotkey.self, from: data) {
            triggerHotkey = decoded
        } else if let savedShortcut = defaults.string(forKey: shortcutKey),
                  let migrated = CustomHotkey.fromLegacyPreset(savedShortcut) {
            triggerHotkey = migrated
        } else {
            triggerHotkey = .optionD
        }

        if defaults.object(forKey: clipboardFallbackKey) != nil {
            allowClipboardFallback = defaults.bool(forKey: clipboardFallbackKey)
        } else {
            allowClipboardFallback = true
        }
        allowTerminalClipboard = defaults.bool(forKey: terminalClipboardKey)

        launchAtLogin = false
        launchAtLoginStatus = nil

        if defaults.object(forKey: panelOpacityKey) != nil {
            panelOpacity = min(max(defaults.double(forKey: panelOpacityKey), 0.78), 1.0)
        } else {
            panelOpacity = 1.0
        }

        let savedSpeechEngine = defaults.string(forKey: speechEngineKey)
        speechEngine = savedSpeechEngine.flatMap(SpeechEngineMode.init(rawValue:)) ?? .system

        let savedSpeechAccent = defaults.string(forKey: speechAccentKey)
        speechAccent = savedSpeechAccent.flatMap(SpeechAccent.init(rawValue:)) ?? .us

        let savedTTSModel = defaults.string(forKey: googleTTSModelKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        googleTTSModel = (savedTTSModel?.isEmpty == false) ? savedTTSModel! : "gemini-2.5-flash-preview-tts"

        var loadedProviders: [AIProviderProfile]
        if let data = defaults.data(forKey: providersKey),
           let decoded = try? JSONDecoder().decode([AIProviderProfile].self, from: data),
           !decoded.isEmpty {
            loadedProviders = decoded
        } else {
            loadedProviders = Self.defaultProviders
            // 一次性迁移旧版单槽位配置至对应供应商档案。
            let oldURL = (defaults.string(forKey: "glossa.ai.baseURL")
                ?? legacy?.string(forKey: "chunkly.ai.baseURL")
                ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let oldKey = (defaults.string(forKey: "glossa.ai.apiKey")
                ?? legacy?.string(forKey: "chunkly.ai.apiKey")
                ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let oldModel = (defaults.string(forKey: "glossa.ai.model")
                ?? legacy?.string(forKey: "chunkly.ai.model")
                ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            if !oldURL.isEmpty && !oldURL.localizedCaseInsensitiveContains("commandcode") && !oldKey.isEmpty {
                let norm = oldURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if norm.contains("generativelanguage.googleapis.com") {
                    loadedProviders[0].apiKey = oldKey
                    if !oldModel.isEmpty { loadedProviders[0].model = oldModel }
                } else if norm.contains("api.deepseek.com") {
                    loadedProviders[1].apiKey = oldKey
                    if !oldModel.isEmpty { loadedProviders[1].model = oldModel }
                } else if norm.contains("api.openai.com") {
                    loadedProviders[2].apiKey = oldKey
                    if !oldModel.isEmpty { loadedProviders[2].model = oldModel }
                } else {
                    loadedProviders.append(AIProviderProfile(
                        id: "custom-migrated",
                        name: "自定义接口",
                        baseURL: oldURL,
                        apiKey: oldKey,
                        model: oldModel,
                        isBuiltIn: false
                    ))
                }
            }
        }

        providers = loadedProviders
        let savedActive = defaults.string(forKey: activeProviderIDKey)
        if let savedActive, loadedProviders.contains(where: { $0.id == savedActive }) {
            activeProviderID = savedActive
        } else if let firstConfigured = loadedProviders.first(where: \.isConfigured) {
            activeProviderID = firstConfigured.id
        } else {
            activeProviderID = loadedProviders[0].id
        }
        editingProviderID = activeProviderID
        refreshLaunchAtLoginStatus()
    }

    public func addCustomProvider() {
        let id = "custom-\(UUID().uuidString.prefix(8).lowercased())"
        let customCount = providers.filter { !$0.isBuiltIn }.count + 1
        let profile = AIProviderProfile(
            id: id,
            name: "自定义 \(customCount)",
            baseURL: "",
            apiKey: "",
            model: "",
            isBuiltIn: false
        )
        providers.append(profile)
        editingProviderID = id
    }

    public func removeCustomProvider(id: String) {
        guard let idx = providers.firstIndex(where: { $0.id == id && !$0.isBuiltIn }) else { return }
        providers.remove(at: idx)
        invalidateTest(for: id)
        if activeProviderID == id, let fallback = providers.first {
            activeProviderID = fallback.id
        }
        if editingProviderID == id, let fallback = providers.first {
            editingProviderID = fallback.id
        }
    }

    private var hotkeyMonitor: Any?

    public func startRecordingHotkey() {
        stopRecordingHotkey()
        isRecordingHotkey = true
        hotkeyConflictMessage = nil
        hotkeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let keyCode = UInt32(event.keyCode)
            let mods = CustomHotkey.carbonModifiers(from: event.modifierFlags)

            // 单独按 Esc 取消录制，不误改快捷键。
            if Int(keyCode) == kVK_Escape && mods == 0 {
                Task { @MainActor in self.stopRecordingHotkey() }
                return nil
            }

            // 必须包含至少一个主要修饰键（⌘ / ⌥ / ⌃），防止误劫持普通打字键。
            let requiredMask = UInt32(cmdKey | optionKey | controlKey)
            guard (mods & requiredMask) != 0 else {
                Task { @MainActor in
                    self.hotkeyConflictMessage = "请至少搭配 ⌘、⌥ 或 ⌃ 中的一个修饰键"
                }
                return nil
            }

            let display = CustomHotkey.formatDisplay(
                keyCode: keyCode,
                modifiers: mods,
                fallbackChars: event.charactersIgnoringModifiers
            )
            let candidate = CustomHotkey(keyCode: keyCode, modifiers: mods, displayName: display)
            Task { @MainActor in
                self.stopRecordingHotkey()
                self.applyTriggerHotkey(candidate)
            }
            return nil
        }
    }

    public func stopRecordingHotkey() {
        if let hotkeyMonitor {
            NSEvent.removeMonitor(hotkeyMonitor)
            self.hotkeyMonitor = nil
        }
        isRecordingHotkey = false
    }

    @discardableResult
    public func applyTriggerHotkey(_ candidate: CustomHotkey) -> Bool {
        let status = onShortcutChanged?(candidate) ?? noErr
        guard status == noErr else {
            hotkeyConflictMessage = "快捷键「\(candidate.displayName)」已被占用或冲突（错误 \(status)），已保留「\(triggerHotkey.displayName)」"
            return false
        }
        triggerHotkey = candidate
        hotkeyConflictMessage = nil
        if let data = try? JSONEncoder().encode(candidate) {
            defaults.set(data, forKey: customHotkeyKey)
        }
        defaults.set(candidate.displayName, forKey: shortcutKey)
        onSettingsChanged?()
        return true
    }

    public func resetHotkeyToDefault() {
        stopRecordingHotkey()
        applyTriggerHotkey(.optionD)
    }

    public func selectProviderForEditing(_ id: String) {
        editingProviderID = id
    }

    public func setActiveProvider(_ id: String) {
        guard providers.contains(where: { $0.id == id }) else { return }
        activeProviderID = id
    }

    public func updateEditingProvider(_ mutate: (inout AIProviderProfile) -> Void) {
        guard let idx = editingProviderIndex else { return }
        let previous = providers[idx]
        var copy = previous
        mutate(&copy)
        if copy.baseURL != previous.baseURL || copy.apiKey != previous.apiKey || copy.model != previous.model {
            invalidateTest(for: copy.id)
        }
        providers[idx] = copy
    }

    public func runConnectionTestForEditingProvider() {
        guard let provider = editingProvider else { return }
        let targetID = provider.id
        let config = provider.asConfig
        let token = UUID()
        testTokensByProvider[targetID] = token
        testingProviderIDs.insert(targetID)
        testStatusByProvider.removeValue(forKey: targetID)

        Task { @MainActor [weak self] in
            do {
                let ms = try await LongSentenceAnalyzer.testConnection(config: config)
                guard let self, self.testTokensByProvider[targetID] == token else { return }
                self.testTokensByProvider.removeValue(forKey: targetID)
                self.testingProviderIDs.remove(targetID)
                self.testStatusByProvider[targetID] = (true, String(format: "已联通 · %.0fms", ms))
            } catch {
                guard let self, self.testTokensByProvider[targetID] == token else { return }
                self.testTokensByProvider.removeValue(forKey: targetID)
                self.testingProviderIDs.remove(targetID)
                self.testStatusByProvider[targetID] = (false, error.localizedDescription)
            }
        }
    }

    public func refreshLaunchAtLoginStatus() {
        // 仅同步系统登录项状态，禁止触发 register/unregister 副作用。
        isSyncingLaunchAtLogin = true
        defer { isSyncingLaunchAtLogin = false }

        switch SMAppService.mainApp.status {
        case .enabled:
            launchAtLogin = true
            launchAtLoginStatus = nil
        case .requiresApproval:
            launchAtLogin = defaults.bool(forKey: launchAtLoginKey)
            launchAtLoginStatus = Self.launchAtLoginApprovalMessage
        case .notRegistered, .notFound:
            launchAtLogin = false
            launchAtLoginStatus = nil
        @unknown default:
            launchAtLogin = false
            launchAtLoginStatus = nil
        }
    }

    private func invalidateTest(for id: String) {
        testTokensByProvider.removeValue(forKey: id)
        testingProviderIDs.remove(id)
        testStatusByProvider.removeValue(forKey: id)
    }

    private func applyLaunchAtLoginChange(enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            let status = SMAppService.mainApp.status
            if enabled && status == .requiresApproval {
                defaults.set(true, forKey: launchAtLoginKey)
                launchAtLoginStatus = Self.launchAtLoginApprovalMessage
                SMAppService.openSystemSettingsLoginItems()
            } else if enabled && status != .enabled {
                revertLaunchAtLogin(to: false, status: "开机自启未生效")
            } else {
                defaults.set(enabled, forKey: launchAtLoginKey)
                launchAtLoginStatus = nil
            }
            onSettingsChanged?()
        } catch {
            let prefix = enabled ? "启用失败：" : "关闭失败："
            revertLaunchAtLogin(to: !enabled, status: prefix + error.localizedDescription)
        }
    }

    private func revertLaunchAtLogin(to value: Bool, status: String) {
        isSyncingLaunchAtLogin = true
        launchAtLogin = value
        isSyncingLaunchAtLogin = false
        defaults.set(value, forKey: launchAtLoginKey)
        launchAtLoginStatus = status
    }

    private func persistProviders() {
        guard let data = try? JSONEncoder().encode(providers) else { return }
        defaults.set(data, forKey: providersKey)
        onSettingsChanged?()
    }
}

public struct SettingsWindowView: View {
    @ObservedObject var settings: SettingsStore

    private let paperBg = Color(red: 250 / 255, green: 249 / 255, blue: 245 / 255)
    private let cardBg = Color.white
    private let bandBg = Color(red: 244 / 255, green: 244 / 255, blue: 239 / 255)
    private let borderHairline = Color(red: 224 / 255, green: 228 / 255, blue: 220 / 255)
    private let inkPrimary = Color(red: 47 / 255, green: 52 / 255, blue: 46 / 255)
    private let inkSecondary = Color(red: 92 / 255, green: 96 / 255, blue: 90 / 255)
    private let inkMuted = Color(red: 120 / 255, green: 124 / 255, blue: 117 / 255)
    private let accentGreen = Color(red: 45 / 255, green: 90 / 255, blue: 74 / 255)
    private let sageSurface = Color(red: 219 / 255, green: 229 / 255, blue: 222 / 255)
    private let amberInk = Color(red: 168 / 255, green: 108 / 255, blue: 26 / 255)
    private let errorInk = Color(red: 168 / 255, green: 52 / 255, blue: 42 / 255)

    public var body: some View {
        VStack(spacing: 0) {
            headerTabBar
            Rectangle().fill(borderHairline.opacity(0.8)).frame(height: 1)

            Group {
                switch settings.selectedTab {
                case .general:
                    generalTab
                case .translation:
                    translationTab
                case .ai:
                    aiProvidersTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 616, height: 560)
        .background(paperBg)
        .preferredColorScheme(.light)
        .tint(accentGreen)
    }

    private var headerTabBar: some View {
        HStack(spacing: 12) {
            Text("Glossa")
                .font(.custom("Georgia", size: 18).weight(.semibold))
                .foregroundStyle(inkPrimary)

            Spacer()

            HStack(spacing: 4) {
                ForEach(SettingsTab.allCases) { tab in
                    let active = settings.selectedTab == tab
                    Button {
                        settings.selectedTab = tab
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.iconName)
                                .font(.system(size: 11))
                            Text(tab.rawValue)
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
                        }
                        .foregroundStyle(active ? accentGreen : inkSecondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5.5)
                        .background(active ? sageSurface : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(bandBg)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(borderHairline, lineWidth: 1))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
        .background(Color.white.opacity(0.72))
    }

    private var generalTab: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 11) {
                cardContainer {
                    VStack(spacing: 0) {
                        infoRow(label: "系统权限", verticalPadding: 8) {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(settings.isAXTrusted ? accentGreen : amberInk)
                                    .frame(width: 7, height: 7)
                                Text(settings.isAXTrusted ? "已开启" : "未开启")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(inkPrimary)
                                Spacer()
                                Button("打开系统设置") {
                                    settings.onOpenAccessibilitySettings?()
                                }
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(accentGreen)
                                .buttonStyle(.plain)
                                Button("刷新") {
                                    settings.onRefreshPermissions?()
                                }
                                .font(.system(size: 11.5))
                                .foregroundStyle(inkMuted)
                                .buttonStyle(.plain)
                            }
                        }

                        rowDivider

                        infoRow(label: "离线词典", verticalPadding: 8) {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(settings.isDictionarySQLiteLoaded ? accentGreen : amberInk)
                                    .frame(width: 7, height: 7)
                                Text(settings.isDictionarySQLiteLoaded ? "ECDICT" : "系统词典兜底")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(inkPrimary)
                                Spacer()
                            }
                        }
                    }
                }

                cardContainer {
                    VStack(spacing: 0) {
                        infoRow(label: "划词热键", verticalPadding: 8) {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 8) {
                                    Button {
                                        if settings.isRecordingHotkey {
                                            settings.stopRecordingHotkey()
                                        } else {
                                            settings.startRecordingHotkey()
                                        }
                                    } label: {
                                        Text(settings.isRecordingHotkey ? "请按下组合键（Esc 取消）" : settings.triggerHotkey.displayName)
                                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                                            .foregroundStyle(settings.isRecordingHotkey ? accentGreen : inkPrimary)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 5)
                                            .background(settings.isRecordingHotkey ? sageSurface : bandBg)
                                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                    .stroke(settings.isRecordingHotkey ? accentGreen : borderHairline, lineWidth: 1)
                                            )
                                    }
                                    .buttonStyle(.plain)

                                    if settings.triggerHotkey != .optionD {
                                        Button("恢复默认") {
                                            settings.resetHotkeyToDefault()
                                        }
                                        .font(.system(size: 11))
                                        .foregroundStyle(inkMuted)
                                        .buttonStyle(.plain)
                                    }

                                    Spacer()
                                }

                                if let conflict = settings.hotkeyConflictMessage {
                                    Text(conflict)
                                        .font(.system(size: 11))
                                        .foregroundStyle(amberInk)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }

                        rowDivider

                        infoRow(label: "增强兼容", verticalPadding: 8) {
                            HStack(spacing: 12) {
                                Text("常规方式取词失败时自动模拟复制")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(inkMuted)
                                Spacer()
                                Toggle("", isOn: $settings.allowClipboardFallback)
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                            }
                        }

                        rowDivider

                        infoRow(label: "终端取词", verticalPadding: 8) {
                            HStack(spacing: 12) {
                                Text("默认关闭，防止影响终端操作与剪贴板")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(inkMuted)
                                Spacer()
                                Toggle("", isOn: $settings.allowTerminalClipboard)
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                            }
                        }
                    }
                }

                cardContainer {
                    VStack(spacing: 0) {
                        infoRow(label: "开机自启", verticalPadding: 8) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Spacer()
                                    Toggle("", isOn: $settings.launchAtLogin)
                                        .labelsHidden()
                                        .toggleStyle(.switch)
                                        .controlSize(.small)
                                }

                                if let status = settings.launchAtLoginStatus {
                                    Text(status)
                                        .font(.system(size: 11))
                                        .foregroundStyle(amberInk)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }

                        rowDivider

                        infoRow(label: "浮窗透明度", verticalPadding: 8) {
                            HStack(spacing: 10) {
                                Slider(value: $settings.panelOpacity, in: 0.78...1.0, step: 0.02)
                                    .tint(accentGreen)
                                Text("\(Int((settings.panelOpacity * 100).rounded()))%")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(inkSecondary)
                                    .frame(width: 40, alignment: .trailing)
                            }
                        }

                        rowDivider

                        infoRow(label: "朗读引擎", verticalPadding: 8) {
                            VStack(alignment: .leading, spacing: 4) {
                                Picker("", selection: $settings.speechEngine) {
                                    ForEach(SpeechEngineMode.allCases) { mode in
                                        Text(mode.rawValue).tag(mode)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .frame(width: 150, alignment: .leading)

                                if settings.speechEngine == .googleGemini && settings.googleAPIKey.isEmpty {
                                    Text("需在「AI 模型」填写 Google AI Studio Key，未填写时自动回落离线朗读")
                                        .font(.system(size: 11))
                                        .foregroundStyle(amberInk)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }

                        rowDivider

                        infoRow(label: "朗读口音", verticalPadding: 8) {
                            Picker("", selection: $settings.speechAccent) {
                                ForEach(SpeechAccent.allCases) { accent in
                                    Text(accent.displayName).tag(accent)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 160)
                        }

                        if settings.speechEngine == .googleGemini {
                            rowDivider

                            infoRow(label: "TTS 模型", verticalPadding: 8) {
                                TextField("gemini-2.5-flash-preview-tts", text: $settings.googleTTSModel)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(inkPrimary)
                                    .autocorrectionDisabled()
                            }
                        }
                    }
                }

                HStack {
                    Spacer()
                    Button("打开取词诊断...") {
                        settings.onOpenDiagnostics?()
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(inkMuted)
                    .buttonStyle(.plain)
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
    }

    private var translationTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            cardContainer {
                infoRow(label: "默认引擎") {
                    Picker("", selection: $settings.translationMode) {
                        ForEach(TranslationEngineMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 180, alignment: .leading)
                }
            }

            cardContainer {
                VStack(spacing: 0) {
                    engineStatusRow(
                        name: "微软翻译",
                        status: "免 Key · Edge 直连",
                        ready: true
                    )
                    rowDivider
                    engineStatusRow(
                        name: "Google 翻译",
                        status: "免 Key · 自动备用",
                        ready: true
                    )
                    rowDivider
                    engineStatusRow(
                        name: "Apple 离线",
                        status: settings.appleTranslationStatus.rawValue,
                        ready: settings.appleTranslationStatus == .ready
                    )
                    rowDivider
                    engineStatusRow(
                        name: "AI 大模型",
                        status: settings.providerConfig.isConfigured
                            ? "\(settings.activeProvider?.name ?? "") / \(settings.providerConfig.model)"
                            : "未配置",
                        ready: settings.providerConfig.isConfigured
                    )
                }
            }

            Spacer()
        }
        .padding(20)
    }

    private func engineStatusRow(name: String, status: String, ready: Bool) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(ready ? accentGreen : borderHairline)
                .frame(width: 7, height: 7)
            Text(name)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(inkPrimary)
                .frame(width: 96, alignment: .leading)
            Text(status)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(inkSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var aiProvidersTab: some View {
        HStack(spacing: 0) {
            // 左栏：独立供应商档案列表
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(settings.providers) { provider in
                            providerListRow(provider)
                        }
                    }
                    .padding(8)
                }

                Rectangle().fill(borderHairline.opacity(0.8)).frame(height: 1)

                Button {
                    settings.addCustomProvider()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                        Text("添加自定义")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(accentGreen)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(width: 192)
            .background(Color.white.opacity(0.62))

            Rectangle().fill(borderHairline.opacity(0.9)).frame(width: 1)

            // 右栏：当前选中供应商的独立编辑面板
            if let provider = settings.editingProvider {
                providerDetailPane(provider)
            } else {
                Spacer()
            }
        }
    }

    private func providerListRow(_ provider: AIProviderProfile) -> some View {
        let isEditing = settings.editingProviderID == provider.id
        let isActive = settings.activeProviderID == provider.id
        return Button {
            settings.selectProviderForEditing(provider.id)
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(
                        isActive && provider.isConfigured
                            ? accentGreen
                            : (provider.isConfigured ? accentGreen.opacity(0.42) : borderHairline)
                    )
                    .frame(width: 7, height: 7)

                Text(provider.name)
                    .font(.system(size: 12.5, weight: isEditing ? .semibold : .regular))
                    .foregroundStyle(isEditing ? inkPrimary : inkSecondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if isActive {
                    Text("默认")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(accentGreen)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(sageSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .background(isEditing ? cardBg : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(isEditing ? borderHairline : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func providerDetailPane(_ provider: AIProviderProfile) -> some View {
        let isActive = settings.activeProviderID == provider.id
        let isTesting = settings.testingProviderIDs.contains(provider.id)
        let testResult = settings.testStatusByProvider[provider.id]

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                if provider.isBuiltIn {
                    Text(provider.name)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(inkPrimary)
                } else {
                    TextField("供应商名称", text: binding(for: \.name))
                        .textFieldStyle(.plain)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(inkPrimary)
                }

                Spacer()

                if isActive {
                    Text("当前默认")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(accentGreen)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(sageSurface)
                        .clipShape(Capsule())
                } else {
                    Button("设为默认") {
                        settings.setActiveProvider(provider.id)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentGreen)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(cardBg)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(accentGreen.opacity(0.35), lineWidth: 1))
                    .buttonStyle(.plain)
                }

                if !provider.isBuiltIn {
                    Button {
                        settings.removeCustomProvider(id: provider.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5))
                            .foregroundStyle(inkMuted)
                    }
                    .buttonStyle(.plain)
                }
            }

            cardContainer {
                VStack(spacing: 0) {
                    fieldRow(label: "接口") {
                        TextField("https://.../v1", text: binding(for: \.baseURL))
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(inkPrimary)
                            .autocorrectionDisabled()
                    }

                    rowDivider

                    fieldRow(label: "Key") {
                        HStack(spacing: 6) {
                            Group {
                                if settings.isAPIKeyVisible {
                                    TextField("AIza... / sk-...", text: binding(for: \.apiKey))
                                } else {
                                    SecureField("AIza... / sk-...", text: binding(for: \.apiKey))
                                }
                            }
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(inkPrimary)
                            .autocorrectionDisabled()

                            Button {
                                settings.isAPIKeyVisible.toggle()
                            } label: {
                                Image(systemName: settings.isAPIKeyVisible ? "eye.slash" : "eye")
                                    .font(.system(size: 11))
                                    .foregroundStyle(inkMuted)
                                    .frame(width: 20, height: 20)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    rowDivider

                    fieldRow(label: "模型") {
                        TextField(modelPlaceholder(for: provider), text: binding(for: \.model))
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(inkPrimary)
                            .autocorrectionDisabled()
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    settings.runConnectionTestForEditingProvider()
                } label: {
                    HStack(spacing: 6) {
                        if isTesting {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(isTesting ? "测试中" : "测试联通")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(isTesting || !provider.isConfigured ? inkMuted : Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5.5)
                    .background(isTesting || !provider.isConfigured ? borderHairline.opacity(0.65) : inkPrimary)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isTesting || !provider.isConfigured)

                if let result = testResult {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(result.succeeded ? accentGreen : errorInk)
                            .frame(width: 6.5, height: 6.5)
                        Text(result.message)
                            .font(.system(size: 11.5))
                            .foregroundStyle(result.succeeded ? inkPrimary : errorInk)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                }

                Spacer()
            }

            Spacer()
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func modelPlaceholder(for provider: AIProviderProfile) -> String {
        switch provider.id {
        case SettingsStore.googleAIStudioID: return "gemini-2.5-flash"
        case "deepseek": return "deepseek-chat"
        case "openai": return "gpt-4o-mini"
        default: return "model-id"
        }
    }

    private func binding(for keyPath: WritableKeyPath<AIProviderProfile, String>) -> Binding<String> {
        Binding(
            get: { settings.editingProvider?[keyPath: keyPath] ?? "" },
            set: { newValue in
                settings.updateEditingProvider { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    private func cardContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardBg)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(borderHairline, lineWidth: 1)
            )
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(borderHairline.opacity(0.75))
            .frame(height: 1)
    }

    private func infoRow<Content: View>(
        label: String,
        verticalPadding: CGFloat = 11,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(inkSecondary)
                .frame(width: 68, alignment: .leading)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, verticalPadding)
    }

    private func fieldRow<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(inkSecondary)
                .frame(width: 38, alignment: .trailing)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
    }
}
