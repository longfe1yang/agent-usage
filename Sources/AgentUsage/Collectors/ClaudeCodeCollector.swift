import Foundation

public struct ClaudeCodeCollector: AgentCollector {
    public let agent: AgentKind = .claudeCode
    public let projectsDir: URL

    public init(projectsDir: URL? = nil) {
        if let projectsDir {
            self.projectsDir = projectsDir
        } else {
            self.projectsDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".claude/projects", isDirectory: true)
        }
    }

    public func scan(cache: ScanCache?) async -> CollectorScanResult {
        guard FileManager.default.fileExists(atPath: projectsDir.path) else {
            return CollectorScanResult(
                agent: agent,
                dailyRecords: [],
                status: AgentSourceStatus(agent: agent, health: .empty, scannedFiles: 0, note: "暂无历史会话（就绪）")
            )
        }

        let jsonlFiles = FileMetadataHelper.enumerateFiles(under: projectsDir, matchingExtension: "jsonl")
        var collected: [DailyAgentUsage] = []
        var validPaths: Set<String> = []

        for fileURL in jsonlFiles {
            let path = fileURL.path
            validPaths.insert(path)
            if let meta = FileMetadataHelper.attributes(for: fileURL),
               let cached = await cache?.lookup(path: path, mtime: meta.mtime, size: meta.size) {
                collected.append(contentsOf: cached)
                continue
            }
            let parsed = Self.parseProjectJSONL(at: fileURL)
            if let meta = FileMetadataHelper.attributes(for: fileURL) {
                await cache?.store(path: path, mtime: meta.mtime, size: meta.size, records: parsed)
            }
            collected.append(contentsOf: parsed)
        }

        await cache?.pruneMissing(keeping: validPaths, underPrefix: projectsDir.path)
        let merged = mergeDailyRecords(collected)
        let lastDate = merged.map(\.dateKey).max()
        let health: SourceHealth = merged.isEmpty ? .empty : .active
        let note = merged.isEmpty ? "暂无历史会话（就绪）" : "已解析 \(jsonlFiles.count) 个会话"

        return CollectorScanResult(
            agent: agent,
            dailyRecords: merged,
            status: AgentSourceStatus(agent: agent, health: health, scannedFiles: jsonlFiles.count, lastActiveDate: lastDate, note: note)
        )
    }

    /// Parses Claude Code JSONL (`~/.claude/projects/*/*.jsonl`).
    /// Deduplicates streaming chunk lines by `(requestId, message.id)` keeping the final/max usage per turn.
    public static func parseProjectJSONL(at url: URL, calendar: Calendar = .current) -> [DailyAgentUsage] {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return [] }

        struct TurnEntry {
            var dateKey: String
            var breakdown: TokenBreakdown
        }

        var turnsByDedupKey: [String: TurnEntry] = [:]
        var anonymousTurns: [TurnEntry] = []

        for rawLine in content.split(separator: "\n", omittingEmptySubsequences: true) {
            guard rawLine.contains("\"usage\""),
                  let data = rawLine.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let msg = obj["message"] as? [String: Any],
                  let usage = msg["usage"] as? [String: Any],
                  let tsStr = obj["timestamp"] as? String,
                  let dateKey = DateKeyHelper.key(fromISO8601: tsStr, calendar: calendar) else {
                continue
            }

            let input = int64(usage["input_tokens"])
            let output = int64(usage["output_tokens"])
            let cacheCreate = int64(usage["cache_creation_input_tokens"])
            let cacheRead = int64(usage["cache_read_input_tokens"])
            let cached = cacheCreate + cacheRead
            let total = input + output + cached
            guard total > 0 else { continue }

            let breakdown = TokenBreakdown(input: input, output: output, cached: cached, reasoning: 0, total: total)
            let reqId = obj["requestId"] as? String
            let msgId = msg["id"] as? String
            if let key = reqId ?? msgId {
                if let existing = turnsByDedupKey[key] {
                    if breakdown.total >= existing.breakdown.total {
                        turnsByDedupKey[key] = TurnEntry(dateKey: dateKey, breakdown: breakdown)
                    }
                } else {
                    turnsByDedupKey[key] = TurnEntry(dateKey: dateKey, breakdown: breakdown)
                }
            } else {
                anonymousTurns.append(TurnEntry(dateKey: dateKey, breakdown: breakdown))
            }
        }

        var byDay: [String: (TokenBreakdown, Int)] = [:]
        for turn in Array(turnsByDedupKey.values) + anonymousTurns {
            var entry = byDay[turn.dateKey] ?? (.zero, 0)
            entry.0.add(turn.breakdown)
            entry.1 += 1
            byDay[turn.dateKey] = entry
        }

        return byDay.map { dateKey, val in
            DailyAgentUsage(
                dateKey: dateKey,
                agent: .claudeCode,
                tokens: val.0,
                requestCount: val.1,
                sessionCount: 1,
                isEstimated: false
            )
        }
    }

    private static func int64(_ any: Any?) -> Int64 {
        if let v = any as? Int64 { return v }
        if let v = any as? Int { return Int64(v) }
        if let v = any as? NSNumber { return v.int64Value }
        return 0
    }
}
