import AppKit
import SwiftUI

@main
struct AgentUsageMain {
    static func main() {
        if CommandLine.arguments.contains("--dump-summary") {
            let sem = DispatchSemaphore(value: 0)
            Task.detached(priority: .userInitiated) {
                let start = Date()
                let cacheURL = ProcessInfo.processInfo.environment["AGENTUSAGE_CACHE_PATH"].map { URL(fileURLWithPath: $0) }
                let codexOnly = CommandLine.arguments.contains("--codex-only")
                let coordinator = UsageScanCoordinator(
                    collectors: codexOnly ? [CodexCollector()] : nil,
                    cache: ScanCache(cacheURL: cacheURL))
                let (records, statuses) = await coordinator.scanAll(forceFullRescan: CommandLine.arguments.contains("--full"))
                let elapsed = Date().timeIntervalSince(start)
                let historical = CommandLine.arguments.contains("--historical")
                let selected: Set<AgentKind> = codexOnly ? [.codex] : Set(AgentKind.allCases)
                let includeEstimated = CommandLine.arguments.contains("--include-estimated")
                let saved = historical ? CodexAccountCache().load() : nil
                let metrics = historical
                    ? HistoricalUsage.compute(localRecords: records, localStatuses: statuses, official: saved?.usage, officialIsCached: saved != nil, selectedAgents: selected, includeEstimated: includeEstimated, range: .all)
                    : UsageAggregator.compute(allRecords: records, statuses: statuses, selectedAgents: selected, includeEstimated: includeEstimated, range: .all)
                print(String(format: "Scanned in %.2fs | Total: %@ | %@: %@ | ActiveDays: %d | Streak: %d",
                             elapsed,
                             metrics.totalTokensLabel,
                             historical ? "Yesterday" : "Today",
                             historical ? metrics.cutoffTokensLabel : TokenFormatter.compact(metrics.todayTokens),
                             metrics.activeDays,
                             metrics.currentStreak))
                if historical {
                    print("HISTORICAL cutoff=\(metrics.historicalCutoff ?? "-") total=\(metrics.totalTokens.total) official=\(metrics.totalTokens.officialTokens) yesterday=\(metrics.todayTokens) reportedDays=\(metrics.officialCodexReportedDays ?? 0)")
                    for day in metrics.dailySeries {
                        print("DAY \(day.dateKey) total=\(day.totalTokens) official=\(day.breakdown.officialTokens) codexReturned=\(day.officialCodexAvailable.map(String.init) ?? "-") localRequests=\(day.requestCount)")
                    }
                }
                for rank in metrics.agentRanks {
                    print("  - \(rank.agent.displayName) [\(rank.precisionBadge)]: \(TokenFormatter.compact(rank.tokens.total)) (\(rank.activeDays)d) | \(rank.status.note)")
                }
                if CommandLine.arguments.contains("--codex-detail") {
                    for record in records.filter({ $0.agent == .codex }).sorted(by: { $0.dateKey < $1.dateKey }) {
                        let b = record.tokens
                        print("CODEX \(record.dateKey) total=\(b.total) input=\(b.input) cached=\(b.cached) output=\(b.output) historical=\(b.historicalIndex) requests=\(record.requestCount)")
                    }
                }
                sem.signal()
            }
            sem.wait()
            return
        }

        AgentUsageApp.main()
    }
}

@MainActor
final class AgentUsageAppDelegate: NSObject, NSApplicationDelegate {
    static let sharedStore = UsageDashboardStore()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.sharedStore.startIfNeeded()
        DashboardWindowController.shared.show(store: Self.sharedStore)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        DashboardWindowController.shared.show(store: Self.sharedStore)
        return true
    }
}

struct AgentUsageApp: App {
    @NSApplicationDelegateAdaptor(AgentUsageAppDelegate.self) private var appDelegate
    @ObservedObject private var store = AgentUsageAppDelegate.sharedStore

    var body: some Scene {
        MenuBarExtra {
            MenuBarSummaryView(store: store)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "bolt.fill")
                Text("昨 " + store.metrics.cutoffTokensLabel)
                    .monospacedDigit()
            }
        }
        .menuBarExtraStyle(.window)
    }
}
