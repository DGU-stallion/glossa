import AppKit
import GlossaCore
import SwiftUI

@MainActor
public final class PaperCardViewModel: ObservableObject {
    @Published public var snapshot: CaptureSnapshot
    @Published public var showExpandedDetails = false

    @Published public var translationText: String?
    @Published public var translationEngine: String?
    @Published public var isTranslating = false
    @Published public var translationError: String?

    @Published public var dictionaryEntry: DictionaryEntry?
    @Published public var memoryCue: MemoryCue?
    @Published public var isMemoryCueMuted = false

    @Published public var aiAnalysis: LongSentenceAnalysis?
    @Published public var isAnalyzingAI = false
    @Published public var aiError: String?
    @Published public var isAIConfigured: Bool
    @Published public var didCopyTranslation = false

    public static func isWordOrShortPhrase(for text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 40 else { return false }
        let words = trimmed.split { $0.isWhitespace || $0.isNewline }
        return words.count <= 2
    }

    public var isWordOrShortPhrase: Bool {
        Self.isWordOrShortPhrase(for: snapshot.normalization.normalizedText)
    }

    public var preferredCardWidth: CGFloat {
        (!isWordOrShortPhrase && showExpandedDetails) ? 520 : 460
    }

    public init(
        snapshot: CaptureSnapshot,
        dictionaryEntry: DictionaryEntry? = nil,
        memoryCue: MemoryCue? = nil,
        isAIConfigured: Bool = false
    ) {
        self.snapshot = snapshot
        self.dictionaryEntry = dictionaryEntry
        self.memoryCue = memoryCue
        self.isAIConfigured = isAIConfigured
    }
}

public struct PaperCardView: View {
    @ObservedObject var viewModel: PaperCardViewModel
    @ObservedObject var speechService: SpeechService
    let onToggleTab: () -> Void
    let onClose: () -> Void
    let onOpenSettings: () -> Void
    let onOpenAISettings: () -> Void
    let onOpenAccessibilitySettings: () -> Void
    let onMuteMemoryCue: (String) -> Void
    let onRetryAIAnalysis: () -> Void
    let onRetryTranslation: () -> Void
    let onSpeakText: (String) -> Void
    let onCopyTranslation: (String) -> Void

    private let cardBg = Color.white
    private let bandBg = Color(red: 244 / 255, green: 244 / 255, blue: 239 / 255)
    private let chipNeutralBg = Color(red: 237 / 255, green: 238 / 255, blue: 232 / 255)
    private let borderOuter = Color(red: 175 / 255, green: 179 / 255, blue: 172 / 255).opacity(0.45)
    private let borderHairline = Color(red: 224 / 255, green: 228 / 255, blue: 220 / 255)
    private let inkPrimary = Color(red: 47 / 255, green: 52 / 255, blue: 46 / 255)
    private let inkSecondary = Color(red: 92 / 255, green: 96 / 255, blue: 90 / 255)
    private let inkMuted = Color(red: 120 / 255, green: 124 / 255, blue: 117 / 255)
    private let accentGreen = Color(red: 45 / 255, green: 90 / 255, blue: 74 / 255)
    private let sageSurface = Color(red: 219 / 255, green: 229 / 255, blue: 222 / 255)
    private let coreChipBg = Color(red: 228 / 255, green: 244 / 255, blue: 204 / 255)
    private let coreChipInk = Color(red: 79 / 255, green: 93 / 255, blue: 62 / 255)
    private let amberSurface = Color(red: 254 / 255, green: 243 / 255, blue: 199 / 255)
    private let amberInk = Color(red: 145 / 255, green: 92 / 255, blue: 22 / 255)

    private var cardWidth: CGFloat {
        viewModel.preferredCardWidth
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let errorHint = viewModel.snapshot.errorHint {
                errorSection(errorHint)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                footerBand(showTabButton: false)
            } else if viewModel.isWordOrShortPhrase {
                if let cue = viewModel.memoryCue, !viewModel.isMemoryCueMuted {
                    memoryCueBand(cue)
                }
                wordCardContent
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                wordFooterBand
            } else if viewModel.showExpandedDetails {
                sentenceExpandedContainer
                footerBand(showTabButton: true)
            } else {
                sentenceCompactTranslationOnly
                footerBand(showTabButton: true)
            }
        }
        .frame(width: cardWidth)
        .background {
            ZStack {
                cardBg
                WindowDragSurface()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(borderOuter, lineWidth: 1)
        )
    }

    private var sentenceCompactTranslationOnly: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let translated = viewModel.translationText {
                Text(translated)
                    .font(.system(size: 14.5))
                    .lineSpacing(5.5)
                    .foregroundStyle(inkPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                HStack(spacing: 8) {
                    if let notice = speechService.lastNotice, !notice.isEmpty {
                        Text(notice)
                            .font(.system(size: 10.5))
                            .foregroundStyle(amberInk)
                            .lineLimit(1)
                    }
                    Spacer()
                    if let engine = viewModel.translationEngine {
                        engineBadge(engine)
                    }
                    copyTranslationButton(translated)
                    speakerButton(for: viewModel.snapshot.normalization.normalizedText)
                }
            } else if viewModel.isTranslating {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("翻译中...")
                        .font(.system(size: 13))
                        .foregroundStyle(inkSecondary)
                    Spacer()
                    speakerButton(for: viewModel.snapshot.normalization.normalizedText)
                }
                .padding(.vertical, 6)
            } else if let err = viewModel.translationError {
                Text(viewModel.snapshot.normalization.normalizedText)
                    .font(.custom("Georgia", size: 14.5))
                    .lineSpacing(5)
                    .foregroundStyle(inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                HStack(spacing: 8) {
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundStyle(amberInk)
                        .lineLimit(2)
                    Spacer()
                    Button("重试", action: onRetryTranslation)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(accentGreen)
                        .buttonStyle(.plain)
                    speakerButton(for: viewModel.snapshot.normalization.normalizedText)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
    }

    // 展开态去掉英文原文（源页面本身可见），固定可拖动顶部栏，并用 ViewThatFits 避免短内容被 ScrollView 吞掉拖拽事件。
    private var sentenceExpandedContainer: some View {
        VStack(alignment: .leading, spacing: 0) {
            expandedDragHeader

            Rectangle()
                .fill(borderHairline.opacity(0.75))
                .frame(height: 1)

            ViewThatFits(in: .vertical) {
                expandedBodyContent
                ScrollView(.vertical, showsIndicators: true) {
                    expandedBodyContent
                }
            }
            .frame(maxHeight: 560)
        }
    }

    private var expandedDragHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("句子拆解")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(inkSecondary)

            if viewModel.snapshot.normalization.confidence == .low {
                Text("疑似双栏错行")
                    .font(.system(size: 10))
                    .foregroundStyle(amberInk)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(amberSurface.opacity(0.7))
                    .clipShape(Capsule())
            }

            Spacer()

            if let notice = speechService.lastNotice, !notice.isEmpty {
                Text(notice)
                    .font(.system(size: 10))
                    .foregroundStyle(amberInk)
                    .lineLimit(1)
            }

            if let engine = viewModel.translationEngine, viewModel.translationText != nil {
                engineBadge(engine)
            }

            if let translated = viewModel.translationText {
                copyTranslationButton(translated)
            }

            speakerButton(for: viewModel.snapshot.normalization.normalizedText)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .background {
            ZStack {
                bandBg.opacity(0.55)
                WindowDragSurface()
            }
        }
    }

    private var expandedBodyContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            compactTranslationRow

            if shouldShowBreakdownDivider {
                Rectangle()
                    .fill(borderHairline.opacity(0.75))
                    .frame(height: 1)
            }

            expandedLongSentenceSection
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            WindowDragSurface()
        }
    }

    private var shouldShowBreakdownDivider: Bool {
        if viewModel.translationText != nil || viewModel.isTranslating || viewModel.translationError != nil {
            if viewModel.isAnalyzingAI || viewModel.aiError != nil || !viewModel.isAIConfigured {
                return true
            }
            if let a = viewModel.aiAnalysis {
                return !a.coreEn.isEmpty || !a.coreZh.isEmpty || !a.components.isEmpty || !a.collocations.isEmpty || !a.vocabulary.isEmpty
            }
        }
        return false
    }

    private func copyTranslationButton(_ text: String) -> some View {
        Button {
            onCopyTranslation(text)
        } label: {
            Image(systemName: viewModel.didCopyTranslation ? "checkmark" : "doc.on.doc")
                .font(.system(size: 11.5, weight: viewModel.didCopyTranslation ? .semibold : .regular))
                .foregroundStyle(viewModel.didCopyTranslation ? accentGreen : inkMuted)
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(viewModel.didCopyTranslation ? "已复制译文" : "复制译文")
    }

    private func speakerButton(for rawText: String) -> some View {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let isThisActive = speechService.activeText == trimmed
        let isLoading = isThisActive && speechService.isLoadingRemote
        let isPlaying = isThisActive && speechService.isSpeaking

        return Button {
            onSpeakText(trimmed)
        } label: {
            Group {
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: isPlaying ? "stop.circle.fill" : "speaker.wave.2")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(isPlaying ? accentGreen : inkMuted)
                }
            }
            .frame(width: 24, height: 24)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(trimmed.isEmpty)
        .help(isPlaying ? "停止朗读" : "朗读英文")
    }

    private func engineBadge(_ name: String) -> some View {
        Text(name)
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(inkMuted)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(bandBg)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private func memoryCueBand(_ cue: MemoryCue) -> some View {
        let isFrequent = cue.lookupCount >= 3
        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                if isFrequent {
                    Text("第 \(cue.lookupCount) 次")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(amberInk)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(amberSurface)
                        .clipShape(Capsule())
                }

                Text(cueText(cue))
                    .font(.system(size: 11.5))
                    .foregroundStyle(isFrequent ? amberInk : inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 8)

                Button {
                    onMuteMemoryCue(cue.memoryKey)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("不再提醒")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(inkSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.9))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(borderHairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background {
                ZStack {
                    (isFrequent ? amberSurface.opacity(0.32) : bandBg.opacity(0.85))
                    WindowDragSurface()
                }
            }

            Rectangle()
                .fill(borderHairline.opacity(0.75))
                .frame(height: 1)
        }
    }

    private func cueText(_ cue: MemoryCue) -> String {
        let base = "上次查于 \(cue.relativeTimeText) · \(cue.previousAppName)"
        if let snippet = cue.previousSnippet, !snippet.isEmpty {
            let short = snippet.count > 22 ? "\(snippet.prefix(22))…" : snippet
            return "\(base)（“\(short)”）"
        }
        return base
    }

    private var wordCardContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(viewModel.dictionaryEntry?.headword ?? viewModel.snapshot.normalization.normalizedText)
                            .font(.custom("Georgia", size: 22).weight(.semibold))
                            .foregroundStyle(inkPrimary)
                            .textSelection(.enabled)

                        if let phonetic = viewModel.dictionaryEntry?.phonetic, !phonetic.isEmpty {
                            Text(phonetic)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(inkSecondary)
                                .lineLimit(1)
                        }

                        speakerButton(for: viewModel.dictionaryEntry?.headword ?? viewModel.snapshot.normalization.normalizedText)
                    }

                    Spacer(minLength: 8)

                    if let tag = viewModel.dictionaryEntry?.levelTag, !tag.isEmpty {
                        Text(tag)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(coreChipInk)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(sageSurface.opacity(0.7))
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }

                if let hint = viewModel.dictionaryEntry?.inflectionHint, !hint.isEmpty {
                    Text(hint)
                        .font(.system(size: 11.5))
                        .foregroundStyle(inkMuted)
                }

                if let notice = speechService.lastNotice, !notice.isEmpty {
                    Text(notice)
                        .font(.system(size: 10.5))
                        .foregroundStyle(amberInk)
                        .lineLimit(1)
                }
            }

            if let entry = viewModel.dictionaryEntry {
                if !entry.senses.isEmpty {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(entry.senses) { sense in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(sense.partOfSpeech ?? "")
                                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(accentGreen)
                                    .frame(width: 36, alignment: .trailing)

                                Text(sense.meaning)
                                    .font(.system(size: 14))
                                    .foregroundStyle(inkPrimary)
                                    .lineSpacing(3.5)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                } else {
                    Text(entry.shortMeaning)
                        .font(.system(size: 14))
                        .lineSpacing(3.5)
                        .foregroundStyle(inkPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            } else {
                compactTranslationRow
            }
        }
    }

    private func errorSection(_ message: String) -> some View {
        let needsPermission = message.contains("系统设置") || viewModel.snapshot.axErrorCode == -25211
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(viewModel.snapshot.appName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentGreen)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(sageSurface.opacity(0.75))
                    .clipShape(Capsule())
                Spacer()
                if needsPermission {
                    Button("打开系统设置", action: onOpenAccessibilitySettings)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(accentGreen)
                        .buttonStyle(.plain)
                }
            }

            Text(message)
                .font(.system(size: 13.5))
                .foregroundStyle(inkPrimary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var compactTranslationRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let translated = viewModel.translationText {
                Text(translated)
                    .font(.system(size: 13.5))
                    .lineSpacing(4.5)
                    .foregroundStyle(inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } else if viewModel.isTranslating {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("翻译中...")
                        .font(.system(size: 12.5))
                        .foregroundStyle(inkSecondary)
                }
            } else if let err = viewModel.translationError {
                HStack(spacing: 8) {
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundStyle(amberInk)
                        .lineLimit(2)
                    Spacer()
                    Button("重试", action: onRetryTranslation)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(accentGreen)
                        .buttonStyle(.plain)
                    speakerButton(for: viewModel.snapshot.normalization.normalizedText)
                }
            }
        }
    }

    private var expandedLongSentenceSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if viewModel.isAnalyzingAI {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("拆解长难句...")
                        .font(.system(size: 12))
                        .foregroundStyle(inkSecondary)
                }
                .padding(.vertical, 4)
            } else if let analysis = viewModel.aiAnalysis {
                aiAnalysisView(analysis)
            } else if !viewModel.isAIConfigured {
                HStack {
                    Text("未配置 AI 模型")
                        .font(.system(size: 12))
                        .foregroundStyle(inkSecondary)
                    Spacer()
                    Button("去配置", action: onOpenAISettings)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(accentGreen)
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(bandBg)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else if let aiError = viewModel.aiError {
                HStack(alignment: .top, spacing: 8) {
                    Text(aiError)
                        .font(.system(size: 11.5))
                        .foregroundStyle(amberInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("重试", action: onRetryAIAnalysis)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(accentGreen)
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(amberSurface.opacity(0.45))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private func hasVisibleAnalysisModules(_ analysis: LongSentenceAnalysis) -> Bool {
        !analysis.coreEn.isEmpty
            || !analysis.coreZh.isEmpty
            || !analysis.components.isEmpty
            || !analysis.collocations.isEmpty
            || !analysis.vocabulary.isEmpty
    }

    private func aiAnalysisView(_ analysis: LongSentenceAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if !hasVisibleAnalysisModules(analysis) {
                Text("暂无额外结构难点")
                    .font(.system(size: 12))
                    .foregroundStyle(inkMuted)
                    .padding(.vertical, 2)
            }

            if !analysis.coreEn.isEmpty || !analysis.coreZh.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    Text("主干")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(coreChipInk)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(coreChipBg)
                        .clipShape(Capsule())
                        .padding(.top, 1)

                    VStack(alignment: .leading, spacing: 2.5) {
                        if !analysis.coreEn.isEmpty {
                            Text(analysis.coreEn)
                                .font(.custom("Georgia", size: 14).weight(.medium))
                                .foregroundStyle(inkPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        if !analysis.coreZh.isEmpty {
                            Text(analysis.coreZh)
                                .font(.system(size: 12.5))
                                .foregroundStyle(inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .background(bandBg)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if !analysis.components.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("成分拆解")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(inkSecondary)

                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(analysis.components) { comp in
                            componentRow(comp)
                        }
                    }
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(borderHairline)
                            .frame(width: 1)
                            .padding(.vertical, 6)
                    }
                }
            }

            if !analysis.collocations.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Rectangle().fill(borderHairline.opacity(0.65)).frame(height: 1)
                    Text("固定搭配")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(inkSecondary)
                        .padding(.top, 2)

                    let useTwoColumns = analysis.collocations.allSatisfy { ($0.term.count + $0.meaning.count) <= 28 } && analysis.collocations.count >= 2
                    if useTwoColumns {
                        LazyVGrid(
                            columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)],
                            alignment: .leading,
                            spacing: 6
                        ) {
                            ForEach(analysis.collocations) { item in
                                collocationRow(item)
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(analysis.collocations) { item in
                                collocationRow(item)
                            }
                        }
                    }
                }
            }

            if !analysis.vocabulary.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Rectangle().fill(borderHairline.opacity(0.65)).frame(height: 1)
                    Text("熟词生义与难词")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(inkSecondary)
                        .padding(.top, 2)

                    VStack(alignment: .leading, spacing: 6.5) {
                        ForEach(analysis.vocabulary) { note in
                            vocabNoteRow(note)
                        }
                    }
                }
            }
        }
    }

    private func componentRow(_ comp: SentenceComponent) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Rectangle()
                .fill(borderHairline)
                .frame(width: 8, height: 1)
                .padding(.top, 8)
                .offset(x: -10)

            VStack(alignment: .leading, spacing: 3.5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(comp.index)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(comp.isCore ? coreChipInk : inkSecondary)
                        .frame(width: 16, height: 16)
                        .background(comp.isCore ? coreChipBg : chipNeutralBg)
                        .clipShape(Circle())

                    Text(comp.label)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(comp.isCore ? coreChipInk : inkSecondary)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(comp.isCore ? coreChipBg : chipNeutralBg)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

                    Text(comp.text)
                        .font(.custom("Georgia", size: 13).weight(comp.isCore ? .medium : .regular))
                        .foregroundStyle(inkPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }

                if let target = comp.attachesTo, !target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("→ \(target)")
                        .font(.system(size: 11))
                        .foregroundStyle(inkMuted)
                        .padding(.leading, 22)
                }

                if !comp.explain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(comp.explain)
                        .font(.system(size: 12))
                        .lineSpacing(3)
                        .foregroundStyle(inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 22)
                        .textSelection(.enabled)
                }
            }
            .padding(.leading, -4)
        }
    }

    private func collocationRow(_ item: CollocationItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(item.term)
                .font(.custom("Georgia", size: 13))
                .foregroundStyle(inkPrimary)
                .textSelection(.enabled)
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 1) {
                Text(item.meaning)
                    .font(.system(size: 12))
                    .foregroundStyle(inkSecondary)
                    .textSelection(.enabled)
                if let note = item.note, !note.isEmpty {
                    Text(note)
                        .font(.system(size: 10.5))
                        .foregroundStyle(inkMuted)
                }
            }
        }
    }

    private func vocabNoteRow(_ note: VocabNote) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(note.term)
                .font(.custom("Georgia", size: 13).weight(.medium))
                .foregroundStyle(inkPrimary)
                .textSelection(.enabled)

            Text(note.isPolysemy ? "熟词生义" : "难词")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(note.isPolysemy ? accentGreen : inkSecondary)
                .padding(.horizontal, 5.5)
                .padding(.vertical, 1.5)
                .background(note.isPolysemy ? sageSurface.opacity(0.65) : chipNeutralBg)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

            Group {
                if note.isPolysemy, let common = note.commonMeaning, !common.isEmpty {
                    Text("常见：\(common) → 本句：\(note.contextMeaning)")
                } else {
                    Text(note.contextMeaning)
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
        }
    }

    private var wordFooterBand: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(borderHairline.opacity(0.65))
                .frame(height: 1)

            HStack {
                escCloseButton

                Spacer()

                Button {
                    let word = viewModel.dictionaryEntry?.headword ?? viewModel.snapshot.normalization.normalizedText
                    if let encoded = word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                       let url = URL(string: "dict://\(encoded)") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Text("系统词典 ↗")
                        .font(.system(size: 11))
                        .foregroundStyle(inkSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8.5)
            .background {
                ZStack {
                    bandBg.opacity(0.45)
                    WindowDragSurface()
                }
            }
        }
    }

    private func footerBand(showTabButton: Bool) -> some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(borderHairline.opacity(0.65))
                .frame(height: 1)

            HStack {
                escCloseButton

                Spacer()

                if showTabButton {
                    Button(action: onToggleTab) {
                        HStack(spacing: 5) {
                            Text("Tab")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(viewModel.showExpandedDetails ? inkSecondary : Color.white.opacity(0.85))
                            Text(viewModel.showExpandedDetails ? "收起" : "拆解")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(viewModel.showExpandedDetails ? inkPrimary : Color.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(viewModel.showExpandedDetails ? chipNeutralBg : inkPrimary)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 9)
            .background {
                ZStack {
                    Color.white.opacity(0.95)
                    WindowDragSurface()
                }
            }
        }
    }

    private var escCloseButton: some View {
        Button(action: onClose) {
            HStack(spacing: 5) {
                Text("Esc")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(inkSecondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(chipNeutralBg)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                Text("关闭")
                    .font(.system(size: 11.5))
                    .foregroundStyle(inkMuted)
            }
        }
        .buttonStyle(.plain)
    }
}
