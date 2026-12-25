import SwiftUI

public struct HeatmapView: View {
    public let days: [DayAggregate]
    public let thresholds: [Int64]
    @Binding public var selectedDayKey: String?

    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredDay: DayAggregate?
    @State private var hoveredAnchor: CGRect?
    @State private var selectedAnchor: CGRect?
    @State private var cardSize: CGSize = .zero

    private let cellSize: CGFloat = 12
    private let cellSpacing: CGFloat = 3
    private let coordSpaceName = "heatmapCardSpace"

    private var weeks: [[DayAggregate?]] {
        guard !days.isEmpty else { return [] }
        var cols: [[DayAggregate?]] = []
        var currentCol: [DayAggregate?] = []
        for day in days {
            currentCol.append(day)
            if currentCol.count == 7 {
                cols.append(currentCol)
                currentCol = []
            }
        }
        if !currentCol.isEmpty {
            while currentCol.count < 7 { currentCol.append(nil) }
            cols.append(currentCol)
        }
        return cols
    }

    private var monthLabels: [(colIndex: Int, title: String)] {
        let cols = weeks
        var result: [(colIndex: Int, title: String)] = []
        var lastMonth = -1
        let cal = Calendar.current
        for (idx, col) in cols.enumerated() {
            if let firstDay = col.compactMap({ $0 }).first {
                let m = cal.component(.month, from: firstDay.date)
                if m != lastMonth {
                    if let prev = result.last, idx - prev.colIndex < 3 {
                        continue
                    }
                    result.append((colIndex: idx, title: "\(m)月"))
                    lastMonth = m
                }
            }
        }
        return result
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("年度 Token 用量热力图")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                legendView
            }
            .frame(height: 22)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 6) {
                    // Weekday labels (Mon / Wed / Fri)
                    VStack(alignment: .trailing, spacing: cellSpacing) {
                        Color.clear.frame(height: 14)
                        ForEach(0..<7, id: \.self) { row in
                            Group {
                                if row == 1 {
                                    Text("周一")
                                } else if row == 3 {
                                    Text("周三")
                                } else if row == 5 {
                                    Text("周五")
                                } else {
                                    Text("")
                                }
                            }
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .frame(height: cellSize)
                        }
                    }
                    .frame(width: 26)

                    VStack(alignment: .leading, spacing: 4) {
                        ZStack(alignment: .leading) {
                            Color.clear.frame(
                                width: CGFloat(max(1, weeks.count)) * (cellSize + cellSpacing),
                                height: 14
                            )
                            ForEach(monthLabels, id: \.colIndex) { item in
                                Text(item.title)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .offset(x: CGFloat(item.colIndex) * (cellSize + cellSpacing))
                            }
                        }

                        HStack(spacing: cellSpacing) {
                            ForEach(Array(weeks.enumerated()), id: \.offset) { _, col in
                                VStack(spacing: cellSpacing) {
                                    ForEach(0..<7, id: \.self) { row in
                                        if let day = col[row] {
                                            heatmapCell(for: day)
                                        } else {
                                            Color.clear.frame(width: cellSize, height: cellSize)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(16)
        .background(cardBackground)
        .overlay(cardBorder)
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { cardSize = proxy.size }
                    .onChange(of: proxy.size) { newSize in cardSize = newSize }
            }
        )
        .coordinateSpace(name: coordSpaceName)
        .overlay(alignment: .topLeading) {
            if let active = activePopoverState {
                let offset = popoverOrigin(for: active.day, anchor: active.anchor, in: cardSize)
                dayDetailPopoverCard(day: active.day, isPinned: active.isPinned)
                    .offset(x: offset.x, y: offset.y)
                    .transition(.opacity)
            }
        }
        .zIndex(10)
    }

    private func heatmapCell(for day: DayAggregate) -> some View {
        let level = UsageAggregator.heatmapLevel(for: day.totalTokens, thresholds: thresholds)
        let isSelected = selectedDayKey == day.dateKey
        let isHovered = hoveredDay?.dateKey == day.dateKey

        return GeometryReader { geo in
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(cellColor(for: level))
                .overlay(
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.accentColor : (isHovered ? Color.primary.opacity(0.6) : (day.officialCodexAvailable == false ? Color.orange.opacity(0.65) : Color.clear)),
                            lineWidth: isSelected ? 1.5 : 1
                        )
                )
                .onHover { inside in
                    if inside {
                        hoveredDay = day
                        hoveredAnchor = geo.frame(in: .named(coordSpaceName))
                    } else if hoveredDay?.dateKey == day.dateKey {
                        hoveredDay = nil
                        hoveredAnchor = nil
                    }
                }
                .onTapGesture {
                    if selectedDayKey == day.dateKey {
                        selectedDayKey = nil
                        selectedAnchor = nil
                    } else {
                        selectedDayKey = day.dateKey
                        selectedAnchor = geo.frame(in: .named(coordSpaceName))
                    }
                }
        }
        .frame(width: cellSize, height: cellSize)
    }

    private var activePopoverState: (day: DayAggregate, anchor: CGRect, isPinned: Bool)? {
        if let hoveredDay, let hoveredAnchor, let refreshed = days.first(where: { $0.dateKey == hoveredDay.dateKey }) {
            return (refreshed, hoveredAnchor, false)
        }
        if let selectedKey = selectedDayKey,
           let selected = days.first(where: { $0.dateKey == selectedKey }),
           let selectedAnchor {
            return (selected, selectedAnchor, true)
        }
        return nil
    }

    /// Smart 4-quadrant placement relative to the hovered/selected cell:
    /// - Default: opens down-right (popover's top-left near cursor).
    /// - Near right edge: flips left (popover's top-right near cursor).
    /// - Near bottom edge: flips up (popover's bottom-left / bottom-right near cursor).
    private func popoverOrigin(for day: DayAggregate, anchor: CGRect, in container: CGSize) -> CGPoint {
        let popW: CGFloat = 216
        let agentRows = min(4, day.byAgent.values.filter { $0.total > 0 }.count)
        let popH: CGFloat = (agentRows > 0 ? (82 + CGFloat(agentRows) * 19) : 68)
            + (day.breakdown.historicalIndex > 0 ? 22 : 0)
            + (day.unloggedCloudSessions.isEmpty ? 0 : 22)
            + (day.officialCodexAvailable == nil ? 0 : 22)
        let gap: CGFloat = 10
        let edgePad: CGFloat = 10

        let preferRightX = anchor.maxX + gap
        let flipLeftX = anchor.minX - gap - popW
        var x = (preferRightX + popW <= container.width - edgePad) ? preferRightX : flipLeftX
        x = max(edgePad, min(x, max(edgePad, container.width - popW - edgePad)))

        // Upper half opens downward (top-left/top-right near cursor);
        // lower half opens upward (bottom-left/bottom-right near cursor) and may
        // gracefully float slightly beyond the card border without clipping.
        let y: CGFloat = (anchor.midY <= container.height * 0.58)
            ? (anchor.maxY + gap)
            : (anchor.minY - gap - popH)

        return CGPoint(x: x, y: y)
    }

    private func dayDetailPopoverCard(day: DayAggregate, isPinned: Bool) -> some View {
        let sortedAgents = day.byAgent
            .filter { $0.value.total > 0 }
            .sorted { $0.value.total > $1.value.total }

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(day.dateKey)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary)
                Spacer()
                if isPinned {
                    Button {
                        selectedDayKey = nil
                        selectedAnchor = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("关闭选中详情")
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(day.totalTokens > 0 ? TokenFormatter.compact(day.totalTokens) : (day.officialCodexAvailable == false ? "未返回" : "0"))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(day.totalTokens > 0 ? Color.green : .secondary)
                if day.totalTokens > 0 {
                    Text(day.officialCodexAvailable != nil ? (day.requestCount > 0 ? "Tokens · 本地 \(day.requestCount) 次" : "Tokens") : (day.breakdown.historicalIndex > 0 ? "Tokens · 日志 \(day.requestCount) 次" : "Tokens · \(day.requestCount)次"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }

            if day.officialCodexAvailable == false {
                Text("Codex 官方未返回 · 仅已记录")
                    .font(.system(size: 10)).foregroundStyle(.orange)
            } else if day.officialCodexAvailable == true {
                Text("官方 Codex \(TokenFormatter.integer(day.breakdown.officialTokens)) Token")
                    .font(.system(size: 10)).foregroundStyle(.blue)
            }
            if day.breakdown.historicalIndex > 0 {
                Text("索引归档 \(TokenFormatter.compactTight(day.breakdown.historicalIndex))（非实际调用日）")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            }

            if !day.unloggedCloudSessions.isEmpty {
                let cloudSummary = day.unloggedCloudSessions
                    .sorted { $0.value > $1.value }
                    .map { "\($0.key.displayName) \($0.value) 个" }
                    .joined(separator: "、")
                Text("桌面云端会话 \(cloudSummary)（无本地日志）")
                    .font(.system(size: 10))
                    .foregroundStyle(.blue)
            }

            if !sortedAgents.isEmpty {
                Divider()
                VStack(spacing: 4) {
                    ForEach(sortedAgents.prefix(4), id: \.key) { agent, breakdown in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(agent.accentColor)
                                .frame(width: 6.5, height: 6.5)
                            Text(agent.displayName + (agent == .codex && day.officialCodexAvailable == true ? " · 官方" : ""))
                                .font(.system(size: 11))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                            Text(TokenFormatter.compactTight(breakdown.total))
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(11)
        .frame(width: 216)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(colorScheme == .dark ? Color(red: 0.14, green: 0.16, blue: 0.20).opacity(0.97) : Color(NSColor.windowBackgroundColor).opacity(0.98))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.12), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.45 : 0.16), radius: 14, x: 0, y: 5)
        .allowsHitTesting(isPinned)
    }

    private var legendView: some View {
        HStack(spacing: 4) {
            Text("少")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            ForEach(0...4, id: \.self) { level in
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(cellColor(for: level))
                    .frame(width: 11, height: 11)
            }
            Text("多")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            if days.contains(where: { $0.officialCodexAvailable == false }) {
                RoundedRectangle(cornerRadius: 2).strokeBorder(Color.orange.opacity(0.7), lineWidth: 1)
                    .frame(width: 11, height: 11)
                Text("官方未返回").font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
    }

    private func cellColor(for level: Int) -> Color {
        if colorScheme == .dark {
            switch level {
            case 0: return Color(red: 0.11, green: 0.13, blue: 0.16)
            case 1: return Color(red: 0.05, green: 0.27, blue: 0.16)
            case 2: return Color(red: 0.00, green: 0.43, blue: 0.20)
            case 3: return Color(red: 0.15, green: 0.65, blue: 0.25)
            default: return Color(red: 0.22, green: 0.83, blue: 0.33)
            }
        } else {
            switch level {
            case 0: return Color(red: 0.92, green: 0.93, blue: 0.94)
            case 1: return Color(red: 0.61, green: 0.91, blue: 0.66)
            case 2: return Color(red: 0.25, green: 0.77, blue: 0.39)
            case 3: return Color(red: 0.19, green: 0.63, blue: 0.31)
            default: return Color(red: 0.13, green: 0.43, blue: 0.22)
            }
        }
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(colorScheme == .dark ? Color(red: 0.11, green: 0.12, blue: 0.15) : Color(NSColor.controlBackgroundColor))
    }

    private var cardBorder: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08), lineWidth: 1)
    }
}
