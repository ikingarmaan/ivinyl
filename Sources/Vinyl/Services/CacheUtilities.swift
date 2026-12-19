import Foundation

/// Bounded LRU memory + TTL negative cache shared by network fetch actors.
struct BoundedMemoryCache<Value> {
    let maxItems: Int
    let negativeTTL: TimeInterval

    private var entries: [String: Value] = [:]
    private var lruOrder: [String] = []
    private var negativeTimestamps: [String: Date] = [:]

    init(maxItems: Int, negativeTTL: TimeInterval) {
        self.maxItems = max(1, maxItems)
        self.negativeTTL = max(1, negativeTTL)
    }

    mutating func get(_ key: String) -> Value? {
        guard let value = entries[key] else { return nil }
        promote(key)
        return value
    }

    mutating func set(_ value: Value, forKey key: String) {
        negativeTimestamps.removeValue(forKey: key)
        entries[key] = value
        promote(key)
        while lruOrder.count > maxItems {
            let oldest = lruOrder.removeFirst()
            entries.removeValue(forKey: oldest)
        }
    }

    mutating func isNegativelyCached(_ key: String) -> Bool {
        guard let ts = negativeTimestamps[key] else { return false }
        if Date().timeIntervalSince(ts) < negativeTTL {
            return true
        }
        negativeTimestamps.removeValue(forKey: key)
        return false
    }

    mutating func markNegative(_ key: String) {
        let now = Date()
        negativeTimestamps[key] = now
        if negativeTimestamps.count > maxItems * 4 {
            negativeTimestamps = negativeTimestamps.filter { now.timeIntervalSince($0.value) < negativeTTL }
        }
    }

    private mutating func promote(_ key: String) {
        if let idx = lruOrder.firstIndex(of: key) {
            lruOrder.remove(at: idx)
        }
        lruOrder.append(key)
    }
}

enum DiskCacheUtility {
    /// Trims a cache directory to at most `maxFiles` newest files by modification timestamp.
    static func pruneDirectory(_ dir: URL, maxFiles: Int) {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ), urls.count > maxFiles else { return }

        let sorted = urls.sorted { a, b in
            let dA = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let dB = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return dA < dB
        }
        for file in sorted.prefix(sorted.count - maxFiles) {
            try? fm.removeItem(at: file)
        }
    }

    /// Touches file modification date so LRU disk eviction keeps recently accessed items.
    static func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }
}

enum ResourceLocator {
    /// Resolves a bundled asset inside `.app/Contents/Resources`, cwd/Resources, or source tree ancestors.
    static func url(for fileName: String) -> URL? {
        let fm = FileManager.default
        if let resURL = Bundle.main.resourceURL {
            let bundled = resURL.appendingPathComponent(fileName)
            if fm.fileExists(atPath: bundled.path) {
                return bundled
            }
        }
        let cwdURL = URL(fileURLWithPath: fm.currentDirectoryPath)
            .appendingPathComponent("Resources/\(fileName)")
        if fm.fileExists(atPath: cwdURL.path) {
            return cwdURL
        }
        if let execURL = Bundle.main.executableURL {
            var dir = execURL.deletingLastPathComponent()
            for _ in 0..<6 {
                let candidate = dir.appendingPathComponent("Resources/\(fileName)")
                if fm.fileExists(atPath: candidate.path) {
                    return candidate
                }
                let parent = dir.deletingLastPathComponent()
                if parent.path == dir.path { break }
                dir = parent
            }
        }
        return nil
    }
}
