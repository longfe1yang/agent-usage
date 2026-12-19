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

    private var allRecords: [DailyAgentUsage] = []
    private var statuses: [AgentSourceStatus] = []
    private let coordinator: UsageScanCoordinator
    private var autoRefreshTask: Task<Void, Never>?

    public init(coordinator: UsageScanCoordinator = UsageScanCoordinator()) {
        self.coordinator = coordinator
        self.metrics = UsageAggregator.compute(
            allRecords: [],
            statuses: [],
            selectedAgents: Set(AgentKind.allCases),
            includeEstimated: false,
            range: .days30
        )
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
        self.metrics = UsageAggregator.compute(
            allRecords: allRecords,
            statuses: statuses,
            selectedAgents: selectedAgents,
            includeEstimated: includeEstimated,
            range: selectedRange
        )
    }
}
