import Foundation
import Testing
@testable import AgentUsage

@Suite("Codex official account usage isolation and resilience")
struct CodexAccountUsageTests {
    private func fixture() throws -> CodexAccountUsage {
        // Synthetic data with explicit zero and a missing middle/latest bucket.
        let json = """
        {"summary":{"lifetimeTokens":300,"peakDailyTokens":200,"longestRunningTurnSec":9,
        "currentStreakDays":1,"longestStreakDays":2},
        "dailyUsageBuckets":[{"startDate":"2026-12-24","tokens":200},
        {"startDate":"2026-12-21","tokens":0},{"startDate":"2026-12-03","tokens":100}],
        "threadUsage":null}
        """
        return try JSONDecoder().decode(CodexAccountUsage.self, from: Data(json.utf8)).validated()
    }

    @Test("Dates are preserved; missing and explicit zero differ; range sums only reported buckets")
    func rangeAndMissing() throws {
        let usage = try fixture()
        let now = try #require(DateKeyHelper.date(from: "2026-12-25"))
        #expect(usage.tokens(on: "2026-12-25") == nil)
        #expect(usage.tokens(on: "2026-12-21") == 0)
        #expect(usage.latestBucket?.startDate == "2026-12-24")
        #expect(usage.reportedTotal(in: .days7, now: now) == 200)
        #expect(usage.reportedTotal(in: .days30, now: now) == 300)
        #expect(usage.summary.lifetimeTokens == 300)
        #expect(usage.dailyUsageBuckets?.map(\.startDate) == ["2026-12-03", "2026-12-21", "2026-12-24"])
    }

    @Test("Null payload is unavailable; summary-only data does not create daily zeroes")
    func nullAndPartial() throws {
        let empty = #"{"summary":{"lifetimeTokens":null},"dailyUsageBuckets":null,"threadUsage":null}"#
        let decoded = try JSONDecoder().decode(CodexAccountUsage.self, from: Data(empty.utf8))
        #expect(throws: CodexAccountError.self) { try decoded.validated() }
        let partial = #"{"summary":{"lifetimeTokens":300},"dailyUsageBuckets":null}"#
        let value = try JSONDecoder().decode(CodexAccountUsage.self, from: Data(partial.utf8)).validated()
        #expect(value.summary.lifetimeTokens == 300)
        #expect(value.reportedTotal(in: .all) == nil)
    }

    @Test("Negative, invalid, duplicate or overflowing dates/tokens are rejected")
    func malformed() throws {
        let summary = try fixture().summary
        let invalids: [[CodexAccountBucket]] = [
            [.init(startDate: "2026-12-24", tokens: -1)],
            [.init(startDate: "2026-02-30", tokens: 1)],
            [.init(startDate: "2026-12-24", tokens: 1), .init(startDate: "2026-12-24", tokens: 1)],
            [.init(startDate: "2026-12-24", tokens: .max), .init(startDate: "2026-12-23", tokens: 1)]
        ]
        for invalid in invalids {
            #expect(throws: CodexAccountError.self) {
                try CodexAccountUsage(summary: summary, dailyUsageBuckets: invalid).validated()
            }
        }
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func executable(in directory: URL, body: String) throws -> URL {
        let url = directory.appendingPathComponent("fixture-cli")
        try ("#!/bin/sh\n" + body).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }

    @Test("Read-only stdio handshake, unrelated notifications, validated response")
    func rpc() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cli = try executable(in: dir, body: """
        [ "$1" = "app-server" ] && [ "$2" = "--stdio" ] || exit 1
        read -r first
        echo "$first" | grep -q '"initialize"' || exit 2
        printf '%s\\n' '{"method":"unrelated","params":{}}' '{"id":1,"result":{}}'
        read -r second
        echo "$second" | grep -q '"initialized"' || exit 3
        read -r third
        echo "$third" | grep -q '"account/usage/read"' || exit 4
        echo '{"id":2,"result":{"summary":{"lifetimeTokens":300},"dailyUsageBuckets":[{"startDate":"2026-12-24","tokens":200}],"threadUsage":null}}'
        """)
        let snap = try CodexAccountClient(executableURL: cli, timeout: 3).fetch()
        #expect(snap.usage.summary.lifetimeTokens == 300)
        #expect(snap.usage.tokens(on: "2026-12-24") == 200)
    }

    @Test("Timeout and closed pipe fail safely")
    func failureModes() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cli = try executable(in: dir, body: "read -r first\nsleep 1\n")
        #expect(throws: CodexAccountError.self) {
            try CodexAccountClient(executableURL: cli, timeout: 0.1).fetch()
        }
        let closed = try executable(in: dir, body: "exit 1\n")
        #expect(throws: CodexAccountError.self) {
            try CodexAccountClient(executableURL: closed, timeout: 1).fetch()
        }
    }

    @Test("Cache roundtrip; corrupt cache ignored; failed refresh preserves official historical total")
    @MainActor func cacheAndIsolation() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = CodexAccountCache(url: dir.appendingPathComponent("account.json"))
        let snap = CodexAccountSnapshot(usage: try fixture(), fetchedAt: Date(timeIntervalSince1970: 1_790_000_000))
        try cache.save(snap)
        #expect(cache.load() == snap)
        let closed = try executable(in: dir, body: "exit 1\n")
        let store = UsageDashboardStore(coordinator: UsageScanCoordinator(collectors: []),
                                        codexAccountClient: CodexAccountClient(executableURL: closed, timeout: 1),
                                        codexAccountCache: cache)
        #expect(store.codexAccountSnapshot == snap)
        #expect(store.codexAccountIsCached)
        #expect(store.metrics.totalTokens.officialTokens == store.metrics.totalTokens.total)
        let before = store.metrics.totalTokens.total
        await store.refreshCodexAccount()
        #expect(store.codexAccountSnapshot == snap)
        #expect(store.codexAccountIsCached)
        #expect(store.codexAccountError != nil)
        #expect(cache.load() == snap)
        #expect(store.metrics.totalTokens.total == before)
        #expect(store.metrics.totalTokens.officialTokens == before)
        try Data("invalid".utf8).write(to: cache.url)
        #expect(cache.load() == nil)
    }
    @Test("Account panel is scoped to Codex-only selection, not All or multi-selection")
    @MainActor func selectionScope() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = UsageDashboardStore(coordinator: UsageScanCoordinator(collectors: []),
                                        codexAccountClient: CodexAccountClient(),
                                        codexAccountCache: CodexAccountCache(url: dir.appendingPathComponent("account.json")))
        #expect(!store.isCodexOnlySelected)
        store.toggleAgent(.codex)
        #expect(store.isCodexOnlySelected)
        store.toggleAgent(.antigravity)
        #expect(!store.isCodexOnlySelected)
        store.toggleAgent(.antigravity)
        #expect(store.isCodexOnlySelected)
        store.selectAllAgents()
        #expect(!store.isCodexOnlySelected)
        store.toggleAgent(.workbuddy)
        #expect(!store.isCodexOnlySelected)
    }

}
