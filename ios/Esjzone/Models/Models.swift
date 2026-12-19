import Foundation
import SwiftUI

// MARK: - Color

struct RGBColor: Codable, Hashable {
    var r: Int
    var g: Int
    var b: Int

    var color: Color {
        Color(red: Double(r) / 255.0, green: Double(g) / 255.0, blue: Double(b) / 255.0)
    }
}

// MARK: - Novel

struct NovelCard: Codable, Hashable, Identifiable {
    var name: String
    var url: String
    var coverUrl: String = ""
    var views: Int = 0
    var likes: Int = 0
    var isAdult: Bool = false
    var latestTitle: String? = nil
    var latestUrl: String? = nil
    var author: String? = nil
    var authorUrl: String? = nil
    var words: Int? = nil
    var articleCount: Int? = nil
    var discussionCount: Int? = nil

    var id: String { url.isEmpty ? name : url }
    var novelId: String { EsjzoneURL.novelId(from: url) ?? "" }
}

struct WeeklyPopular: Codable, Hashable, Identifiable {
    var rank: Int
    var weeklyViews: Int
    var name: String
    var url: String
    var coverUrl: String = ""
    var descriptionPreview: String = ""
    var type: String = ""
    var views: Int = 0
    var likes: Int = 0
    var isAdult: Bool = false
    var author: String? = nil
    var enriched: Bool = false

    var id: String { url.isEmpty ? "rank-\(rank)" : url }

    var card: NovelCard {
        NovelCard(
            name: name,
            url: url,
            coverUrl: coverUrl,
            views: views,
            likes: likes,
            isAdult: isAdult,
            author: author
        )
    }
}

struct WeeklyUpdateDay: Codable, Hashable, Identifiable {
    var date: String
    var novels: [NovelCard]
    var id: String { date }
}

struct HomeData: Codable {
    var recentlyUpdateTranslated: [NovelCard] = []
    var recentlyUpdateOriginal: [NovelCard] = []
    var recentlyUpdateTranslatedR18: [NovelCard] = []
    var recentlyUpdateOriginalR18: [NovelCard] = []
    var recommendation: [NovelCard] = []
    var weeklyUpdates: [WeeklyUpdateDay] = []
    var weeklyPopular: [WeeklyPopular] = []
}

// MARK: - Chapters

struct Chapter: Codable, Hashable, Identifiable {
    var name: String
    var url: String
    var isHistory: Bool = false

    var id: String { url.isEmpty ? name : url }
}

struct TocSection: Codable, Hashable, Identifiable {
    var id: String
    var title: String?
    var chapters: [Chapter]
    var initiallyExpanded: Bool = false
}

struct NovelDetail: Codable, Hashable, Identifiable {
    var name: String
    var url: String
    var coverUrl: String = ""
    var views: Int = 0
    var likes: Int = 0
    var words: Int = 0
    var type: String = ""
    var author: String = ""
    var forumUrl: String = ""
    var tags: [String] = []
    var isAdult: Bool = false
    var isFavorite: Bool = false
    var descriptionHTML: String = ""
    var descriptionText: String = ""
    var descriptionBlocks: [ReaderBlock] = []
    var sections: [TocSection] = []
    var updatedAt: String? = nil
    var sourceUrl: String? = nil
    var comments: [Comment] = []
    var removed: Bool = false

    var id: String { url }
    var orderedChapters: [Chapter] { sections.flatMap { $0.chapters } }
    var totalChapters: Int { orderedChapters.count }
    var novelId: String { EsjzoneURL.novelId(from: url) ?? "" }
}

// MARK: - Reader Content

struct ReaderText: Codable, Hashable {
    var text: String
    var bold: Bool = false
    var italic: Bool = false
    var underline: Bool = false
    var strike: Bool = false
    var fontSizePx: Int? = nil
    var color: RGBColor? = nil
    var background: RGBColor? = nil
    var link: String? = nil
    var ruby: String? = nil
}

enum ReaderBlockKind: String, Codable, Hashable {
    case paragraph
    case image
    case divider
    case lineBreak
}

struct ReaderBlock: Codable, Hashable {
    var kind: ReaderBlockKind
    var parts: [ReaderText] = []
    var image: String? = nil
    var alignment: String? = nil
}

enum ChapterSource: String, Codable, Hashable {
    case esj
    case wenku8
    case external
}

struct ChapterContent: Codable, Hashable {
    var title: String
    var url: String
    var blocks: [ReaderBlock] = []
    var contentHTML: String? = nil
    var previous: Chapter? = nil
    var next: Chapter? = nil
    var source: ChapterSource = .esj

    var excerpt: String {
        for block in blocks where block.kind == .paragraph {
            let text = block.parts.map { $0.text }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                return String(text.prefix(90))
            }
        }
        return ""
    }
}

// MARK: - Comments

struct Comment: Codable, Hashable, Identifiable {
    var id: String
    var authorName: String? = nil
    var authorAvatarUrl: String? = nil
    var authorUrl: String? = nil
    var floor: String? = nil
    var createdAt: String? = nil
    var contentText: String = ""
    var quotedContentText: String? = nil
}

// MARK: - Account

struct UserProfile: Codable, Hashable {
    var name: String
    var avatarUrl: String = ""
    var exp: Int? = nil
    var level: String? = nil
    var registerDate: String? = nil
    var expRequired: Int? = nil
}

struct CloudFavorite: Codable, Hashable, Identifiable {
    var title: String
    var url: String
    var latestTitle: String? = nil
    var latestUrl: String? = nil
    var lastViewedTitle: String? = nil
    var updatedAt: String? = nil

    var id: String { url }
}

struct CloudHistory: Codable, Hashable, Identifiable {
    var vid: String
    var novelTitle: String
    var novelUrl: String
    var chapterTitle: String
    var chapterUrl: String

    var id: String { novelUrl + "|" + chapterUrl + "|" + vid }
}

struct SystemMessage: Codable, Hashable, Identifiable {
    var title: String
    var date: String
    var id: String { title + "|" + date }
}

// MARK: - Local Data

struct BookshelfEntry: Codable, Hashable, Identifiable {
    var title: String
    var url: String
    var coverUrl: String = ""
    var author: String? = nil
    var latestTitle: String? = nil
    var latestUrl: String? = nil
    var addedAt: Date = Date()
    var updatedAt: Date = Date()
    var lastReadAt: Date? = nil
    var isAdult: Bool? = nil
    var pendingSync: Bool = false
    var desiredFavorite: Bool = true

    var id: String { url }
}

struct LocalReadingRecord: Codable, Hashable, Identifiable {
    var novelName: String
    var novelUrl: String
    var coverUrl: String = ""
    var chapterName: String
    var chapterUrl: String
    var chapterIndex: Int = 0
    var totalChapters: Int = 0
    var chapterProgress: Double = 0
    var bookProgress: Double? = nil
    var blockIndex: Int = 0
    var excerpt: String? = nil
    var lastReadAt: Date = Date()
    var duration: TimeInterval = 0
    var isAdult: Bool? = nil

    var id: String { novelUrl.isEmpty ? chapterUrl : novelUrl }
}

struct ReaderBookmark: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var chapterUrl: String
    var chapterName: String
    var novelName: String
    var novelUrl: String
    var createdAt: Date = Date()
    var excerpt: String = ""
    var progress: Double = 0
    var blockIndex: Int = 0
}

struct DownloadedNovelMeta: Codable, Hashable, Identifiable {
    var novelUrl: String
    var title: String
    var coverUrl: String = ""
    var author: String? = nil
    var totalChapters: Int = 0
    var downloadedChapterUrls: [String] = []
    var updatedAt: Date = Date()

    var id: String { novelUrl }
}

// MARK: - Navigation

enum AppTab: String, Hashable, CaseIterable {
    case home
    case history
    case bookshelf
    case profile
}

struct ReaderRoute: Hashable {
    var novelName: String
    var novelUrl: String
    var coverUrl: String = ""
    var chapter: Chapter
    var chapters: [Chapter] = []
    var initialProgress: Double = 0
    var initialBlockIndex: Int = 0
    var isAdult: Bool? = nil
}

enum AppRoute: Hashable {
    case novel(url: String, name: String)
    case reader(ReaderRoute)
    case list(category: Int, sort: Int, title: String)
    case search
    case settings
    case downloads
    case bookmarks
    case stats
    case comments(pageUrl: String, title: String)
    case systemMessages
    case profileEdit(url: String)
    case web(url: String)
    case licenses
}

enum ListRoute: Hashable {
    case category(category: Int, sort: Int, title: String)
    case search(keyword: String, category: Int, sort: Int)
}
