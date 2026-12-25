import SwiftUI

/// Source health and optional local audit detail. Main KPI, heatmap, rankings
/// and trends are all computed from the same historical ledger.
struct CodexAccountView: View {
    @ObservedObject var store: UsageDashboardStore

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "icloud").foregroundStyle(Color.blue)
                Text("Codex 官方账户统计").font(.system(size: 13, weight: .semibold))
                if store.codexAccountIsCached {
                    Text("缓存").font(.system(size: 10)).foregroundStyle(.orange)
                }
                Spacer()
                if let snapshot = store.codexAccountSnapshot {
                    Text("最新历史日期：\(store.metrics.officialCodexLatestDate ?? "未返回") · \(store.codexAccountIsCached ? "缓存" : "获取") \(snapshot.fetchedAt.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Button {
                    Task { await store.refreshCodexAccount() }
                } label: {
                    if store.isRefreshingCodexAccount {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .disabled(store.isRefreshingCodexAccount)
                .help("只读刷新官方统计")
            }
            if let error = store.codexAccountError {
                Label(error + (store.codexAccountIsCached ? " · 保留上次快照" : ""), systemImage: "exclamationmark.circle")
                    .font(.system(size: 11)).foregroundStyle(.orange)
            }
            Text("主统计、热力图和排行统一采用官方日期桶；服务端日界线未确认，缺失日期不等于 0。")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            DisclosureGroup("本地日志明细（不计入主统计）") {
                if let detail = store.codexLocalDetail {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(detail.dateKey ?? store.selectedRange.rawValue) · 本地日志 \(TokenFormatter.integer(detail.tokens.total)) Token · \(detail.requests) 次")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .textSelection(.enabled)
                        Text("输入 \(TokenFormatter.integer(detail.tokens.input)) · 输出 \(TokenFormatter.integer(detail.tokens.output)) · 缓存 \(TokenFormatter.integer(detail.tokens.cached))")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        if detail.tokens.historicalIndex > 0 {
                            Text("含历史索引 \(TokenFormatter.integer(detail.tokens.historicalIndex))（归档日期非调用日期）")
                                .font(.system(size: 11)).foregroundStyle(.orange)
                        }
                        Text("选择热力图日期可查看该日本地记录；本地调用次数不代表官方账户调用次数。")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    .padding(.top, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text("等待本地日志扫描").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 11))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(NSColor.controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.blue.opacity(0.22), lineWidth: 1))
    }
}
