import Foundation

public struct CodexCollector: AgentCollector {
    public let agent: AgentKind = .codex
    public let codexRoot: URL

    public init(codexRoot: URL? = nil) {
        if let codexRoot {
            self.codexRoot = codexRoot
        } else {
            self.codexRoot = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".codex", isDirectory: true)
        }
    }

    public func scan(cache: ScanCache?) async -> CollectorScanResult {
        guard FileManager.default.fileExists(atPath: codexRoot.path) else {
            return CollectorScanResult(
                agent: agent,
                dailyRecords: [],
                status: AgentSourceStatus(agent: agent, health: .empty, scannedFiles: 0, note: "未发现 ~/.codex")
            )
        }

        let sessionsDir = codexRoot.appendingPathComponent("sessions", isDirectory: true)
        let archivedDir = codexRoot.appendingPathComponent("archived_sessions", isDirectory: true)
        let jsonlFiles = FileMetadataHelper.enumerateFiles(under: sessionsDir, matchingExtension: "jsonl")
            + FileMetadataHelper.enumerateFiles(under: archivedDir, matchingExtension: "jsonl")

        var collected: [DailyAgentUsage] = []
        var jsonlThreadIDs: Set<String> = []
        var validPaths: Set<String> = []

        for fileURL in jsonlFiles {
            let path = fileURL.path
            validPaths.insert(path)
            if let tid = Self.extractThreadID(fromFileName: fileURL.lastPathComponent) {
                jsonlThreadIDs.insert(tid)
            }
            if let meta = FileMetadataHelper.attributes(for: fileURL),
               let cached = await cache?.lookup(path: path, mtime: meta.mtime, size: meta.size) {
                collected.append(contentsOf: cached)
                continue
            }
            let parsed = Self.parseRolloutJSONL(at: fileURL)
            if let meta = FileMetadataHelper.attributes(for: fileURL) {
                await cache?.store(path: path, mtime: meta.mtime, size: meta.size, records: parsed)
            }
            collected.append(contentsOf: parsed)
        }

        // Fallback historical threads from state_5.sqlite (deduplicated against jsonlThreadIDs)
        let stateDB = codexRoot.appendingPathComponent("state_5.sqlite")
        var sqliteThreadCount = 0
        if FileManager.default.fileExists(atPath: stateDB.path) {
            let (fallbackRecords, count) = Self.parseStateDB(at: stateDB, excludingThreadIDs: jsonlThreadIDs)
            sqliteThreadCount = count
            collected.append(contentsOf: fallbackRecords)
        }

        await cache?.pruneMissing(keeping: validPaths, underPrefix: sessionsDir.path)
        let merged = mergeDailyRecords(collected)
        let lastDate = merged.map(\.dateKey).max()
        let health: SourceHealth = merged.isEmpty ? .empty : .active
        let totalSources = jsonlFiles.count + (sqliteThreadCount > 0 ? 1 : 0)
        let note = merged.isEmpty
            ? "未发现 token 记录"
            : "JSONL \(jsonlFiles.count) 个 + 历史索引 \(sqliteThreadCount) 线程（已去重）"

        return CollectorScanResult(
            agent: agent,
            dailyRecords: merged,
            status: AgentSourceStatus(agent: agent, health: health, scannedFiles: totalSources, lastActiveDate: lastDate, note: note)
        )
    }

    public static func extractThreadID(fromFileName name: String) -> String? {
        // rollout-2026-12-15T21-42-41-11111111-2222-3333-4444-555555555555.jsonl
        let stem = (name as NSString).deletingPathExtension
        let pattern = #"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#
        if let range = stem.range(of: pattern, options: .regularExpression) {
            return String(stem[range]).lowercased()
        }
        return nil
    }

    /// Parses Codex rollout JSONL `event_msg` -> `token_count` events.
    /// Computes per-event deltas from `total_token_usage` (or falls back to `last_token_usage`)
    /// so multi-day sessions attribute tokens accurately to each local day.
    public static func parseRolloutJSONL(at url: URL, calendar: Calendar = .current) -> [DailyAgentUsage] {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var byDay: [String: (TokenBreakdown, Int)] = [:]

        var prevInput: Int64 = 0
        var prevOutput: Int64 = 0
        var prevCached: Int64 = 0
        var prevReasoning: Int64 = 0
        var prevTotal: Int64 = 0

        for rawLine in content.split(separator: "\n", omittingEmptySubsequences: true) {
            guard rawLine.contains("token_count"),
                  let data = rawLine.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  obj["type"] as? String == "event_msg",
                  let payload = obj["payload"] as? [String: Any],
                  payload["type"] as? String == "token_count",
                  let info = payload["info"] as? [String: Any],
                  let ts = obj["timestamp"] as? String,
                  let dateKey = DateKeyHelper.key(fromISO8601: ts, calendar: calendar) else {
                continue
            }

            if let totalUsage = info["total_token_usage"] as? [String: Any] {
                let curInput = int64(totalUsage["input_tokens"])
                let curOutput = int64(totalUsage["output_tokens"])
                let curCached = int64(totalUsage["cached_input_tokens"])
                let curReasoning = int64(totalUsage["reasoning_output_tokens"])
                let curTotal = int64(totalUsage["total_tokens"])

                let dInput = curInput >= prevInput ? (curInput - prevInput) : curInput
                let dOutput = curOutput >= prevOutput ? (curOutput - prevOutput) : curOutput
                let dCached = curCached >= prevCached ? (curCached - prevCached) : curCached
                let dReasoning = curReasoning >= prevReasoning ? (curReasoning - prevReasoning) : curReasoning
                let dTotal = curTotal >= prevTotal ? (curTotal - prevTotal) : curTotal

                prevInput = curInput
                prevOutput = curOutput
                prevCached = curCached
                prevReasoning = curReasoning
                prevTotal = curTotal

                if dTotal > 0 || dInput > 0 || dOutput > 0 {
                    var entry = byDay[dateKey] ?? (.zero, 0)
                    entry.0.add(TokenBreakdown(input: dInput, output: dOutput, cached: dCached, reasoning: dReasoning, total: dTotal))
                    entry.1 += 1
                    byDay[dateKey] = entry
                }
            } else if let lastUsage = info["last_token_usage"] as? [String: Any] {
                let b = TokenBreakdown(
                    input: int64(lastUsage["input_tokens"]),
                    output: int64(lastUsage["output_tokens"]),
                    cached: int64(lastUsage["cached_input_tokens"]),
                    reasoning: int64(lastUsage["reasoning_output_tokens"]),
                    total: int64(lastUsage["total_tokens"])
                )
                if b.total > 0 {
                    var entry = byDay[dateKey] ?? (.zero, 0)
                    entry.0.add(b)
                    entry.1 += 1
                    byDay[dateKey] = entry
                }
            }
        }

        return byDay.map { dateKey, val in
            DailyAgentUsage(
                dateKey: dateKey,
                agent: .codex,
                tokens: val.0,
                requestCount: val.1,
                sessionCount: 1,
                isEstimated: false
            )
        }
    }

    public static func parseStateDB(
        at url: URL,
        excludingThreadIDs: Set<String>,
        calendar: Calendar = .current
    ) -> ([DailyAgentUsage], Int) {
        guard let reader = try? SQLiteReader(path: url.path, immutable: true) else { return ([], 0) }
        guard let rows = try? reader.query("SELECT id, updated_at, created_at, tokens_used FROM threads WHERE tokens_used > 0") else {
            return ([], 0)
        }

        var byDay: [String: (Int64, Int)] = [:]
        var counted = 0
        for row in rows where row.count >= 4 {
            let tid = (row[0].stringValue ?? "").lowercased()
            if excludingThreadIDs.contains(tid) { continue }
            let ts = row[1].doubleValue ?? row[2].doubleValue ?? 0
            let tokens = row[3].int64Value ?? 0
            guard tokens > 0, let dateKey = DateKeyHelper.key(fromUnixSeconds: ts, calendar: calendar) else {
                continue
            }
            var entry = byDay[dateKey] ?? (0, 0)
            entry.0 += tokens
            entry.1 += 1
            byDay[dateKey] = entry
            counted += 1
        }

        let records = byDay.map { dateKey, val in
            // state_5.sqlite only stores aggregate tokens_used per thread without input/output split
            DailyAgentUsage(
                dateKey: dateKey,
                agent: .codex,
                tokens: TokenBreakdown(input: val.0, output: 0, cached: 0, reasoning: 0, total: val.0),
                requestCount: val.1,
                sessionCount: val.1,
                isEstimated: false
            )
        }
        return (records, counted)
    }

    private static func int64(_ any: Any?) -> Int64 {
        if let v = any as? Int64 { return v }
        if let v = any as? Int { return Int64(v) }
        if let v = any as? NSNumber { return v.int64Value }
        return 0
    }
}
