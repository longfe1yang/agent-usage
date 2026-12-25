import Foundation

public struct CachedFileEntry: Codable, Sendable {
    public var mtime: Double
    public var size: Int64
    public var records: [DailyAgentUsage]
    public var codexRollout: CodexRollout?

    public init(mtime: Double, size: Int64, records: [DailyAgentUsage], codexRollout: CodexRollout? = nil) {
        self.mtime = mtime
        self.size = size
        self.records = records
        self.codexRollout = codexRollout
    }
}

private struct ScanCachePayload: Codable {
    var version: Int
    var files: [String: CachedFileEntry]
}

/// File-level incremental scan cache keyed by `(filePath, mtime, fileSize)`.
/// Avoids re-parsing hundreds of unchanged `.jsonl` / `.db` files on refresh.
public actor ScanCache {
    public static let currentVersion = 3

    private let cacheURL: URL
    private var entries: [String: CachedFileEntry] = [:]
    private var isDirty = false

    public init(cacheURL: URL? = nil) {
        if let cacheURL {
            self.cacheURL = cacheURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            let dir = appSupport.appendingPathComponent("AgentUsage", isDirectory: true)
            self.cacheURL = dir.appendingPathComponent("scan-cache-v\(Self.currentVersion).json")
        }
        if let data = try? Data(contentsOf: self.cacheURL),
           let payload = try? JSONDecoder().decode(ScanCachePayload.self, from: data),
           payload.version == Self.currentVersion {
            self.entries = payload.files
        }
    }

    public func lookup(path: String, mtime: Double, size: Int64) -> [DailyAgentUsage]? {
        guard let hit = entries[path] else { return nil }
        if abs(hit.mtime - mtime) < 0.001 && hit.size == size {
            return hit.records
        }
        return nil
    }

    public func store(path: String, mtime: Double, size: Int64, records: [DailyAgentUsage]) {
        entries[path] = CachedFileEntry(mtime: mtime, size: size, records: records)
        isDirty = true
    }

    public func lookupCodex(path: String, mtime: Double, size: Int64) -> CodexRollout? {
        guard let hit = entries[path], abs(hit.mtime - mtime) < 0.001, hit.size == size else { return nil }
        return hit.codexRollout
    }

    public func storeCodex(path: String, mtime: Double, size: Int64, rollout: CodexRollout) {
        entries[path] = CachedFileEntry(mtime: mtime, size: size, records: [], codexRollout: rollout)
        isDirty = true
    }

    public func pruneMissing(keeping validPaths: Set<String>, underPrefix prefix: String) {
        let toRemove = entries.keys.filter { $0.hasPrefix(prefix) && !validPaths.contains($0) }
        if !toRemove.isEmpty {
            for k in toRemove {
                entries.removeValue(forKey: k)
            }
            isDirty = true
        }
    }

    public func clearAll() {
        entries.removeAll()
        isDirty = true
        try? FileManager.default.removeItem(at: cacheURL)
    }

    public func flushIfNeeded() {
        guard isDirty else { return }
        do {
            let dir = cacheURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let payload = ScanCachePayload(version: Self.currentVersion, files: entries)
            let data = try JSONEncoder().encode(payload)
            try data.write(to: cacheURL, options: .atomic)
            isDirty = false
        } catch {
            // Non-fatal: cache write failures should never block usage display.
        }
    }
}

public enum FileMetadataHelper {
    public static func attributes(for url: URL) -> (mtime: Double, size: Int64)? {
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let modDate = values.contentModificationDate,
              let size = values.fileSize else {
            return nil
        }
        return (modDate.timeIntervalSince1970, Int64(size))
    }

    public static func enumerateFiles(under root: URL, matchingExtension ext: String) -> [URL] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }
        var results: [URL] = []
        for case let fileURL as URL in enumerator {
            if fileURL.pathExtension.lowercased() == ext.lowercased() {
                results.append(fileURL)
            }
        }
        return results
    }
}
