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

    var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1, Double(completed + failed) / Double(total))
    }
}

@MainActor
@Observable
final class DownloadManager {
    static let shared = DownloadManager()

    var novels: [DownloadedNovelMeta] = []
    var active: [String: DownloadProgressState] = [:]

    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var hasLoaded = false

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
            return
        }
        var loaded: [DownloadedNovelMeta] = []
        for dir in dirs {
            let manifest = dir.appendingPathComponent("manifest.json")
            if let data = try? Data(contentsOf: manifest), let meta = try? JSONDecoder().decode(DownloadedNovelMeta.self, from: data) {
                loaded.append(meta)
            }
        }
        novels = loaded.sorted { $0.updatedAt > $1.updatedAt }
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

    func isDownloaded(novelUrl: String, chapterUrl: String) -> Bool {
        let file = Self.chapterFile(novelUrl: novelUrl, chapterUrl: chapterUrl)
        return FileManager.default.fileExists(atPath: file.path)
    }

    func downloadedCount(novelUrl: String) -> Int {
        if let meta = novels.first(where: { $0.novelUrl == novelUrl }) {
            return meta.downloadedChapterUrls.count
        }
        let dir = Self.chaptersDirectory(novelUrl)
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return 0 }
        return files.filter { $0.pathExtension == "json" }.count
    }

    func totalSizeBytes() -> Int64 {
        Self.directorySize(Self.rootDirectory)
    }

    func sizeBytes(novelUrl: String) -> Int64 {
        Self.directorySize(Self.novelDirectory(novelUrl))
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
        if tasks[key] != nil { return }
        let chapters = detail.orderedChapters
        guard !chapters.isEmpty else { return }

        let existing = downloadedChapterURLs(novelUrl: key)
        active[key] = DownloadProgressState(
            total: chapters.count,
            completed: existing.count,
            failed: 0,
            currentChapter: chapters.first?.name ?? "",
            isRunning: true
        )

        let task = Task { [weak self] in
            guard let self = self else { return }
            var downloaded = existing
            var failed = 0
            var index = 0
            let batchSize = 3
            while index < chapters.count {
                if Task.isCancelled { break }
                let end = min(index + batchSize, chapters.count)
                let batch = Array(chapters[index..<end])
                let snapshot = downloaded
                let results = await withTaskGroup(of: (Chapter, ChapterContent?).self) { group in
                    for chapter in batch {
                        group.addTask {
                            if snapshot.contains(chapter.url) { return (chapter, nil) }
                            let content = try? await EsjzoneClient.shared.getChapter(
                                auth: auth,
                                chapter: chapter,
                                novelUrl: key,
                                forceRefresh: false,
                                allowDownloaded: false
                            )
                            return (chapter, content)
                        }
                    }
                    var collected: [(Chapter, ChapterContent?)] = []
                    for await result in group {
                        collected.append(result)
                    }
                    return collected
                }
                for (chapter, content) in results {
                    if Task.isCancelled { break }
                    if let content = content {
                        Self.writeChapter(content, novelUrl: key, chapterUrl: chapter.url)
                        downloaded.insert(chapter.url)
                    } else if !downloaded.contains(chapter.url) {
                        failed += 1
                    }
                }
                if Task.isCancelled { break }
                var state = self.active[key] ?? DownloadProgressState()
                state.total = chapters.count
                state.completed = downloaded.count
                state.failed = failed
                state.currentChapter = batch.last?.name ?? state.currentChapter
                state.isRunning = true
                self.active[key] = state

                let meta = DownloadedNovelMeta(
                    novelUrl: key,
                    title: detail.name,
                    coverUrl: detail.coverUrl,
                    author: detail.author.isEmpty ? nil : detail.author,
                    totalChapters: chapters.count,
                    downloadedChapterUrls: Array(downloaded),
                    updatedAt: Date()
                )
                Self.writeManifest(meta)
                index = end
            }

            let meta = DownloadedNovelMeta(
                novelUrl: key,
                title: detail.name,
                coverUrl: detail.coverUrl,
                author: detail.author.isEmpty ? nil : detail.author,
                totalChapters: chapters.count,
                downloadedChapterUrls: Array(downloaded),
                updatedAt: Date()
            )
            Self.writeManifest(meta)

            if Task.isCancelled {
                self.active[key] = nil
            } else {
                var state = self.active[key] ?? DownloadProgressState()
                state.total = chapters.count
                state.completed = downloaded.count
                state.failed = failed
                state.isRunning = false
                state.currentChapter = ""
                self.active[key] = state
            }
            self.tasks[key] = nil
            self.reload()
        }
        tasks[key] = task
    }

    func cancel(novelUrl: String) {
        tasks[novelUrl]?.cancel()
        tasks[novelUrl] = nil
        active[novelUrl] = nil
    }

    func delete(novelUrl: String) {
        cancel(novelUrl: novelUrl)
        try? FileManager.default.removeItem(at: Self.novelDirectory(novelUrl))
        reload()
    }
}
