import Charts
import SwiftUI

private struct ChartSegmentPoint: Identifiable {
    let id: String
    let date: Date
    let dateKey: String
    let seriesName: String
    let color: Color
    let tokens: Int64
}

public struct DailyTrendChartView: View {
    public let series: [DayAggregate]
    @Binding public var stackMode: ChartStackMode
    @Binding public var selectedDayKey: String?

    @Environment(\.colorScheme) private var colorScheme

    private var points: [ChartSegmentPoint] {
        var result: [ChartSegmentPoint] = []
        switch stackMode {
        case .byAgent:
            for day in series {
                for agent in AgentKind.allCases {
                    let val = day.byAgent[agent]?.total ?? 0
                    if val > 0 {
                        result.append(ChartSegmentPoint(
                            id: "\(day.dateKey)#\(agent.rawValue)",
                            date: day.date,
                            dateKey: day.dateKey,
                            seriesName: agent.displayName,
                            color: agent.accentColor,
                            tokens: val
                        ))
                    }
                }
            }
        case .byTokenType:
            for day in series {
                let b = day.breakdown
                let nonCachedInput = max(0, b.input - b.cached)
                if nonCachedInput > 0 {
                    result.append(ChartSegmentPoint(
                        id: "\(day.dateKey)#input",
                        date: day.date,
                        dateKey: day.dateKey,
                        seriesName: "输入",
                        color: Color(red: 0.23, green: 0.51, blue: 0.96),
                        tokens: nonCachedInput
                    ))
                }
                if b.cached > 0 {
                    result.append(ChartSegmentPoint(
                        id: "\(day.dateKey)#cached",
                        date: day.date,
                        dateKey: day.dateKey,
                        seriesName: "缓存命中",
                        color: Color(red: 0.13, green: 0.77, blue: 0.37),
                        tokens: b.cached
                    ))
                }
                if b.historicalIndex > 0 {
                    result.append(ChartSegmentPoint(
                        id: "\(day.dateKey)#historical",
                        date: day.date,
                        dateKey: day.dateKey,
                        seriesName: "历史索引",
                        color: Color(red: 0.83, green: 0.60, blue: 0.25),
                        tokens: b.historicalIndex
                    ))
                }
                if b.officialTokens > 0 {
                    result.append(ChartSegmentPoint(
                        id: "\(day.dateKey)#official", date: day.date, dateKey: day.dateKey,
                        seriesName: "官方未拆分", color: Color(red: 0.12, green: 0.62, blue: 0.74),
                        tokens: b.officialTokens))
                }
                if b.output > 0 {
                    result.append(ChartSegmentPoint(
                        id: "\(day.dateKey)#output",
                        date: day.date,
                        dateKey: day.dateKey,
                        seriesName: "输出",
                        color: Color(red: 0.58, green: 0.35, blue: 0.96),
                        tokens: b.output
                    ))
                }
            }
        }
        return result
    }

    private var legendItems: [(String, Color)] {
        switch stackMode {
        case .byAgent:
            let activeNames = Set(points.map(\.seriesName))
            return AgentKind.allCases
                .filter { activeNames.contains($0.displayName) }
                .map { ($0.displayName, $0.accentColor) }
        case .byTokenType:
            return [
                ("输入", Color(red: 0.23, green: 0.51, blue: 0.96)),
                ("缓存命中", Color(red: 0.13, green: 0.77, blue: 0.37)),
                ("输出", Color(red: 0.58, green: 0.35, blue: 0.96)),
                ("历史索引", Color(red: 0.83, green: 0.60, blue: 0.25)),
                ("官方未拆分", Color(red: 0.12, green: 0.62, blue: 0.74)),
            ].filter { item in points.contains { $0.seriesName == item.0 } }
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("每日 Token 用量")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Picker("", selection: $stackMode) {
                    ForEach(ChartStackMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
            }

            if points.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 26))
                        .foregroundStyle(.secondary)
                    Text(series.contains(where: { $0.officialCodexAvailable == false }) ? "暂无已返回/已记录用量" : "所选时间范围内暂无记录")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 200)
            } else {
                Chart {
                  ForEach(points) { pt in
                    BarMark(
                        x: .value("日期", pt.date, unit: .day),
                        y: .value("Token", pt.tokens)
                    )
                    .foregroundStyle(pt.color)
                    .cornerRadius(2)
                  }
                  ForEach(series.filter { $0.officialCodexAvailable == false }) { day in
                    PointMark(x: .value("日期", day.date, unit: .day), y: .value("未返回", 0))
                        .foregroundStyle(Color.orange).symbolSize(12)
                  }
                }
                .chartXScale(domain: (Calendar.current.startOfDay(for: series.first?.date ?? Date()))...(
                    Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: series.last?.date ?? Date())) ?? Date()))
                .chartYAxis {
                    AxisMarks(position: .leading) { val in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                            .foregroundStyle(Color.primary.opacity(0.12))
                        AxisValueLabel {
                            if let num = val.as(Int64.self) {
                                Text(TokenFormatter.compactTight(num))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 7)) { val in
                        AxisValueLabel(format: .dateTime.month(.twoDigits).day(.twoDigits))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .chartLegend(.hidden)
                .frame(minHeight: 200)

                // Custom compact legend matching mockup
                HStack(spacing: 14) {
                    ForEach(legendItems, id: \.0) { item in
                        HStack(spacing: 5) {
                            Circle()
                                .fill(item.1)
                                .frame(width: 7, height: 7)
                            Text(item.0)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
                if series.contains(where: { $0.officialCodexAvailable == false }) {
                    Text("橙点：官方日期未返回；该日柱形仅表示已记录部分。")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(colorScheme == .dark ? Color(red: 0.11, green: 0.12, blue: 0.15) : Color(NSColor.controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08), lineWidth: 1)
        )
    }
}
