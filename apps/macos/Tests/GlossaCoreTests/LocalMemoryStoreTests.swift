import Foundation
import SQLite3
import Testing
@testable import GlossaCore

@Suite("LocalMemoryStore 三表记忆与缓存")
struct LocalMemoryStoreTests {
    private func makeTempDatabaseURL() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("glossa-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("memory.sqlite")
    }

    private func makeTempStore() -> (store: LocalMemoryStore, directory: URL) {
        let dbURL = makeTempDatabaseURL()
        return (LocalMemoryStore(databaseURL: dbURL), dbURL.deletingLastPathComponent())
    }

    private func countLookupEvents(databaseURL: URL, memoryKey: String) -> Int {
        var db: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            return -1
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        let sql = "SELECT COUNT(*) FROM lookup_events WHERE memory_key = ?"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return -1 }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = memoryKey.withCString { sqlite3_bind_text(stmt, 1, $0, -1, transient) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return -1 }
        return Int(sqlite3_column_int(stmt, 0))
    }

    @Test("同一应用 30 分钟内重复查词做防抖不递增且不弹窗提醒，跨天后再查给出温和线索")
    func debouncesSameAppAndSurfacesCrossDayCue() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        let first = store.recordWordLookup(
            lemma: "reluctant",
            pos: "adj",
            rawText: "reluctant",
            appBundle: "com.apple.Preview",
            appName: "Preview",
            contextSnippet: "...remained reluctant to adopt...",
            now: t0
        )
        #expect(first == nil)

        // 10 分钟后同应用重复查：防抖，不弹提醒
        let second = store.recordWordLookup(
            lemma: "reluctant",
            pos: "adj",
            rawText: "reluctant",
            appBundle: "com.apple.Preview",
            appName: "Preview",
            contextSnippet: "...remained reluctant to adopt...",
            now: t0.addingTimeInterval(600)
        )
        #expect(second == nil)

        // 3 天后再查：返回温和记忆线索，计数为 2（前两次防抖为 1）
        let third = store.recordWordLookup(
            lemma: "reluctant",
            pos: "adj",
            rawText: "reluctant",
            appBundle: "com.apple.Preview",
            appName: "Preview",
            contextSnippet: "...reluctant stakeholders...",
            now: t0.addingTimeInterval(3 * 86400)
        )
        #expect(third != nil)
        #expect(third?.lookupCount == 2)
        #expect(third?.previousAppName == "Preview")
        #expect(third?.relativeTimeText == "3 天前")

        // 点击不再提醒后，后续再遇不再返回线索
        if let key = third?.memoryKey {
            store.muteWord(memoryKey: key)
        }
        let fourth = store.recordWordLookup(
            lemma: "reluctant",
            pos: "adj",
            rawText: "reluctant",
            appBundle: "com.google.Chrome",
            appName: "Chrome",
            contextSnippet: nil,
            now: t0.addingTimeInterval(4 * 86400)
        )
        #expect(fourth == nil)
    }

    @Test("同一应用内非防抖时间段累计查询达到 3 次时主动返回记忆线索")
    func returnsMemoryCueAfterThreeLookupsEvenInSameAppAndDay() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(store.recordWordLookup(lemma: "leverage", rawText: "leverage", appBundle: "com.apple.Preview", appName: "Preview", contextSnippet: "s1", now: t0) == nil)
        #expect(store.recordWordLookup(lemma: "leverage", rawText: "leverage", appBundle: "com.apple.Preview", appName: "Preview", contextSnippet: "s2", now: t0.addingTimeInterval(3600)) == nil)
        let third = store.recordWordLookup(lemma: "leverage", rawText: "leverage", appBundle: "com.apple.Preview", appName: "Preview", contextSnippet: "s3", now: t0.addingTimeInterval(7200))
        #expect(third?.lookupCount == 3)
        #expect(third?.previousAppName == "Preview")
    }

    @Test("analysis_cache 按归一化文本、模型和 Prompt 版本准确命中")
    func cachesAndRetrievesByCanonicalKey() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let payload = "{\"plain_tip\":\"主干是提议未能解决瓶颈。\"}"

        store.saveCachedAnalysis(
            normalizedText: "The proposal failed to address the bottleneck.",
            model: "gemini-2.5-flash",
            promptVersion: "mvp-v1",
            resultJSON: payload
        )

        let hit = store.getCachedAnalysis(
            normalizedText: "  The proposal   failed to address the bottleneck. ",
            model: "gemini-2.5-flash",
            promptVersion: "mvp-v1"
        )
        #expect(hit == payload)

        let miss = store.getCachedAnalysis(
            normalizedText: "The proposal failed to address the bottleneck.",
            model: "gemini-2.5-flash",
            promptVersion: "mvp-v2"
        )
        #expect(miss == nil)
    }

    @Test("word_memory 支持列表检索、状态筛选以及按高频和最近排序")
    func listsSearchesFiltersAndSortsWordMemories() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // alpha: 查 3 次，时间较早
        _ = store.recordWordLookup(
            lemma: "alpha",
            pos: "n",
            rawText: "alpha",
            appBundle: "com.apple.Preview",
            appName: "Preview",
            contextSnippet: "alpha release notes",
            now: t0
        )
        _ = store.recordWordLookup(
            lemma: "alpha",
            pos: "n",
            rawText: "alpha",
            appBundle: "com.apple.Preview",
            appName: "Preview",
            contextSnippet: "alpha release notes",
            now: t0.addingTimeInterval(3600)
        )
        _ = store.recordWordLookup(
            lemma: "alpha",
            pos: "n",
            rawText: "alpha",
            appBundle: "com.apple.Safari",
            appName: "Safari",
            contextSnippet: "alpha 100% ready",
            now: t0.addingTimeInterval(7200)
        )

        // beta: 查 1 次，时间最新
        _ = store.recordWordLookup(
            lemma: "beta",
            pos: "n",
            rawText: "beta",
            appBundle: "com.google.Chrome",
            appName: "Chrome",
            contextSnippet: "latency bottleneck found",
            now: t0.addingTimeInterval(10_800)
        )

        // gamma: 查 2 次，随后静音
        _ = store.recordWordLookup(
            lemma: "gamma",
            pos: "v",
            rawText: "gamma",
            appBundle: "com.apple.Preview",
            appName: "Preview",
            contextSnippet: "gamma_test snippet",
            now: t0.addingTimeInterval(1800)
        )
        _ = store.recordWordLookup(
            lemma: "gamma",
            pos: "v",
            rawText: "gamma",
            appBundle: "com.apple.Safari",
            appName: "Safari",
            contextSnippet: "gamma_test snippet",
            now: t0.addingTimeInterval(5400)
        )
        store.setWordStatus(memoryKey: "gamma|v", status: "muted")

        let byFreq = store.listWordMemories(sortBy: .frequency)
        #expect(byFreq.map(\.lemma) == ["alpha", "gamma", "beta"])
        #expect(byFreq.first?.lookupCount == 3)
        #expect(byFreq.first?.lastAppName == "Safari")

        let byRecent = store.listWordMemories(sortBy: .recent)
        #expect(byRecent.map(\.lemma) == ["beta", "alpha", "gamma"])

        let learningOnly = store.listWordMemories(filter: .learning, sortBy: .frequency)
        #expect(learningOnly.map(\.lemma) == ["alpha", "beta"])

        let mutedOnly = store.listWordMemories(filter: .muted)
        #expect(mutedOnly.map(\.lemma) == ["gamma"])
        #expect(mutedOnly.first?.isMuted == true)

        let byLemma = store.listWordMemories(search: "ALP")
        #expect(byLemma.map(\.lemma) == ["alpha"])

        let bySnippet = store.listWordMemories(search: "bottleneck")
        #expect(bySnippet.map(\.lemma) == ["beta"])

        // 特殊通配符 % 和 _ 应按字面量匹配
        let literalPercent = store.listWordMemories(search: "100%")
        #expect(literalPercent.map(\.lemma) == ["alpha"])
        let literalUnderscore = store.listWordMemories(search: "gamma_")
        #expect(literalUnderscore.map(\.lemma) == ["gamma"])
    }

    @Test("word_memory 支持 muted 与 learning 双向切换，删除时同步清理 lookup_events")
    func togglesStatusAndDeletesRecordWithEvents() {
        let dbURL = makeTempDatabaseURL()
        let dir = dbURL.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LocalMemoryStore(databaseURL: dbURL)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        _ = store.recordWordLookup(
            lemma: "ephemeral",
            pos: "adj",
            rawText: "ephemeral",
            appBundle: "com.apple.Preview",
            appName: "Preview",
            contextSnippet: "ephemeral state",
            now: t0
        )
        _ = store.recordWordLookup(
            lemma: "ephemeral",
            pos: "adj",
            rawText: "ephemeral",
            appBundle: "com.google.Chrome",
            appName: "Chrome",
            contextSnippet: "ephemeral cache",
            now: t0.addingTimeInterval(3600)
        )
        _ = store.recordWordLookup(
            lemma: "keep",
            pos: "v",
            rawText: "keep",
            appBundle: "com.apple.Preview",
            appName: "Preview",
            contextSnippet: nil,
            now: t0
        )

        store.setWordStatus(memoryKey: "ephemeral|adj", status: "muted")
        #expect(store.listWordMemories(filter: .muted).map(\.memoryKey) == ["ephemeral|adj"])

        store.setWordStatus(memoryKey: "ephemeral|adj", status: "learning")
        #expect(store.listWordMemories(filter: .muted).isEmpty)
        #expect(store.listWordMemories(filter: .learning).count == 2)

        #expect(countLookupEvents(databaseURL: dbURL, memoryKey: "ephemeral|adj") == 2)
        store.deleteWordMemory(memoryKey: "ephemeral|adj")

        #expect(store.listWordMemories().map(\.memoryKey) == ["keep|v"])
        #expect(countLookupEvents(databaseURL: dbURL, memoryKey: "ephemeral|adj") == 0)
        #expect(countLookupEvents(databaseURL: dbURL, memoryKey: "keep|v") == 1)
    }

    @Test("CSV 导出包含 UTF-8 BOM 并遵循 RFC 4180 转义，Anki TSV 正确清洗制表符与换行")
    func buildsEscapedCSVAndAnkiTSV() {
        let rows = [
            ExportWordRow(
                lemma: "resilient",
                phonetic: "/rɪˈzɪliənt/",
                meaning: "有弹性的, 坚韧的",
                snippet: "He said \"stay calm\",\nthen resumed.",
                lookupCount: 4,
                appName: "Preview"
            ),
            ExportWordRow(
                lemma: "trade-off",
                phonetic: "/ˈtreɪd ɒf/",
                meaning: "权衡\t取舍",
                snippet: "line1\r\nline2\nline3",
                lookupCount: 2,
                appName: "Safari"
            )
        ]

        let csv = LocalMemoryStore.buildCSV(rows: rows)
        #expect(csv.hasPrefix("\u{FEFF}词头,音标,释义,例句,次数,来源应用\r\n"))
        #expect(csv.contains("\"有弹性的, 坚韧的\""))
        #expect(csv.contains("\"He said \"\"stay calm\"\",\nthen resumed.\""))
        #expect(csv.contains("trade-off,/ˈtreɪd ɒf/,权衡\t取舍,\"line1\r\nline2\nline3\",2,Safari"))

        let tsv = LocalMemoryStore.buildAnkiTSV(rows: rows)
        let lines = tsv.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines.count == 3)
        #expect(lines[0] == "词头\t音标\t释义\t例句\t来源应用")
        #expect(lines[1] == "resilient\t/rɪˈzɪliənt/\t有弹性的, 坚韧的\tHe said \"stay calm\", then resumed.\tPreview")
        #expect(lines[2] == "trade-off\t/ˈtreɪd ɒf/\t权衡 取舍\tline1 line2 line3\tSafari")
        for line in lines {
            #expect(line.filter { $0 == "\t" }.count == 4)
        }
    }
}
