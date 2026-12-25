import AppKit
import Foundation
import Testing
@testable import AgentUsage

@Suite("Unified historical ledger")
struct HistoricalUsageTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return calendar
    }()
    private func date(_ key: String) -> Date { DateKeyHelper.date(from: key, calendar: calendar)! }
    private func local(_ agent: AgentKind, _ date: String, _ tokens: Int64) -> DailyAgentUsage {
        DailyAgentUsage(dateKey: date, agent: agent, tokens: TokenBreakdown(input: tokens, total: tokens), requestCount: 4)
    }
    private func official(_ rows: [(String, Int64)]) -> CodexAccountUsage {
        CodexAccountUsage(summary: .init(lifetimeTokens: 99_999, peakDailyTokens: 999,
                                         longestRunningTurnSec: nil, currentStreakDays: nil, longestStreakDays: nil),
                          dailyUsageBuckets: rows.map { .init(startDate: $0.0, tokens: $0.1) })
    }

    @Test("Yesterday cutoff, official supersedes local, no double-counting or invented breakdown")
    func unified() throws {
        let usage = official([("2026-12-17", 20), ("2026-12-18", 10), ("2026-12-21", 100),
                              ("2026-12-22", 0), ("2026-12-24", 320), ("2026-12-25", 999)])
        let rows = [local(.codex,"2026-12-24",80), local(.codex,"2026-12-23",80),
                    local(.codex,"2026-12-25",50), local(.antigravity,"2026-12-24",40),
                    local(.antigravity,"2026-12-25",60), local(.antigravity,"2026-12-17",9)]
        let metrics = HistoricalUsage.compute(localRecords: rows, localStatuses: [], official: usage,
                                              selectedAgents: [.codex,.antigravity], includeEstimated: false,
                                              range: .days7, now: date("2026-12-25"), calendar: calendar)
        #expect(metrics.historicalCutoff == "2026-12-24")
        #expect(metrics.dailySeries.count == 7)
        #expect(metrics.dailySeries.first?.dateKey == "2026-12-18")
        #expect(metrics.dailySeries.last?.dateKey == "2026-12-24")
        #expect(metrics.heatmapDays.last?.dateKey == "2026-12-24")
        #expect(metrics.totalTokens.total == 470)
        #expect(metrics.totalTokens.officialTokens == 430)
        #expect(metrics.totalTokens.input == 40)
        #expect(metrics.todayTokens == 360)
        #expect(metrics.cutoffDay?.totalTokens == 360)
        #expect(metrics.cutoffDay?.byAgent[.codex]?.total == 320)
        #expect(metrics.cutoffDay?.requestCount == 4) // only other local log, not Codex
        #expect(metrics.agentRanks.first(where: { $0.agent == .codex })?.tokens.total == 430)
        #expect(metrics.agentRanks.first(where: { $0.agent == .codex })?.officialReportedDays == 4)
        #expect(metrics.agentRanks.map(\.tokens.total).reduce(0,+) == metrics.totalTokens.total)
        let missing = try #require(metrics.dailySeries.first(where: { $0.dateKey == "2026-12-23" }))
        #expect(missing.officialCodexAvailable == false)
        #expect(missing.byAgent[.codex] == nil)
        #expect(metrics.dailySeries.first(where: { $0.dateKey == "2026-12-22" })?.officialCodexAvailable == true)
        #expect(metrics.dailySeries.first(where: { $0.dateKey == "2026-12-22" })?.totalTokens == 0)
        #expect(metrics.officialCodexLatestDate == "2026-12-24")
    }

    @Test("Missing official data never silently falls back to local; explicit zero stays known")
    func missing() {
        let rows = [local(.codex,"2026-12-24",80), local(.antigravity,"2026-12-24",40)]
        let mixed = HistoricalUsage.compute(localRecords: rows, localStatuses: [], official: nil,
                                            selectedAgents: [.codex,.antigravity], includeEstimated: false,
                                            range: .all, now: date("2026-12-25"), calendar: calendar)
        #expect(mixed.totalTokens.total == 40)
        #expect(mixed.cutoffDay?.officialCodexAvailable == false)
        #expect(mixed.cutoffTokensLabel.contains("部分"))
        #expect(mixed.officialCodexReportedDays == 0)
        #expect(mixed.agentRanks.first(where: { $0.agent == .codex })?.precisionBadge == "待同步")
        let only = HistoricalUsage.compute(localRecords: rows, localStatuses: [], official: nil,
                                           selectedAgents: [.codex], includeEstimated: false,
                                           range: .all, now: date("2026-12-25"), calendar: calendar)
        #expect(only.totalTokensLabel == "未返回")
        #expect(only.cutoffTokensLabel == "未返回")
        let knownZero = HistoricalUsage.compute(localRecords: rows, localStatuses: [], official: official([("2026-12-24",0)]),
                                           selectedAgents: [.codex], includeEstimated: false,
                                           range: .days7, now: date("2026-12-25"), calendar: calendar)
        #expect(knownZero.cutoffDay?.officialCodexAvailable == true)
        #expect(knownZero.cutoffTokensLabel == "0")
        #expect(knownZero.totalTokensLabel == "0")
    }

    @Test("Single-agent view and January 1 year-to-date do not include today's or previous year's records")
    func boundaries() {
        let rows = [local(.antigravity,"2026-12-31",40), local(.antigravity,"2027-01-01",100)]
        let snap = official([("2026-12-31",20), ("2027-01-01",30)])
        let metrics = HistoricalUsage.compute(localRecords: rows, localStatuses: [], official: snap,
                                              selectedAgents: [.codex], includeEstimated: false,
                                              range: .yearToDate, now: date("2027-01-01"), calendar: calendar)
        #expect(metrics.totalTokens.total == 0)
        #expect(metrics.dailySeries.isEmpty)
        #expect(metrics.heatmapDays.last?.dateKey == "2026-12-31")
        #expect(metrics.cutoffDay?.totalTokens == 20)
        #expect(metrics.agentRanks.count == 1)
        let all = HistoricalUsage.compute(localRecords: rows, localStatuses: [], official: snap,
                                          selectedAgents: [.antigravity], includeEstimated: false,
                                          range: .all, now: date("2027-01-01"), calendar: calendar)
        #expect(all.totalTokens.total == 40)
        #expect(all.officialCodexReportedDays == nil)
        #expect(all.heatmapDays.last?.officialCodexAvailable == nil)
    }

    @Test("Existing cache TokenBreakdown without official field remains decodable")
    func cacheCompatibility() throws {
        let legacy = #"{"input":100,"output":20,"cached":30,"reasoning":0,"total":120,"historicalIndex":0}"#
        let tokens = try JSONDecoder().decode(TokenBreakdown.self, from: Data(legacy.utf8))
        #expect(tokens.officialTokens == 0)
        #expect(tokens.total == 120)
    }
    @Test("Historical official-share poster renders 1080 × 1920 with missing dates")
    @MainActor func poster() throws {
        let metrics = HistoricalUsage.compute(
            localRecords: [local(.antigravity, "2026-12-24", 90)], localStatuses: [],
            official: official([("2026-12-21", 100), ("2026-12-24", 300)]),
            selectedAgents: [.codex, .antigravity], includeEstimated: false,
            range: .days7, now: date("2026-12-25"), calendar: calendar)
        let data = try #require(SharePosterRenderer.renderPNGData(
            metrics: metrics, rangeTitle: "近7天", scopeSubtitle: "已选 Agent",
            heatmapPeriod: .fullYear, theme: .light))
        let bitmap = try #require(NSBitmapImageRep(data: data))
        #expect(bitmap.pixelsWide == 1080)
        #expect(bitmap.pixelsHigh == 1920)
    }

}
