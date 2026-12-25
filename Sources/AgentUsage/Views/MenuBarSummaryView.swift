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
                Text("昨日 Token 总览")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(store.metrics.cutoffTokensLabel)
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.green)
            }

            Text("统计截至 \(store.metrics.historicalCutoff ?? "—")")
                .font(.system(size: 10)).foregroundStyle(.secondary)
            if store.metrics.cutoffDay?.officialCodexAvailable == false {
                Label("官方日期未返回，仅含已记录部分", systemImage: "info.circle")
                    .font(.system(size: 10)).foregroundStyle(.orange)
            }
            if store.metrics.officialCodexIsCached {
                Text("官方数据为上次成功缓存").font(.system(size: 10)).foregroundStyle(.orange)
            }

            Divider()

            if store.metrics.todayByAgent.isEmpty {
                Text("昨日暂无已记录的 Token 用量")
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
                            Text(agent.displayName + (agent == .codex ? " · 官方" : ""))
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
