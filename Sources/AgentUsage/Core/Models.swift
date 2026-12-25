import Foundation
import SwiftUI

public enum AgentKind: String, CaseIterable, Codable, Identifiable, Sendable, Hashable {
    case codex
    case antigravity
    case workbuddy
    case dsh
    case claudeCode
    case qwenWork
    case doubaoWork

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .workbuddy: return "WorkBuddy"
        case .dsh: return "DeepSeek"
        case .claudeCode: return "Claude Code"
        case .qwenWork: return "千问办公"
        case .doubaoWork: return "豆包工作"
        }
    }

    public var isEstimatedByDefault: Bool {
        self == .qwenWork
    }

    public var precisionBadge: String {
        switch self {
        case .codex, .antigravity, .workbuddy, .dsh, .claudeCode:
            return "精确"
        case .qwenWork:
            return "估算"
        case .doubaoWork:
            return "无日志"
        }
    }

    public var accentColor: Color {
        switch self {
        case .codex: return Color(red: 0.13, green: 0.77, blue: 0.37)       // Emerald
        case .antigravity: return Color(red: 0.23, green: 0.51, blue: 0.96) // Blue
        case .workbuddy: return Color(red: 0.58, green: 0.35, blue: 0.96)   // Purple
        case .dsh: return Color(red: 0.06, green: 0.72, blue: 0.83)         // Cyan
        case .claudeCode: return Color(red: 0.96, green: 0.52, blue: 0.18)  // Orange
        case .qwenWork: return Color(red: 0.55, green: 0.58, blue: 0.64)    // Slate
        case .doubaoWork: return Color(red: 0.68, green: 0.70, blue: 0.75)  // Gray
        }
    }
}

public struct TokenBreakdown: Codable, Hashable, Sendable {
    public var input: Int64
    public var output: Int64
    public var cached: Int64
    public var reasoning: Int64
    public var total: Int64
    /// Thread-level historical totals without per-call dates or token-type detail.
    /// Included in total, never included in input/output/cached.
    public var historicalIndex: Int64
    /// Official account totals are unclassified. Optional for v3 local cache compatibility.
    public var officialAccount: Int64?
    public var officialTokens: Int64 { officialAccount ?? 0 }

    public static let zero = TokenBreakdown(input: 0, output: 0, cached: 0, reasoning: 0, total: 0)

    public init(input: Int64 = 0, output: Int64 = 0, cached: Int64 = 0, reasoning: Int64 = 0, total: Int64? = nil, historicalIndex: Int64 = 0, officialAccount: Int64? = nil) {
        self.input = max(0, input)
        self.output = max(0, output)
        self.cached = max(0, cached)
        self.reasoning = max(0, reasoning)
        self.historicalIndex = max(0, historicalIndex)
        self.officialAccount = officialAccount.map { max(0, $0) }
        let computed = self.input + self.output + self.historicalIndex + (self.officialAccount ?? 0)
        if let explicit = total, explicit > 0 {
            self.total = explicit
        } else {
            self.total = computed > 0 ? computed : (self.input + self.output + self.cached)
        }
    }

    public mutating func add(_ other: TokenBreakdown) {
        input += other.input
        output += other.output
        cached += other.cached
        reasoning += other.reasoning
        total += other.total
        historicalIndex += other.historicalIndex
        if officialAccount != nil || other.officialAccount != nil {
            officialAccount = officialTokens + other.officialTokens
        }
    }

    public static func + (lhs: TokenBreakdown, rhs: TokenBreakdown) -> TokenBreakdown {
        var copy = lhs
        copy.add(rhs)
        return copy
    }
}

public struct DailyAgentUsage: Codable, Equatable, Identifiable, Sendable {
    public var dateKey: String // YYYY-MM-DD in local timezone
    public var agent: AgentKind
    public var tokens: TokenBreakdown
    public var requestCount: Int
    public var sessionCount: Int
    public var isEstimated: Bool

    public var id: String { "\(dateKey)#\(agent.rawValue)" }

    public init(
        dateKey: String,
        agent: AgentKind,
        tokens: TokenBreakdown,
        requestCount: Int = 0,
        sessionCount: Int = 0,
        isEstimated: Bool = false
    ) {
        self.dateKey = dateKey
        self.agent = agent
        self.tokens = tokens
        self.requestCount = requestCount
        self.sessionCount = sessionCount
        self.isEstimated = isEstimated
    }
}

public enum SourceHealth: String, Codable, Sendable {
    case active
    case empty
    case unavailable
    case error
}

public struct AgentSourceStatus: Identifiable, Equatable, Sendable {
    public var agent: AgentKind
    public var health: SourceHealth
    public var scannedFiles: Int
    public var lastActiveDate: String?
    public var note: String
    /// Sessions hosted on cloud (e.g. Codex Desktop chatgpt/tpp threads) whose
    /// token counts are not persisted locally. Kept strictly separate from token totals.
    public var unloggedCloudSessionsByDay: [String: Int]

    public var id: String { agent.rawValue }

    public init(
        agent: AgentKind,
        health: SourceHealth,
        scannedFiles: Int = 0,
        lastActiveDate: String? = nil,
        note: String = "",
        unloggedCloudSessionsByDay: [String: Int] = [:]
    ) {
        self.agent = agent
        self.health = health
        self.scannedFiles = scannedFiles
        self.lastActiveDate = lastActiveDate
        self.note = note
        self.unloggedCloudSessionsByDay = unloggedCloudSessionsByDay
    }
}

public struct CollectorScanResult: Sendable {
    public var agent: AgentKind
    public var dailyRecords: [DailyAgentUsage]
    public var status: AgentSourceStatus

    public init(agent: AgentKind, dailyRecords: [DailyAgentUsage], status: AgentSourceStatus) {
        self.agent = agent
        self.dailyRecords = dailyRecords
        self.status = status
    }
}

public enum TimeRangeFilter: String, CaseIterable, Identifiable, Sendable {
    case days7 = "近7天"
    case days30 = "近30天"
    case days90 = "近90天"
    case yearToDate = "今年"
    case all = "全部"

    public var id: String { rawValue }
}

public enum ChartStackMode: String, CaseIterable, Identifiable, Sendable {
    case byAgent = "按 Agent"
    case byTokenType = "按类型"

    public var id: String { rawValue }
}

public struct DayAggregate: Identifiable, Equatable, Sendable {
    public var dateKey: String
    public var date: Date
    public var totalTokens: Int64
    public var breakdown: TokenBreakdown
    public var byAgent: [AgentKind: TokenBreakdown]
    public var requestCount: Int
    public var unloggedCloudSessions: [AgentKind: Int] = [:]
    /// nil = Codex not in scope; false = no source bucket (unknown), true = explicitly returned.
    public var officialCodexAvailable: Bool? = nil

    public var id: String { dateKey }
}

public struct AgentRankRow: Identifiable, Equatable, Sendable {
    public var agent: AgentKind
    public var tokens: TokenBreakdown
    public var share: Double
    public var activeDays: Int
    public var isEstimated: Bool
    public var status: AgentSourceStatus
    /// nil = local source; 0 = no official date buckets in the selected range.
    public var officialReportedDays: Int? = nil

    public var id: String { agent.rawValue }

    public var precisionBadge: String {
        if let officialReportedDays { return officialReportedDays > 0 ? "官方" : "待同步" }
        if status.health == .error { return "不完整" }
        if tokens.historicalIndex > 0 {
            return tokens.historicalIndex == tokens.total ? "索引" : "混合"
        }
        return agent.precisionBadge
    }
}

public enum DateKeyHelper {
    public static func key(from date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 1970
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    public static func date(from key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]) else {
            return nil
        }
        var comps = DateComponents()
        comps.year = y
        comps.month = m
        comps.day = d
        comps.hour = 12
        return calendar.date(from: comps)
    }

    public static func key(fromUnixSeconds seconds: Double, calendar: Calendar = .current) -> String? {
        guard seconds > 946_684_800, seconds < 4_102_444_800 else { return nil } // 2000..2100
        return key(from: Date(timeIntervalSince1970: seconds), calendar: calendar)
    }

    public static func key(fromUnixMillis millis: Double, calendar: Calendar = .current) -> String? {
        if millis > 1_000_000_000_000 {
            return key(fromUnixSeconds: millis / 1000.0, calendar: calendar)
        }
        return key(fromUnixSeconds: millis, calendar: calendar)
    }

    public static func key(fromISO8601 text: String, calendar: Calendar = .current) -> String? {
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: text) {
            return key(from: d, calendar: calendar)
        }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        if let d = f2.date(from: text) {
            return key(from: d, calendar: calendar)
        }
        if text.count >= 10 {
            let prefix = String(text.prefix(10))
            if date(from: prefix, calendar: calendar) != nil {
                return prefix
            }
        }
        return nil
    }
}

public enum TokenFormatter {
    /// Standard Chinese unit formatting:
    /// - `< 10,000`: exact grouped integer (e.g. `3,200`)
    /// - `10,000 ..< 1,000,000`: 1 decimal place in 万 (e.g. `96.2 万`)
    /// - `1,000,000 ..< 100,000,000`: rounded grouped integer in 万 (e.g. `4,270 万`)
    /// - `>= 100,000,000`: 2 decimal places in 亿 (e.g. `14.80 亿`)
    public static func compact(_ value: Int64) -> String {
        formatChinese(value, spaced: true, groupedWan: true)
    }

    public static func compactTight(_ value: Int64) -> String {
        formatChinese(value, spaced: false, groupedWan: false)
    }

    private static func formatChinese(_ value: Int64, spaced: Bool, groupedWan: Bool) -> String {
        let absVal = Double(abs(value))
        let sign = value < 0 ? "-" : ""
        let sep = spaced ? " " : ""
        switch absVal {
        case 100_000_000...:
            return String(format: "%@%.2f%@亿", sign, absVal / 100_000_000.0, sep)
        case 1_000_000...:
            let wan = Int64((absVal / 10_000.0).rounded())
            let numStr = groupedWan ? integer(wan) : "\(wan)"
            return "\(sign)\(numStr)\(sep)万"
        case 10_000...:
            return String(format: "%@%.1f%@万", sign, absVal / 10_000.0, sep)
        default:
            return "\(sign)\(integer(abs(value)))"
        }
    }

    public static func integer(_ value: Int64) -> String {
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        return nf.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}
