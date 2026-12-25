import Foundation
import SwiftUI

@MainActor
public final class UsageDashboardStore: ObservableObject {
    @Published public var selectedRange: TimeRangeFilter = .days30 {
        didSet { recompute() }
    }
    @Published public var selectedAgents: Set<AgentKind> = Set(AgentKind.allCases) {
        didSet { recompute() }
    }
    @Published public var includeEstimated: Bool = false {
        didSet { recompute() }
    }
    @Published public var chartStackMode: ChartStackMode = .byAgent
    @Published public var selectedDayKey: String?

    @Published public private(set) var isScanning: Bool = false
    @Published public private(set) var lastUpdated: Date?
    @Published public private(set) var metrics: DashboardMetrics

    @Published private(set) var codexAccountSnapshot: CodexAccountSnapshot?
    @Published private(set) var isRefreshingCodexAccount = false
    @Published private(set) var codexAccountError: String?
    @Published private(set) var codexAccountIsCached = false

    private let codexAccountClient: CodexAccountClient
    private let codexAccountCache: CodexAccountCache

    private var allRecords: [DailyAgentUsage] = []
    private var statuses: [AgentSourceStatus] = []
    private let coordinator: UsageScanCoordinator
    private var autoRefreshTask: Task<Void, Never>?

    public convenience init(coordinator: UsageScanCoordinator = UsageScanCoordinator()) {
        self.init(coordinator: coordinator, codexAccountClient: CodexAccountClient(), codexAccountCache: CodexAccountCache())
    }

    init(coordinator: UsageScanCoordinator, codexAccountClient: CodexAccountClient, codexAccountCache: CodexAccountCache) {
        self.coordinator = coordinator
        self.codexAccountClient = codexAccountClient
        self.codexAccountCache = codexAccountCache
        self.metrics = HistoricalUsage.compute(
            localRecords: [],
            localStatuses: [],
            official: nil,
            selectedAgents: Set(AgentKind.allCases),
            includeEstimated: false,
            range: .days30
        )
        self.codexAccountSnapshot = codexAccountCache.load()
        self.codexAccountIsCached = codexAccountSnapshot != nil
        recompute()
    }

    public func startIfNeeded() {
        if lastUpdated == nil && !isScanning {
            Task { await refresh(forceFullRescan: false) }
        }
        if autoRefreshTask == nil {
            autoRefreshTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 300_000_000_000) // 5 min
                    guard !Task.isCancelled else { break }
                    await self?.refresh(forceFullRescan: false)
                }
            }
        }
    }

    public func refresh(forceFullRescan: Bool = false) async {
        guard !isScanning else { return }
        isScanning = true
        // Official network availability must never block the local scan/UI.
        Task { await refreshCodexAccount() }
        let coordinator = self.coordinator
        let result = await Task.detached(priority: .userInitiated) {
            await coordinator.scanAll(forceFullRescan: forceFullRescan)
        }.value
        self.allRecords = result.records
        self.statuses = result.statuses
        self.lastUpdated = Date()
        self.isScanning = false
        recompute()
    }

    func refreshCodexAccount() async {
        guard !isRefreshingCodexAccount else { return }
        isRefreshingCodexAccount = true
        let client = codexAccountClient
        let cache = codexAccountCache
        let outcome = await Task.detached(priority: .utility) { () -> Result<CodexAccountSnapshot, Error> in
            do { return .success(try client.fetch()) }
            catch { return .failure(error) }
        }.value
        switch outcome {
        case .success(let snapshot):
            if snapshot.usage.dailyUsageBuckets == nil {
                codexAccountIsCached = codexAccountSnapshot != nil
                codexAccountError = "官方接口未返回日期明细"
                isRefreshingCodexAccount = false
                recompute()
                return
            }
            codexAccountSnapshot = snapshot
            codexAccountIsCached = false
            codexAccountError = nil
            // Store only the normalized numeric snapshot, not auth or raw replies.
            do { try cache.save(snapshot) }
            catch { codexAccountError = "已获取官方数据，但缓存保存失败" }
        case .failure(let error):
            codexAccountIsCached = codexAccountSnapshot != nil
            codexAccountError = (error as? CodexAccountError)?.errorDescription ?? "官方账户数据读取失败"
        }
        isRefreshingCodexAccount = false
        recompute()
    }

    /// Details are only shown on demand, never mixed into historical chart or total.
    var codexLocalDetail: (tokens: TokenBreakdown, requests: Int, dateKey: String?)? {
        guard lastUpdated != nil else { return nil }
        let end = metrics.historicalCutoff ?? ""
        let day = selectedDayKey.flatMap { $0 <= end ? $0 : nil }
        let rows = allRecords.filter { row in
            row.agent == .codex && (day.map { selected in row.dateKey == selected }
                ?? HistoricalUsage.includes(row.dateKey, range: selectedRange))
        }
        return (rows.reduce(.zero) { $0 + $1.tokens }, rows.reduce(0) { $0 + $1.requestCount }, day)
    }

    public func toggleAgent(_ agent: AgentKind) {
        if selectedAgents == Set(AgentKind.allCases) {
            // Clicking one chip from "All" focuses on just that agent
            selectedAgents = [agent]
        } else if selectedAgents.contains(agent) {
            var next = selectedAgents
            next.remove(agent)
            selectedAgents = next.isEmpty ? Set(AgentKind.allCases) : next
        } else {
            selectedAgents.insert(agent)
        }
    }

    public func selectAllAgents() {
        selectedAgents = Set(AgentKind.allCases)
    }

    var isCodexOnlySelected: Bool { selectedAgents == [.codex] }

    public var isAllAgentsSelected: Bool {
        selectedAgents.count == AgentKind.allCases.count
    }

    public var selectedDayAggregate: DayAggregate? {
        guard let key = selectedDayKey else { return nil }
        return metrics.heatmapDays.first(where: { $0.dateKey == key })
            ?? metrics.dailySeries.first(where: { $0.dateKey == key })
    }

    public var lastUpdatedLabel: String {
        if isScanning { return "扫描中…" }
        guard let lastUpdated else { return "等待扫描" }
        let sec = Int(Date().timeIntervalSince(lastUpdated))
        if sec < 60 { return "刚刚更新" }
        let min = sec / 60
        if min < 60 { return "\(min) 分钟前" }
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df.string(from: lastUpdated)
    }

    private func recompute() {
        self.metrics = HistoricalUsage.compute(
            localRecords: allRecords,
            localStatuses: statuses,
            official: codexAccountSnapshot?.usage,
            officialIsCached: codexAccountIsCached,
            selectedAgents: selectedAgents,
            includeEstimated: includeEstimated,
            range: selectedRange
        )
    }
}
