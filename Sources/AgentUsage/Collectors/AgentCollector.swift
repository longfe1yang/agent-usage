import Foundation

public protocol AgentCollector: Sendable {
    var agent: AgentKind { get }
    func scan(cache: ScanCache?) async -> CollectorScanResult
}

/// Merges multiple `DailyAgentUsage` items by `(dateKey, agent)`.
public func mergeDailyRecords(_ items: [DailyAgentUsage]) -> [DailyAgentUsage] {
    var map: [String: DailyAgentUsage] = [:]
    for item in items where item.tokens.total > 0 || item.requestCount > 0 {
        let key = "\(item.dateKey)#\(item.agent.rawValue)"
        if var existing = map[key] {
            existing.tokens.add(item.tokens)
            existing.requestCount += item.requestCount
            existing.sessionCount += item.sessionCount
            existing.isEstimated = existing.isEstimated && item.isEstimated
            map[key] = existing
        } else {
            map[key] = item
        }
    }
    return map.values.sorted {
        if $0.dateKey != $1.dateKey { return $0.dateKey < $1.dateKey }
        return $0.agent.rawValue < $1.agent.rawValue
    }
}

public struct DashboardMetrics: Sendable {
    public var totalTokens: TokenBreakdown
    public var todayTokens: Int64
    public var yesterdayTokens: Int64
    public var dailyAverage: Int64
    public var peakDay: (dateKey: String, tokens: Int64)?
    public var activeDays: Int
    public var currentStreak: Int
    public var dailySeries: [DayAggregate]
    public var heatmapDays: [DayAggregate]
    public var heatmapThresholds: [Int64] // 4 thresholds splitting levels 1..4
    public var agentRanks: [AgentRankRow]
    public var todayByAgent: [(AgentKind, Int64)]
    public var todayUnloggedCloudSessions: [(AgentKind, Int)]
    /// Historical UI uses the anchor date (yesterday), not today's partial activity.
    public var historicalCutoff: String? = nil
    public var officialCodexReportedDays: Int? = nil
    public var officialCodexLatestDate: String? = nil
    public var officialCodexIsCached: Bool = false

    public var codexOnly: Bool { agentRanks.count == 1 && agentRanks.first?.agent == .codex }
    public var missingOfficialRange: Bool { officialCodexReportedDays == 0 }
    public var hasUnreportedOfficialDays: Bool { dailySeries.contains { $0.officialCodexAvailable == false } }
    public var cutoffDay: DayAggregate? {
        guard let historicalCutoff else { return nil }
        return heatmapDays.last(where: { $0.dateKey == historicalCutoff })
    }
    public var cutoffTokensLabel: String {
        if cutoffDay?.officialCodexAvailable == false {
            if codexOnly || todayTokens == 0 { return "未返回" }
            return TokenFormatter.compact(todayTokens) + "（部分）"
        }
        return TokenFormatter.compact(todayTokens)
    }
    public var totalTokensLabel: String {
        if codexOnly && missingOfficialRange { return "未返回" }
        return TokenFormatter.compact(totalTokens.total)
    }
}

public enum UsageAggregator {
    public static func compute(
        allRecords: [DailyAgentUsage],
        statuses: [AgentSourceStatus],
        selectedAgents: Set<AgentKind>,
        includeEstimated: Bool,
        range: TimeRangeFilter,
        now: Date = Date(),
        calendar: Calendar = .current,
        yearToDateReferenceYear: Int? = nil
    ) -> DashboardMetrics {
        let filteredRecords = allRecords.filter { rec in
            guard selectedAgents.contains(rec.agent) else { return false }
            if rec.isEstimated && !includeEstimated { return false }
            return true
        }

        // Group all filtered records by dateKey (used for heatmap & global stats)
        var byDateAll: [String: DayAggregate] = [:]
        for rec in filteredRecords {
            guard let date = DateKeyHelper.date(from: rec.dateKey, calendar: calendar) else { continue }
            var agg = byDateAll[rec.dateKey] ?? DayAggregate(
                dateKey: rec.dateKey,
                date: date,
                totalTokens: 0,
                breakdown: .zero,
                byAgent: [:],
                requestCount: 0
            )
            agg.totalTokens += rec.tokens.total
            agg.breakdown.add(rec.tokens)
            var agentBreak = agg.byAgent[rec.agent] ?? .zero
            agentBreak.add(rec.tokens)
            agg.byAgent[rec.agent] = agentBreak
            agg.requestCount += rec.requestCount
            byDateAll[rec.dateKey] = agg
        }

        let todayKey = DateKeyHelper.key(from: now, calendar: calendar)
        let yesterdayDate = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        let yesterdayKey = DateKeyHelper.key(from: yesterdayDate, calendar: calendar)

        let todayAgg = byDateAll[todayKey]
        let todayTokens = todayAgg?.totalTokens ?? 0
        let yesterdayTokens = byDateAll[yesterdayKey]?.totalTokens ?? 0
        let todayByAgent: [(AgentKind, Int64)] = (todayAgg?.byAgent ?? [:])
            .map { ($0.key, $0.value.total) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }

        // Determine time range start dateKey
        let startKey: String? = {
            switch range {
            case .days7:
                let d = calendar.date(byAdding: .day, value: -6, to: now) ?? now
                return DateKeyHelper.key(from: d, calendar: calendar)
            case .days30:
                let d = calendar.date(byAdding: .day, value: -29, to: now) ?? now
                return DateKeyHelper.key(from: d, calendar: calendar)
            case .days90:
                let d = calendar.date(byAdding: .day, value: -89, to: now) ?? now
                return DateKeyHelper.key(from: d, calendar: calendar)
            case .yearToDate:
                let y = yearToDateReferenceYear ?? calendar.component(.year, from: now)
                return String(format: "%04d-01-01", y)
            case .all:
                return nil
            }
        }()

        // Build continuous daily series for the selected chart range
        let chartStartDate: Date = {
            if let sk = startKey, let d = DateKeyHelper.date(from: sk, calendar: calendar) {
                return d
            }
            if let minKey = byDateAll.keys.min(), let d = DateKeyHelper.date(from: minKey, calendar: calendar) {
                return d
            }
            return calendar.date(byAdding: .day, value: -29, to: now) ?? now
        }()

        let endDate = DateKeyHelper.date(from: todayKey, calendar: calendar) ?? now
        var dailySeries: [DayAggregate] = []
        var cursor = chartStartDate
        // Cap chart series at 366 days if range == .all and history is huge
        if range == .all, let daysDiff = calendar.dateComponents([.day], from: cursor, to: endDate).day, daysDiff > 365 {
            cursor = calendar.date(byAdding: .day, value: -365, to: endDate) ?? cursor
        }
        while cursor <= endDate {
            let k = DateKeyHelper.key(from: cursor, calendar: calendar)
            if let existing = byDateAll[k] {
                dailySeries.append(existing)
            } else {
                dailySeries.append(DayAggregate(
                    dateKey: k,
                    date: cursor,
                    totalTokens: 0,
                    breakdown: .zero,
                    byAgent: [:],
                    requestCount: 0
                ))
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }

        // KPI metrics computed over the selected range
        let rangedAggs: [DayAggregate]
        if let sk = startKey {
            rangedAggs = byDateAll.values.filter { $0.dateKey >= sk && $0.dateKey <= todayKey }
        } else {
            rangedAggs = Array(byDateAll.values)
        }

        var totalBreakdown = TokenBreakdown.zero
        var peakDay: (dateKey: String, tokens: Int64)?
        var activeDays = 0
        for agg in rangedAggs {
            totalBreakdown.add(agg.breakdown)
            if agg.totalTokens > 0 {
                activeDays += 1
                if peakDay == nil || agg.totalTokens > peakDay!.tokens {
                    peakDay = (agg.dateKey, agg.totalTokens)
                }
            }
        }
        let dailyAverage = activeDays > 0 ? totalBreakdown.total / Int64(activeDays) : 0

        // Current consecutive streak ending today or yesterday
        let currentStreak = computeStreak(activeDateKeys: Set(byDateAll.values.filter { $0.totalTokens > 0 }.map(\.dateKey)), now: now, calendar: calendar)

        let statusMap = Dictionary(uniqueKeysWithValues: statuses.map { ($0.agent, $0) })
        var cloudSessionsByDate: [String: [AgentKind: Int]] = [:]
        for status in statuses where selectedAgents.contains(status.agent) {
            for (dateKey, count) in status.unloggedCloudSessionsByDay where count > 0 {
                cloudSessionsByDate[dateKey, default: [:]][status.agent, default: 0] += count
            }
        }
        let todayUnloggedCloudSessions: [(AgentKind, Int)] = (cloudSessionsByDate[todayKey] ?? [:])
            .map { ($0.key, $0.value) }
            .sorted {
                if $0.1 != $1.1 { return $0.1 > $1.1 }
                return $0.0.displayName < $1.0.displayName
            }

        // Heatmap always covers the trailing 53 weeks (371 days aligned to Sunday/Monday)
        let heatmapDays = buildHeatmapDays(
            byDate: byDateAll,
            cloudSessionsByDate: cloudSessionsByDate,
            now: now,
            calendar: calendar
        )
        let nonZeroHeatmapTotals = heatmapDays.map(\.totalTokens).filter { $0 > 0 }.sorted()
        let thresholds = computeQuantileThresholds(sortedPositiveValues: nonZeroHeatmapTotals)

        // Agent ranking over the selected range
        var totalsByAgent: [AgentKind: TokenBreakdown] = [:]
        var activeDaysByAgent: [AgentKind: Set<String>] = [:]
        for rec in allRecords {
            if let sk = startKey, rec.dateKey < sk { continue }
            if rec.dateKey > todayKey { continue }
            if rec.isEstimated && !includeEstimated { continue }
            var b = totalsByAgent[rec.agent] ?? .zero
            b.add(rec.tokens)
            totalsByAgent[rec.agent] = b
            if rec.tokens.total > 0 {
                activeDaysByAgent[rec.agent, default: []].insert(rec.dateKey)
            }
        }

        let grandTotalForShare = max(1, totalsByAgent.values.reduce(Int64(0)) { $0 + $1.total })

        let ranks: [AgentRankRow] = AgentKind.allCases.map { agent in
            let breakdown = totalsByAgent[agent] ?? .zero
            let share = breakdown.total > 0 ? Double(breakdown.total) / Double(grandTotalForShare) : 0
            let status = statusMap[agent] ?? AgentSourceStatus(agent: agent, health: .empty, note: "未检测到")
            return AgentRankRow(
                agent: agent,
                tokens: breakdown,
                share: share,
                activeDays: activeDaysByAgent[agent]?.count ?? 0,
                isEstimated: agent.isEstimatedByDefault,
                status: status
            )
        }.sorted { lhs, rhs in
            if lhs.tokens.total != rhs.tokens.total { return lhs.tokens.total > rhs.tokens.total }
            return lhs.agent.displayName < rhs.agent.displayName
        }

        return DashboardMetrics(
            totalTokens: totalBreakdown,
            todayTokens: todayTokens,
            yesterdayTokens: yesterdayTokens,
            dailyAverage: dailyAverage,
            peakDay: peakDay,
            activeDays: activeDays,
            currentStreak: currentStreak,
            dailySeries: dailySeries,
            heatmapDays: heatmapDays,
            heatmapThresholds: thresholds,
            agentRanks: ranks,
            todayByAgent: todayByAgent,
            todayUnloggedCloudSessions: todayUnloggedCloudSessions
        )
    }

    public static func computeStreak(activeDateKeys: Set<String>, now: Date, calendar: Calendar = .current) -> Int {
        guard !activeDateKeys.isEmpty else { return 0 }
        let todayKey = DateKeyHelper.key(from: now, calendar: calendar)
        var checkDate = now
        if !activeDateKeys.contains(todayKey) {
            guard let yest = calendar.date(byAdding: .day, value: -1, to: now) else { return 0 }
            let yestKey = DateKeyHelper.key(from: yest, calendar: calendar)
            if !activeDateKeys.contains(yestKey) { return 0 }
            checkDate = yest
        }
        var streak = 0
        while true {
            let k = DateKeyHelper.key(from: checkDate, calendar: calendar)
            if activeDateKeys.contains(k) {
                streak += 1
                guard let prev = calendar.date(byAdding: .day, value: -1, to: checkDate) else { break }
                checkDate = prev
            } else {
                break
            }
        }
        return streak
    }

    /// Computes quantile thresholds (P25, P50, P75, P90) so extreme outlier days
    /// don't flatten normal active days into the lightest green color.
    public static func computeQuantileThresholds(sortedPositiveValues: [Int64]) -> [Int64] {
        guard !sortedPositiveValues.isEmpty else { return [1, 2, 3, 4] }
        func quantile(_ p: Double) -> Int64 {
            let idx = min(sortedPositiveValues.count - 1, max(0, Int(Double(sortedPositiveValues.count - 1) * p)))
            return sortedPositiveValues[idx]
        }
        let q1 = max(1, quantile(0.25))
        let q2 = max(q1, quantile(0.50))
        let q3 = max(q2, quantile(0.75))
        let q4 = max(q3, quantile(0.90))
        return [q1, q2, q3, q4]
    }

    public static func heatmapLevel(for tokens: Int64, thresholds: [Int64]) -> Int {
        guard tokens > 0, thresholds.count == 4 else { return 0 }
        if tokens <= thresholds[0] { return 1 }
        if tokens <= thresholds[1] { return 2 }
        if tokens <= thresholds[2] { return 3 }
        return 4
    }

    private static func buildHeatmapDays(
        byDate: [String: DayAggregate],
        cloudSessionsByDate: [String: [AgentKind: Int]],
        now: Date,
        calendar: Calendar
    ) -> [DayAggregate] {
        let todayKey = DateKeyHelper.key(from: now, calendar: calendar)
        let endDate = DateKeyHelper.date(from: todayKey, calendar: calendar) ?? now
        // Align start to Sunday of the week 52 weeks prior (so 53 columns total)
        let weekday = calendar.component(.weekday, from: endDate) // 1 = Sunday ... 7 = Saturday
        let daysBack = 52 * 7 + (weekday - 1)
        let startDate = calendar.date(byAdding: .day, value: -daysBack, to: endDate) ?? endDate

        var result: [DayAggregate] = []
        result.reserveCapacity(daysBack + 1)
        var cursor = startDate
        while cursor <= endDate {
            let k = DateKeyHelper.key(from: cursor, calendar: calendar)
            let cloud = cloudSessionsByDate[k] ?? [:]
            if var existing = byDate[k] {
                existing.unloggedCloudSessions = cloud
                result.append(existing)
            } else {
                result.append(DayAggregate(
                    dateKey: k,
                    date: cursor,
                    totalTokens: 0,
                    breakdown: .zero,
                    byAgent: [:],
                    requestCount: 0,
                    unloggedCloudSessions: cloud
                ))
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }
}

public struct UsageScanCoordinator: Sendable {
    public let collectors: [any AgentCollector]
    public let cache: ScanCache

    public init(collectors: [any AgentCollector]? = nil, cache: ScanCache = ScanCache()) {
        self.collectors = collectors ?? [
            CodexCollector(),
            AntigravityCollector(),
            WorkBuddyCollector(),
            DSHCollector(),
            ClaudeCodeCollector(),
            QwenWorkCollector(),
            DoubaoWorkCollector(),
        ]
        self.cache = cache
    }

    public func scanAll(forceFullRescan: Bool = false) async -> (records: [DailyAgentUsage], statuses: [AgentSourceStatus]) {
        if forceFullRescan {
            await cache.clearAll()
        }
        var results: [CollectorScanResult] = []
        await withTaskGroup(of: CollectorScanResult.self) { group in
            for collector in collectors {
                group.addTask {
                    await collector.scan(cache: cache)
                }
            }
            for await res in group {
                results.append(res)
            }
        }
        await cache.flushIfNeeded()
        let allRecords = mergeDailyRecords(results.flatMap(\.dailyRecords))
        let statuses = results.map(\.status).sorted { $0.agent.displayName < $1.agent.displayName }
        return (allRecords, statuses)
    }
}
