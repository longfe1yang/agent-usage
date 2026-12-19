import AppKit
import SwiftUI

@main
struct AgentUsageMain {
    static func main() {
        if CommandLine.arguments.contains("--dump-summary") {
            let sem = DispatchSemaphore(value: 0)
            Task.detached(priority: .userInitiated) {
                let start = Date()
                let coordinator = UsageScanCoordinator()
                let (records, statuses) = await coordinator.scanAll(forceFullRescan: CommandLine.arguments.contains("--full"))
                let elapsed = Date().timeIntervalSince(start)
                let metrics = UsageAggregator.compute(
                    allRecords: records,
                    statuses: statuses,
                    selectedAgents: Set(AgentKind.allCases),
                    includeEstimated: CommandLine.arguments.contains("--include-estimated"),
                    range: .all
                )
                print(String(format: "Scanned in %.2fs | Total: %@ | Today: %@ | ActiveDays: %d | Streak: %d",
                             elapsed,
                             TokenFormatter.compact(metrics.totalTokens.total),
                             TokenFormatter.compact(metrics.todayTokens),
                             metrics.activeDays,
                             metrics.currentStreak))
                for rank in metrics.agentRanks {
                    print("  - \(rank.agent.displayName) [\(rank.agent.precisionBadge)]: \(TokenFormatter.compact(rank.tokens.total)) (\(rank.activeDays)d) | \(rank.status.note)")
                }
                sem.signal()
            }
            sem.wait()
            return
        }

        AgentUsageApp.main()
    }
}

struct AgentUsageApp: App {
    @StateObject private var store = UsageDashboardStore()

    var body: some Scene {
        Window("Agent 用量看板", id: "dashboard") {
            DashboardView(store: store)
        }
        .defaultSize(width: 1120, height: 760)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            MenuBarSummaryView(store: store)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "bolt.fill")
                Text(TokenFormatter.compactTight(store.metrics.todayTokens))
                    .monospacedDigit()
            }
        }
        .menuBarExtraStyle(.window)
    }
}
