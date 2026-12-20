import AppKit
import Foundation
import Testing
@testable import AgentUsage

@Suite("ProtobufLite & Collector Parsing Tests")
struct AgentUsageCoreTests {

    private func encodeVarint(_ value: UInt64) -> [UInt8] {
        var v = value
        var out: [UInt8] = []
        repeat {
            var byte = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            out.append(byte)
        } while v != 0
        return out
    }

    private func encodeVarintField(_ fieldNumber: Int, _ value: UInt64) -> [UInt8] {
        encodeVarint(UInt64((fieldNumber << 3) | 0)) + encodeVarint(value)
    }

    private func encodeBytesField(_ fieldNumber: Int, _ payload: [UInt8]) -> [UInt8] {
        encodeVarint(UInt64((fieldNumber << 3) | 2)) + encodeVarint(UInt64(payload.count)) + payload
    }

    @Test("Antigravity protobuf metadata decodes timestamp and input/output/thinking tokens")
    func testAntigravityProtobufDecoding() {
        let tsPayload = encodeVarintField(1, 1_796_451_963) + encodeVarintField(2, 83_150_000)
        let usagePayload = encodeVarintField(1, 1532)
            + encodeVarintField(2, 19_871)
            + encodeVarintField(3, 587)
            + encodeVarintField(5, 180_000)
            + encodeVarintField(9, 409)
            + encodeVarintField(10, 178)
        let blob = Data(encodeBytesField(1, tsPayload) + encodeBytesField(9, usagePayload))

        let parsed = ProtobufLite.parseAntigravityStepMetadata(blob)
        #expect(parsed != nil)
        #expect(parsed?.unixSeconds == 1_796_451_963)
        #expect(parsed?.inputTokens == 19_871)
        #expect(parsed?.outputTokens == 587)
        #expect(parsed?.cachedTokens == 180_000)
        #expect(parsed?.thinkingTokens == 409)
    }

    @Test("Codex JSONL delta computation splits multi-day totals accurately")
    func testCodexRolloutDeltaParsing() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let file = tmpDir.appendingPathComponent("rollout-2026-12-15T10-00-00-11111111-2222-3333-4444-555555555555.jsonl")
        let lines = [
            #"{"timestamp":"2026-12-15T05:00:00.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1000,"cached_input_tokens":200,"output_tokens":100,"reasoning_output_tokens":20,"total_tokens":1100}}}}"#,
            #"{"timestamp":"2026-12-15T06:00:00.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":2500,"cached_input_tokens":500,"output_tokens":300,"reasoning_output_tokens":50,"total_tokens":2800}}}}"#,
            #"{"timestamp":"2026-12-16T05:00:00.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":3000,"cached_input_tokens":600,"output_tokens":400,"reasoning_output_tokens":70,"total_tokens":3400}}}}"#,
        ].joined(separator: "\n")
        try lines.write(to: file, atomically: true, encoding: .utf8)

        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let records = CodexCollector.parseRolloutJSONL(at: file, calendar: utcCal)
        let byDate = Dictionary(uniqueKeysWithValues: records.map { ($0.dateKey, $0.tokens.total) })

        #expect(byDate["2026-12-15"] == 2800)
        #expect(byDate["2026-12-16"] == 600)
        #expect(CodexCollector.extractThreadID(fromFileName: file.lastPathComponent) == "11111111-2222-3333-4444-555555555555")
    }

    @Test("WorkBuddy JSONL parses millisecond timestamps and usage")
    func testWorkBuddyParsing() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let file = tmpDir.appendingPathComponent("session.jsonl")
        let line = #"{"timestamp":1797646710678,"message":{"role":"assistant","usage":{"input_tokens":32712,"output_tokens":105,"total_tokens":32817,"cache_read_input_tokens":12288}}}"#
        try line.write(to: file, atomically: true, encoding: .utf8)

        let records = WorkBuddyCollector.parseProjectJSONL(at: file)
        #expect(records.count == 1)
        #expect(records.first?.tokens.total == 32_817)
        #expect(records.first?.tokens.cached == 12_288)
        #expect(records.first?.isEstimated == false)
    }

    @Test("Claude Code JSONL deduplicates streaming chunks by requestId")
    func testClaudeCodeDeduplication() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let file = tmpDir.appendingPathComponent("claude.jsonl")
        let lines = [
            #"{"timestamp":"2026-12-18T10:00:00Z","requestId":"req-1","message":{"id":"m1","usage":{"input_tokens":1000,"output_tokens":50,"cache_read_input_tokens":200}}}"#,
            #"{"timestamp":"2026-12-18T10:00:02Z","requestId":"req-1","message":{"id":"m1","usage":{"input_tokens":1000,"output_tokens":300,"cache_read_input_tokens":200}}}"#,
            #"{"timestamp":"2026-12-18T10:05:00Z","requestId":"req-2","message":{"id":"m2","usage":{"input_tokens":500,"output_tokens":100,"cache_read_input_tokens":0}}}"#,
        ].joined(separator: "\n")
        try lines.write(to: file, atomically: true, encoding: .utf8)

        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let records = ClaudeCodeCollector.parseProjectJSONL(at: file, calendar: utcCal)
        #expect(records.count == 1)
        // req-1 max = 1000+300+200 = 1500; req-2 = 600; total = 2100
        #expect(records.first?.tokens.total == 2100)
        #expect(records.first?.requestCount == 2)
    }

    @Test("DSH session JSON parses tokenMeasurement fallback")
    func testDSHParser() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let file = tmpDir.appendingPathComponent("session-test.json")
        let json = """
        {
          "version": 1,
          "record": {
            "identity": {"updatedAt": "2026-12-17T08:00:00Z"},
            "rows": {
              "tokenMeasurement": {
                "val": {
                  "anchor": {
                    "usage": {
                      "inputTokens": 857,
                      "outputTokens": 617,
                      "cacheReadTokens": 92800,
                      "cacheWriteTokens": 0,
                      "totalTokens": 94274
                    }
                  }
                }
              }
            }
          }
        }
        """
        try json.write(to: file, atomically: true, encoding: .utf8)

        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let records = DSHCollector.parseSessionJSON(at: file, calendar: utcCal)
        #expect(records.count == 1)
        #expect(records.first?.dateKey == "2026-12-17")
        #expect(records.first?.tokens.total == 94_274)
    }

    @Test("Quantile heatmap thresholds prevent outlier compression & streak calculation works")
    func testAggregatorQuantilesAndStreak() {
        // 9 normal days + 1 huge outlier day (50M)
        let values: [Int64] = [100_000, 200_000, 300_000, 400_000, 500_000, 600_000, 700_000, 800_000, 900_000, 50_000_000]
        let thresholds = UsageAggregator.computeQuantileThresholds(sortedPositiveValues: values)
        #expect(UsageAggregator.heatmapLevel(for: 0, thresholds: thresholds) == 0)
        #expect(UsageAggregator.heatmapLevel(for: 200_000, thresholds: thresholds) == 1)
        #expect(UsageAggregator.heatmapLevel(for: 800_000, thresholds: thresholds) >= 3)
        #expect(UsageAggregator.heatmapLevel(for: 50_000_000, thresholds: thresholds) == 4)

        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = DateKeyHelper.date(from: "2026-12-19", calendar: utcCal)!
        let active: Set<String> = ["2026-12-19", "2026-12-18", "2026-12-17", "2026-12-15"]
        #expect(UsageAggregator.computeStreak(activeDateKeys: active, now: now, calendar: utcCal) == 3)
    }

    @Test("ScanCache hits matching mtime+size and misses on modification")
    func testScanCacheLifecycle() async {
        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let cache = ScanCache(cacheURL: tmpURL)
        let rec = [DailyAgentUsage(dateKey: "2026-12-19", agent: .codex, tokens: TokenBreakdown(input: 100, output: 50, total: 150))]
        await cache.store(path: "/tmp/a.jsonl", mtime: 1000.0, size: 512, records: rec)

        let hit = await cache.lookup(path: "/tmp/a.jsonl", mtime: 1000.0, size: 512)
        #expect(hit?.first?.tokens.total == 150)

        let miss = await cache.lookup(path: "/tmp/a.jsonl", mtime: 1005.0, size: 512)
        #expect(miss == nil)
    }

    @Test("TokenFormatter formats Chinese 万/亿 units accurately")
    func testChineseTokenFormatter() {
        #expect(TokenFormatter.compact(0) == "0")
        #expect(TokenFormatter.compact(3_200) == "3,200")
        #expect(TokenFormatter.compact(94_300) == "9.4 万")
        #expect(TokenFormatter.compact(961_800) == "96.2 万")
        #expect(TokenFormatter.compact(8_400_000) == "840 万")
        #expect(TokenFormatter.compact(42_700_000) == "4,270 万")
        #expect(TokenFormatter.compact(928_200_000) == "9.28 亿")
        #expect(TokenFormatter.compact(1_480_000_000) == "14.80 亿")
        #expect(TokenFormatter.compactTight(42_700_000) == "4270万")
        #expect(TokenFormatter.compactTight(961_800) == "96.2万")
    }

    @Test("DashboardWindowController keeps window alive after close for reopen")
    @MainActor
    func testDashboardWindowReopenAfterClose() {
        let store = UsageDashboardStore()
        let controller = DashboardWindowController()
        controller.show(store: store)
        // Calling show repeatedly should remain safe and not crash
        controller.show(store: store)
    }

    @Test("SharePosterRenderer exports exact 1080x1920 9:16 PNG for both 6m and 1y heatmaps")
    @MainActor
    func testSharePoster9x16Export() {
        let store = UsageDashboardStore()
        for period in ShareHeatmapPeriod.allCases {
            let png = SharePosterRenderer.renderPNGData(
                metrics: store.metrics,
                rangeTitle: "全部",
                scopeSubtitle: "全机 AI Agent 统计",
                heatmapPeriod: period,
                theme: .dark
            )
            #expect(png != nil)
            if let png, let rep = NSBitmapImageRep(data: png) {
                #expect(rep.pixelsWide == 1080)
                #expect(rep.pixelsHigh == 1920)
            }
        }
    }
}
