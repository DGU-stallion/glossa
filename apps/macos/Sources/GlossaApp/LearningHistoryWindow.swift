import AppKit
import GlossaCore
import SwiftUI
import UniformTypeIdentifiers

public struct LearningWordRow: Identifiable, Equatable, Sendable {
    public let record: WordMemoryRecord
    public let phonetic: String?
    public let shortMeaning: String?

    public var id: String { record.id }

    public var exportRow: ExportWordRow {
        ExportWordRow(
            lemma: record.lemma,
            phonetic: phonetic ?? "",
            meaning: shortMeaning ?? "",
            snippet: record.lastSnippet ?? "",
            lookupCount: record.lookupCount,
            appName: record.lastAppName
        )
    }

    public init(record: WordMemoryRecord, phonetic: String?, shortMeaning: String?) {
        self.record = record
        self.phonetic = phonetic
        self.shortMeaning = shortMeaning
    }
}

@MainActor
public final class LearningHistoryViewModel: ObservableObject {
    private struct CachedDictSummary: Sendable {
        let phonetic: String?
        let shortMeaning: String?
    }

    private let store: LocalMemoryStore
    private let dictionary: OfflineDictionary
    private var dictCache: [String: CachedDictSummary] = [:]
    private var reloadGeneration: UInt64 = 0
    private var enrichmentTask: Task<Void, Never>?
    private var searchDebounceTask: Task<Void, Never>?

    @Published public var searchText: String = "" {
        didSet {
            if oldValue != searchText {
                scheduleSearchReload()
            }
        }
    }

    @Published public var statusFilter: WordMemoryStatusFilter = .all {
        didSet {
            if oldValue != statusFilter {
                reload()
            }
        }
    }

    @Published public var sortBy: WordMemorySort = .frequency {
        didSet {
            if oldValue != sortBy {
                reload()
            }
        }
    }

    @Published public private(set) var rows: [LearningWordRow] = []
    @Published public private(set) var exportNotice: String?

    public init(store: LocalMemoryStore, dictionary: OfflineDictionary) {
        self.store = store
        self.dictionary = dictionary
        reload()
    }

    #if DEBUG
    func setSnapshotRowsForDebug(_ rows: [LearningWordRow]) {
        enrichmentTask?.cancel()
        enrichmentTask = nil
        self.rows = rows
    }
    #endif

    public func reload() {
        searchDebounceTask?.cancel()
        searchDebounceTask = nil
        enrichmentTask?.cancel()
        enrichmentTask = nil
        reloadGeneration &+= 1
        let generation = reloadGeneration

        let records = store.listWordMemories(
            search: searchText,
            filter: statusFilter,
            sortBy: sortBy
        )

        var missingByKey: [String: String] = [:]
        for record in records {
            let key = record.lemma.lowercased()
            if dictCache[key] == nil, missingByKey[key] == nil {
                missingByKey[key] = record.lemma
            }
        }

        if missingByKey.isEmpty {
            rows = buildRows(from: records)
            return
        }

        // DCSCopyTextDefinition performs synchronous IPC; keep lookups off MainActor.
        let dictionary = self.dictionary
        let pendingLookups = missingByKey
        enrichmentTask = Task.detached(priority: .userInitiated) { [weak self] in
            var fetched: [String: CachedDictSummary] = [:]
            fetched.reserveCapacity(pendingLookups.count)
            for (key, lemma) in pendingLookups {
                if Task.isCancelled { return }
                let entry = dictionary.lookup(lemma)
                fetched[key] = CachedDictSummary(
                    phonetic: entry?.phonetic?.trimmingCharacters(in: .whitespacesAndNewlines),
                    shortMeaning: entry?.shortMeaning.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }
            if Task.isCancelled { return }
            await MainActor.run { [weak self] in
                guard let self, self.reloadGeneration == generation else { return }
                self.enrichmentTask = nil
                for (key, summary) in fetched {
                    self.dictCache[key] = summary
                }
                self.rows = self.buildRows(from: records)
            }
        }
    }

    public func toggleMute(for row: LearningWordRow) {
        let nextStatus = row.record.isMuted ? "learning" : "muted"
        store.setWordStatus(memoryKey: row.record.memoryKey, status: nextStatus)
        reload()
    }

    public func confirmDelete(_ row: LearningWordRow) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "确定删除「\(row.record.lemma)」及其查词记录？"
        alert.informativeText = "删除后无法恢复。"
        let deleteButton = alert.addButton(withTitle: "删除")
        deleteButton.hasDestructiveAction = true
        alert.addButton(withTitle: "取消")

        let handleResponse: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.delete(row)
        }

        if let hostWindow = NSApp.keyWindow {
            alert.beginSheetModal(for: hostWindow, completionHandler: handleResponse)
        } else {
            handleResponse(alert.runModal())
        }
    }

    public func delete(_ row: LearningWordRow) {
        store.deleteWordMemory(memoryKey: row.record.memoryKey)
        reload()
    }

    public func clearExportNotice() {
        exportNotice = nil
    }

    public func exportCSV() {
        let content = LocalMemoryStore.buildCSV(rows: rows.map(\.exportRow))
        saveExport(
            content: content,
            defaultFilename: "glossa-words.csv",
            contentType: .commaSeparatedText,
            label: "CSV"
        )
    }

    public func exportAnkiTSV() {
        let content = LocalMemoryStore.buildAnkiTSV(rows: rows.map(\.exportRow))
        saveExport(
            content: content,
            defaultFilename: "glossa-anki.tsv",
            contentType: .tabSeparatedText,
            label: "Anki TSV"
        )
    }

    private func scheduleSearchReload() {
        searchDebounceTask?.cancel()
        searchDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let self else { return }
            self.reload()
        }
    }

    private func buildRows(from records: [WordMemoryRecord]) -> [LearningWordRow] {
        records.map { record in
            let summary = dictCache[record.lemma.lowercased()]
            return LearningWordRow(
                record: record,
                phonetic: summary?.phonetic,
                shortMeaning: summary?.shortMeaning
            )
        }
    }

    private func saveExport(
        content: String,
        defaultFilename: String,
        contentType: UTType,
        label: String
    ) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultFilename
        panel.allowedContentTypes = [contentType]
        panel.canCreateDirectories = true

        let recordCount = rows.count
        let handleResponse: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
                self.exportNotice = "已导出 \(recordCount) 条记录到 \(url.lastPathComponent)"
            } catch {
                self.exportNotice = "导出 \(label) 失败：\(error.localizedDescription)"
            }
        }

        if let hostWindow = NSApp.keyWindow {
            panel.beginSheetModal(for: hostWindow, completionHandler: handleResponse)
        } else {
            handleResponse(panel.runModal())
        }
    }
}

public struct LearningHistoryWindowView: View {
    @ObservedObject private var viewModel: LearningHistoryViewModel

    private let paperBg = Color(red: 250 / 255, green: 249 / 255, blue: 245 / 255)
    private let cardBg = Color.white
    private let borderHairline = Color(red: 224 / 255, green: 228 / 255, blue: 220 / 255)
    private let accentGreen = Color(red: 45 / 255, green: 90 / 255, blue: 74 / 255)
    private let sageSurface = Color(red: 219 / 255, green: 229 / 255, blue: 222 / 255)
    private let inkPrimary = Color(red: 47 / 255, green: 52 / 255, blue: 46 / 255)
    private let inkSecondary = Color(red: 92 / 255, green: 96 / 255, blue: 90 / 255)
    private let inkMuted = Color(red: 120 / 255, green: 124 / 255, blue: 117 / 255)

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter
    }()

    public init(viewModel: LearningHistoryViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar
            filterBar

            if let notice = viewModel.exportNotice {
                noticeBanner(notice)
            }

            if viewModel.rows.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(viewModel.rows) { row in
                            wordCard(row)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(18)
        .frame(minWidth: 680, minHeight: 480)
        .background(paperBg)
        .preferredColorScheme(.light)
        .tint(accentGreen)
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            Text("学习记录")
                .font(.custom("Georgia", size: 18).weight(.bold))
                .foregroundStyle(inkPrimary)

            Text("\(viewModel.rows.count) 词")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(inkMuted)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(cardBg)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(borderHairline, lineWidth: 1))

            Spacer()

            exportPillButton(title: "导出 CSV", action: viewModel.exportCSV)
            exportPillButton(title: "导出 Anki", action: viewModel.exportAnkiTSV)
        }
    }

    private func exportPillButton(title: String, action: @escaping () -> Void) -> some View {
        let isEmpty = viewModel.rows.isEmpty
        return Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isEmpty ? inkMuted : accentGreen)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(isEmpty ? cardBg : sageSurface)
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke(isEmpty ? borderHairline : accentGreen.opacity(0.2), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(isEmpty)
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(inkMuted)
                TextField("搜索词元或例句", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(inkPrimary)
                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(inkMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(cardBg)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(borderHairline, lineWidth: 1))

            Picker("状态", selection: $viewModel.statusFilter) {
                ForEach(WordMemoryStatusFilter.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 190)

            Picker("排序", selection: $viewModel.sortBy) {
                ForEach(WordMemorySort.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 112)
        }
    }

    private func noticeBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(accentGreen)
                .lineLimit(1)
            Spacer()
            Button {
                viewModel.clearExportNotice()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(inkMuted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(sageSurface.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(accentGreen.opacity(0.18), lineWidth: 1))
    }

    private func wordCard(_ row: LearningWordRow) -> some View {
        let record = row.record
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(record.lemma)
                    .font(.custom("Georgia", size: 16).weight(.bold))
                    .foregroundStyle(record.isMuted ? inkMuted : inkPrimary)

                if let phonetic = row.phonetic, !phonetic.isEmpty {
                    Text(phonetic)
                        .font(.system(size: 11.5))
                        .foregroundStyle(inkMuted)
                }

                Text("查 \(record.lookupCount) 次")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(record.isMuted ? inkMuted : accentGreen)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(record.isMuted ? paperBg : sageSurface)
                    .clipShape(Capsule())

                Spacer()

                Button {
                    viewModel.toggleMute(for: row)
                } label: {
                    Text(record.isMuted ? "恢复" : "静音")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(record.isMuted ? accentGreen : inkSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(record.isMuted ? sageSurface : paperBg)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(borderHairline, lineWidth: 1))
                }
                .buttonStyle(.plain)

                Button {
                    viewModel.confirmDelete(row)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(inkMuted)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("删除记录")
            }

            if let meaning = row.shortMeaning, !meaning.isEmpty {
                Text(meaning)
                    .font(.system(size: 13))
                    .foregroundStyle(record.isMuted ? inkMuted : inkSecondary)
                    .lineLimit(2)
            }

            if let snippet = record.lastSnippet, !snippet.isEmpty {
                HStack(spacing: 8) {
                    Rectangle()
                        .fill(borderHairline)
                        .frame(width: 2)
                    Text(snippet)
                        .font(.system(size: 11.5))
                        .foregroundStyle(inkMuted)
                        .lineLimit(2)
                }
                .padding(.top, 1)
            }

            HStack(spacing: 8) {
                if !record.lastAppName.isEmpty {
                    Text(record.lastAppName)
                }
                Text(Self.relativeFormatter.localizedString(for: record.lastSeenAt, relativeTo: Date()))
                if record.isMuted {
                    Text("已静音")
                }
                Spacer()
            }
            .font(.system(size: 11))
            .foregroundStyle(inkMuted)
            .padding(.top, 1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(borderHairline, lineWidth: 1))
    }

    private var emptyState: some View {
        let isFiltered = !viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || viewModel.statusFilter != .all
        return VStack(spacing: 8) {
            Image(systemName: isFiltered ? "magnifyingglass" : "book.closed")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(inkMuted)
            Text(isFiltered ? "没有匹配的词条" : "暂无学习记录")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(inkSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(cardBg.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(borderHairline, lineWidth: 1))
    }
}
