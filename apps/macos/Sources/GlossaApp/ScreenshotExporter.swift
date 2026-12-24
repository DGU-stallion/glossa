#if DEBUG
import AppKit
import Foundation
import GlossaCore
import SwiftUI

@MainActor
enum ScreenshotExporter {
    static func exportAll(to directoryPath: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let outDir = URL(fileURLWithPath: directoryPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let tempSuiteName = "app.glossa.screenshot.\(UUID().uuidString)"
        let tempDefaults = UserDefaults(suiteName: tempSuiteName)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("glossa-snap-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            tempDefaults.removePersistentDomain(forName: tempSuiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let speech = SpeechService()

        renderWordCard(speech: speech, to: outDir.appendingPathComponent("word-card.png"))
        renderSentenceCompact(speech: speech, to: outDir.appendingPathComponent("sentence-translation.png"))
        renderSentenceExpanded(speech: speech, to: outDir.appendingPathComponent("sentence-breakdown.png"))
        renderSettings(defaults: tempDefaults, tab: .general, to: outDir.appendingPathComponent("settings-general.png"))
        renderSettings(defaults: tempDefaults, tab: .ai, to: outDir.appendingPathComponent("settings-ai.png"))
        renderLearningHistory(tempDir: tempDir, to: outDir.appendingPathComponent("learning-history.png"))

        print("Exported screenshots to: \(outDir.path)")
    }

    private static func makeSnapshot(text: String, appName: String, bundleID: String, isWord: Bool) -> CaptureSnapshot {
        CaptureSnapshot(
            sessionId: 1,
            appName: appName,
            bundleID: bundleID,
            appCategory: .nativeCocoa,
            channel: .axSelection,
            axErrorCode: nil,
            contextLevel: isWord ? .wordOnly : .sentenceWithContext,
            didExtractExternalContext: isWord,
            surroundingContext: isWord ? "We should leverage open standards to reduce switching costs." : nil,
            normalization: TextNormalizationResult(
                originalText: text,
                normalizedText: text,
                operations: [],
                protectedRanges: [],
                protectedTokens: [],
                confidence: .high,
                warningMessage: nil
            ),
            chunks: [],
            detectedLemmas: isWord ? [text.lowercased()] : [],
            timing: CaptureTiming(acquireMs: 4.2, normalizeMs: 0.4, chunkMs: 1.1),
            selectionBounds: nil,
            errorHint: nil
        )
    }

    private static func renderWordCard(speech: SpeechService, to url: URL) {
        let entry = DictionaryEntry(
            headword: "leverage",
            phonetic: "/ˈlevərɪdʒ/",
            inflectionHint: "过去式 leveraged · 现在分词 leveraging",
            shortMeaning: "v. 利用，借助；n. 杠杆作用，影响力",
            fullMeaning: "v. 利用，借助；n. 杠杆作用，影响力",
            senses: [
                DictionarySense(partOfSpeech: "v.", meaning: "充分利用，借助（已有资源或优势）"),
                DictionarySense(partOfSpeech: "n.", meaning: "杠杆作用；影响力，筹码；财务杠杆")
            ],
            levelTag: "CET-6 · 考研 · 雅思",
            source: "ECDICT"
        )
        let cue = MemoryCue(
            memoryKey: "leverage|any",
            lemma: "leverage",
            lookupCount: 4,
            previousAppName: "Preview",
            previousSnippet: "...leverage open standards to reduce switching costs.",
            relativeTimeText: "2 天前"
        )
        let vm = PaperCardViewModel(
            snapshot: makeSnapshot(text: "leverage", appName: "Safari", bundleID: "com.apple.Safari", isWord: true),
            dictionaryEntry: entry,
            memoryCue: cue,
            isAIConfigured: true
        )
        let view = PaperCardView(
            viewModel: vm,
            speechService: speech,
            onToggleTab: {},
            onClose: {},
            onOpenSettings: {},
            onOpenAISettings: {},
            onOpenAccessibilitySettings: {},
            onMuteMemoryCue: { _ in },
            onRetryAIAnalysis: {},
            onRetryTranslation: {},
            onSpeakText: { _ in },
            onCopyTranslation: { _ in }
        )
        snapshot(view: view, size: CGSize(width: 460, height: 10), padded: true, to: url)
    }

    private static func renderSentenceCompact(speech: SpeechService, to url: URL) {
        let text = "Although the policy may impose substantial fiscal costs in the short run, it could eventually narrow the educational gap across regions."
        let vm = PaperCardViewModel(
            snapshot: makeSnapshot(text: text, appName: "Preview", bundleID: "com.apple.Preview", isWord: false),
            isAIConfigured: true
        )
        vm.translationText = "尽管这项政策在短期内可能带来较高的财政成本，但它最终有助于缩小不同地区之间的教育差距。"
        vm.translationEngine = "微软翻译"

        let view = PaperCardView(
            viewModel: vm,
            speechService: speech,
            onToggleTab: {},
            onClose: {},
            onOpenSettings: {},
            onOpenAISettings: {},
            onOpenAccessibilitySettings: {},
            onMuteMemoryCue: { _ in },
            onRetryAIAnalysis: {},
            onRetryTranslation: {},
            onSpeakText: { _ in },
            onCopyTranslation: { _ in }
        )
        snapshot(view: view, size: CGSize(width: 460, height: 10), padded: true, to: url)
    }

    private static func renderSentenceExpanded(speech: SpeechService, to url: URL) {
        let text = "Although the policy may impose substantial fiscal costs in the short run, it could eventually narrow the educational gap across regions."
        let vm = PaperCardViewModel(
            snapshot: makeSnapshot(text: text, appName: "Preview", bundleID: "com.apple.Preview", isWord: false),
            isAIConfigured: true
        )
        vm.showExpandedDetails = true
        vm.translationText = "尽管这项政策在短期内可能带来较高的财政成本，但它最终有助于缩小不同地区之间的教育差距。"
        vm.translationEngine = "微软翻译"
        vm.aiAnalysis = LongSentenceAnalysis(
            coreEn: "it could narrow the educational gap",
            coreZh: "它能缩小教育差距",
            segments: [
                LongSentenceSegment(text: "Although the policy may impose substantial fiscal costs in the short run, ", role: "modifier"),
                LongSentenceSegment(text: "it could eventually narrow the educational gap", role: "core"),
                LongSentenceSegment(text: " across regions.", role: "modifier")
            ],
            components: [
                SentenceComponent(
                    index: 1,
                    role: "modifier",
                    label: "让步状语从句",
                    text: "Although the policy may impose substantial fiscal costs in the short run",
                    attachesTo: "主句",
                    explain: "先承认短期财政代价，为后句转折作铺垫。"
                ),
                SentenceComponent(
                    index: 2,
                    role: "core",
                    label: "主干",
                    text: "it could eventually narrow the educational gap across regions",
                    explain: "全句核心主谓宾，直接说明政策的长期结果。"
                )
            ],
            collocations: [
                CollocationItem(term: "in the short run", meaning: "在短期内"),
                CollocationItem(term: "narrow the gap", meaning: "缩小差距")
            ],
            vocabulary: [
                VocabNote(term: "impose", category: "polysemy", commonMeaning: "强加", contextMeaning: "带来（成本/负担）"),
                VocabNote(term: "fiscal", category: "advanced", contextMeaning: "财政的，公共经费的")
            ],
            didVerifyLosslessSegments: true,
            fromCache: false
        )

        let view = PaperCardView(
            viewModel: vm,
            speechService: speech,
            onToggleTab: {},
            onClose: {},
            onOpenSettings: {},
            onOpenAISettings: {},
            onOpenAccessibilitySettings: {},
            onMuteMemoryCue: { _ in },
            onRetryAIAnalysis: {},
            onRetryTranslation: {},
            onSpeakText: { _ in },
            onCopyTranslation: { _ in }
        )
        snapshot(view: view, size: CGSize(width: 520, height: 10), padded: true, to: url)
    }

    private static func renderSettings(defaults: UserDefaults, tab: SettingsTab, to url: URL) {
        let store = SettingsStore(defaults: defaults)
        store.selectedTab = tab
        store.isAXTrusted = true
        store.isDictionarySQLiteLoaded = true
        store.appleTranslationStatus = .ready
        store.panelOpacity = 0.96
        store.allowClipboardFallback = true
        store.allowTerminalClipboard = false
        store.speechEngine = .system
        store.speechAccent = .us
        store.editingProviderID = SettingsStore.googleAIStudioID
        store.updateEditingProvider {
            $0.apiKey = "AIzaSy-DEMO-PLACEHOLDER"
            $0.model = "gemini-2.5-flash"
        }

        let view = SettingsWindowView(settings: store)
        snapshot(view: view, size: CGSize(width: 616, height: 560), padded: false, to: url)
    }

    private static func renderLearningHistory(tempDir: URL, to url: URL) {
        let dbURL = tempDir.appendingPathComponent("memory.sqlite")
        let dictPath = tempDir.appendingPathComponent("missing-dict.sqlite").path
        let store = LocalMemoryStore(databaseURL: dbURL)
        let dict = OfflineDictionary(sqlitePath: dictPath)

        _ = store.recordWordLookup(
            lemma: "leverage",
            pos: "any",
            rawText: "leveraging",
            appBundle: "com.apple.Preview",
            appName: "Preview",
            contextSnippet: "Leveraging open standards helps teams reduce switching costs."
        )
        _ = store.recordWordLookup(
            lemma: "impose",
            pos: "any",
            rawText: "impose",
            appBundle: "com.apple.Safari",
            appName: "Safari",
            contextSnippet: "The policy may impose substantial fiscal costs in the short run."
        )
        _ = store.recordWordLookup(
            lemma: "resilient",
            pos: "any",
            rawText: "resilient",
            appBundle: "com.microsoft.VSCode",
            appName: "VS Code",
            contextSnippet: "Design resilient local-first tools that stay responsive offline."
        )

        let vm = LearningHistoryViewModel(store: store, dictionary: dict)
        // Use synthetic summaries so screenshots remain deterministic even without ECDICT.
        let sampleRows = [
            LearningWordRow(
                record: WordMemoryRecord(
                    memoryKey: "leverage|any",
                    lemma: "leverage",
                    pos: "any",
                    status: "learning",
                    lookupCount: 5,
                    firstSeenAt: Date().addingTimeInterval(-86400 * 6),
                    lastSeenAt: Date().addingTimeInterval(-300),
                    lastAppName: "Preview",
                    lastSnippet: "Leveraging open standards helps teams reduce switching costs."
                ),
                phonetic: "/ˈlevərɪdʒ/",
                shortMeaning: "v. 利用，借助；n. 杠杆作用，影响力"
            ),
            LearningWordRow(
                record: WordMemoryRecord(
                    memoryKey: "impose|any",
                    lemma: "impose",
                    pos: "any",
                    status: "learning",
                    lookupCount: 3,
                    firstSeenAt: Date().addingTimeInterval(-86400 * 4),
                    lastSeenAt: Date().addingTimeInterval(-7200),
                    lastAppName: "Safari",
                    lastSnippet: "The policy may impose substantial fiscal costs in the short run."
                ),
                phonetic: "/ɪmˈpoʊz/",
                shortMeaning: "v. 强加，征收；带来（负担、成本）"
            ),
            LearningWordRow(
                record: WordMemoryRecord(
                    memoryKey: "resilient|any",
                    lemma: "resilient",
                    pos: "any",
                    status: "learning",
                    lookupCount: 2,
                    firstSeenAt: Date().addingTimeInterval(-86400 * 2),
                    lastSeenAt: Date().addingTimeInterval(-86400),
                    lastAppName: "VS Code",
                    lastSnippet: "Design resilient local-first tools that stay responsive offline."
                ),
                phonetic: "/rɪˈzɪljənt/",
                shortMeaning: "adj. 有韧性的，能迅速恢复的"
            )
        ]

        // Render via a lightweight wrapper that displays the exact LearningHistoryWindowView chrome.
        let view = LearningHistorySnapshotWrapper(rows: sampleRows, baseVM: vm)
        snapshot(view: view, size: CGSize(width: 680, height: 480), padded: false, to: url)
    }

    private static func snapshot<V: View>(view: V, size: CGSize, padded: Bool, to url: URL) {
        let wrapped: AnyView
        if padded {
            wrapped = AnyView(
                view
                    .padding(24)
                    .background(Color(red: 242 / 255, green: 241 / 255, blue: 235 / 255))
                    .preferredColorScheme(.light)
            )
        } else {
            wrapped = AnyView(view.preferredColorScheme(.light))
        }

        let hosting = NSHostingView(rootView: wrapped)
        hosting.appearance = NSAppearance(named: .aqua)

        let fit = hosting.fittingSize
        let finalSize = CGSize(
            width: max(size.width, padded ? fit.width : size.width),
            height: padded ? fit.height : size.height
        )
        hosting.frame = CGRect(origin: .zero, size: finalSize)

        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -10000, y: -10000), size: finalSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = NSColor(red: 250 / 255, green: 249 / 255, blue: 245 / 255, alpha: 1)
        window.contentView = hosting
        window.orderBack(nil)

        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        hosting.layoutSubtreeIfNeeded()

        let scale: CGFloat = 2
        let pixelW = Int(finalSize.width * scale)
        let pixelH = Int(finalSize.height * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            window.orderOut(nil)
            fatalError("Failed to allocate bitmap for \(url.lastPathComponent)")
        }
        rep.size = finalSize
        hosting.cacheDisplay(in: hosting.bounds, to: rep)

        if let pngData = rep.representation(using: .png, properties: [:]) {
            try? pngData.write(to: url)
        }
        window.orderOut(nil)
    }
}

private struct LearningHistorySnapshotWrapper: View {
    let rows: [LearningWordRow]
    @ObservedObject var baseVM: LearningHistoryViewModel

    var body: some View {
        LearningHistoryWindowView(viewModel: baseVM)
            .onAppear {
                baseVM.setSnapshotRowsForDebug(rows)
            }
    }
}
#endif
