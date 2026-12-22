import CryptoKit
import Foundation
import SQLite3

public enum WordMemoryStatusFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "全部"
    case learning = "学习中"
    case muted = "已静音"

    public var id: String { rawValue }
}

public enum WordMemorySort: String, CaseIterable, Identifiable, Sendable {
    case frequency = "高频"
    case recent = "最近"

    public var id: String { rawValue }
}

public struct WordMemoryRecord: Sendable, Equatable, Identifiable {
    public var id: String { memoryKey }
    public let memoryKey: String
    public let lemma: String
    public let pos: String
    public let status: String
    public let lookupCount: Int
    public let firstSeenAt: Date
    public let lastSeenAt: Date
    public let lastAppName: String
    public let lastSnippet: String?

    public var isMuted: Bool { status == "muted" }

    public init(
        memoryKey: String,
        lemma: String,
        pos: String,
        status: String,
        lookupCount: Int,
        firstSeenAt: Date,
        lastSeenAt: Date,
        lastAppName: String,
        lastSnippet: String?
    ) {
        self.memoryKey = memoryKey
        self.lemma = lemma
        self.pos = pos
        self.status = status
        self.lookupCount = lookupCount
        self.firstSeenAt = firstSeenAt
        self.lastSeenAt = lastSeenAt
        self.lastAppName = lastAppName
        self.lastSnippet = lastSnippet
    }
}

public struct ExportWordRow: Sendable, Equatable {
    public let lemma: String
    public let phonetic: String
    public let meaning: String
    public let snippet: String
    public let lookupCount: Int
    public let appName: String

    public init(
        lemma: String,
        phonetic: String,
        meaning: String,
        snippet: String,
        lookupCount: Int,
        appName: String
    ) {
        self.lemma = lemma
        self.phonetic = phonetic
        self.meaning = meaning
        self.snippet = snippet
        self.lookupCount = lookupCount
        self.appName = appName
    }
}

public struct MemoryCue: Sendable, Equatable {
    public let memoryKey: String
    public let lemma: String
    public let lookupCount: Int
    public let previousAppName: String
    public let previousSnippet: String?
    public let relativeTimeText: String

    public init(
        memoryKey: String,
        lemma: String,
        lookupCount: Int,
        previousAppName: String,
        previousSnippet: String?,
        relativeTimeText: String
    ) {
        self.memoryKey = memoryKey
        self.lemma = lemma
        self.lookupCount = lookupCount
        self.previousAppName = previousAppName
        self.previousSnippet = previousSnippet
        self.relativeTimeText = relativeTimeText
    }
}

/// 三张极简本地 SQLite（WAL）表：
/// 1. word_memory：按 词元|词性 存储学习状态、跨天计数与最近语境
/// 2. lookup_events：查词/查句流水（用于防抖与回溯）
/// 3. analysis_cache：归一化句子哈希 + Prompt 版本 + 模型名缓存
public final class LocalMemoryStore: @unchecked Sendable {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "app.glossa.memory.serial")
    private let debounceSeconds: TimeInterval = 30 * 60
    private let maxCacheRows = 1500

    public init(databaseURL: URL? = nil) {
        let url: URL
        if let databaseURL {
            url = databaseURL
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let glossaDir = support.appendingPathComponent("Glossa", isDirectory: true)
            let legacyDir = support.appendingPathComponent("Chunkly", isDirectory: true)
            let glossaDB = glossaDir.appendingPathComponent("memory.sqlite")
            let legacyDB = legacyDir.appendingPathComponent("memory.sqlite")
            // 兼容更名前已有的本地记忆库，避免升级丢历史。
            if FileManager.default.fileExists(atPath: glossaDB.path) || !FileManager.default.fileExists(atPath: legacyDB.path) {
                try? FileManager.default.createDirectory(at: glossaDir, withIntermediateDirectories: true)
                url = glossaDB
            } else {
                url = legacyDB
            }
        }

        var handle: OpaquePointer?
        if sqlite3_open(url.path, &handle) == SQLITE_OK, let handle {
            db = handle
            sqlite3_busy_timeout(handle, 2000)
            execute("PRAGMA journal_mode=WAL;")
            createSchema()
        }
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    /// 记录一次主动查词事件；同一应用 30 分钟内连查做防抖不递增计数；
    /// 若该词未静音且属于“跨天或跨应用再遇”，则返回温和的回忆线索。
    public func recordWordLookup(
        lemma: String,
        pos: String = "any",
        rawText: String,
        appBundle: String,
        appName: String,
        contextSnippet: String?,
        now: Date = Date()
    ) -> MemoryCue? {
        let normLemma = lemma.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normLemma.isEmpty else { return nil }
        let key = "\(normLemma)|\(pos.lowercased())"
        let nowTs = now.timeIntervalSince1970

        return queue.sync {
            guard let db else { return nil }

            insertEvent(db: db, memoryKey: key, rawText: rawText, appBundle: appBundle, appName: appName, ts: nowTs)

            let existing = fetchWordMemory(db: db, key: key)
            let clippedSnippet = contextSnippet.map { String($0.prefix(90)) }

            if let existing {
                let elapsed = nowTs - existing.lastSeenAt
                let sameAppRecent = (existing.lastAppBundle == appBundle && elapsed < debounceSeconds)
                let newCount = sameAppRecent ? existing.lookupCount : (existing.lookupCount + 1)
                let newLastSeenAt = sameAppRecent ? existing.lastSeenAt : nowTs

                updateWordMemory(
                    db: db,
                    key: key,
                    lookupCount: newCount,
                    lastSeenAt: newLastSeenAt,
                    lastAppBundle: appBundle,
                    lastAppName: appName,
                    lastSnippet: clippedSnippet ?? existing.lastSnippet
                )

                guard existing.status != "muted", !sameAppRecent else { return nil }

                let crossDay = elapsed >= 24 * 3600
                let crossApp = existing.lastAppBundle != appBundle
                let frequentLookup = newCount >= 3
                guard crossDay || crossApp || frequentLookup else { return nil }

                return MemoryCue(
                    memoryKey: key,
                    lemma: normLemma,
                    lookupCount: newCount,
                    previousAppName: existing.lastAppName,
                    previousSnippet: existing.lastSnippet,
                    relativeTimeText: Self.formatRelativeTime(seconds: elapsed)
                )
            } else {
                insertWordMemory(
                    db: db,
                    key: key,
                    lemma: normLemma,
                    pos: pos.lowercased(),
                    ts: nowTs,
                    appBundle: appBundle,
                    appName: appName,
                    snippet: clippedSnippet
                )
                return nil
            }
        }
    }

    public func muteWord(memoryKey: String) {
        setWordStatus(memoryKey: memoryKey, status: "muted")
    }

    public func setWordStatus(memoryKey: String, status: String) {
        queue.sync {
            guard let db else { return }
            let sql = "UPDATE word_memory SET status = ? WHERE memory_key = ?"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: status)
            bindText(stmt, index: 2, value: memoryKey)
            sqlite3_step(stmt)
        }
    }

    public func deleteWordMemory(memoryKey: String) {
        queue.sync {
            guard let db else { return }
            sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil)
            let deleteEventsSQL = "DELETE FROM lookup_events WHERE memory_key = ?"
            var eventsStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, deleteEventsSQL, -1, &eventsStmt, nil) == SQLITE_OK, let eventsStmt {
                bindText(eventsStmt, index: 1, value: memoryKey)
                sqlite3_step(eventsStmt)
                sqlite3_finalize(eventsStmt)
            }
            let deleteWordSQL = "DELETE FROM word_memory WHERE memory_key = ?"
            var wordStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, deleteWordSQL, -1, &wordStmt, nil) == SQLITE_OK, let wordStmt {
                bindText(wordStmt, index: 1, value: memoryKey)
                sqlite3_step(wordStmt)
                sqlite3_finalize(wordStmt)
            }
            sqlite3_exec(db, "COMMIT;", nil, nil, nil)
        }
    }

    public func listWordMemories(
        search: String = "",
        filter: WordMemoryStatusFilter = .all,
        sortBy: WordMemorySort = .frequency
    ) -> [WordMemoryRecord] {
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return queue.sync {
            guard let db else { return [] }

            var conditions: [String] = []
            var bindings: [String] = []

            switch filter {
            case .all:
                break
            case .learning:
                conditions.append("status = ?")
                bindings.append("learning")
            case .muted:
                conditions.append("status = ?")
                bindings.append("muted")
            }

            if !trimmed.isEmpty {
                let escaped = Self.escapeLikePattern(trimmed)
                let pattern = "%\(escaped)%"
                conditions.append("(lemma LIKE ? ESCAPE '\\' OR COALESCE(last_snippet, '') LIKE ? ESCAPE '\\')")
                bindings.append(pattern)
                bindings.append(pattern)
            }

            let whereClause = conditions.isEmpty ? "" : "WHERE \(conditions.joined(separator: " AND "))"
            let orderClause: String
            switch sortBy {
            case .frequency:
                orderClause = "ORDER BY lookup_count DESC, last_seen_at DESC"
            case .recent:
                orderClause = "ORDER BY last_seen_at DESC"
            }

            let sql = """
            SELECT memory_key, lemma, pos, status, lookup_count, first_seen_at, last_seen_at, last_app_name, last_snippet
            FROM word_memory
            \(whereClause)
            \(orderClause)
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }

            for (offset, value) in bindings.enumerated() {
                bindText(stmt, index: Int32(offset + 1), value: value)
            }

            func text(_ idx: Int32) -> String? {
                sqlite3_column_text(stmt, idx).map { String(cString: $0) }
            }

            var records: [WordMemoryRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let key = text(0), let lemma = text(1) else { continue }
                records.append(WordMemoryRecord(
                    memoryKey: key,
                    lemma: lemma,
                    pos: text(2) ?? "any",
                    status: text(3) ?? "learning",
                    lookupCount: Int(sqlite3_column_int(stmt, 4)),
                    firstSeenAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)),
                    lastSeenAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 6)),
                    lastAppName: text(7) ?? "",
                    lastSnippet: text(8)
                ))
            }
            return records
        }
    }

    public static func buildCSV(rows: [ExportWordRow]) -> String {
        var lines: [String] = ["词头,音标,释义,例句,次数,来源应用"]
        lines.reserveCapacity(rows.count + 1)
        for row in rows {
            let fields = [
                row.lemma,
                row.phonetic,
                row.meaning,
                row.snippet,
                String(row.lookupCount),
                row.appName
            ]
            lines.append(fields.map(escapeCSVField).joined(separator: ","))
        }
        return "\u{FEFF}" + lines.joined(separator: "\r\n")
    }

    public static func buildAnkiTSV(rows: [ExportWordRow]) -> String {
        var lines: [String] = ["词头\t音标\t释义\t例句\t来源应用"]
        lines.reserveCapacity(rows.count + 1)
        for row in rows {
            let fields = [
                row.lemma,
                row.phonetic,
                row.meaning,
                row.snippet,
                row.appName
            ]
            lines.append(fields.map(escapeTSVField).joined(separator: "\t"))
        }
        return lines.joined(separator: "\n")
    }

    public func getCachedAnalysis(normalizedText: String, model: String, promptVersion: String) -> String? {
        let key = Self.makeCacheKey(text: normalizedText, model: model, promptVersion: promptVersion)
        return queue.sync {
            guard let db else { return nil }
            let sql = "SELECT result_json FROM analysis_cache WHERE cache_key = ? LIMIT 1"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: key)
            guard sqlite3_step(stmt) == SQLITE_ROW, let ptr = sqlite3_column_text(stmt, 0) else { return nil }
            return String(cString: ptr)
        }
    }

    public func saveCachedAnalysis(
        normalizedText: String,
        model: String,
        promptVersion: String,
        resultJSON: String,
        now: Date = Date()
    ) {
        let key = Self.makeCacheKey(text: normalizedText, model: model, promptVersion: promptVersion)
        let nowTs = now.timeIntervalSince1970
        queue.sync {
            guard let db else { return }
            let sql = """
            INSERT OR REPLACE INTO analysis_cache (cache_key, result_json, model, prompt_version, created_at)
            VALUES (?, ?, ?, ?, ?)
            """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, index: 1, value: key)
                bindText(stmt, index: 2, value: resultJSON)
                bindText(stmt, index: 3, value: model)
                bindText(stmt, index: 4, value: promptVersion)
                sqlite3_bind_double(stmt, 5, nowTs)
                sqlite3_step(stmt)
            }
            pruneCacheIfNeeded(db: db)
        }
    }

    public static func makeCacheKey(text: String, model: String, promptVersion: String) -> String {
        let canonical = text.precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let raw = "\(canonical)|\(model)|\(promptVersion)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private struct WordRow {
        let status: String
        let lookupCount: Int
        let lastSeenAt: Double
        let lastAppBundle: String
        let lastAppName: String
        let lastSnippet: String?
    }

    private func createSchema() {
        execute("""
        CREATE TABLE IF NOT EXISTS word_memory (
            memory_key TEXT PRIMARY KEY,
            lemma TEXT NOT NULL,
            pos TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'learning',
            lookup_count INTEGER NOT NULL DEFAULT 1,
            first_seen_at REAL NOT NULL,
            last_seen_at REAL NOT NULL,
            last_app_bundle TEXT NOT NULL,
            last_app_name TEXT NOT NULL,
            last_snippet TEXT
        );
        """)
        execute("""
        CREATE TABLE IF NOT EXISTS lookup_events (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            memory_key TEXT NOT NULL,
            raw_text TEXT NOT NULL,
            app_bundle TEXT NOT NULL,
            app_name TEXT NOT NULL,
            created_at REAL NOT NULL
        );
        """)
        execute("""
        CREATE TABLE IF NOT EXISTS analysis_cache (
            cache_key TEXT PRIMARY KEY,
            result_json TEXT NOT NULL,
            model TEXT NOT NULL,
            prompt_version TEXT NOT NULL,
            created_at REAL NOT NULL
        );
        """)
    }

    private func execute(_ sql: String) {
        guard let db else { return }
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func fetchWordMemory(db: OpaquePointer, key: String) -> WordRow? {
        let sql = """
        SELECT status, lookup_count, last_seen_at, last_app_bundle, last_app_name, last_snippet
        FROM word_memory WHERE memory_key = ? LIMIT 1
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: key)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }

        func text(_ idx: Int32) -> String? {
            sqlite3_column_text(stmt, idx).map { String(cString: $0) }
        }
        return WordRow(
            status: text(0) ?? "learning",
            lookupCount: Int(sqlite3_column_int(stmt, 1)),
            lastSeenAt: sqlite3_column_double(stmt, 2),
            lastAppBundle: text(3) ?? "",
            lastAppName: text(4) ?? "",
            lastSnippet: text(5)
        )
    }

    private func insertWordMemory(
        db: OpaquePointer,
        key: String,
        lemma: String,
        pos: String,
        ts: Double,
        appBundle: String,
        appName: String,
        snippet: String?
    ) {
        let sql = """
        INSERT INTO word_memory
        (memory_key, lemma, pos, status, lookup_count, first_seen_at, last_seen_at, last_app_bundle, last_app_name, last_snippet)
        VALUES (?, ?, ?, 'learning', 1, ?, ?, ?, ?, ?)
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: key)
        bindText(stmt, index: 2, value: lemma)
        bindText(stmt, index: 3, value: pos)
        sqlite3_bind_double(stmt, 4, ts)
        sqlite3_bind_double(stmt, 5, ts)
        bindText(stmt, index: 6, value: appBundle)
        bindText(stmt, index: 7, value: appName)
        if let snippet {
            bindText(stmt, index: 8, value: snippet)
        } else {
            sqlite3_bind_null(stmt, 8)
        }
        sqlite3_step(stmt)
    }

    private func updateWordMemory(
        db: OpaquePointer,
        key: String,
        lookupCount: Int,
        lastSeenAt: Double,
        lastAppBundle: String,
        lastAppName: String,
        lastSnippet: String?
    ) {
        let sql = """
        UPDATE word_memory
        SET lookup_count = ?, last_seen_at = ?, last_app_bundle = ?, last_app_name = ?, last_snippet = ?
        WHERE memory_key = ?
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(lookupCount))
        sqlite3_bind_double(stmt, 2, lastSeenAt)
        bindText(stmt, index: 3, value: lastAppBundle)
        bindText(stmt, index: 4, value: lastAppName)
        if let lastSnippet {
            bindText(stmt, index: 5, value: lastSnippet)
        } else {
            sqlite3_bind_null(stmt, 5)
        }
        bindText(stmt, index: 6, value: key)
        sqlite3_step(stmt)
    }

    private func insertEvent(
        db: OpaquePointer,
        memoryKey: String,
        rawText: String,
        appBundle: String,
        appName: String,
        ts: Double
    ) {
        let sql = "INSERT INTO lookup_events (memory_key, raw_text, app_bundle, app_name, created_at) VALUES (?, ?, ?, ?, ?)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: memoryKey)
        bindText(stmt, index: 2, value: String(rawText.prefix(200)))
        bindText(stmt, index: 3, value: appBundle)
        bindText(stmt, index: 4, value: appName)
        sqlite3_bind_double(stmt, 5, ts)
        sqlite3_step(stmt)
    }

    private func pruneCacheIfNeeded(db: OpaquePointer) {
        let sql = """
        DELETE FROM analysis_cache
        WHERE cache_key IN (
            SELECT cache_key FROM analysis_cache
            ORDER BY created_at DESC
            LIMIT -1 OFFSET \(maxCacheRows)
        );
        """
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    // SQLITE_TRANSIENT 强制 SQLite 复制字符串，避免临时缓冲区释放后悬垂读取。
    private func bindText(_ stmt: OpaquePointer, index: Int32, value: String) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = value.withCString { cStr in
            sqlite3_bind_text(stmt, index, cStr, -1, transient)
        }
    }

    private static func escapeLikePattern(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    private static func escapeCSVField(_ value: String) -> String {
        let needsQuoting = value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r")
        guard needsQuoting else { return value }
        return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    private static func escapeTSVField(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
    }

    private static func formatRelativeTime(seconds: TimeInterval) -> String {
        let mins = Int(seconds / 60)
        if mins < 60 { return "\(max(1, mins)) 分钟前" }
        let hours = Int(seconds / 3600)
        if hours < 24 { return "\(hours) 小时前" }
        let days = Int(seconds / 86400)
        return "\(days) 天前"
    }
}
