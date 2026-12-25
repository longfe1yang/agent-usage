import Foundation
import Darwin

/// Account-wide activity is a separate source, never a DailyAgentUsage / TokenBreakdown.
struct CodexAccountSummary: Codable, Equatable, Sendable {
    let lifetimeTokens: Int64?
    let peakDailyTokens: Int64?
    let longestRunningTurnSec: Int64?
    let currentStreakDays: Int64?
    let longestStreakDays: Int64?

    var hasData: Bool {
        [lifetimeTokens, peakDailyTokens, longestRunningTurnSec, currentStreakDays, longestStreakDays]
            .contains { $0 != nil }
    }
}

struct CodexAccountBucket: Codable, Identifiable, Equatable, Sendable {
    let startDate: String
    let tokens: Int64
    var id: String { startDate }
}

struct CodexAccountUsage: Codable, Equatable, Sendable {
    let summary: CodexAccountSummary
    let dailyUsageBuckets: [CodexAccountBucket]?

    /// Only server-supplied dates, including explicit zero if present.
    func tokens(on dateKey: String) -> Int64? {
        dailyUsageBuckets?.first { $0.startDate == dateKey }?.tokens
    }

    var latestBucket: CodexAccountBucket? {
        dailyUsageBuckets?.max { $0.startDate < $1.startDate }
    }

    func buckets(in range: TimeRangeFilter, now: Date = Date(), calendar: Calendar = .current) -> [CodexAccountBucket]? {
        guard let buckets = dailyUsageBuckets else { return nil }
        let end = DateKeyHelper.key(from: now, calendar: calendar)
        let start: String? = switch range {
        case .days7: calendar.date(byAdding: .day, value: -6, to: now).map { DateKeyHelper.key(from: $0, calendar: calendar) }
        case .days30: calendar.date(byAdding: .day, value: -29, to: now).map { DateKeyHelper.key(from: $0, calendar: calendar) }
        case .days90: calendar.date(byAdding: .day, value: -89, to: now).map { DateKeyHelper.key(from: $0, calendar: calendar) }
        case .yearToDate: String(format: "%04d-01-01", calendar.component(.year, from: now))
        case .all: nil
        }
        // Do not convert the server's date strings to a new timezone.
        return buckets.filter { bucket in bucket.startDate <= end && (start.map { bucket.startDate >= $0 } ?? true) }
            .sorted { $0.startDate < $1.startDate }
    }

    func reportedTotal(in range: TimeRangeFilter, now: Date = Date(), calendar: Calendar = .current) -> Int64? {
        guard let buckets = buckets(in: range, now: now, calendar: calendar), !buckets.isEmpty else { return nil }
        var total: Int64 = 0
        for bucket in buckets {
            let sum = total.addingReportingOverflow(bucket.tokens)
            guard !sum.overflow else { return nil }
            total = sum.partialValue
        }
        return total
    }

    func validated() throws -> CodexAccountUsage {
        let fields = [summary.lifetimeTokens, summary.peakDailyTokens, summary.longestRunningTurnSec,
                      summary.currentStreakDays, summary.longestStreakDays]
        guard fields.compactMap({ $0 }).allSatisfy({ $0 >= 0 }) else { throw CodexAccountError.invalidResponse }
        var seen = Set<String>()
        var total: Int64 = 0
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        for bucket in dailyUsageBuckets ?? [] {
            let key = bucket.startDate
            guard key.utf8.count == 10,
                  let date = DateKeyHelper.date(from: key, calendar: calendar),
                  DateKeyHelper.key(from: date, calendar: calendar) == key,
                  bucket.tokens >= 0, seen.insert(key).inserted else { throw CodexAccountError.invalidResponse }
            let sum = total.addingReportingOverflow(bucket.tokens)
            guard !sum.overflow else { throw CodexAccountError.invalidResponse }
            total = sum.partialValue
        }
        guard summary.hasData || dailyUsageBuckets != nil else { throw CodexAccountError.noData }
        return CodexAccountUsage(summary: summary, dailyUsageBuckets: dailyUsageBuckets?.sorted { $0.startDate < $1.startDate })
    }
}

struct CodexAccountSnapshot: Codable, Equatable, Sendable {
    let version: Int
    let fetchedAt: Date
    let usage: CodexAccountUsage

    init(usage: CodexAccountUsage, fetchedAt: Date = Date()) {
        self.version = 1
        self.fetchedAt = fetchedAt
        self.usage = usage
    }
}

struct CodexAccountCache: Sendable {
    let url: URL

    init(url: URL? = nil) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.url = url ?? base.appendingPathComponent("AgentUsage/codex-account-usage-v1.json")
    }

    func load() -> CodexAccountSnapshot? {
        guard let data = try? Data(contentsOf: url), data.count <= 4_194_304,
              let saved = try? JSONDecoder().decode(CodexAccountSnapshot.self, from: data),
              saved.version == 1, let usage = try? saved.usage.validated() else { return nil }
        return CodexAccountSnapshot(usage: usage, fetchedAt: saved.fetchedAt)
    }

    func save(_ snapshot: CodexAccountSnapshot) throws {
        let data = try JSONEncoder().encode(snapshot)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

enum CodexAccountError: Error, LocalizedError, Sendable {
    case cliMissing, startupFailed, timedOut, disconnected, invalidResponse, noData, rpcError(Int)

    var errorDescription: String? {
        switch self {
        case .cliMissing: "未找到 Codex CLI"
        case .startupFailed: "无法启动 Codex App Server"
        case .timedOut: "官方接口读取超时"
        case .disconnected: "Codex App Server 已断开"
        case .invalidResponse: "官方接口返回格式异常"
        case .noData: "官方接口暂未返回账户统计"
        case .rpcError(let code): "官方接口请求失败（\(code)）"
        }
    }
}

/// Uses the documented local stdio App Server protocol, with the existing
/// Codex login. Does not open auth files, create turns, or request resets.
struct CodexAccountClient: Sendable {
    let executableURL: URL?
    let timeout: TimeInterval

    init(executableURL: URL? = nil, timeout: TimeInterval = 25) {
        self.executableURL = executableURL
        self.timeout = timeout
    }

    static func locateCLI() -> URL? {
        let candidates = [
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/Codex.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
            "/Applications/Codex.app/Contents/Resources/codex-cli/bin/codex",
            "/Applications/ChatGPT.app/Contents/Resources/codex",
            "/Applications/Codex.app/Contents/Resources/codex",
            NSHomeDirectory() + "/.local/bin/codex",
            "/opt/homebrew/bin/codex", "/usr/local/bin/codex"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// Blocking I/O, called on a detached task. A single deadline bounds both
    /// handshake and account request; no long-lived child is retained.
    func fetch() throws -> CodexAccountSnapshot {
        guard let cli = executableURL ?? Self.locateCLI() else { throw CodexAccountError.cliMissing }
        let process = Process()
        let input = Pipe(), output = Pipe()
        process.executableURL = cli
        process.arguments = ["app-server", "--stdio"]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw CodexAccountError.startupFailed }
        defer {
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            if process.isRunning { process.terminate() }
        }
        // A server which exits before the next request must become an error,
        // not a SIGPIPE that terminates the entire GUI.
        _ = Darwin.fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var buffer = Data()

        func send(_ message: [String: Any]) throws {
            var data = try JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes])
            data.append(0x0A)
            do { try input.fileHandleForWriting.write(contentsOf: data) }
            catch { throw CodexAccountError.disconnected }
        }

        func response(id: Int) throws -> [String: Any] {
            let fd = output.fileHandleForReading.fileDescriptor
            while true {
                while let newline = buffer.firstIndex(of: 0x0A) {
                    let line = Data(buffer[..<newline])
                    buffer.removeSubrange(...newline)
                    guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                          object["id"] as? Int == id else { continue }
                    if let error = object["error"] as? [String: Any] {
                        throw CodexAccountError.rpcError(error["code"] as? Int ?? -1)
                    }
                    guard let result = object["result"] as? [String: Any] else { throw CodexAccountError.invalidResponse }
                    return result
                }
                let remaining = deadline - ProcessInfo.processInfo.systemUptime
                guard remaining > 0 else { throw CodexAccountError.timedOut }
                var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let ready = Darwin.poll(&descriptor, 1, Int32(min(remaining * 1000 + 1, Double(Int32.max))))
                if ready < 0 {
                    if errno == EINTR { continue }
                    throw CodexAccountError.disconnected
                }
                guard ready > 0 else { throw CodexAccountError.timedOut }
                var bytes = [UInt8](repeating: 0, count: 64 * 1024)
                let count = bytes.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw CodexAccountError.disconnected }
                buffer.append(contentsOf: bytes.prefix(count))
                guard buffer.count <= 4_194_304 else { throw CodexAccountError.invalidResponse }
            }
        }

        try send(["id": 1, "method": "initialize", "params": [
            "clientInfo": ["name": "agent-usage", "title": "Agent Usage", "version": "1.1.3"],
            "capabilities": ["experimentalApi": true]
        ]])
        _ = try response(id: 1)
        try send(["method": "initialized"])
        try send(["id": 2, "method": "account/usage/read"])
        let result = try response(id: 2)
        let data = try JSONSerialization.data(withJSONObject: result)
        guard let usage = try? JSONDecoder().decode(CodexAccountUsage.self, from: data) else {
            throw CodexAccountError.invalidResponse
        }
        return try CodexAccountSnapshot(usage: usage.validated())
    }
}
