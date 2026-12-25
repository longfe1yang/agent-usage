import Foundation

/// Single historical ledger. Official Codex bucket replaces, never adds to,
/// local Codex. Other sources remain local. Original logs stay untouched.
enum HistoricalUsage {
    static func cutoff(now: Date = Date(), calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: -1, to: now) ?? now
    }

    static func includes(_ date: String, range: TimeRangeFilter, now: Date = Date(),
                         calendar: Calendar = .current) -> Bool {
        let anchor = cutoff(now: now, calendar: calendar)
        let end = DateKeyHelper.key(from: anchor, calendar: calendar)
        let start: String? = switch range {
        case .days7: calendar.date(byAdding: .day, value: -6, to: anchor).map { DateKeyHelper.key(from: $0, calendar: calendar) }
        case .days30: calendar.date(byAdding: .day, value: -29, to: anchor).map { DateKeyHelper.key(from: $0, calendar: calendar) }
        case .days90: calendar.date(byAdding: .day, value: -89, to: anchor).map { DateKeyHelper.key(from: $0, calendar: calendar) }
        case .yearToDate: String(format: "%04d-01-01", calendar.component(.year, from: now))
        case .all: nil
        }
        return date <= end && (start.map { date >= $0 } ?? true)
    }

    static func compute(
        localRecords: [DailyAgentUsage], localStatuses: [AgentSourceStatus],
        official: CodexAccountUsage?, officialIsCached: Bool = false,
        selectedAgents: Set<AgentKind>, includeEstimated: Bool, range: TimeRangeFilter,
        now: Date = Date(), calendar: Calendar = .current
    ) -> DashboardMetrics {
        let anchor = cutoff(now: now, calendar: calendar)
        let endKey = DateKeyHelper.key(from: anchor, calendar: calendar)
        let hasCodex = selectedAgents.contains(.codex)
        let buckets = (official?.dailyUsageBuckets ?? []).filter { $0.startDate <= endKey }
        let keys = Set(buckets.map(\.startDate))
        let rangeBuckets = buckets.filter { includes($0.startDate, range: range, now: now, calendar: calendar) }
        // Filter today and future even for .all; no local fallback for missing Codex buckets.
        var records = localRecords.filter { $0.agent != .codex && $0.dateKey <= endKey }
        records += buckets.map {
            DailyAgentUsage(dateKey: $0.startDate, agent: .codex,
                            tokens: TokenBreakdown(total: $0.tokens, officialAccount: $0.tokens))
        }
        var statuses = localStatuses.filter { $0.agent != .codex }
        statuses.append(AgentSourceStatus(
            agent: .codex, health: rangeBuckets.isEmpty ? .unavailable : .active,
            lastActiveDate: buckets.map(\.startDate).max(),
            note: "官方账户日期桶；日期边界未确认。缺失日期未计入；无调用次数及 Token 类型明细。"
                + (officialIsCached ? " 当前为上次成功缓存。" : "")))
        var metrics = UsageAggregator.compute(
            allRecords: records, statuses: statuses, selectedAgents: selectedAgents,
            includeEstimated: includeEstimated, range: range, now: anchor,
            calendar: calendar, yearToDateReferenceYear: calendar.component(.year, from: now))
        metrics.historicalCutoff = endKey
        metrics.officialCodexReportedDays = hasCodex ? rangeBuckets.count : nil
        metrics.officialCodexLatestDate = hasCodex ? buckets.map(\.startDate).max() : nil
        metrics.officialCodexIsCached = hasCodex && officialIsCached
        if hasCodex {
            for index in metrics.dailySeries.indices {
                metrics.dailySeries[index].officialCodexAvailable = keys.contains(metrics.dailySeries[index].dateKey)
            }
            for index in metrics.heatmapDays.indices {
                metrics.heatmapDays[index].officialCodexAvailable = keys.contains(metrics.heatmapDays[index].dateKey)
            }
        }
        // Rank respects the same agent selection and range as the KPI.
        metrics.agentRanks = metrics.agentRanks.filter { selectedAgents.contains($0.agent) }
        let total = max(Int64(1), metrics.agentRanks.reduce(Int64(0)) { $0 + $1.tokens.total })
        for index in metrics.agentRanks.indices {
            metrics.agentRanks[index].share = Double(metrics.agentRanks[index].tokens.total) / Double(total)
            if metrics.agentRanks[index].agent == .codex {
                metrics.agentRanks[index].officialReportedDays = rangeBuckets.count
            }
        }
        // An absent cutoff-day record is not an active day. Avoid claiming a streak through it.
        if metrics.todayTokens == 0 { metrics.currentStreak = 0 }
        return metrics
    }
}
