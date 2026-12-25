import Foundation
import SQLite3
import Testing
@testable import AgentUsage

@Suite("Codex accuracy and historical provenance")
struct CodexAccuracyTests {
    private let id = "11111111-2222-3333-4444-555555555555"
    private let continuation = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    private let historyID = "22222222-3333-4444-5555-666666666666"

    private func fixtureRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("codex-test-" + UUID().uuidString)
        for path in ["sessions", "archived_sessions"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        return root
    }

    private func meta(_ thread: String) -> String {
        "{\"type\":\"session_meta\",\"payload\":{\"id\":\"\(thread)\"}}"
    }

    private func event(_ time: String, total: Int?, last: Int?, cached: Int = 0) -> String {
        func usage(_ n: Int, cached c: Int) -> String {
            "{\"input_tokens\":\(n - 10),\"cached_input_tokens\":\(c),\"output_tokens\":10,\"reasoning_output_tokens\":5,\"total_tokens\":\(n)}"
        }
        var parts = [String]()
        if let total { parts.append("\"total_token_usage\":" + usage(total, cached: cached)) }
        if let last { parts.append("\"last_token_usage\":" + usage(last, cached: min(cached, last - 10))) }
        return "{\"timestamp\":\"\(time)\",\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"info\":{\(parts.joined(separator: ","))}}}"
    }

    private func write(_ lines: [String], to url: URL) throws {
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func makeDB(root: URL, statements: [String]) throws -> OpaquePointer {
        var db: OpaquePointer?
        let path = root.appendingPathComponent("state_5.sqlite").path
        #expect(sqlite3_open(path, &db) == SQLITE_OK)
        let handle = try #require(db)
        #expect(sqlite3_exec(handle, "CREATE TABLE threads(id TEXT, updated_at INTEGER, created_at INTEGER, tokens_used INTEGER)", nil, nil, nil) == SQLITE_OK)
        for sql in statements { #expect(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK) }
        return handle
    }

    @Test("Resume segments share canonical metadata ID, duplicated files/snapshots do not inflate usage")
    func continuationAndDuplicate() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("sessions/rollout-\(id).jsonl")
        let resumed = root.appendingPathComponent("archived_sessions/rollout-\(continuation).jsonl")
        let first = event("2026-12-24T01:00:00Z", total: 1000, last: 1000, cached: 500)
        let second = event("2026-12-24T02:00:00Z", total: 1500, last: 500, cached: 300)
        let repeated = event("2026-12-24T02:00:01Z", total: 1500, last: 500, cached: 300)
        try write([meta(id), first, second, repeated], to: original)
        try write([meta(id), second, event("2026-12-25T02:00:00Z", total: 1800, last: 300, cached: 200)], to: resumed)
        // Exact file copied between active and archive locations.
        try FileManager.default.copyItem(at: original, to: root.appendingPathComponent("archived_sessions/rollout-\(id).jsonl"))
        let db = try makeDB(root: root, statements: ["INSERT INTO threads VALUES ('\(id)',1798150000,1798000000,1800)"])
        sqlite3_close(db)
        let result = await CodexCollector(codexRoot: root).scan(cache: nil)
        #expect(result.dailyRecords.reduce(0) { $0 + $1.tokens.total } == 1800)
        #expect(result.dailyRecords.reduce(0) { $0 + $1.requestCount } == 3)
        #expect(result.dailyRecords.reduce(0) { $0 + $1.tokens.historicalIndex } == 0)
        #expect(result.dailyRecords.count == 2)
    }

    @Test("A retained continuation without earlier segments counts its last usage, not inherited baseline")
    func retainedContinuation() throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("sessions/rollout-\(continuation).jsonl")
        try write([meta(id), event("2026-12-24T01:00:00Z", total: 1_558_567, last: 45_325),
                   event("2026-12-24T01:01:00Z", total: 1_976_258, last: 417_691)], to: url)
        let records = CodexCollector.parseRolloutJSONL(at: url)
        #expect(records.first?.tokens.total == 463_016)
        #expect(records.first?.requestCount == 2)
    }

    @Test("Compressed archive is read without expanding to disk; duplicate plain copy remains one event")
    func compressedArchive() async throws {
        guard let zstd = CodexCollector.findZstd() else { return }
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("sessions/rollout-\(id).jsonl")
        let zipped = root.appendingPathComponent("archived_sessions/rollout-\(id).jsonl.zst")
        try write([meta(id), event("2026-12-24T01:00:00Z", total: 300, last: 300)], to: file)
        let process = Process()
        process.executableURL = zstd
        process.arguments = ["-q", "-o", zipped.path, "--", file.path]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(CodexCollector.extractThreadID(fromFileName: zipped.lastPathComponent) == id)
        let parsed = CodexCollector.parseRolloutJSONL(at: zipped)
        #expect(parsed.first?.tokens.total == 300)
        let scan = await CodexCollector(codexRoot: root).scan(cache: nil)
        #expect(scan.dailyRecords.first?.tokens.total == 300)
        #expect(scan.dailyRecords.first?.requestCount == 1)
        #expect(scan.status.note.contains("压缩归档 1 个"))
    }

    @Test("Unavailable decompressor falls back to historical index without inventing input counts")
    func missingDecompressor() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data([1, 2, 3]).write(to: root.appendingPathComponent("archived_sessions/rollout-\(historyID).jsonl.zst"))
        let db = try makeDB(root: root, statements: ["INSERT INTO threads VALUES ('\(historyID)',1798150000,1798000000,4000)"])
        sqlite3_close(db)
        let result = await CodexCollector(codexRoot: root, zstdExecutable: nil).scan(cache: nil)
        #expect(result.status.health == .error)
        #expect(result.status.note.contains("缺少本机 zstd"))
        #expect(result.dailyRecords.first?.tokens.total == 4000)
        #expect(result.dailyRecords.first?.tokens.historicalIndex == 4000)
        #expect(result.dailyRecords.first?.tokens.input == 0)
        #expect(result.dailyRecords.first?.requestCount == 0)
    }

    @Test("Live WAL is visible, empty log does not suppress fallback, and rank labels history accurately")
    func walAndHistory() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write([meta(historyID)], to: root.appendingPathComponent("sessions/rollout-\(historyID).jsonl"))
        let db = try makeDB(root: root, statements: ["PRAGMA journal_mode=WAL", "PRAGMA wal_autocheckpoint=0",
            "INSERT INTO threads VALUES ('\(historyID)',1798000000,1797000000,6000)"])
        defer { sqlite3_close(db) }
        let scan = await CodexCollector(codexRoot: root).scan(cache: nil)
        let b = try #require(scan.dailyRecords.first?.tokens)
        #expect(b.total == 6000 && b.historicalIndex == 6000 && b.input == 0)
        let metrics = UsageAggregator.compute(allRecords: scan.dailyRecords, statuses: [scan.status],
            selectedAgents: [.codex], includeEstimated: false, range: .all,
            now: Date(timeIntervalSince1970: 1799000000))
        #expect(metrics.totalTokens.historicalIndex == 6000)
        #expect(metrics.agentRanks.first(where: { $0.agent == .codex })?.precisionBadge == "索引")
    }

    @Test("A cached canonical rollout retains event identity and invalidates on file modification")
    func eventCache() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("sessions/rollout-\(id).jsonl")
        try write([meta(id), event("2026-12-24T01:00:00Z", total: 1000, last: 1000)], to: url)
        let cacheURL = root.appendingPathComponent("cache.json")
        let cache = ScanCache(cacheURL: cacheURL)
        let first = await CodexCollector(codexRoot: root).scan(cache: cache)
        await cache.flushIfNeeded()
        let loaded = ScanCache(cacheURL: cacheURL)
        let warm = await CodexCollector(codexRoot: root).scan(cache: loaded)
        #expect(first.dailyRecords == warm.dailyRecords)
        try write([meta(id), event("2026-12-24T01:00:00Z", total: 1000, last: 1000),
                   event("2026-12-24T01:01:00Z", total: 1300, last: 300)], to: url)
        let next = await CodexCollector(codexRoot: root).scan(cache: loaded)
        #expect(next.dailyRecords.first?.tokens.total == 1300)
    }

    @Test("Last-only events followed by a cumulative delta are not counted twice")
    func mixedUsageSchema() throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("sessions/rollout-\(id).jsonl")
        try write([meta(id), event("2026-12-24T01:00:00Z", total: 1000, last: 1000),
                   event("2026-12-24T01:01:00Z", total: nil, last: 300),
                   event("2026-12-24T01:02:00Z", total: 1500, last: nil)], to: url)
        #expect(CodexCollector.parseRolloutJSONL(at: url).first?.tokens.total == 1500)
    }

    @Test("Cloud chatgpt/tpp sessions in sqlite/codex.db are surfaced separately without fabricating tokens")
    func cloudSessionsCatalogDetection() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let sqliteDir = root.appendingPathComponent("sqlite", isDirectory: true)
        try FileManager.default.createDirectory(at: sqliteDir, withIntermediateDirectories: true)

        var db: OpaquePointer?
        let dbPath = sqliteDir.appendingPathComponent("codex.db").path
        #expect(sqlite3_open(dbPath, &db) == SQLITE_OK)
        let handle = try #require(db)
        defer { sqlite3_close(handle) }

        let now = Date()
        let nowSec = now.timeIntervalSince1970
        let nowMillis = nowSec * 1000.0
        let sql = """
        CREATE TABLE local_thread_catalog(source_kind TEXT, source_updated_at REAL);
        INSERT INTO local_thread_catalog VALUES ('chatgpt', \(nowSec));
        INSERT INTO local_thread_catalog VALUES ('chatgpt', \(nowMillis));
        INSERT INTO local_thread_catalog VALUES ('vscode', \(nowSec));
        """
        #expect(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)

        let scan = await CodexCollector(codexRoot: root).scan(cache: nil)
        let todayKey = DateKeyHelper.key(from: now)
        #expect(scan.dailyRecords.isEmpty)
        #expect(scan.status.unloggedCloudSessionsByDay[todayKey] == 2)
        #expect(scan.status.note.contains("今日桌面云端会话 2 个"))

        let metrics = UsageAggregator.compute(
            allRecords: scan.dailyRecords,
            statuses: [scan.status],
            selectedAgents: [.codex],
            includeEstimated: false,
            range: .days7,
            now: now
        )
        #expect(metrics.todayTokens == 0)
        #expect(metrics.activeDays == 0)
        #expect(metrics.todayUnloggedCloudSessions.first?.0 == .codex)
        #expect(metrics.todayUnloggedCloudSessions.first?.1 == 2)
        #expect(metrics.heatmapDays.last?.unloggedCloudSessions[.codex] == 2)
    }
}
