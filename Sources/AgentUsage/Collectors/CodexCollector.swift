import Foundation

/// Only numeric usage and timestamps are retained. No prompts, responses or credentials.
public struct CodexUsageEvent: Codable, Hashable, Sendable {
    public let timestamp: Date
    public let cumulative: TokenBreakdown?
    public let last: TokenBreakdown?
}

public struct CodexRollout: Codable, Sendable {
    public let threadID: String?
    public let events: [CodexUsageEvent]
}

public struct CodexCollector: AgentCollector {
    public let agent: AgentKind = .codex
    public let codexRoot: URL
    private let zstdExecutable: URL?

    public init(codexRoot: URL? = nil, zstdExecutable: URL? = Self.findZstd()) {
        self.codexRoot = codexRoot ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex", isDirectory: true)
        self.zstdExecutable = zstdExecutable
    }

    /// Use known local executable locations rather than a shell or a network dependency.
    public static func findZstd() -> URL? {
        ["/usr/bin/zstd", "/opt/homebrew/bin/zstd", "/usr/local/bin/zstd"]
            .first(where: { FileManager.default.isExecutableFile(atPath: $0) })
            .map { URL(fileURLWithPath: $0) }
    }

    public func scan(cache: ScanCache?) async -> CollectorScanResult {
        guard FileManager.default.fileExists(atPath: codexRoot.path) else {
            return CollectorScanResult(agent: agent, dailyRecords: [],
                status: AgentSourceStatus(agent: agent, health: .empty, note: "未发现 ~/.codex"))
        }

        let sessionsDir = codexRoot.appendingPathComponent("sessions", isDirectory: true)
        let archivedDir = codexRoot.appendingPathComponent("archived_sessions", isDirectory: true)
        let dirs = [sessionsDir, archivedDir]
        let plainFiles = dirs.flatMap { FileMetadataHelper.enumerateFiles(under: $0, matchingExtension: "jsonl") }
        let compressedFiles = dirs.flatMap { FileMetadataHelper.enumerateFiles(under: $0, matchingExtension: "zst") }
            .filter { $0.lastPathComponent.hasSuffix(".jsonl.zst") }
        let files = plainFiles + compressedFiles
        let paths = Set(files.map(\.path))
        var byThread: [String: [CodexUsageEvent]] = [:]
        var threadIDs = Set<String>()
        var unreadable = 0
        var compressedUnavailable = false
        var parsedPlain = 0
        var parsedCompressed = 0

        for url in files.sorted(by: { $0.path < $1.path }) {
            let path = url.path
            let meta = FileMetadataHelper.attributes(for: url)
            let rollout: CodexRollout
            if let meta, let hit = await cache?.lookupCodex(path: path, mtime: meta.mtime, size: meta.size) {
                rollout = hit
            } else {
                if url.pathExtension == "zst", zstdExecutable == nil {
                    compressedUnavailable = true
                    unreadable += 1
                    continue
                }
                guard let parsed = try? Self.readRollout(at: url, zstdExecutable: zstdExecutable) else {
                    unreadable += 1
                    continue
                }
                rollout = parsed
                // Don't cache a moving file under the wrong fingerprint.
                if let meta, let after = FileMetadataHelper.attributes(for: url),
                   meta.mtime == after.mtime, meta.size == after.size {
                    await cache?.storeCodex(path: path, mtime: meta.mtime, size: meta.size, rollout: rollout)
                }
            }
            if url.pathExtension == "zst" { parsedCompressed += 1 } else { parsedPlain += 1 }
            guard !rollout.events.isEmpty else { continue }
            // Resumed sessions may have a NEW rollout filename but the SAME session_meta.id.
            // Group on that canonical identity before counting or consulting the SQLite index.
            let filenameID = Self.extractThreadID(fromFileName: url.lastPathComponent)
            let identity = rollout.threadID ?? filenameID ?? path
            byThread[identity, default: []].append(contentsOf: rollout.events)
            if let filenameID { threadIDs.insert(filenameID) }
            if let tid = rollout.threadID { threadIDs.insert(tid) }
        }

        var collected = byThread.values.flatMap { Self.records(for: $0) }
        let stateDB = codexRoot.appendingPathComponent("state_5.sqlite")
        var indexThreads = 0
        var indexReadFailed = false
        if FileManager.default.fileExists(atPath: stateDB.path) {
            do {
                let (fallback, count) = try Self.readStateDB(at: stateDB, excludingThreadIDs: threadIDs)
                indexThreads = count
                collected.append(contentsOf: fallback)
            } catch {
                indexReadFailed = true
            }
        }

        for dir in dirs { await cache?.pruneMissing(keeping: paths, underPrefix: dir.path) }
        let merged = mergeDailyRecords(collected)
        let catalogDB = codexRoot.appendingPathComponent("sqlite/codex.db")
        let cloudSessionsByDay = Self.readCloudSessions(at: catalogDB)
        let todayKey = DateKeyHelper.key(from: Date())
        let todayCloudCount = cloudSessionsByDay[todayKey] ?? 0
        let totalCloudCount = cloudSessionsByDay.values.reduce(0, +)

        let incomplete = unreadable > 0 || indexReadFailed
        let health: SourceHealth = incomplete ? .error : (merged.isEmpty ? .empty : .active)
        let indexTotal = merged.reduce(Int64(0)) { $0 + $1.tokens.historicalIndex }
        var note = "JSONL \(parsedPlain) 个 · 压缩归档 \(parsedCompressed) 个 · 历史索引 \(indexThreads) 线程"
        if indexTotal > 0 {
            note += "（\(TokenFormatter.compact(indexTotal)) Token，仅总量；日期按最后更新时间归档）"
        }
        if todayCloudCount > 0 {
            note += " · 今日桌面云端会话 \(todayCloudCount) 个（无本地 Token 日志）"
        } else if totalCloudCount > 0 {
            note += " · 桌面云端会话 \(totalCloudCount) 个（无本地 Token 日志）"
        }
        if unreadable > 0 { note += " · \(unreadable) 个日志未读取" }
        if compressedUnavailable { note += "（缺少本机 zstd）" }
        if indexReadFailed { note += " · 历史索引暂不可读" }
        return CollectorScanResult(agent: agent, dailyRecords: merged,
            status: AgentSourceStatus(agent: agent, health: health,
                scannedFiles: parsedPlain + parsedCompressed + (indexThreads > 0 ? 1 : 0),
                lastActiveDate: merged.map(\.dateKey).max(), note: note,
                unloggedCloudSessionsByDay: cloudSessionsByDay))
    }

    public static func extractThreadID(fromFileName name: String) -> String? {
        var stem = name
        if stem.hasSuffix(".zst") { stem = (stem as NSString).deletingPathExtension }
        stem = (stem as NSString).deletingPathExtension
        let pattern = #"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#
        return stem.range(of: pattern, options: .regularExpression).map { String(stem[$0]).lowercased() }
    }

    public static func parseRolloutJSONL(at url: URL, calendar: Calendar = .current) -> [DailyAgentUsage] {
        guard let rollout = try? readRollout(at: url, zstdExecutable: findZstd()) else { return [] }
        return records(for: rollout.events, calendar: calendar)
    }

    /// Streaming avoids materializing entire multi-GB decompressed transcripts.
    static func readRollout(at url: URL, zstdExecutable: URL?) throws -> CodexRollout {
        // Use the macOS system grep as a streaming fixed-string prefilter. This keeps
        // large tool outputs out of Swift/JSON parsing; only token/meta lines cross the pipe.
        let filter = Process()
        let output = Pipe()
        filter.executableURL = URL(fileURLWithPath: "/usr/bin/grep")
        filter.arguments = ["-aF", "-e", "\"token_count\"", "-e", "\"session_meta\""]
        filter.standardOutput = output
        filter.standardError = FileHandle.nullDevice
        var decoder: Process?
        if url.pathExtension == "zst" {
            guard let zstdExecutable else { throw CocoaError(.fileReadUnsupportedScheme) }
            let p = Process()
            let decompressed = Pipe()
            p.executableURL = zstdExecutable
            p.arguments = ["-dc", "--", url.path]
            p.standardOutput = decompressed
            p.standardError = FileHandle.nullDevice
            filter.standardInput = decompressed
            try p.run()
            decoder = p
        } else {
            filter.arguments! += ["--", url.path]
        }
        let handle = output.fileHandleForReading
        defer {
            try? handle.close()
            if filter.isRunning { filter.terminate(); filter.waitUntilExit() }
            if let decoder, decoder.isRunning { decoder.terminate(); decoder.waitUntilExit() }
        }
        try filter.run()

        let eventMarker = Data("\"token_count\"".utf8)
        let metaMarker = Data("\"session_meta\"".utf8)
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let withoutFraction = ISO8601DateFormatter()
        withoutFraction.formatOptions = [.withInternetDateTime]
        var threadID: String?
        var events: [CodexUsageEvent] = []
        var relevantMalformedLine = false

        func consume(_ line: Data.SubSequence, isFinal: Bool = false) {
            let isEvent = line.range(of: eventMarker) != nil
            let isMeta = threadID == nil && line.range(of: metaMarker) != nil
            guard isEvent || isMeta else { return }
            guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any] else {
                // A live JSONL may end with a partially appended record; retry it next scan.
                if !isFinal { relevantMalformedLine = true }
                return
            }
            if obj["type"] as? String == "session_meta" {
                if let id = payload["id"] as? String, UUID(uuidString: id) != nil { threadID = id.lowercased() }
                return
            }
            guard obj["type"] as? String == "event_msg", payload["type"] as? String == "token_count",
                  let info = payload["info"] as? [String: Any],
                  let ts = obj["timestamp"] as? String,
                  let date = withFraction.date(from: ts) ?? withoutFraction.date(from: ts) else { return }
            let cumulative = usage(info["total_token_usage"])
            let last = usage(info["last_token_usage"])
            guard cumulative != nil || last != nil else { return }
            events.append(CodexUsageEvent(timestamp: date, cumulative: cumulative, last: last))
        }

        var buffer = Data()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            buffer.append(chunk)
            var cursor = buffer.startIndex
            while cursor < buffer.endIndex,
                  let newline = buffer.range(of: Data([10]), in: cursor..<buffer.endIndex) {
                consume(buffer[cursor..<newline.lowerBound])
                cursor = newline.upperBound
            }
            if cursor > buffer.startIndex { buffer = Data(buffer[cursor...]) }
        }
        if !buffer.isEmpty { consume(buffer[...], isFinal: true) }
        filter.waitUntilExit()
        // grep status 1 is a valid file with no matching usage/metadata lines.
        guard filter.terminationStatus == 0 || filter.terminationStatus == 1 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if let decoder {
            decoder.waitUntilExit()
            guard decoder.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
        }
        guard !relevantMalformedLine else { throw CocoaError(.fileReadCorruptFile) }
        return CodexRollout(threadID: threadID, events: events)
    }

    static func records(for input: [CodexUsageEvent], calendar: Calendar = .current) -> [DailyAgentUsage] {
        // Exact replays/duplicate copies (including plain+compressed) collapse across files.
        var seen = Set<CodexUsageEvent>()
        let ordered = input.sorted {
            if $0.timestamp != $1.timestamp { return $0.timestamp < $1.timestamp }
            return ($0.cumulative?.total ?? 0) < ($1.cumulative?.total ?? 0)
        }
        var byDay: [String: (TokenBreakdown, Int)] = [:]
        var previous: TokenBreakdown?
        var pendingLastOnly = TokenBreakdown.zero
        for event in ordered where seen.insert(event).inserted {
            let amount: TokenBreakdown
            if let cumulative = event.cumulative {
                if let prior = previous, cumulative.total == prior.total {
                    previous = cumulative
                    continue // repeated usage/rate-limit snapshot; component corrections are not new calls
                }
                if let previous, cumulative.total >= previous.total {
                    let delta = difference(cumulative, previous)
                    // The last usage is the actual completed model call, not the inherited total.
                    // If older schemas omit it, use the cumulative delta minus any intervening last-only events.
                    let uncounted = difference(delta, pendingLastOnly)
                    if pendingLastOnly.total > 0, uncounted.total == 0 {
                        amount = .zero
                    } else if let last = event.last {
                        amount = pendingLastOnly.total > 0 && last.total > uncounted.total ? uncounted : last
                    } else {
                        amount = uncounted
                    }
                } else {
                    // First event in a retained segment or counter reset: do not re-count inherited history.
                    let candidate = event.last ?? cumulative
                    amount = previous == nil && pendingLastOnly.total > 0
                        ? difference(candidate, pendingLastOnly) : candidate
                }
                previous = cumulative
                pendingLastOnly = .zero
            } else if let last = event.last {
                amount = last
                pendingLastOnly.add(last)
            } else { continue }
            guard amount.total > 0 else { continue }
            let key = DateKeyHelper.key(from: event.timestamp, calendar: calendar)
            var entry = byDay[key] ?? (.zero, 0)
            entry.0.add(amount)
            entry.1 += 1
            byDay[key] = entry
        }
        return byDay.map { key, value in
            DailyAgentUsage(dateKey: key, agent: .codex, tokens: value.0, requestCount: value.1, sessionCount: 1)
        }
    }

    private static func difference(_ a: TokenBreakdown, _ b: TokenBreakdown) -> TokenBreakdown {
        let total = max(0, a.total - b.total)
        // If the total didn't advance, no new usage can be assigned.
        guard total > 0 else { return .zero }
        return TokenBreakdown(input: max(0, a.input - b.input), output: max(0, a.output - b.output),
                              cached: max(0, a.cached - b.cached), reasoning: max(0, a.reasoning - b.reasoning), total: total)
    }

    public static func parseStateDB(at url: URL, excludingThreadIDs: Set<String>,
                                    calendar: Calendar = .current) -> ([DailyAgentUsage], Int) {
        (try? readStateDB(at: url, excludingThreadIDs: excludingThreadIDs, calendar: calendar)) ?? ([], 0)
    }

    private static func readStateDB(at url: URL, excludingThreadIDs: Set<String>,
                                    calendar: Calendar = .current) throws -> ([DailyAgentUsage], Int) {
        // Live read-only SQLite honors WAL; immutable=1 can omit recently written transactions.
        let reader = try SQLiteReader(path: url.path, immutable: false)
        let rows = try reader.query("SELECT id, updated_at, created_at, tokens_used FROM threads WHERE tokens_used > 0")
        var byDay: [String: (Int64, Int)] = [:]
        var counted = 0
        for row in rows where row.count >= 4 {
            let tid = (row[0].stringValue ?? "").lowercased()
            if excludingThreadIDs.contains(tid) { continue }
            let ts = row[1].doubleValue ?? row[2].doubleValue ?? 0
            let tokens = row[3].int64Value ?? 0
            guard tokens > 0, let dateKey = DateKeyHelper.key(fromUnixMillis: ts, calendar: calendar) else { continue }
            var entry = byDay[dateKey] ?? (0, 0)
            entry.0 += tokens
            entry.1 += 1
            byDay[dateKey] = entry
            counted += 1
        }
        let records = byDay.map { dateKey, value in
            // The update day is only a proxy; no per-request dates or token breakdown survive.
            DailyAgentUsage(dateKey: dateKey, agent: .codex,
                tokens: TokenBreakdown(total: value.0, historicalIndex: value.0),
                requestCount: 0, sessionCount: value.1)
        }
        return (records, counted)
    }

    public static func readCloudSessions(at url: URL, calendar: Calendar = .current) -> [String: Int] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        guard let reader = try? SQLiteReader(path: url.path, immutable: false),
              let rows = try? reader.query(
                "SELECT source_updated_at FROM local_thread_catalog WHERE source_kind = 'chatgpt' AND source_updated_at IS NOT NULL"
              ) else {
            return [:]
        }
        var byDay: [String: Int] = [:]
        for row in rows where !row.isEmpty {
            guard let ts = row[0].doubleValue,
                  let dateKey = DateKeyHelper.key(fromUnixMillis: ts, calendar: calendar) else { continue }
            byDay[dateKey, default: 0] += 1
        }
        return byDay
    }

    private static func usage(_ raw: Any?) -> TokenBreakdown? {
        guard let v = raw as? [String: Any], !v.isEmpty else { return nil }
        return TokenBreakdown(input: int64(v["input_tokens"]), output: int64(v["output_tokens"]),
            cached: int64(v["cached_input_tokens"]), reasoning: int64(v["reasoning_output_tokens"]),
            total: int64(v["total_tokens"]))
    }

    private static func int64(_ value: Any?) -> Int64 {
        (value as? NSNumber)?.int64Value ?? 0
    }
}
