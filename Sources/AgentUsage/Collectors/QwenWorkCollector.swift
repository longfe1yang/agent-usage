import Foundation

/// Optional heuristic estimator for QwenWorkCN (`~/.qwenworkcn/projects/*/*.jsonl`),
/// which stores message content and timestamps locally without official token usage fields.
/// All emitted records are explicitly flagged `isEstimated = true`.
public struct QwenWorkCollector: AgentCollector {
    public let agent: AgentKind = .qwenWork
    public let projectsDir: URL

    public init(projectsDir: URL? = nil) {
        if let projectsDir {
            self.projectsDir = projectsDir
        } else {
            self.projectsDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".qwenworkcn/projects", isDirectory: true)
        }
    }

    public func scan(cache: ScanCache?) async -> CollectorScanResult {
        guard FileManager.default.fileExists(atPath: projectsDir.path) else {
            return CollectorScanResult(
                agent: agent,
                dailyRecords: [],
                status: AgentSourceStatus(agent: agent, health: .empty, scannedFiles: 0, note: "未发现 ~/.qwenworkcn")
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
            let parsed = Self.parseEstimatedJSONL(at: fileURL)
            if let meta = FileMetadataHelper.attributes(for: fileURL) {
                await cache?.store(path: path, mtime: meta.mtime, size: meta.size, records: parsed)
            }
            collected.append(contentsOf: parsed)
        }

        await cache?.pruneMissing(keeping: validPaths, underPrefix: projectsDir.path)
        let merged = mergeDailyRecords(collected)
        let lastDate = merged.map(\.dateKey).max()
        let health: SourceHealth = merged.isEmpty ? .empty : .active
        let note = merged.isEmpty ? "暂无对话日志" : "基于 \(jsonlFiles.count) 个会话按字符估算"

        return CollectorScanResult(
            agent: agent,
            dailyRecords: merged,
            status: AgentSourceStatus(agent: agent, health: health, scannedFiles: jsonlFiles.count, lastActiveDate: lastDate, note: note)
        )
    }

    public static func parseEstimatedJSONL(at url: URL, calendar: Calendar = .current) -> [DailyAgentUsage] {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var byDay: [String: (TokenBreakdown, Int)] = [:]

        for rawLine in content.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let data = rawLine.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tsStr = obj["timestamp"] as? String,
                  let dateKey = DateKeyHelper.key(fromISO8601: tsStr, calendar: calendar),
                  let msg = obj["message"] as? [String: Any] else {
                continue
            }

            let role = (msg["role"] as? String) ?? (obj["type"] as? String) ?? ""
            let text = extractText(from: msg["content"])
            let est = estimateTokens(for: text)
            guard est > 0 else { continue }

            var entry = byDay[dateKey] ?? (.zero, 0)
            if role == "assistant" {
                entry.0.add(TokenBreakdown(input: 0, output: est, total: est))
                entry.1 += 1
            } else {
                entry.0.add(TokenBreakdown(input: est, output: 0, total: est))
            }
            byDay[dateKey] = entry
        }

        return byDay.map { dateKey, val in
            DailyAgentUsage(
                dateKey: dateKey,
                agent: .qwenWork,
                tokens: val.0,
                requestCount: val.1,
                sessionCount: 1,
                isEstimated: true
            )
        }
    }

    private static func extractText(from content: Any?) -> String {
        if let s = content as? String { return s }
        if let arr = content as? [[String: Any]] {
            return arr.compactMap { item -> String? in
                if let t = item["text"] as? String { return t }
                if let t = item["thinking"] as? String { return t }
                return nil
            }.joined(separator: "\n")
        }
        return ""
    }

    /// Simple bilingual heuristic: CJK ~1.5 tokens/char, ASCII/other ~0.25 tokens/char.
    public static func estimateTokens(for text: String) -> Int64 {
        guard !text.isEmpty else { return 0 }
        var cjk = 0
        var other = 0
        for scalar in text.unicodeScalars {
            if (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value) {
                cjk += 1
            } else {
                other += 1
            }
        }
        return Int64(Double(cjk) * 1.5 + Double(other) * 0.25)
    }
}
