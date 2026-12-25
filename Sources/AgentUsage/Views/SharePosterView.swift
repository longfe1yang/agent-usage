import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

public enum ShareHeatmapPeriod: String, CaseIterable, Identifiable, Sendable {
    case halfYear = "近半年"
    case fullYear = "近一年"

    public var id: String { rawValue }

    public var weeksCount: Int {
        switch self {
        case .halfYear: return 26
        case .fullYear: return 53
        }
    }

    public var sectionTitle: String {
        switch self {
        case .halfYear: return "近半年用量热力图"
        case .fullYear: return "近一年用量热力图"
        }
    }
}

public enum SharePosterTheme: String, CaseIterable, Identifiable, Sendable {
    case dark = "暗黑"
    case light = "浅色"

    public var id: String { rawValue }
}

/// 9:16 vertical poster (`540 x 960 pt`, rendered at `@2x` -> `1080 x 1920 px`).
public struct SharePosterCanvas: View {
    public let metrics: DashboardMetrics
    public let rangeTitle: String
    public let scopeSubtitle: String
    public let heatmapPeriod: ShareHeatmapPeriod
    public let theme: SharePosterTheme
    public let generatedDate: Date

    public static let canvasWidth: CGFloat = 540
    public static let canvasHeight: CGFloat = 960

    public init(
        metrics: DashboardMetrics,
        rangeTitle: String,
        scopeSubtitle: String,
        heatmapPeriod: ShareHeatmapPeriod,
        theme: SharePosterTheme,
        generatedDate: Date = Date()
    ) {
        self.metrics = metrics
        self.rangeTitle = rangeTitle
        self.scopeSubtitle = scopeSubtitle
        self.heatmapPeriod = heatmapPeriod
        self.theme = theme
        self.generatedDate = generatedDate
    }

    private var isDark: Bool { theme == .dark }

    private var heatmapWeeks: [[DayAggregate?]] {
        let allDays = metrics.heatmapDays
        guard !allDays.isEmpty else { return [] }
        var cols: [[DayAggregate?]] = []
        var cur: [DayAggregate?] = []
        for day in allDays {
            cur.append(day)
            if cur.count == 7 {
                cols.append(cur)
                cur = []
            }
        }
        if !cur.isEmpty {
            while cur.count < 7 { cur.append(nil) }
            cols.append(cur)
        }
        let targetCols = heatmapPeriod.weeksCount
        if cols.count > targetCols {
            return Array(cols.suffix(targetCols))
        }
        return cols
    }

    private var rankedAgentsToShow: [AgentRankRow] {
        let nonZero = metrics.agentRanks.filter { $0.tokens.total > 0 }
        return Array(nonZero.prefix(5))
    }

    private var recent14Days: [DayAggregate] {
        let slice = Array(metrics.heatmapDays.suffix(14))
        return slice
    }

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: isDark
                    ? [Color(red: 0.05, green: 0.06, blue: 0.09), Color(red: 0.08, green: 0.10, blue: 0.14)]
                    : [Color(red: 0.96, green: 0.97, blue: 0.98), Color(red: 0.92, green: 0.94, blue: 0.97)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 16) {
                headerSection
                heroCard
                heatmapCard
                rankingCard
                recentTrendCard
                Spacer(minLength: 0)
                footerSection
            }
            .padding(.horizontal, 28)
            .padding(.top, 30)
            .padding(.bottom, 22)
        }
        .frame(width: Self.canvasWidth, height: Self.canvasHeight)
    }

    // MARK: - 1. Header

    private var headerSection: some View {
        HStack(spacing: 12) {
            miniAppIcon

            VStack(alignment: .leading, spacing: 3) {
                Text("Agent 用量战报")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(primaryText)
                Text("\(rangeTitle) · \(scopeSubtitle)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(secondaryText)
            }

            Spacer()

            if metrics.currentStreak > 0 {
                Text("连续有记录 \(metrics.currentStreak) 天")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isDark ? Color(red: 0.45, green: 0.94, blue: 0.62) : Color(red: 0.08, green: 0.52, blue: 0.25))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(Color.green.opacity(isDark ? 0.16 : 0.12))
                            .overlay(Capsule().strokeBorder(Color.green.opacity(isDark ? 0.35 : 0.25), lineWidth: 1))
                    )
            }
        }
    }

    private var miniAppIcon: some View {
        let levels = [[1, 2, 1, 3], [0, 3, 2, 2], [2, 1, 3, 3], [1, 2, 2, 3]]
        return VStack(spacing: 2.5) {
            ForEach(0..<4, id: \.self) { r in
                HStack(spacing: 2.5) {
                    ForEach(0..<4, id: \.self) { c in
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(heatmapCellColor(level: levels[r][c] + 1))
                            .frame(width: 7, height: 7)
                    }
                }
            }
        }
        .padding(7)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isDark ? Color(red: 0.10, green: 0.13, blue: 0.18) : Color(red: 0.12, green: 0.15, blue: 0.20))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        )
    }

    // MARK: - 2. Hero Total Card

    private var heroCard: some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                Text(metrics.totalTokens.historicalIndex > 0 ? "累计 Tokens（含索引归档）" : "累计 Tokens · 截至昨日")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(secondaryText)

                Text(metrics.totalTokensLabel)
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isDark ? Color(red: 0.88, green: 1.0, blue: 0.93) : primaryText)
                    .shadow(color: isDark ? Color.green.opacity(0.28) : .clear, radius: 12, y: 0)
            }

            Rectangle()
                .fill(cardStroke)
                .frame(height: 1)

            HStack(spacing: 0) {
                if metrics.officialCodexReportedDays != nil {
                    heroSubMetric(title: "Codex 官方", value: metrics.missingOfficialRange ? "未返回" : TokenFormatter.compactTight(metrics.totalTokens.officialTokens))
                    if !metrics.codexOnly {
                        Rectangle().fill(cardStroke).frame(width: 1, height: 28)
                        heroSubMetric(title: "其他来源", value: TokenFormatter.compactTight(metrics.totalTokens.total - metrics.totalTokens.officialTokens))
                    }
                    Rectangle().fill(cardStroke).frame(width: 1, height: 28)
                    heroSubMetric(title: "昨日用量", value: metrics.cutoffTokensLabel)
                } else {
                    heroSubMetric(title: "输入", value: TokenFormatter.compactTight(metrics.totalTokens.input))
                    Rectangle().fill(cardStroke).frame(width: 1, height: 28)
                    heroSubMetric(title: "输出", value: TokenFormatter.compactTight(metrics.totalTokens.output))
                    Rectangle().fill(cardStroke).frame(width: 1, height: 28)
                    heroSubMetric(title: "缓存命中", value: TokenFormatter.compactTight(metrics.totalTokens.cached))
                    if metrics.totalTokens.historicalIndex > 0 {
                        Rectangle().fill(cardStroke).frame(width: 1, height: 28)
                        heroSubMetric(title: "历史索引", value: TokenFormatter.compactTight(metrics.totalTokens.historicalIndex))
                    }
                }
            }

            HStack(spacing: 14) {
                statChip(label: "日均", value: metrics.codexOnly && metrics.missingOfficialRange ? "—" : TokenFormatter.compactTight(metrics.dailyAverage))
                Text("·").foregroundStyle(secondaryText)
                if let peak = metrics.peakDay {
                    statChip(label: "峰值", value: "\(TokenFormatter.compactTight(peak.tokens)) (\(peak.dateKey.suffix(5)))")
                } else {
                    statChip(label: "峰值", value: "-")
                }
                Text("·").foregroundStyle(secondaryText)
                statChip(label: "活跃", value: metrics.codexOnly && metrics.missingOfficialRange ? "—" : "\(metrics.activeDays)天")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.04))
            )
        }
        .padding(18)
        .background(cardBackground)
        .overlay(cardBorder)
    }

    private func heroSubMetric(title: String, value: String) -> some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(secondaryText)
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(primaryText)
        }
        .frame(maxWidth: .infinity)
    }

    private func statChip(label: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(secondaryText)
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(isDark ? Color(red: 0.45, green: 0.94, blue: 0.62) : Color(red: 0.08, green: 0.52, blue: 0.25))
        }
    }

    // MARK: - 3. Heatmap Card (26w or 53w)

    private var heatmapCard: some View {
        let cols = heatmapWeeks
        let colCount = max(1, cols.count)
        let innerWidth: CGFloat = Self.canvasWidth - 56 - 32 // 452pt
        let spacing: CGFloat = heatmapPeriod == .fullYear ? 1.8 : 3.5
        let cellSize = max(5.5, floor((innerWidth - spacing * CGFloat(colCount - 1)) / CGFloat(colCount) * 10) / 10)
        let cornerRadius: CGFloat = heatmapPeriod == .fullYear ? 1.5 : 3.0
        let months = computeMonthLabels(cols: cols, minGap: heatmapPeriod == .fullYear ? 4 : 3)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(cols.joined().contains(where: { ($0?.breakdown.historicalIndex ?? 0) > 0 }) ? heatmapPeriod.sectionTitle + "（含索引归档日）" : heatmapPeriod.sectionTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(primaryText)
                Spacer()
                HStack(spacing: 3) {
                    Text("少").font(.system(size: 10)).foregroundStyle(secondaryText)
                    ForEach(0...4, id: \.self) { lvl in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(heatmapCellColor(level: lvl))
                            .frame(width: 9, height: 9)
                    }
                    Text("多").font(.system(size: 10)).foregroundStyle(secondaryText)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                ZStack(alignment: .leading) {
                    Color.clear.frame(width: innerWidth, height: 13)
                    ForEach(months, id: \.colIndex) { item in
                        Text(item.title)
                            .font(.system(size: 9.5))
                            .foregroundStyle(secondaryText)
                            .offset(x: CGFloat(item.colIndex) * (cellSize + spacing))
                    }
                }

                HStack(spacing: spacing) {
                    ForEach(Array(cols.enumerated()), id: \.offset) { _, col in
                        VStack(spacing: spacing) {
                            ForEach(0..<7, id: \.self) { r in
                                if let day = col[r] {
                                    let lvl = UsageAggregator.heatmapLevel(for: day.totalTokens, thresholds: metrics.heatmapThresholds)
                                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                        .fill(heatmapCellColor(level: lvl))
                                        .overlay(RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(day.officialCodexAvailable == false ? Color.orange.opacity(0.8) : Color.clear, lineWidth: 0.8))
                                        .frame(width: cellSize, height: cellSize)
                                } else {
                                    Color.clear.frame(width: cellSize, height: cellSize)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .padding(16)
        .background(cardBackground)
        .overlay(cardBorder)
    }

    private func computeMonthLabels(cols: [[DayAggregate?]], minGap: Int) -> [(colIndex: Int, title: String)] {
        var result: [(colIndex: Int, title: String)] = []
        var lastMonth = -1
        let cal = Calendar.current
        for (idx, col) in cols.enumerated() {
            if let firstDay = col.compactMap({ $0 }).first {
                let m = cal.component(.month, from: firstDay.date)
                if m != lastMonth {
                    if let prev = result.last, idx - prev.colIndex < minGap {
                        continue
                    }
                    result.append((colIndex: idx, title: "\(m)月"))
                    lastMonth = m
                }
            }
        }
        return result
    }

    // MARK: - 4. Agent Ranking Card

    private var rankingCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("各 Agent 消耗排行")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(primaryText)

            if rankedAgentsToShow.isEmpty {
                Text(metrics.hasUnreportedOfficialDays ? "当前筛选范围官方日期未返回" : "当前筛选范围暂无已记录消耗")
                    .font(.system(size: 12))
                    .foregroundStyle(secondaryText)
            } else {
                VStack(spacing: 9) {
                    ForEach(rankedAgentsToShow) { row in
                        HStack(spacing: 10) {
                            HStack(spacing: 6) {
                                Circle().fill(row.agent.accentColor).frame(width: 8, height: 8)
                                Text(row.agent.displayName + (row.officialReportedDays != nil ? " · 官方" : ""))
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(primaryText)
                                    .lineLimit(1)
                            }
                            .frame(width: 92, alignment: .leading)

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
                                    Capsule()
                                        .fill(row.agent.accentColor)
                                        .frame(width: max(5, geo.size.width * CGFloat(min(1.0, row.share))))
                                }
                            }
                            .frame(height: 8)

                            let pctText = row.share > 0 && row.share < 0.01 ? "<1%" : "\(Int(round(row.share * 100)))%"
                            Text("\(TokenFormatter.compactTight(row.tokens.total)) (\(pctText))")
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(primaryText)
                                .frame(width: 110, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(cardBackground)
        .overlay(cardBorder)
    }

    // MARK: - 5. Recent 14-Day Mini Trend Chart

    private var recentTrendCard: some View {
        let days = recent14Days
        let maxDayTotal = max(1, days.map(\.totalTokens).max() ?? 1)

        return VStack(alignment: .leading, spacing: 10) {
            Text("近 14 天每日趋势")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(primaryText)

            HStack(alignment: .bottom, spacing: 6) {
                ForEach(days) { day in
                    VStack(spacing: 4) {
                        stackedBarColumn(day: day, maxTotal: maxDayTotal, maxHeight: 74)
                        Text(String(day.dateKey.suffix(5)))
                            .foregroundStyle(day.officialCodexAvailable == false ? Color.orange : secondaryText)
                            .font(.system(size: 8.5, design: .monospaced))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 92, alignment: .bottom)
        }
        .padding(16)
        .background(cardBackground)
        .overlay(cardBorder)
    }

    private func stackedBarColumn(day: DayAggregate, maxTotal: Int64, maxHeight: CGFloat) -> some View {
        let ordered = AgentKind.allCases.compactMap { agent -> (AgentKind, Int64)? in
            guard let val = day.byAgent[agent]?.total, val > 0 else { return nil }
            return (agent, val)
        }
        let totalHeight = day.totalTokens > 0
            ? max(4, maxHeight * CGFloat(Double(day.totalTokens) / Double(maxTotal)))
            : 2

        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            if ordered.isEmpty {
                RoundedRectangle(cornerRadius: 2)
                    .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.08))
                    .frame(height: 2)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(ordered.reversed()), id: \.0) { agent, val in
                        let segH = totalHeight * CGFloat(Double(val) / Double(max(1, day.totalTokens)))
                        Rectangle()
                            .fill(agent.accentColor)
                            .frame(height: max(1, segH))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            }
        }
        .frame(height: maxHeight)
    }

    // MARK: - Footer

    private var footerSection: some View {
        Text(metrics.historicalCutoff.map { end in
            "Agent 用量看板 · 截至 \(end)" + (metrics.officialCodexReportedDays != nil
                ? "\n官方日期未返回不计（橙框/日期）· 各源原始日期" + (metrics.officialCodexIsCached ? " · 缓存" : "")
                : " · 本地日志")
        } ?? "Agent 用量看板 · \(DateKeyHelper.key(from: generatedDate))")
            .font(.system(size: 10, design: .monospaced))
            .multilineTextAlignment(.center)
            .foregroundStyle(secondaryText.opacity(0.8))
            .frame(maxWidth: .infinity)
    }

    // MARK: - Palette

    private var primaryText: Color {
        isDark ? .white : Color(red: 0.09, green: 0.11, blue: 0.14)
    }

    private var secondaryText: Color {
        isDark ? Color.white.opacity(0.58) : Color.black.opacity(0.55)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(isDark ? Color(red: 0.10, green: 0.12, blue: 0.16) : Color.white.opacity(0.92))
    }

    private var cardBorder: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(cardStroke, lineWidth: 1)
    }

    private var cardStroke: Color {
        isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.08)
    }

    private func heatmapCellColor(level: Int) -> Color {
        if isDark {
            switch level {
            case 0: return Color(red: 0.11, green: 0.13, blue: 0.17)
            case 1: return Color(red: 0.05, green: 0.27, blue: 0.16)
            case 2: return Color(red: 0.00, green: 0.43, blue: 0.20)
            case 3: return Color(red: 0.15, green: 0.65, blue: 0.25)
            default: return Color(red: 0.22, green: 0.85, blue: 0.34)
            }
        } else {
            switch level {
            case 0: return Color(red: 0.91, green: 0.92, blue: 0.94)
            case 1: return Color(red: 0.61, green: 0.91, blue: 0.66)
            case 2: return Color(red: 0.25, green: 0.77, blue: 0.39)
            case 3: return Color(red: 0.19, green: 0.63, blue: 0.31)
            default: return Color(red: 0.13, green: 0.43, blue: 0.22)
            }
        }
    }
}

// MARK: - High-Resolution PNG Renderer (1080 x 1920)

@MainActor
public enum SharePosterRenderer {
    public static func renderImage(
        metrics: DashboardMetrics,
        rangeTitle: String,
        scopeSubtitle: String,
        heatmapPeriod: ShareHeatmapPeriod,
        theme: SharePosterTheme,
        scale: CGFloat = 2.0
    ) -> NSImage? {
        let view = SharePosterCanvas(
            metrics: metrics,
            rangeTitle: rangeTitle,
            scopeSubtitle: scopeSubtitle,
            heatmapPeriod: heatmapPeriod,
            theme: theme
        )
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(
            width: SharePosterCanvas.canvasWidth,
            height: SharePosterCanvas.canvasHeight
        )
        guard let cgImage = renderer.cgImage else { return nil }
        return NSImage(
            cgImage: cgImage,
            size: NSSize(width: SharePosterCanvas.canvasWidth * scale, height: SharePosterCanvas.canvasHeight * scale)
        )
    }

    public static func renderPNGData(
        metrics: DashboardMetrics,
        rangeTitle: String,
        scopeSubtitle: String,
        heatmapPeriod: ShareHeatmapPeriod,
        theme: SharePosterTheme,
        scale: CGFloat = 2.0
    ) -> Data? {
        guard let nsImage = renderImage(
            metrics: metrics,
            rangeTitle: rangeTitle,
            scopeSubtitle: scopeSubtitle,
            heatmapPeriod: heatmapPeriod,
            theme: theme,
            scale: scale
        ),
              let tiff = nsImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else {
            return nil
        }
        return rep.representation(using: .png, properties: [:])
    }
}

// MARK: - Share Preview Sheet

public struct SharePosterSheet: View {
    @ObservedObject public var store: UsageDashboardStore
    @Environment(\.dismiss) private var dismiss

    @State private var heatmapPeriod: ShareHeatmapPeriod
    @State private var theme: SharePosterTheme = .dark
    @State private var statusBanner: String?

    public init(store: UsageDashboardStore) {
        self.store = store
        let defaultPeriod: ShareHeatmapPeriod = (store.selectedRange == .all || store.selectedRange == .yearToDate)
            ? .fullYear
            : .halfYear
        _heatmapPeriod = State(initialValue: defaultPeriod)
    }

    private var scopeSubtitle: String {
        if store.isAllAgentsSelected {
            return "全机 AI Agent 统计"
        }
        let names = AgentKind.allCases
            .filter { store.selectedAgents.contains($0) }
            .map(\.displayName)
        return names.joined(separator: " / ")
    }

    public var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("生成 9:16 分享战报（1080×1920）")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 16) {
                HStack(spacing: 6) {
                    Text("热力图周期")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $heatmapPeriod) {
                        ForEach(ShareHeatmapPeriod.allCases) { p in
                            Text(p.rawValue).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                }

                HStack(spacing: 6) {
                    Text("配色风格")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $theme) {
                        ForEach(SharePosterTheme.allCases) { t in
                            Text(t.rawValue).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 130)
                }

                Spacer()
            }

            // Scaled live preview of the exact 9:16 canvas
            SharePosterCanvas(
                metrics: store.metrics,
                rangeTitle: store.selectedRange.rawValue,
                scopeSubtitle: scopeSubtitle,
                heatmapPeriod: heatmapPeriod,
                theme: theme
            )
            .scaleEffect(0.56)
            .frame(width: SharePosterCanvas.canvasWidth * 0.56, height: SharePosterCanvas.canvasHeight * 0.56)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 12, y: 4)

            HStack(spacing: 10) {
                if let statusBanner {
                    Text(statusBanner)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.green)
                }
                Spacer()
                Button {
                    copyToClipboard()
                } label: {
                    Label("复制图片", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)

                Button {
                    savePNG()
                } label: {
                    Label("保存 PNG", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
            }
        }
        .padding(18)
        .frame(width: 520)
    }

    private func copyToClipboard() {
        guard let png = SharePosterRenderer.renderPNGData(
            metrics: store.metrics,
            rangeTitle: store.selectedRange.rawValue,
            scopeSubtitle: scopeSubtitle,
            heatmapPeriod: heatmapPeriod,
            theme: theme
        ) else {
            statusBanner = "生成图片失败"
            return
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(png, forType: .png)
        statusBanner = "已复制到剪贴板，可直接 ⌘V 粘贴"
    }

    private func savePNG() {
        guard let png = SharePosterRenderer.renderPNGData(
            metrics: store.metrics,
            rangeTitle: store.selectedRange.rawValue,
            scopeSubtitle: scopeSubtitle,
            heatmapPeriod: heatmapPeriod,
            theme: theme
        ) else {
            statusBanner = "生成图片失败"
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Agent用量战报-\(DateKeyHelper.key(from: Date())).png"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try png.write(to: url, options: .atomic)
                statusBanner = "已保存至 \(url.lastPathComponent)"
            } catch {
                statusBanner = "保存失败：\(error.localizedDescription)"
            }
        }
    }
}
