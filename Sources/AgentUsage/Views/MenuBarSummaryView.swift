import AppKit
import SwiftUI

public struct MenuBarSummaryView: View {
    @ObservedObject public var store: UsageDashboardStore
    @Environment(\.dismiss) private var dismiss

    public init(store: UsageDashboardStore) {
        self.store = store
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("今日 Token 总览")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(TokenFormatter.compact(store.metrics.todayTokens))
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.green)
            }

            if (store.metrics.heatmapDays.last?.breakdown.historicalIndex ?? 0) > 0 {
                Text("含历史索引归档，非全部为今日实际调用")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            }

            if !store.metrics.todayUnloggedCloudSessions.isEmpty {
                let summary = store.metrics.todayUnloggedCloudSessions
                    .map { "\($0.0.displayName) \($0.1) 个" }
                    .joined(separator: "、")
                Label("今日另有桌面云端会话：\(summary)（无本地 Token 日志）", systemImage: "icloud")
                    .font(.system(size: 10))
                    .foregroundStyle(.blue)
            }

            Divider()

            if store.metrics.todayByAgent.isEmpty {
                Text(store.metrics.todayUnloggedCloudSessions.isEmpty ? "今日暂无新增 Token 调用记录" : "今日暂无本地 Token 日志记录")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 8) {
                    ForEach(store.metrics.todayByAgent, id: \.0) { agent, tokens in
                        HStack {
                            Circle()
                                .fill(agent.accentColor)
                                .frame(width: 7, height: 7)
                            Text(agent.displayName)
                                .font(.system(size: 12))
                            Spacer()
                            Text(TokenFormatter.compactTight(tokens))
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                        }
                    }
                }
            }

            Divider()

            HStack(spacing: 8) {
                Button {
                    let store = self.store
                    dismiss()
                    DispatchQueue.main.async {
                        DashboardWindowController.shared.show(store: store)
                    }
                } label: {
                    Text("打开完整看板")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)

                Button {
                    Task { await store.refresh(forceFullRescan: false) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .disabled(store.isScanning)
                .help("立即刷新")
            }

            HStack {
                Text(store.lastUpdatedLabel)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("退出") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 260)
        .onAppear {
            store.startIfNeeded()
        }
    }
}
