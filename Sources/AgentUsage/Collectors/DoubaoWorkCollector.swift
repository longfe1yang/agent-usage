import Foundation

/// Placeholder collector for DoubaoWork (`~/DoubaoWork/chats`).
/// Currently DoubaoWork does not persist readable local token logs; this collector
/// honestly reports `.unavailable` so the user sees its status in the dashboard.
public struct DoubaoWorkCollector: AgentCollector {
    public let agent: AgentKind = .doubaoWork
    public let chatsDir: URL

    public init(chatsDir: URL? = nil) {
        if let chatsDir {
            self.chatsDir = chatsDir
        } else {
            self.chatsDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("DoubaoWork/chats", isDirectory: true)
        }
    }

    public func scan(cache: ScanCache?) async -> CollectorScanResult {
        let exists = FileManager.default.fileExists(atPath: chatsDir.path)
        let note = exists ? "无本地明文 token 日志" : "未发现本地日志目录"
        return CollectorScanResult(
            agent: agent,
            dailyRecords: [],
            status: AgentSourceStatus(agent: agent, health: .unavailable, scannedFiles: 0, lastActiveDate: nil, note: note)
        )
    }
}
