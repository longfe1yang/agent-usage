import Foundation

public struct AntigravityCollector: AgentCollector {
    public let agent: AgentKind = .antigravity
    public let conversationsDir: URL

    public init(conversationsDir: URL? = nil) {
        if let conversationsDir {
            self.conversationsDir = conversationsDir
        } else {
            self.conversationsDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".gemini/antigravity/conversations", isDirectory: true)
        }
    }

    public func scan(cache: ScanCache?) async -> CollectorScanResult {
        guard FileManager.default.fileExists(atPath: conversationsDir.path) else {
            return CollectorScanResult(
                agent: agent,
                dailyRecords: [],
                status: AgentSourceStatus(agent: agent, health: .empty, scannedFiles: 0, note: "未发现会话目录")
            )
        }

        let dbFiles = FileMetadataHelper.enumerateFiles(under: conversationsDir, matchingExtension: "db")
        var collected: [DailyAgentUsage] = []
        var validPaths: Set<String> = []

        for fileURL in dbFiles {
            let path = fileURL.path
            validPaths.insert(path)
            if let meta = FileMetadataHelper.attributes(for: fileURL),
               let cached = await cache?.lookup(path: path, mtime: meta.mtime, size: meta.size) {
                collected.append(contentsOf: cached)
                continue
            }

            let parsed = Self.parseConversationDB(at: fileURL)
            if let meta = FileMetadataHelper.attributes(for: fileURL) {
                await cache?.store(path: path, mtime: meta.mtime, size: meta.size, records: parsed)
            }
            collected.append(contentsOf: parsed)
        }

        await cache?.pruneMissing(keeping: validPaths, underPrefix: conversationsDir.path)
        let merged = mergeDailyRecords(collected)
        let lastDate = merged.map(\.dateKey).max()
        let health: SourceHealth = merged.isEmpty ? .empty : .active
        let note = merged.isEmpty ? "共 \(dbFiles.count) 个会话库，暂无 token 记录" : "已解析 \(dbFiles.count) 个本地会话库"

        return CollectorScanResult(
            agent: agent,
            dailyRecords: merged,
            status: AgentSourceStatus(agent: agent, health: health, scannedFiles: dbFiles.count, lastActiveDate: lastDate, note: note)
        )
    }

    public static func parseConversationDB(at url: URL, calendar: Calendar = .current) -> [DailyAgentUsage] {
        guard let reader = try? SQLiteReader(path: url.path, immutable: true) else { return [] }
        guard let rows = try? reader.query("SELECT metadata FROM steps WHERE step_type IN (15, 23) AND metadata IS NOT NULL") else {
            return []
        }

        var byDay: [String: (TokenBreakdown, Int)] = [:]
        for row in rows {
            guard let blob = row.first?.dataValue,
                  let usage = ProtobufLite.parseAntigravityStepMetadata(blob),
                  let dateKey = DateKeyHelper.key(fromUnixSeconds: usage.unixSeconds, calendar: calendar) else {
                continue
            }
            // Align with Codex & WorkBuddy: `input` includes cached prompt reads,
            // and `cached` records the cache-hit subset for stacked breakdown display.
            let totalInput = usage.inputTokens + usage.cachedTokens
            let total = totalInput + usage.outputTokens
            guard total > 0 else { continue }
            var entry = byDay[dateKey] ?? (.zero, 0)
            entry.0.add(TokenBreakdown(
                input: totalInput,
                output: usage.outputTokens,
                cached: usage.cachedTokens,
                reasoning: usage.thinkingTokens,
                total: total
            ))
            entry.1 += 1
            byDay[dateKey] = entry
        }

        return byDay.map { dateKey, val in
            DailyAgentUsage(
                dateKey: dateKey,
                agent: .antigravity,
                tokens: val.0,
                requestCount: val.1,
                sessionCount: 1,
                isEstimated: false
            )
        }
    }
}
