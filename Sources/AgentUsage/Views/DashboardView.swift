import SwiftUI

public struct DashboardView: View {
    @ObservedObject public var store: UsageDashboardStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var showingShareSheet = false

    public init(store: UsageDashboardStore) {
        self.store = store
    }

    public var body: some View {
        VStack(spacing: 0) {
            topToolbar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    agentFilterRow
                    kpiGrid
                    HeatmapView(
                        days: store.metrics.heatmapDays,
                        thresholds: store.metrics.heatmapThresholds,
                        selectedDayKey: $store.selectedDayKey
                    )
                    if let selectedDay = store.selectedDayAggregate {
                        selectedDayBanner(selectedDay)
                    }
                    bottomSplitRow
                }
                .padding(18)
            }
        }
        .background(colorScheme == .dark ? Color(red: 0.07, green: 0.08, blue: 0.10) : Color(NSColor.windowBackgroundColor))
        .frame(minWidth: 960, minHeight: 680)
        .onAppear {
            store.startIfNeeded()
        }
        .sheet(isPresented: $showingShareSheet) {
            SharePosterSheet(store: store)
        }
    }

    // MARK: - Top Toolbar

    private var topToolbar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.accentColor.opacity(0.15))
                        .frame(width: 26, height: 26)
                    Image(systemName: "cpu.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
                Text("Agent 用量看板")
                    .font(.system(size: 15, weight: .semibold))
            }

            Spacer()

            Picker("时间范围", selection: $store.selectedRange) {
                ForEach(TimeRangeFilter.allCases) { r in
                    Text(r.rawValue).tag(r)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 300)

            Spacer()

            Toggle(isOn: $store.includeEstimated) {
                Text("含估算源")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .help("开启后将「千问办公」按字符估算的 Token 计入总账")

            Button {
                showingShareSheet = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 11, weight: .medium))
                    Text("分享")
                        .font(.system(size: 12))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
            }
            .buttonStyle(.bordered)
            .help("生成 9:16 竖屏用量战报图片")

            Button {
                Task { await store.refresh(forceFullRescan: false) }
            } label: {
                HStack(spacing: 5) {
                    if store.isScanning {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.7)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                    }
                    Text(store.lastUpdatedLabel)
                        .font(.system(size: 12))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
            }
            .buttonStyle(.bordered)
            .disabled(store.isScanning)
            .contextMenu {
                Button("强制全量重扫（清空缓存）") {
                    Task { await store.refresh(forceFullRescan: true) }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(colorScheme == .dark ? Color(red: 0.09, green: 0.10, blue: 0.13) : Color(NSColor.controlBackgroundColor).opacity(0.6))
    }

    // MARK: - Agent Filter Chips

    private var agentFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(
                    title: "全部 (\(AgentKind.allCases.count))",
                    dotColor: nil,
                    isSelected: store.isAllAgentsSelected
                ) {
                    store.selectAllAgents()
                }

                ForEach(AgentKind.allCases) { agent in
                    let isSelected = !store.isAllAgentsSelected && store.selectedAgents.contains(agent)
                    filterChip(
                        title: agent.displayName,
                        dotColor: agent.accentColor,
                        isSelected: isSelected
                    ) {
                        store.toggleAgent(agent)
                    }
                }
            }
        }
    }

    private func filterChip(title: String, dotColor: Color?, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                }
                Text(title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(isSelected ? Color.accentColor : cardFill)
            )
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .overlay(
                Capsule()
                    .strokeBorder(isSelected ? Color.clear : cardStroke, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - KPI Cards

    private var kpiGrid: some View {
        let m = store.metrics
        let deltaText: String? = {
            guard m.yesterdayTokens > 0 else { return nil }
            let pct = Int(round(Double(m.todayTokens - m.yesterdayTokens) / Double(m.yesterdayTokens) * 100))
            return pct >= 0 ? "+\(pct)% 较昨日" : "\(pct)% 较昨日"
        }()
        let deltaPositive = m.todayTokens >= m.yesterdayTokens

        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
            kpiCard(
                title: "累计总 Token（\(store.selectedRange.rawValue)）",
                value: TokenFormatter.compact(m.totalTokens.total),
                subtitle: "输入 \(TokenFormatter.compactTight(m.totalTokens.input)) · 输出 \(TokenFormatter.compactTight(m.totalTokens.output)) · 缓存 \(TokenFormatter.compactTight(m.totalTokens.cached))",
                badge: nil,
                badgePositive: true
            )

            kpiCard(
                title: "今日消耗",
                value: TokenFormatter.compact(m.todayTokens),
                subtitle: m.yesterdayTokens > 0 ? "昨日 \(TokenFormatter.compact(m.yesterdayTokens))" : "今日实时统计",
                badge: deltaText,
                badgePositive: deltaPositive
            )

            kpiCard(
                title: "日均 / 峰值",
                value: TokenFormatter.compact(m.dailyAverage),
                subtitle: m.peakDay.map { "峰值 \(TokenFormatter.compactTight($0.tokens)) (\($0.dateKey.suffix(5)))" } ?? "暂无峰值记录",
                badge: nil,
                badgePositive: true
            )

            kpiCard(
                title: "活跃天数",
                value: "\(m.activeDays) 天",
                subtitle: m.currentStreak > 0 ? "连续活跃 \(m.currentStreak) 天 🔥" : "今天尚未产生调用",
                badge: nil,
                badgePositive: true
            )
        }
    }

    private func kpiCard(title: String, value: String, subtitle: String, badge: String?, badgePositive: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(value)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                if let badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill((badgePositive ? Color.green : Color.orange).opacity(0.16))
                        )
                        .foregroundStyle(badgePositive ? Color.green : Color.orange)
                }
            }

            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardFill))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(cardStroke, lineWidth: 1))
    }

    // MARK: - Selected Day Drilldown Banner

    private func selectedDayBanner(_ day: DayAggregate) -> some View {
        let sortedAgents = day.byAgent
            .filter { $0.value.total > 0 }
            .sorted { $0.value.total > $1.value.total }

        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("已选中日期：\(day.dateKey)")
                    .font(.system(size: 12, weight: .semibold))
                Text("当日总计 \(TokenFormatter.compact(day.totalTokens)) Tokens（\(day.requestCount) 次调用）")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 10) {
                ForEach(sortedAgents, id: \.key) { agent, breakdown in
                    HStack(spacing: 5) {
                        Circle().fill(agent.accentColor).frame(width: 7, height: 7)
                        Text("\(agent.displayName) \(TokenFormatter.compactTight(breakdown.total))")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
            }

            Button {
                store.selectedDayKey = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 1))
    }

    // MARK: - Bottom 60 / 40 Split

    private var bottomSplitRow: some View {
        HStack(alignment: .top, spacing: 14) {
            DailyTrendChartView(
                series: store.metrics.dailySeries,
                stackMode: $store.chartStackMode,
                selectedDayKey: $store.selectedDayKey
            )
            .frame(maxWidth: .infinity)

            agentRankingCard
                .frame(width: 370)
        }
    }

    private var agentRankingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("各 Agent 用量排行")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(store.selectedRange.rawValue)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 10) {
                ForEach(store.metrics.agentRanks) { row in
                    agentRankItem(row)
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardFill))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(cardStroke, lineWidth: 1))
    }

    private func agentRankItem(_ row: AgentRankRow) -> some View {
        let isHiddenEstimated = row.isEstimated && !store.includeEstimated
        return HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(row.agent.accentColor)
                    .frame(width: 8, height: 8)
                Text(row.agent.displayName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .frame(width: 92, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06))
                    if row.tokens.total > 0 && !isHiddenEstimated {
                        Capsule()
                            .fill(row.agent.accentColor)
                            .frame(width: max(4, geo.size.width * CGFloat(min(1.0, row.share))))
                    }
                }
            }
            .frame(height: 7)

            Group {
                if row.status.health == .unavailable {
                    Text("无本地日志")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else if isHiddenEstimated {
                    Text("未计入")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else if row.tokens.total == 0 {
                    Text("0")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                } else {
                    Text("\(TokenFormatter.compactTight(row.tokens.total)) (\(Int(round(row.share * 100)))%)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                }
            }
            .frame(width: 96, alignment: .trailing)

            badgePill(for: row.agent)
        }
        .help(row.status.note)
    }

    private func badgePill(for agent: AgentKind) -> some View {
        let text = agent.precisionBadge
        let tint: Color = {
            switch agent {
            case .codex, .antigravity, .workbuddy, .dsh, .claudeCode:
                return Color.blue
            case .qwenWork:
                return Color.orange
            case .doubaoWork:
                return Color.secondary
            }
        }()
        return Text(text)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(tint.opacity(0.14)))
            .foregroundStyle(tint)
            .frame(width: 44)
    }

    private var cardFill: Color {
        colorScheme == .dark ? Color(red: 0.11, green: 0.12, blue: 0.15) : Color(NSColor.controlBackgroundColor)
    }

    private var cardStroke: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08)
    }
}
