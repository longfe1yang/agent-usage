import Foundation

public struct WorkBuddyCollector: AgentCollector {
    public let agent: AgentKind = .workbuddy
    public let projectsDir: URL

    public init(projectsDir: URL? = nil) {
        if let projectsDir {
            self.projectsDir = projectsDir
        } else {
            self.projectsDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".workbuddy/projects", isDirectory: true)
        }
    }

    public func scan(cache: ScanCache?) async -> CollectorScanResult {
        guard FileManager.default.fileExists(atPath: projectsDir.path) else {
            return CollectorScanResult(
                agent: agent,
                dailyRecords: [],
                status: AgentSourceStatus(agent: agent, health: .empty, scannedFiles: 0, note: "未发现 ~/.workbuddy/projects")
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
        let note = merged.isEmpty ? "共 \(jsonlFiles.count) 个会话，暂无 usage 字段" : "已解析 \(jsonlFiles.count) 个会话日志"

        return CollectorScanResult(
            agent: agent,
            dailyRecords: merged,
            status: AgentSourceStatus(agent: agent, health: health, scannedFiles: jsonlFiles.count, lastActiveDate: lastDate, note: note)
        )
    }

    public static func parseProjectJSONL(at url: URL, calendar: Calendar = .current) -> [DailyAgentUsage] {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var byDay: [String: (TokenBreakdown, Int)] = [:]

        for rawLine in content.split(separator: "\n", omittingEmptySubsequences: true) {
            guard rawLine.contains("\"usage\""),
                  let data = rawLine.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            let msg = obj["message"] as? [String: Any]
            guard let usage = (msg?["usage"] as? [String: Any]) ?? (obj["usage"] as? [String: Any]) else {
                continue
            }

            let dateKey: String? = {
                if let num = obj["timestamp"] as? NSNumber {
                    return DateKeyHelper.key(fromUnixMillis: num.doubleValue, calendar: calendar)
                }
                if let str = obj["timestamp"] as? String {
                    return DateKeyHelper.key(fromISO8601: str, calendar: calendar)
                }
                return nil
            }()
            guard let dateKey else { continue }

            let input = int64(usage["input_tokens"])
            let output = int64(usage["output_tokens"])
            let cached = int64(usage["cache_read_input_tokens"]) + int64(usage["cache_creation_input_tokens"])
            let total = int64(usage["total_tokens"])
            let breakdown = TokenBreakdown(input: input, output: output, cached: cached, reasoning: 0, total: total > 0 ? total : (input + output))
            guard breakdown.total > 0 else { continue }

            var entry = byDay[dateKey] ?? (.zero, 0)
            entry.0.add(breakdown)
            entry.1 += 1
            byDay[dateKey] = entry
        }

        return byDay.map { dateKey, val in
            DailyAgentUsage(
                dateKey: dateKey,
                agent: .workbuddy,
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
