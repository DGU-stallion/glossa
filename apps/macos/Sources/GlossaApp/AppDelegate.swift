import AppKit
import GlossaCore
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let hotkeyManager = HotkeyManager()
    private let captureCoordinator = CaptureCoordinator()
    private let panelController = PaperCardPanelController()
    private let diagnosticsStore = DiagnosticsStore()
    private let offlineDictionary = OfflineDictionary()
    private let localMemoryStore = LocalMemoryStore()
    private let settingsStore = SettingsStore()
    private let speechService = SpeechService()

    private var activeCardViewModel: PaperCardViewModel?
    private var translationTask: Task<Void, Never>?
    private var analysisTask: Task<Void, Never>?
    private var copyResetTask: Task<Void, Never>?
    private var diagnosticsWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var learningWindow: NSWindow?
    private var learningViewModel: LearningHistoryViewModel?
    private var cachedTranslationStatus: TranslationPackStatus = .unsupportedOS
    private var isAXTrusted = false

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        wireSettingsCallbacks()
        setupMainMenu()
        setupMenuBar()
        refreshSystemProbes(promptAX: true)
        setupHotkeys()

        panelController.onDismiss = { [weak self] in
            self?.translationTask?.cancel()
            self?.translationTask = nil
            self?.analysisTask?.cancel()
            self?.analysisTask = nil
            self?.copyResetTask?.cancel()
            self?.copyResetTask = nil
            self?.speechService.stop()
            self?.hotkeyManager.setPanelKeysActive(false)
            self?.activeCardViewModel = nil
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showSettingsWindow(tab: nil)
        }
        return true
    }

    private func wireSettingsCallbacks() {
        captureCoordinator.allowClipboardFallback = settingsStore.allowClipboardFallback
        captureCoordinator.allowTerminalClipboard = settingsStore.allowTerminalClipboard
        settingsStore.isDictionarySQLiteLoaded = offlineDictionary.isSQLiteLoaded

        settingsStore.onSettingsChanged = { [weak self] in
            guard let self else { return }
            self.captureCoordinator.allowClipboardFallback = self.settingsStore.allowClipboardFallback
            self.captureCoordinator.allowTerminalClipboard = self.settingsStore.allowTerminalClipboard
            self.panelController.setOpacity(self.settingsStore.panelOpacity)
            self.rebuildMenu()
        }
        settingsStore.onShortcutChanged = { [weak self] hotkey in
            guard let self else { return noErr }
            let status = self.hotkeyManager.registerTrigger(hotkey)
            if status == noErr {
                self.rebuildMenu()
            }
            return status
        }
        settingsStore.onOpenAccessibilitySettings = { [weak self] in
            self?.openAccessibilitySettings()
        }
        settingsStore.onRefreshPermissions = { [weak self] in
            self?.refreshSystemProbes(promptAX: false)
        }
    }

    private func setupHotkeys() {
        let saved = settingsStore.triggerHotkey
        let status = hotkeyManager.registerTrigger(saved)
        if status != noErr {
            // 启动时若保存的热键冲突，保留提示并尝试回退至默认 ⌥ D（若也冲突则提示用户修改）。
            if saved != .optionD && hotkeyManager.registerTrigger(.optionD) == noErr {
                settingsStore.hotkeyConflictMessage = "保存的快捷键「\(saved.displayName)」已被占用，已临时回退至「⌥ D」"
            } else {
                settingsStore.hotkeyConflictMessage = "快捷键「\(saved.displayName)」已被占用（错误 \(status)），请在设置中更换"
            }
        }

        hotkeyManager.onTrigger = { [weak self] in
            Task { @MainActor in
                await self?.handleTrigger()
            }
        }
        hotkeyManager.onEscape = { [weak self] in
            self?.panelController.dismiss()
        }
        hotkeyManager.onTab = { [weak self] in
            self?.toggleDetailsTab()
        }

        rebuildMenu()
    }

    private func handleTrigger() async {
        let sessionId = captureCoordinator.nextSessionId()
        let snapshot = await captureCoordinator.captureCurrentSelection(sessionId: sessionId)

        // 若等待剪贴板期间用户再次触发了新选区，丢弃过期会话。
        guard sessionId == captureCoordinator.latestSessionId() else { return }

        diagnosticsStore.append(snapshot)

        let text = snapshot.normalization.normalizedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let isWordOrPhrase = (snapshot.errorHint == nil && PaperCardViewModel.isWordOrShortPhrase(for: text))

        var dictEntry: DictionaryEntry?
        var memoryCue: MemoryCue?
        if isWordOrPhrase {
            dictEntry = offlineDictionary.lookup(text)
            if dictEntry == nil, let lemma = snapshot.detectedLemmas.first {
                dictEntry = offlineDictionary.lookup(lemma)
            }
            let primaryLemma = snapshot.detectedLemmas.first ?? text.lowercased()
            memoryCue = localMemoryStore.recordWordLookup(
                lemma: primaryLemma,
                pos: "any",
                rawText: text,
                appBundle: snapshot.bundleID,
                appName: snapshot.appName,
                contextSnippet: snapshot.surroundingContext
            )
        }

        let vm = PaperCardViewModel(
            snapshot: snapshot,
            dictionaryEntry: dictEntry,
            memoryCue: memoryCue,
            isAIConfigured: settingsStore.providerConfig.isConfigured
        )
        activeCardViewModel = vm

        let cardView = PaperCardView(
            viewModel: vm,
            speechService: speechService,
            onToggleTab: { [weak self] in
                self?.toggleDetailsTab()
            },
            onClose: { [weak self] in
                self?.panelController.dismiss()
            },
            onOpenSettings: { [weak self] in
                self?.panelController.dismiss()
                self?.showSettingsWindow(tab: .general)
            },
            onOpenAISettings: { [weak self] in
                self?.panelController.dismiss()
                self?.showSettingsWindow(tab: .ai)
            },
            onOpenAccessibilitySettings: { [weak self] in
                self?.panelController.dismiss()
                self?.openAccessibilitySettings()
            },
            onMuteMemoryCue: { [weak self] memoryKey in
                self?.localMemoryStore.muteWord(memoryKey: memoryKey)
                self?.activeCardViewModel?.isMemoryCueMuted = true
                DispatchQueue.main.async {
                    self?.panelController.resizeToFit(anchorRect: snapshot.selectionBounds, preferredWidth: 460)
                }
            },
            onRetryAIAnalysis: { [weak self] in
                guard let self, let current = self.activeCardViewModel else { return }
                self.runAIAnalysis(for: current)
            },
            onRetryTranslation: { [weak self] in
                guard let self, let current = self.activeCardViewModel else { return }
                self.runTranslation(for: current)
            },
            onSpeakText: { [weak self] text in
                guard let self else { return }
                self.speechService.toggleSpeak(
                    text,
                    mode: self.settingsStore.speechEngine,
                    accent: self.settingsStore.speechAccent,
                    googleAPIKey: self.settingsStore.googleAPIKey,
                    googleModel: self.settingsStore.googleTTSModel
                )
            },
            onCopyTranslation: { [weak self] text in
                guard let self else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                vm.didCopyTranslation = true
                self.copyResetTask?.cancel()
                self.copyResetTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    guard !Task.isCancelled else { return }
                    if self.activeCardViewModel?.snapshot.sessionId == vm.snapshot.sessionId {
                        vm.didCopyTranslation = false
                    }
                }
            }
        )

        panelController.show(
            contentView: cardView,
            anchorRect: snapshot.selectionBounds,
            preferredWidth: 460,
            opacity: settingsStore.panelOpacity
        )
        hotkeyManager.setPanelKeysActive(true)

        if snapshot.errorHint == nil && !text.isEmpty && dictEntry == nil {
            runTranslation(for: vm)
        }
    }

    private func runTranslation(for vm: PaperCardViewModel) {
        let sessionId = vm.snapshot.sessionId
        let text = vm.snapshot.normalization.normalizedText
        let mode = settingsStore.translationMode
        let appleStatus = cachedTranslationStatus
        let llmConfig = settingsStore.providerConfig

        vm.isTranslating = true
        vm.translationError = nil
        translationTask?.cancel()

        translationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await TranslationService.shared.translate(
                    text,
                    mode: mode,
                    appleStatus: appleStatus,
                    llmConfig: llmConfig,
                    cache: self.localMemoryStore
                )
                guard !Task.isCancelled, self.activeCardViewModel?.snapshot.sessionId == sessionId else { return }
                vm.translationText = result.text
                vm.translationEngine = result.engineName
                vm.isTranslating = false
            } catch is CancellationError {
                return
            } catch {
                if (error as? URLError)?.code == .cancelled || Task.isCancelled { return }
                guard self.activeCardViewModel?.snapshot.sessionId == sessionId else { return }
                vm.translationError = error.localizedDescription
                vm.isTranslating = false
            }
            self.panelController.resizeToFit(anchorRect: vm.snapshot.selectionBounds, preferredWidth: vm.preferredCardWidth)
        }
    }

    private func toggleDetailsTab() {
        guard let vm = activeCardViewModel,
              panelController.isVisible,
              !vm.isWordOrShortPhrase,
              vm.snapshot.errorHint == nil else { return }

        vm.isAIConfigured = settingsStore.providerConfig.isConfigured
        vm.showExpandedDetails.toggle()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.panelController.resizeToFit(anchorRect: vm.snapshot.selectionBounds, preferredWidth: vm.preferredCardWidth)
        }

        let shouldAnalyze = vm.showExpandedDetails
            && vm.aiAnalysis == nil
            && !vm.isAnalyzingAI
            && settingsStore.providerConfig.isConfigured
        if shouldAnalyze {
            runAIAnalysis(for: vm)
        }
    }

    private func runAIAnalysis(for vm: PaperCardViewModel) {
        let config = settingsStore.providerConfig
        vm.isAIConfigured = config.isConfigured
        guard config.isConfigured else { return }

        let sessionId = vm.snapshot.sessionId
        let sentence = vm.snapshot.normalization.normalizedText
        vm.isAnalyzingAI = true
        vm.aiError = nil
        analysisTask?.cancel()

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.panelController.resizeToFit(anchorRect: vm.snapshot.selectionBounds, preferredWidth: vm.preferredCardWidth)
        }

        analysisTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let analysis = try await LongSentenceAnalyzer.analyze(
                    sentence: sentence,
                    config: config,
                    cache: self.localMemoryStore
                )
                guard !Task.isCancelled, self.activeCardViewModel?.snapshot.sessionId == sessionId else { return }
                vm.aiAnalysis = analysis
                vm.isAnalyzingAI = false
            } catch is CancellationError {
                return
            } catch {
                if (error as? URLError)?.code == .cancelled || Task.isCancelled { return }
                guard self.activeCardViewModel?.snapshot.sessionId == sessionId else { return }
                vm.aiError = error.localizedDescription
                vm.isAnalyzingAI = false
            }
            self.panelController.resizeToFit(anchorRect: vm.snapshot.selectionBounds, preferredWidth: vm.preferredCardWidth)
        }
    }

    private func refreshSystemProbes(promptAX: Bool) {
        isAXTrusted = captureCoordinator.isAccessibilityTrusted(promptIfNeeded: promptAX)
        settingsStore.isAXTrusted = isAXTrusted
        settingsStore.refreshLaunchAtLoginStatus()
        diagnosticsStore.isAXTrusted = isAXTrusted
        Task { @MainActor in
            cachedTranslationStatus = await TranslationAvailabilityProbe.checkEnglishToSimplifiedChinese()
            settingsStore.appleTranslationStatus = cachedTranslationStatus
            diagnosticsStore.translationStatus = cachedTranslationStatus
            rebuildMenu()
        }
        rebuildMenu()
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // LSUIElement 应用默认没有主菜单，会导致 TextField/SecureField 无法响应 Cmd+C/V/X/A/Z。
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "Glossa")
        let settingsItem = NSMenuItem(title: "设置...", action: #selector(openSettingsWindow), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 Glossa", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(NSMenuItem(title: "撤销", action: Selector(("undo:")), keyEquivalent: "z"))
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "删除", action: #selector(NSText.delete(_:)), keyEquivalent: ""))
        editMenu.addItem(NSMenuItem(title: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(NSMenuItem(title: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(
                systemSymbolName: "doc.text.magnifyingglass",
                accessibilityDescription: "Glossa"
            )
        }
        statusItem = item
        rebuildMenu()
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        let statusTitle = isAXTrusted ? "系统权限 · 已开启" : "系统权限 · 未开启"
        let axItem = NSMenuItem(title: statusTitle, action: #selector(openAccessibilitySettings), keyEquivalent: "")
        axItem.target = self
        menu.addItem(axItem)

        let transMenu = NSMenu()
        for mode in TranslationEngineMode.allCases {
            let item = NSMenuItem(title: mode.rawValue, action: #selector(selectTranslationMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = (mode == settingsStore.translationMode) ? .on : .off
            transMenu.addItem(item)
        }
        let transRoot = NSMenuItem(title: "翻译源 (\(settingsStore.translationMode.rawValue))", action: nil, keyEquivalent: "")
        transRoot.submenu = transMenu
        menu.addItem(transRoot)

        menu.addItem(.separator())

        let hotkeyMenu = NSMenu()
        for preset in [CustomHotkey.optionD, CustomHotkey.optionSpace, CustomHotkey.controlOptionSpace] {
            let item = NSMenuItem(title: preset.displayName, action: #selector(selectHotkeyPreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = preset.displayName
            item.state = (preset == settingsStore.triggerHotkey) ? .on : .off
            hotkeyMenu.addItem(item)
        }
        hotkeyMenu.addItem(.separator())
        let customItem = NSMenuItem(title: "自定义快捷键...", action: #selector(openSettingsWindow), keyEquivalent: "")
        customItem.target = self
        hotkeyMenu.addItem(customItem)
        let currentHotkeyLabel = hotkeyManager.currentHotkey?.displayName ?? settingsStore.triggerHotkey.displayName
        let hotkeyRoot = NSMenuItem(title: "快捷键 (\(currentHotkeyLabel))", action: nil, keyEquivalent: "")
        hotkeyRoot.submenu = hotkeyMenu
        menu.addItem(hotkeyRoot)

        let clipItem = NSMenuItem(title: "剪贴板兜底", action: #selector(toggleClipboardFallback), keyEquivalent: "")
        clipItem.target = self
        clipItem.state = settingsStore.allowClipboardFallback ? .on : .off
        menu.addItem(clipItem)

        let termClipItem = NSMenuItem(title: "终端剪贴板", action: #selector(toggleTerminalClipboard), keyEquivalent: "")
        termClipItem.target = self
        termClipItem.state = settingsStore.allowTerminalClipboard ? .on : .off
        menu.addItem(termClipItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "设置...", action: #selector(openSettingsWindow), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let learningItem = NSMenuItem(title: "学习记录...", action: #selector(openLearningWindow), keyEquivalent: "l")
        learningItem.target = self
        menu.addItem(learningItem)

        let diagItem = NSMenuItem(title: "取词诊断...", action: #selector(openDiagnosticsWindow), keyEquivalent: "d")
        diagItem.target = self
        menu.addItem(diagItem)

        let recheckItem = NSMenuItem(title: "刷新状态", action: #selector(recheckPermissions), keyEquivalent: "")
        recheckItem.target = self
        menu.addItem(recheckItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 Glossa", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    @objc private func selectTranslationMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = TranslationEngineMode(rawValue: raw) else { return }
        settingsStore.translationMode = mode
        rebuildMenu()
    }

    @objc private func selectHotkeyPreset(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let preset = CustomHotkey.fromLegacyPreset(raw) else { return }
        if !settingsStore.applyTriggerHotkey(preset) {
            showSettingsWindow(tab: .general)
        }
        rebuildMenu()
    }

    @objc private func toggleClipboardFallback() {
        settingsStore.allowClipboardFallback.toggle()
        rebuildMenu()
    }

    @objc private func toggleTerminalClipboard() {
        settingsStore.allowTerminalClipboard.toggle()
        rebuildMenu()
    }

    @objc private func recheckPermissions() {
        refreshSystemProbes(promptAX: false)
    }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openLearningWindow() {
        if learningWindow == nil {
            let vm = LearningHistoryViewModel(store: localMemoryStore, dictionary: offlineDictionary)
            learningViewModel = vm
            let view = LearningHistoryWindowView(viewModel: vm)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 680, height: 480),
                styleMask: [.titled, .closable, .resizable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Glossa 学习记录"
            window.backgroundColor = NSColor(red: 250 / 255, green: 249 / 255, blue: 245 / 255, alpha: 1)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            window.minSize = NSSize(width: 680, height: 480)
            window.center()
            learningWindow = window
        }
        learningViewModel?.reload()
        NSApp.activate(ignoringOtherApps: true)
        learningWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func openSettingsWindow() {
        showSettingsWindow(tab: nil)
    }

    private func showSettingsWindow(tab: SettingsTab?) {
        if let tab {
            settingsStore.selectedTab = tab
        }
        settingsStore.isAXTrusted = captureCoordinator.isAccessibilityTrusted(promptIfNeeded: false)
        settingsStore.appleTranslationStatus = cachedTranslationStatus
        settingsStore.isDictionarySQLiteLoaded = offlineDictionary.isSQLiteLoaded
        settingsStore.refreshLaunchAtLoginStatus()

        if settingsWindow == nil {
            let view = SettingsWindowView(settings: settingsStore)
            let hosting = NSHostingView(rootView: view)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 616, height: 500),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Glossa 设置"
            window.backgroundColor = NSColor(red: 250 / 255, green: 249 / 255, blue: 245 / 255, alpha: 1)
            window.isReleasedWhenClosed = false
            window.contentView = hosting
            window.setContentSize(NSSize(width: 616, height: 500))
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func openDiagnosticsWindow() {
        if diagnosticsWindow == nil {
            diagnosticsStore.isAXTrusted = isAXTrusted
            diagnosticsStore.translationStatus = cachedTranslationStatus
            let view = DiagnosticsWindowView(
                store: diagnosticsStore,
                onRefreshPermissions: { [weak self] in
                    self?.refreshSystemProbes(promptAX: false)
                },
                onCopyReport: { [weak self] in
                    guard let self else { return }
                    let md = self.diagnosticsStore.exportMarkdownReport()
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(md, forType: .string)
                }
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 780, height: 520),
                styleMask: [.titled, .closable, .resizable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Glossa 取词诊断"
            window.center()
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            diagnosticsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        diagnosticsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
