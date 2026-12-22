import Foundation
import CryptoKit

enum PageCacheTTL {
    static let home: TimeInterval = 15 * 60
    static let weeklyUpdate: TimeInterval = 15 * 60
    static let detail: TimeInterval = 6 * 60 * 60
    static let chapter: TimeInterval = 30 * 24 * 60 * 60
    static let list: TimeInterval = 30 * 60
    static let search: TimeInterval = 15 * 60
    static let profile: TimeInterval = 5 * 60
    static let accountList: TimeInterval = 5 * 60
    static let weeklyPopular: TimeInterval = 60 * 60
    static let forum: TimeInterval = 30 * 60
}

private final class CacheBox: NSObject {
    let entry: PageCache.Entry
    init(_ entry: PageCache.Entry) { self.entry = entry }
}

final class PageCache: @unchecked Sendable {
    struct Entry: Codable {
        var body: String
        var fetchedAt: Date
    }

    static let shared = PageCache()

    private let memory = NSCache<NSString, CacheBox>()
    private let lock = NSLock()
    private let directory: URL
    private let trimQueue = DispatchQueue(label: "com.iamnewhands.esjzone.pagecache.trim", qos: .utility)
    private var lastTrimAt = Date.distantPast
    private static let maxDiskBytes: Int64 = 200 * 1024 * 1024
    private static let maxDiskAge: TimeInterval = 30 * 24 * 60 * 60
    private static let trimInterval: TimeInterval = 5 * 60

    private init() {
        memory.countLimit = 120
        memory.totalCostLimit = 64 * 1024 * 1024
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        directory = caches.appendingPathComponent("Esjzone/PageCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        scheduleTrimIfNeeded(force: true)
    }

    private func fileName(for key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func fileURL(for key: String) -> URL {
        directory.appendingPathComponent(fileName(for: key) + ".json")
    }

    private func readEntry(key: String) -> Entry? {
        let nsKey = key as NSString
        lock.lock()
        if let cached = memory.object(forKey: nsKey) {
            lock.unlock()
            return cached.entry
        }
        lock.unlock()
        let url = fileURL(for: key)
        guard let data = try? Data(contentsOf: url),
              let entry = try? JSONDecoder().decode(Entry.self, from: data) else { return nil }
        lock.lock()
        memory.setObject(CacheBox(entry), forKey: nsKey, cost: entry.body.utf8.count)
        lock.unlock()
        return entry
    }

    func read(key: String, maxAge: TimeInterval) -> String? {
        guard let entry = readEntry(key: key) else { return nil }
        return Date().timeIntervalSince(entry.fetchedAt) <= maxAge ? entry.body : nil
    }

    func readStale(key: String) -> String? {
        readEntry(key: key)?.body
    }

    func write(key: String, body: String) {
        let entry = Entry(body: body, fetchedAt: Date())
        lock.lock()
        memory.setObject(CacheBox(entry), forKey: key as NSString, cost: body.utf8.count)
        lock.unlock()
        guard let data = try? JSONEncoder().encode(entry) else { return }
        let url = fileURL(for: key)
        try? data.write(to: url, options: .atomic)
        scheduleTrimIfNeeded(force: false)
    }

    func readJSON<T: Decodable>(_ type: T.Type, key: String, maxAge: TimeInterval) -> T? {
        guard let body = read(key: key, maxAge: maxAge),
              let data = body.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    func readStaleJSON<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let body = readStale(key: key),
              let data = body.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    func writeJSON<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value),
              let body = String(data: data, encoding: .utf8) else { return }
        write(key: key, body: body)
    }

    func remove(key: String) {
        lock.lock()
        memory.removeObject(forKey: key as NSString)
        lock.unlock()
        try? FileManager.default.removeItem(at: fileURL(for: key))
    }

    func clear() {
        lock.lock()
        memory.removeAllObjects()
        lock.unlock()
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files {
            try? FileManager.default.removeItem(at: file)
        }
    }

    func sizeBytes() -> Int64 {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for file in files {
            if let values = try? file.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    // MARK: - Disk maintenance

    private func scheduleTrimIfNeeded(force: Bool) {
        lock.lock()
        let now = Date()
        let due = force || now.timeIntervalSince(lastTrimAt) >= Self.trimInterval
        if due { lastTrimAt = now }
        lock.unlock()
        guard due else { return }
        let directory = directory
        let maxBytes = Self.maxDiskBytes
        let maxAge = Self.maxDiskAge
        trimQueue.async {
            Self.trimDisk(directory: directory, maxBytes: maxBytes, maxAge: maxAge)
        }
    }

    private static func trimDisk(directory: URL, maxBytes: Int64, maxAge: TimeInterval) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else { return }
        let now = Date()
        var entries: [(url: URL, size: Int64, modified: Date)] = []
        var total: Int64 = 0
        for file in files {
            guard let values = try? file.resourceValues(forKeys: Set(keys)) else { continue }
            let size = Int64(values.fileSize ?? 0)
            let modified = values.contentModificationDate ?? now
            if now.timeIntervalSince(modified) > maxAge {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            entries.append((file, size, modified))
            total += size
        }
        guard total > maxBytes else { return }
        entries.sort { $0.modified < $1.modified }
        for entry in entries {
            guard total > maxBytes else { break }
            try? FileManager.default.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}

final class CommentCache: @unchecked Sendable {
    private struct Snapshot: Codable {
        var comments: [Comment]
        var updatedAt: Date
    }

    static let shared = CommentCache()

    private let lock = NSLock()
    private let directory: URL

    private init() {
        directory = LocalStore.rootDirectory.appendingPathComponent("comments", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func key(for pageURL: String) -> String {
        EsjzoneURL.canonicalCacheURL(pageURL.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func fileURL(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        return directory.appendingPathComponent(digest.map { String(format: "%02x", $0) }.joined() + ".json")
    }

    func load(pageURL: String) -> [Comment]? {
        lock.lock()
        defer { lock.unlock() }
        return loadUnlocked(pageURL: pageURL)
    }

    private func loadUnlocked(pageURL: String) -> [Comment]? {
        let url = fileURL(for: key(for: pageURL))
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return nil }
        return snapshot.comments
    }

    private func saveUnlocked(_ comments: [Comment], pageURL: String) {
        guard let data = try? JSONEncoder().encode(Snapshot(comments: comments, updatedAt: Date())) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL(for: key(for: pageURL)), options: .atomic)
    }

    /// 只追加本地未缓存的评论，已有历史评论保持原样。
    @discardableResult
    func merge(pageURL: String, incoming: [Comment]) -> [Comment] {
        lock.lock()
        defer { lock.unlock() }
        var merged = loadUnlocked(pageURL: pageURL) ?? []
        var seen = Set(merged.map(\.id))
        for comment in incoming where seen.insert(comment.id).inserted {
            merged.append(comment)
        }
        saveUnlocked(merged, pageURL: pageURL)
        return merged
    }

    @discardableResult
    func remove(pageURL: String, commentID: String) -> [Comment] {
        lock.lock()
        defer { lock.unlock() }
        let remaining = (loadUnlocked(pageURL: pageURL) ?? []).filter { $0.id != commentID }
        saveUnlocked(remaining, pageURL: pageURL)
        return remaining
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files {
            try? FileManager.default.removeItem(at: file)
        }
    }

    func sizeBytes() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for file in files {
            if let values = try? file.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}
