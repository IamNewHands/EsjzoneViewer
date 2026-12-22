import Foundation
import SwiftUI
import Observation
import CryptoKit

struct DownloadProgressState: Equatable {
    var total: Int = 0
    var completed: Int = 0
    var failed: Int = 0
    var currentChapter: String = ""
    var isRunning: Bool = false
    var isPaused: Bool = false
    var failedChapters: [String: String] = [:]

    var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1, Double(completed + failed) / Double(total))
    }

    var firstFailureReason: String? {
        failedChapters.values.first
    }
}

@MainActor
@Observable
final class DownloadManager {
    static let shared = DownloadManager()

    var novels: [DownloadedNovelMeta] = []
    var incomplete: [DownloadedNovelMeta] = []
    var active: [String: DownloadProgressState] = [:]
    var storageCounts: [String: Int] = [:]
    var storageSizes: [String: Int64] = [:]
    var storageTotalBytes: Int64 = 0

    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var contexts: [String: (detail: NovelDetail, auth: AuthContext)] = [:]
    @ObservationIgnored private var pausedKeys = Set<String>()
    @ObservationIgnored private var resumeRequests = Set<String>()
    @ObservationIgnored private var hasLoaded = false
    @ObservationIgnored private var statsTask: Task<Void, Never>?
    @ObservationIgnored private var statsGeneration = 0
    @ObservationIgnored private var statsLoaded = false

    private init() {}

    // MARK: - Paths

    nonisolated private static var rootDirectory: URL {
        LocalStore.rootDirectory.appendingPathComponent("downloads", isDirectory: true)
    }

    nonisolated static func hash(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func novelDirectory(_ novelUrl: String) -> URL {
        rootDirectory.appendingPathComponent(hash(novelUrl), isDirectory: true)
    }

    nonisolated private static func chaptersDirectory(_ novelUrl: String) -> URL {
        novelDirectory(novelUrl).appendingPathComponent("chapters", isDirectory: true)
    }

    nonisolated private static func chapterFile(novelUrl: String, chapterUrl: String) -> URL {
        chaptersDirectory(novelUrl).appendingPathComponent(hash(chapterUrl) + ".json")
    }

    nonisolated private static func manifestFile(_ novelUrl: String) -> URL {
        novelDirectory(novelUrl).appendingPathComponent("manifest.json")
    }

    // MARK: - Loading

    func load() {
        reload()
        hasLoaded = true
    }

    func reload() {
        let root = Self.rootDirectory
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else {
            novels = []
            incomplete = []
            return
        }
        var loaded: [DownloadedNovelMeta] = []
        for dir in dirs {
            let manifest = dir.appendingPathComponent("manifest.json")
            if let data = try? Data(contentsOf: manifest), let meta = try? JSONDecoder().decode(DownloadedNovelMeta.self, from: data) {
                loaded.append(meta)
            }
        }
        let sorted = loaded.sorted { $0.updatedAt > $1.updatedAt }
        novels = sorted.filter { Self.isComplete($0) }
        incomplete = sorted.filter { !Self.isComplete($0) }
        refreshStorageStats()
    }

    private func refreshStorageStats() {
        statsTask?.cancel()
        statsGeneration += 1
        let generation = statsGeneration
        statsTask = Task.detached(priority: .utility) { [weak self] in
            let root = Self.rootDirectory
            var counts: [String: Int] = [:]
            var sizes: [String: Int64] = [:]
            var total: Int64 = 0
            if let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
                for dir in dirs {
                    let manifest = dir.appendingPathComponent("manifest.json")
                    var novelUrl: String? = nil
                    if let data = try? Data(contentsOf: manifest),
                       let meta = try? JSONDecoder().decode(DownloadedNovelMeta.self, from: data) {
                        novelUrl = meta.novelUrl
                    }
                    let chaptersDir = dir.appendingPathComponent("chapters", isDirectory: true)
                    var chapterCount = 0
                    if let files = try? FileManager.default.contentsOfDirectory(at: chaptersDir, includingPropertiesForKeys: nil) {
                        chapterCount = files.filter { $0.pathExtension == "json" }.count
                    }
                    let size = Self.directorySize(dir)
                    total += size
                    if let novelUrl {
                        counts[novelUrl] = chapterCount
                        sizes[novelUrl] = size
                    }
                }
            }
            await MainActor.run {
                guard let self, self.statsGeneration == generation else { return }
                self.storageCounts = counts
                self.storageSizes = sizes
                self.storageTotalBytes = total
                self.statsLoaded = true
                self.statsTask = nil
            }
        }
    }

    private nonisolated static func isComplete(_ meta: DownloadedNovelMeta) -> Bool {
        if let flag = meta.isComplete { return flag }
        if meta.totalChapters <= 0 { return true }
        return meta.downloadedChapterUrls.count >= meta.totalChapters
    }

    func title(for novelUrl: String) -> String? {
        if let meta = novels.first(where: { $0.novelUrl == novelUrl }) { return meta.title }
        if let meta = incomplete.first(where: { $0.novelUrl == novelUrl }) { return meta.title }
        return contexts[novelUrl]?.detail.name
    }

    // MARK: - Read (nonisolated, safe from any thread)

    nonisolated func chapter(novelUrl: String?, chapterUrl: String) -> ChapterContent? {
        if let novelUrl = novelUrl, !novelUrl.isEmpty {
            let file = Self.chapterFile(novelUrl: novelUrl, chapterUrl: chapterUrl)
            if let data = try? Data(contentsOf: file), let content = try? JSONDecoder().decode(ChapterContent.self, from: data) {
                return content
            }
            return nil
        }
        let root = Self.rootDirectory
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return nil }
        for dir in dirs {
            let file = dir.appendingPathComponent("chapters").appendingPathComponent(Self.hash(chapterUrl) + ".json")
            if let data = try? Data(contentsOf: file), let content = try? JSONDecoder().decode(ChapterContent.self, from: data) {
                return content
            }
        }
        return nil
    }

    nonisolated func downloadedChapterURLs(novelUrl: String) -> Set<String> {
        let manifest = Self.manifestFile(novelUrl)
        guard let data = try? Data(contentsOf: manifest), let meta = try? JSONDecoder().decode(DownloadedNovelMeta.self, from: data) else {
            return []
        }
        return Set(meta.downloadedChapterUrls)
    }

    nonisolated func downloadedComments(chapterUrl: String) -> [Comment]? {
        let canonical = EsjzoneURL.canonicalCacheURL(chapterUrl)
        let root = Self.rootDirectory
        if let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            for dir in dirs {
                let manifest = dir.appendingPathComponent("manifest.json")
                guard let data = try? Data(contentsOf: manifest),
                      let meta = try? JSONDecoder().decode(DownloadedNovelMeta.self, from: data),
                      let match = meta.downloadedChapterUrls.first(where: { EsjzoneURL.canonicalCacheURL($0) == canonical }) else { continue }
                let file = dir.appendingPathComponent("chapters").appendingPathComponent(Self.hash(match) + ".json")
                if let data = try? Data(contentsOf: file),
                   let content = try? JSONDecoder().decode(ChapterContent.self, from: data),
                   let comments = content.comments {
                    return comments
                }
            }
        }
        return nil
    }

    func isDownloaded(novelUrl: String, chapterUrl: String) -> Bool {
        let file = Self.chapterFile(novelUrl: novelUrl, chapterUrl: chapterUrl)
        return FileManager.default.fileExists(atPath: file.path)
    }

    func downloadedCount(novelUrl: String) -> Int {
        if let meta = novels.first(where: { $0.novelUrl == novelUrl }) {
            return meta.downloadedChapterUrls.count
        }
        if let meta = incomplete.first(where: { $0.novelUrl == novelUrl }) {
            return meta.downloadedChapterUrls.count
        }
        if !statsLoaded, statsTask == nil {
            refreshStorageStats()
        }
        return storageCounts[novelUrl] ?? 0
    }

    func totalSizeBytes() -> Int64 {
        if !statsLoaded, statsTask == nil {
            refreshStorageStats()
        }
        return storageTotalBytes
    }

    func sizeBytes(novelUrl: String) -> Int64 {
        if !statsLoaded, statsTask == nil {
            refreshStorageStats()
        }
        return storageSizes[novelUrl] ?? 0
    }

    nonisolated private static func directorySize(_ directory: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            if let values = try? file.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    // MARK: - Write helpers

    nonisolated private static func writeChapter(_ content: ChapterContent, novelUrl: String, chapterUrl: String) {
        let directory = chaptersDirectory(novelUrl)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = chapterFile(novelUrl: novelUrl, chapterUrl: chapterUrl)
        if let data = try? JSONEncoder().encode(content) {
            try? data.write(to: file, options: .atomic)
        }
    }

    nonisolated private static func writeManifest(_ meta: DownloadedNovelMeta) {
        let directory = novelDirectory(meta.novelUrl)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(meta) {
            try? data.write(to: manifestFile(meta.novelUrl), options: .atomic)
        }
    }

    // MARK: - Downloading

    func download(detail: NovelDetail, auth: AuthContext) {
        let key = detail.url
        if tasks[key] != nil {
            if active[key]?.isPaused == true { resumeRequests.insert(key) }
            return
        }
        let chapters = detail.orderedChapters
        guard !chapters.isEmpty else { return }

        contexts[key] = (detail: detail, auth: auth)
        pausedKeys.remove(key)
        let existing = downloadedChapterURLs(novelUrl: key)
        active[key] = DownloadProgressState(
            total: chapters.count,
            completed: existing.count,
            failed: 0,
            currentChapter: chapters.first?.name ?? "",
            isRunning: true,
            isPaused: false
        )

        let task = Task { [weak self] in
            guard let self = self else { return }
            var downloaded = existing
            var failed = 0
            var failures: [String: String] = [:]
            var index = 0
            var batchCounter = 0
            let batchSize = 3
            while index < chapters.count {
                if Task.isCancelled { break }
                let end = min(index + batchSize, chapters.count)
                let batch = Array(chapters[index..<end])
                let snapshot = downloaded
                let results = await withTaskGroup(of: (Chapter, ChapterContent?, String?).self) { group in
                    for chapter in batch {
                        group.addTask {
                            if snapshot.contains(chapter.url) { return (chapter, nil, nil) }
                            do {
                                let content = try await EsjzoneClient.shared.getChapter(
                                    auth: auth,
                                    chapter: chapter,
                                    novelUrl: key,
                                    forceRefresh: false,
                                    allowDownloaded: false
                                )
                                return (chapter, content, nil)
                            } catch {
                                let message = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
                                return (chapter, nil, message)
                            }
                        }
                    }
                    var collected: [(Chapter, ChapterContent?, String?)] = []
                    for await result in group {
                        collected.append(result)
                    }
                    return collected
                }
                for (chapter, content, failure) in results {
                    if Task.isCancelled { break }
                    if let content = content {
                        await Task.detached(priority: .utility) {
                            Self.writeChapter(content, novelUrl: key, chapterUrl: chapter.url)
                            if let comments = content.comments {
                                CommentCache.shared.merge(pageURL: chapter.url, incoming: comments)
                            }
                        }.value
                        downloaded.insert(chapter.url)
                        failures.removeValue(forKey: chapter.url)
                    } else if !downloaded.contains(chapter.url) {
                        failed += 1
                        let message = failure ?? "未知错误"
                        failures[chapter.url] = message
                        Diagnostics.log("Download", "chapter failed \(chapter.name): \(message)")
                    }
                }
                if Task.isCancelled { break }
                var state = self.active[key] ?? DownloadProgressState()
                state.total = chapters.count
                state.completed = downloaded.count
                state.failed = failed
                state.failedChapters = failures
                state.currentChapter = batch.last?.name ?? state.currentChapter
                state.isRunning = true
                state.isPaused = false
                self.active[key] = state

                let meta = DownloadedNovelMeta(
                    novelUrl: key,
                    title: detail.name,
                    coverUrl: detail.coverUrl,
                    author: detail.author.isEmpty ? nil : detail.author,
                    totalChapters: chapters.count,
                    downloadedChapterUrls: Array(downloaded),
                    updatedAt: Date(),
                    isComplete: false,
                    failedChapters: failures.isEmpty ? nil : failures
                )
                batchCounter += 1
                if batchCounter % 5 == 0 || end == chapters.count {
                    await Task.detached(priority: .utility) {
                        Self.writeManifest(meta)
                    }.value
                }
                index = end
            }

            let cancelled = Task.isCancelled
            let complete = !cancelled
            if !cancelled || self.pausedKeys.contains(key) || self.resumeRequests.contains(key) {
                let meta = DownloadedNovelMeta(
                    novelUrl: key,
                    title: detail.name,
                    coverUrl: detail.coverUrl,
                    author: detail.author.isEmpty ? nil : detail.author,
                    totalChapters: chapters.count,
                    downloadedChapterUrls: Array(downloaded),
                    updatedAt: Date(),
                    isComplete: complete,
                    failedChapters: failures.isEmpty ? nil : failures
                )
                await Task.detached(priority: .utility) {
                    Self.writeManifest(meta)
                }.value
            }
            Diagnostics.log("Download", "finished novel=\(detail.name) downloaded=\(downloaded.count)/\(chapters.count) failed=\(failed) complete=\(complete)")

            self.tasks[key] = nil
            if cancelled {
                let wantsResume = self.resumeRequests.remove(key) != nil
                let paused = self.pausedKeys.remove(key) != nil
                if wantsResume, let context = self.contexts[key] {
                    self.reload()
                    self.download(detail: context.detail, auth: context.auth)
                    return
                }
                if paused {
                    var state = self.active[key] ?? DownloadProgressState()
                    state.total = chapters.count
                    state.completed = downloaded.count
                    state.failed = failed
                    state.failedChapters = failures
                    state.currentChapter = ""
                    state.isRunning = false
                    state.isPaused = true
                    self.active[key] = state
                } else {
                    self.active[key] = nil
                }
            } else {
                self.active[key] = nil
            }
            self.reload()
        }
        tasks[key] = task
    }

    func pause(novelUrl: String) {
        if let task = tasks[novelUrl] {
            pausedKeys.insert(novelUrl)
            task.cancel()
        }
        if var state = active[novelUrl] {
            state.isRunning = false
            state.isPaused = true
            active[novelUrl] = state
        }
    }

    func resume(novelUrl: String) {
        guard let context = contexts[novelUrl] else { return }
        if tasks[novelUrl] != nil {
            resumeRequests.insert(novelUrl)
            return
        }
        download(detail: context.detail, auth: context.auth)
    }

    func resumeIncomplete(meta: DownloadedNovelMeta, auth: AuthContext) {
        let key = meta.novelUrl
        guard tasks[key] == nil else { return }
        if active[key] == nil {
            active[key] = DownloadProgressState(
                total: max(meta.totalChapters, meta.downloadedChapterUrls.count),
                completed: meta.downloadedChapterUrls.count,
                failed: 0,
                currentChapter: "",
                isRunning: true
            )
        }
        Task { [weak self] in
            guard let self = self else { return }
            guard let detail = try? await EsjzoneClient.shared.fetchNovelDetail(auth: auth, url: key, name: meta.title) else {
                if var state = self.active[key] {
                    state.isRunning = false
                    state.isPaused = true
                    self.active[key] = state
                }
                return
            }
            guard self.active[key]?.isPaused != true else { return }
            self.download(detail: detail, auth: auth)
        }
    }

    func cancel(novelUrl: String) {
        resumeRequests.remove(novelUrl)
        pausedKeys.remove(novelUrl)
        tasks[novelUrl]?.cancel()
        tasks[novelUrl] = nil
        active[novelUrl] = nil
        contexts.removeValue(forKey: novelUrl)
    }

    func delete(novelUrl: String) {
        cancel(novelUrl: novelUrl)
        try? FileManager.default.removeItem(at: Self.novelDirectory(novelUrl))
        reload()
    }
}
