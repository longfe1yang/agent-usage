import Foundation

public struct DSHCollector: AgentCollector {
    public let agent: AgentKind = .dsh
    public let sessionsDir: URL

    public init(sessionsDir: URL? = nil) {
        if let sessionsDir {
            self.sessionsDir = sessionsDir
        } else {
            self.sessionsDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".dsh/storages/session_projcache/sessions", isDirectory: true)
        }
    }

    public func scan(cache: ScanCache?) async -> CollectorScanResult {
        guard FileManager.default.fileExists(atPath: sessionsDir.path) else {
            return CollectorScanResult(
                agent: agent,
                dailyRecords: [],
                status: AgentSourceStatus(agent: agent, health: .empty, scannedFiles: 0, note: "未发现 ~/.dsh 会话缓存")
            )
        }

        let jsonFiles = FileMetadataHelper.enumerateFiles(under: sessionsDir, matchingExtension: "json")
        var collected: [DailyAgentUsage] = []
        var validPaths: Set<String> = []

        for fileURL in jsonFiles {
            let path = fileURL.path
            validPaths.insert(path)
            if let meta = FileMetadataHelper.attributes(for: fileURL),
               let cached = await cache?.lookup(path: path, mtime: meta.mtime, size: meta.size) {
                collected.append(contentsOf: cached)
                continue
            }
            let parsed = Self.parseSessionJSON(at: fileURL)
            if let meta = FileMetadataHelper.attributes(for: fileURL) {
                await cache?.store(path: path, mtime: meta.mtime, size: meta.size, records: parsed)
            }
            collected.append(contentsOf: parsed)
        }

        await cache?.pruneMissing(keeping: validPaths, underPrefix: sessionsDir.path)
        let merged = mergeDailyRecords(collected)
        let lastDate = merged.map(\.dateKey).max()
        let health: SourceHealth = merged.isEmpty ? .empty : .active
        let note = merged.isEmpty ? "共 \(jsonFiles.count) 个会话，暂无 tokenUsage" : "已解析 \(jsonFiles.count) 个 DeepSeek 会话"

        return CollectorScanResult(
            agent: agent,
            dailyRecords: merged,
            status: AgentSourceStatus(agent: agent, health: health, scannedFiles: jsonFiles.count, lastActiveDate: lastDate, note: note)
        )
    }

    public static func parseSessionJSON(at url: URL, calendar: Calendar = .current) -> [DailyAgentUsage] {
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let record = obj["record"] as? [String: Any],
              let rows = record["rows"] as? [String: Any] else {
            return []
        }

        // Prefer `tokenUsage.val`, fall back to `tokenMeasurement.val.anchor.usage`
        var usageDict: [String: Any]?
        if let tu = rows["tokenUsage"] as? [String: Any],
           let val = tu["val"] as? [String: Any] {
            if let inner = val["total"] as? [String: Any] {
                usageDict = inner
            } else if val["totalTokens"] != nil || val["inputTokens"] != nil {
                usageDict = val
            }
        }
        if usageDict == nil,
           let tm = rows["tokenMeasurement"] as? [String: Any],
           let val = tm["val"] as? [String: Any],
           let anchor = val["anchor"] as? [String: Any],
           let usage = anchor["usage"] as? [String: Any] {
            usageDict = usage
        }

        guard let usageDict else { return [] }

        let input = int64(usageDict["inputTokens"]) + int64(usageDict["input_tokens"])
        let output = int64(usageDict["outputTokens"]) + int64(usageDict["output_tokens"])
        let cacheRead = int64(usageDict["cacheReadTokens"]) + int64(usageDict["cache_read_tokens"])
        let cacheWrite = int64(usageDict["cacheWriteTokens"]) + int64(usageDict["cache_write_tokens"])
        let cached = cacheRead + cacheWrite
        let explicitTotal = int64(usageDict["totalTokens"]) + int64(usageDict["total_tokens"])
        let breakdown = TokenBreakdown(
            input: input,
            output: output,
            cached: cached,
            reasoning: 0,
            total: explicitTotal > 0 ? explicitTotal : (input + output + cached)
        )
        guard breakdown.total > 0 else { return [] }

        // Resolve date from record.identity or file mtime
        var dateKey: String?
        if let identity = record["identity"] as? [String: Any] {
            if let tsNum = (identity["updatedAt"] ?? identity["createdAt"]) as? NSNumber {
                dateKey = DateKeyHelper.key(fromUnixMillis: tsNum.doubleValue, calendar: calendar)
            } else if let tsStr = (identity["updatedAt"] ?? identity["createdAt"]) as? String {
                dateKey = DateKeyHelper.key(fromISO8601: tsStr, calendar: calendar)
            }
        }
        if dateKey == nil, let meta = FileMetadataHelper.attributes(for: url) {
            dateKey = DateKeyHelper.key(fromUnixSeconds: meta.mtime, calendar: calendar)
        }
        guard let finalDateKey = dateKey else { return [] }

        return [
            DailyAgentUsage(
                dateKey: finalDateKey,
                agent: .dsh,
                tokens: breakdown,
                requestCount: 1,
                sessionCount: 1,
                isEstimated: false
            )
        ]
    }

    private static func int64(_ any: Any?) -> Int64 {
        if let v = any as? Int64 { return v }
        if let v = any as? Int { return Int64(v) }
        if let v = any as? NSNumber { return v.int64Value }
        return 0
    }
}
