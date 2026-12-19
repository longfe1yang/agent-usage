import SwiftUI

public struct HeatmapView: View {
    public let days: [DayAggregate]
    public let thresholds: [Int64]
    @Binding public var selectedDayKey: String?

    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredDay: DayAggregate?

    private let cellSize: CGFloat = 12
    private let cellSpacing: CGFloat = 3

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
                    // Avoid crowded label right next to previous
                    if let prev = result.last, idx - prev.colIndex < 3 {
                        continue
                    }
                    result.append((idx, "\(m)月"))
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
            .frame(height: 24)
            .overlay(alignment: .center) {
                if let hovered = hoveredDay {
                    hoveredInlineSummary(hovered)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                } else if let selectedKey = selectedDayKey,
                          let selected = days.first(where: { $0.dateKey == selectedKey }) {
                    hoveredInlineSummary(selected)
                        .allowsHitTesting(false)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 6) {
                    // Weekday labels (Mon / Wed / Fri)
                    VStack(alignment: .trailing, spacing: cellSpacing) {
                        Color.clear.frame(height: 14) // align with month row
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
                        // Month header row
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

                        // 53 x 7 grid
                        HStack(spacing: cellSpacing) {
                            ForEach(Array(weeks.enumerated()), id: \.offset) { _, col in
                                VStack(spacing: cellSpacing) {
                                    ForEach(0..<7, id: \.self) { row in
                                        if let day = col[row] {
                                            let level = UsageAggregator.heatmapLevel(for: day.totalTokens, thresholds: thresholds)
                                            let isSelected = selectedDayKey == day.dateKey
                                            let isHovered = hoveredDay?.dateKey == day.dateKey
                                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                                .fill(cellColor(for: level))
                                                .frame(width: cellSize, height: cellSize)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                                        .strokeBorder(
                                                            isSelected ? Color.accentColor : (isHovered ? Color.primary.opacity(0.6) : Color.clear),
                                                            lineWidth: isSelected ? 1.5 : 1
                                                        )
                                                )
                                                .onHover { inside in
                                                    if inside {
                                                        hoveredDay = day
                                                    } else if hoveredDay?.dateKey == day.dateKey {
                                                        hoveredDay = nil
                                                    }
                                                }
                                                .onTapGesture {
                                                    if selectedDayKey == day.dateKey {
                                                        selectedDayKey = nil
                                                    } else {
                                                        selectedDayKey = day.dateKey
                                                    }
                                                }
                                                .help(tooltipText(for: day))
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
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func hoveredInlineSummary(_ day: DayAggregate) -> some View {
        let topAgents = day.byAgent
            .filter { $0.value.total > 0 }
            .sorted { $0.value.total > $1.value.total }
            .prefix(3)
            .map { "\($0.key.displayName) \(TokenFormatter.compactTight($0.value.total))" }
            .joined(separator: " · ")

        return HStack(spacing: 6) {
            Text(day.dateKey)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
            Text("·")
            Text(day.totalTokens > 0 ? "\(TokenFormatter.compact(day.totalTokens)) Tokens" : "无调用")
                .font(.system(size: 11, weight: .semibold))
            if !topAgents.isEmpty {
                Text("(\(topAgents))")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Color(red: 0.11, green: 0.14, blue: 0.18), in: Capsule())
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

    private func tooltipText(for day: DayAggregate) -> String {
        if day.totalTokens == 0 {
            return "\(day.dateKey)：无调用记录"
        }
        let breakdown = day.byAgent
            .filter { $0.value.total > 0 }
            .sorted { $0.value.total > $1.value.total }
            .map { "\($0.key.displayName): \(TokenFormatter.compact($0.value.total))" }
            .joined(separator: " | ")
        return "\(day.dateKey) · \(TokenFormatter.compact(day.totalTokens)) Tokens\n\(breakdown)"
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
