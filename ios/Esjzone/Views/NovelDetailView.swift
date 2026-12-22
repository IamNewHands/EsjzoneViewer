import SwiftUI
import Observation
import UIKit

@MainActor
@Observable
final class NovelDetailModel {
    var detail: NovelDetail?
    var isLoading = false
    var error: String?
    var isFavorite = false
    var favoriteBusy = false
    var expandedDescription = false
    var descending = false
    var expandedSections = Set<String>()
    var comments: [Comment] = []
    @ObservationIgnored private var detailVersion = 0
    @ObservationIgnored private var cachedOrderedChapters: [Chapter] = []
    @ObservationIgnored private var cachedOrderedVersion = -1
    @ObservationIgnored private var cachedTocRows: [DetailTocRow] = []
    @ObservationIgnored private var cachedTocKey = ""

    func load(store: AppStore, url: String, name: String, force: Bool = false) async {
        if isLoading { return }
        if detail == nil { isLoading = true }
        error = nil
        do {
            let loaded = try await EsjzoneClient.shared.fetchNovelDetail(auth: store.auth, url: url, name: name, forceRefresh: force)
            detailVersion += 1
            detail = loaded
            isFavorite = store.isInBookshelf(loaded.url) || loaded.isFavorite
            comments = loaded.comments
            store.refreshShelfMetadata(from: loaded)
            store.recordNovelTags(novelURL: loaded.url, tags: loaded.tags)
            if expandedSections.isEmpty {
                for section in loaded.sections where section.initiallyExpanded {
                    expandedSections.insert(section.id)
                }
                if loaded.sections.count == 1, let only = loaded.sections.first {
                    expandedSections.insert(only.id)
                }
            }
        } catch {
            if detail == nil {
                self.error = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
            }
        }
        isLoading = false
    }

    func toggleFavorite(store: AppStore) async {
        guard let detail = detail, !favoriteBusy else { return }
        favoriteBusy = true
        let latestChapter = orderedChapters(for: detail).last
        let newValue = await store.toggleShelf(
            title: detail.name,
            url: detail.url,
            coverUrl: detail.coverUrl,
            author: detail.author.isEmpty ? nil : detail.author,
            latestTitle: latestChapter?.name,
            latestUrl: latestChapter?.url,
            isAdult: detail.isAdult
        )
        isFavorite = newValue
        favoriteBusy = false
    }

    func toggleSection(_ id: String) {
        if expandedSections.contains(id) {
            expandedSections.remove(id)
        } else {
            expandedSections.insert(id)
        }
    }

    func orderedSections(from detail: NovelDetail) -> [TocSection] {
        guard descending else { return detail.sections }
        return detail.sections.reversed().map { section in
            var copy = section
            copy.chapters = Array(section.chapters.reversed())
            return copy
        }
    }

    func orderedChapters(for detail: NovelDetail) -> [Chapter] {
        if cachedOrderedVersion == detailVersion { return cachedOrderedChapters }
        let chapters = detail.sections.flatMap { $0.chapters }
        cachedOrderedChapters = chapters
        cachedOrderedVersion = detailVersion
        return chapters
    }

    func tocRows(for detail: NovelDetail) -> [DetailTocRow] {
        let expandedKey = expandedSections.sorted().joined(separator: ",")
        let key = "\(detailVersion)|\(descending)|\(expandedKey)"
        if key == cachedTocKey { return cachedTocRows }
        var rows: [DetailTocRow] = []
        for section in orderedSections(from: detail) {
            if let title = section.title {
                let expanded = expandedSections.contains(section.id)
                rows.append(.section(id: section.id, title: title, count: section.chapters.count, expanded: expanded))
                if expanded {
                    rows.append(contentsOf: section.chapters.map { DetailTocRow.chapter($0) })
                }
            } else {
                rows.append(contentsOf: section.chapters.map { DetailTocRow.chapter($0) })
            }
        }
        cachedTocKey = key
        cachedTocRows = rows
        return rows
    }
}

enum DetailTocRow: Identifiable {
    case section(id: String, title: String, count: Int, expanded: Bool)
    case chapter(Chapter)

    var id: String {
        switch self {
        case .section(let id, _, _, _): return "sec-\(id)"
        case .chapter(let chapter): return "ch-\(chapter.url)"
        }
    }
}

struct NovelDetailView: View {
    let url: String
    let name: String

    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @State private var model = NovelDetailModel()

    var body: some View {
        ScrollView {
            if let detail = model.detail {
                LazyVStack(alignment: .leading, spacing: 16) {
                    header(detail)
                    tagsView(detail)
                    descriptionSection(detail)
                    downloadBanner(detail)
                    tocSection(detail)
                    discussionSection(detail)
                    commentsSection(detail)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 120)
            } else if model.isLoading {
                LoadingStateView(text: "正在加载详情…")
            } else if let error = model.error {
                ErrorRetryView(message: error) {
                    Task { await model.load(store: store, url: url, name: name, force: true) }
                }
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(store.convert(model.detail?.name ?? name))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    let targetURL = model.detail?.url ?? url
                    Button {
                        Task { await model.toggleFavorite(store: store) }
                    } label: {
                        Label(model.isFavorite ? "取消收藏" : "收藏", systemImage: model.isFavorite ? "heart.slash" : "heart")
                    }
                    .disabled(model.detail == nil)
                    Button {
                        UIPasteboard.general.string = targetURL
                        store.showToast("已复制链接")
                    } label: {
                        Label("复制链接", systemImage: "doc.on.doc")
                    }
                    .disabled(targetURL.isEmpty)
                    if let link = URL(string: targetURL), !targetURL.isEmpty {
                        ShareLink(item: link) {
                            Label("分享", systemImage: "square.and.arrow.up")
                        }
                        NavigationLink(value: AppRoute.web(url: targetURL)) {
                            Label("在浏览器中打开", systemImage: "safari")
                        }
                    }
                    Button {
                        Task { await model.load(store: store, url: url, name: name, force: true) }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("更多操作")
            }
        }
        .safeAreaInset(edge: .bottom) {
            bottomBar
        }
        .refreshable {
            await model.load(store: store, url: url, name: name, force: true)
        }
        .task {
            if model.detail == nil {
                await model.load(store: store, url: url, name: name)
            }
        }
    }

    // MARK: - Header

    private func header(_ detail: NovelDetail) -> some View {
        HStack(alignment: .top, spacing: 16) {
            CoverImage(url: detail.coverUrl, width: 116, height: 164, cornerRadius: 16)
            VStack(alignment: .leading, spacing: 8) {
                Text(store.convert(detail.name))
                    .font(.title2.weight(.bold))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if !detail.author.isEmpty {
                    Label(store.convert(detail.author), systemImage: "person.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    if !detail.type.isEmpty {
                        TagPill(text: store.convert(detail.type), color: store.palette.accent)
                    }
                    if detail.isAdult {
                        TagPill(text: "R18", color: .red)
                    }
                    if let rating = detail.rating, rating > 0 {
                        TagPill(text: String(format: "★ %.1f", rating), color: .orange)
                    }
                    if !detail.forumUrl.isEmpty {
                        TagPill(text: store.convert("连载中"), color: .green)
                    }
                }
                Spacer(minLength: 4)
                HStack(spacing: 12) {
                    statItem(icon: "eye.fill", value: formatCount(detail.views), label: "浏览")
                    statItem(icon: "heart.fill", value: formatCount(detail.likes), label: "收藏")
                    let count = detail.commentCount ?? model.comments.count
                    if count > 0 {
                        statItem(icon: "bubble.left.fill", value: formatCount(count), label: "评论")
                    }
                    if detail.words > 0 {
                        statItem(icon: "doc.text.fill", value: formatCount(detail.words), label: "字数")
                    }
                }
                if let updated = detail.updatedAt, !updated.isEmpty {
                    Label(store.convert("更新于 \(updated)"), systemImage: "clock")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func statItem(icon: String, value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 3) {
                Image(systemName: icon).font(.caption2)
                Text(value).font(.caption.weight(.semibold))
            }
            .foregroundStyle(.primary)
            Text(store.convert(label))
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func tagsView(_ detail: NovelDetail) -> some View {
        if !detail.tags.isEmpty {
            FlowLayout(spacing: 8) {
                ForEach(detail.tags, id: \.self) { tag in
                    NavigationLink(value: AppRoute.searchTag(keyword: tag)) {
                        TagPill(text: store.convert(tag), color: store.palette.accent)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: - Description

    private var descriptionPreferences: ReaderPreferences {
        var prefs = store.reader
        prefs.fontSize = 15
        prefs.lineSpacing = 4
        prefs.paragraphSpacing = 8
        prefs.firstLineIndent = 0
        prefs.horizontalPadding = 0
        return prefs
    }

    @ViewBuilder
    private func descriptionSection(_ detail: NovelDetail) -> some View {
        if !detail.descriptionText.isEmpty || !detail.descriptionBlocks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("简介")
                if model.expandedDescription {
                    ReaderBlocksView(
                        blocks: detail.descriptionBlocks,
                        preferences: descriptionPreferences,
                        theme: .system,
                        colorScheme: colorScheme,
                        accent: store.palette.accent,
                        variant: store.chineseVariant
                    )
                } else {
                    Text(detail.descriptionText.isEmpty ? "暂无简介" : store.convert(detail.descriptionText))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(5)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if detail.descriptionText.count > 120 || detail.descriptionBlocks.count > 2 {
                    Button(model.expandedDescription ? "收起" : "展开全部") {
                        withAnimation(.snappy) { model.expandedDescription.toggle() }
                    }
                    .font(.subheadline.weight(.medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(store.palette.accent)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    // MARK: - Download

    @ViewBuilder
    private func downloadBanner(_ detail: NovelDetail) -> some View {
        if let state = store.downloads.active[detail.url] {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(state.isPaused ? "已暂停 \(state.completed)/\(state.total)" : "正在下载 \(state.completed)/\(state.total)")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button(state.isPaused ? "继续" : "暂停") {
                        if state.isPaused {
                            DownloadManager.shared.download(detail: detail, auth: store.auth)
                        } else {
                            store.downloads.pause(novelUrl: detail.url)
                        }
                    }
                    .font(.caption.weight(.medium))
                }
                ProgressView(value: state.fraction)
                if !state.isPaused && !state.currentChapter.isEmpty {
                    Text(state.currentChapter)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if state.failed > 0 {
                    Text("有 \(state.failed) 章下载失败：\(state.firstFailureReason ?? "未知错误")")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else if let meta = (store.downloads.novels + store.downloads.incomplete).first(where: { $0.novelUrl == detail.url }),
                  let failures = meta.failedChapters, !failures.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("有 \(failures.count) 章下载失败")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("重试") {
                        DownloadManager.shared.download(detail: detail, auth: store.auth)
                    }
                    .font(.caption.weight(.medium))
                }
                if let reason = failures.values.first {
                    Text("原因：\(reason)")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("已下载 \(meta.downloadedChapterUrls.count)/\(max(meta.totalChapters, meta.downloadedChapterUrls.count)) 章")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    // MARK: - TOC

    private var titledSections: [TocSection] {
        guard let detail = model.detail else { return [] }
        return detail.sections.filter { $0.title != nil }
    }

    private var allSectionsExpanded: Bool {
        let sections = titledSections
        return !sections.isEmpty && sections.allSatisfy { model.expandedSections.contains($0.id) }
    }

    @ViewBuilder
    private func tocSection(_ detail: NovelDetail) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("目录 · \(detail.totalChapters) 章") {
                HStack(spacing: 14) {
                    if !titledSections.isEmpty {
                        Button(allSectionsExpanded ? "全部收起" : "全部展开") {
                            withAnimation(.snappy) {
                                if allSectionsExpanded {
                                    model.expandedSections.removeAll()
                                } else {
                                    model.expandedSections = Set(titledSections.map { $0.id })
                                }
                            }
                        }
                        .font(.subheadline.weight(.medium))
                    }
                    Button {
                        withAnimation(.snappy) { model.descending.toggle() }
                    } label: {
                        Label(model.descending ? "倒序" : "正序", systemImage: "arrow.up.arrow.down")
                            .font(.subheadline.weight(.medium))
                    }
                }
            }

            if detail.totalChapters == 0 {
                Text("暂无目录")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                let currentURL = store.historyRecord(for: detail.url)?.chapterUrl
                ForEach(model.tocRows(for: detail)) { row in
                    switch row {
                    case .section(let id, let title, let count, let expanded):
                        Button {
                            withAnimation(.snappy) { model.toggleSection(id) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "folder.fill")
                                    .foregroundStyle(store.palette.accent)
                                Text(store.convert(title))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(count)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 2)
                    case .chapter(let chapter):
                        let isCurrent = chapter.isHistory || chapter.url == currentURL
                        NavigationLink(value: AppRoute.reader(readerRoute(detail: detail, chapter: chapter))) {
                            HStack(spacing: 8) {
                                if isCurrent {
                                    Image(systemName: "bookmark.fill")
                                        .font(.caption)
                                        .foregroundStyle(store.palette.accent)
                                }
                                Text(store.convert(chapter.name))
                                    .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .foregroundStyle(isCurrent ? store.palette.accent : Color.primary)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(
                                isCurrent ? store.palette.accent.opacity(0.10) : Color(.secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Discussion & comments

    @ViewBuilder
    private func discussionSection(_ detail: NovelDetail) -> some View {
        if !detail.forumUrl.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("讨论区")
                NavigationLink(value: AppRoute.forumBoard(url: detail.forumUrl, title: detail.name)) {
                    HStack(spacing: 10) {
                        Image(systemName: "bubble.left.and.bubble.right.fill")
                            .foregroundStyle(store.palette.accent)
                        Text("查看书籍讨论区贴文")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func commentsSection(_ detail: NovelDetail) -> some View {
        let total = max(model.comments.count, detail.commentCount ?? 0)
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("评论 · \(total)") {
                if !model.comments.isEmpty {
                    Button {
                        withAnimation(.snappy) {
                            store.setCommentsDescending(!store.commentsDescending)
                        }
                    } label: {
                        Label(store.commentsDescending ? "倒序" : "正序", systemImage: "arrow.up.arrow.down")
                            .font(.subheadline.weight(.medium))
                    }
                }
            }
            if model.comments.isEmpty {
                Text("暂无评论，点击下方按钮发表第一条评论")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            } else {
                let ordered = store.commentsDescending ? Array(model.comments.reversed()) : model.comments
                let preview = Array(ordered.prefix(3))
                VStack(spacing: 0) {
                    ForEach(preview) { comment in
                        CommentRow(comment: comment)
                        if comment.id != preview.last?.id {
                            Divider()
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }

            NavigationLink(value: AppRoute.comments(pageUrl: detail.url, title: detail.name)) {
                HStack {
                    Text(model.comments.count > 3 ? "查看全部 \(total) 条评论 / 写评论" : "写评论 / 查看评论")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption)
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Reader route helpers

    private func selectedChapter(_ detail: NovelDetail) -> Chapter? {
        let chapters = model.orderedChapters(for: detail)
        guard !chapters.isEmpty else { return nil }
        if let record = store.historyRecord(for: detail.url),
           let chapter = chapters.first(where: { $0.url == record.chapterUrl }) {
            return chapter
        }
        if let historyChapter = chapters.first(where: { $0.isHistory }) {
            return historyChapter
        }
        return chapters.first
    }

    private func readerRoute(detail: NovelDetail, chapter: Chapter) -> ReaderRoute {
        var progress = 0.0
        var blockIndex = 0
        if let record = store.historyRecord(for: detail.url), record.chapterUrl == chapter.url {
            progress = record.chapterProgress
            blockIndex = record.blockIndex
        }
        return ReaderRoute(
            novelName: detail.name,
            novelUrl: detail.url,
            coverUrl: detail.coverUrl,
            chapter: chapter,
            chapters: model.orderedChapters(for: detail),
            initialProgress: progress,
            initialBlockIndex: blockIndex,
            isAdult: detail.isAdult
        )
    }

    private func readerButtonTitle(_ detail: NovelDetail) -> String {
        if let record = store.historyRecord(for: detail.url), !record.chapterUrl.isEmpty {
            return "继续阅读"
        }
        return "开始阅读"
    }

    private func isDownloading(_ detail: NovelDetail) -> Bool {
        store.downloads.active[detail.url]?.isRunning == true
    }

    private func downloadIcon(_ detail: NovelDetail) -> String {
        if let state = store.downloads.active[detail.url] {
            return state.isRunning ? "pause.circle" : "play.circle"
        }
        let total = detail.totalChapters
        let downloaded = store.downloads.downloadedCount(novelUrl: detail.url)
        if total > 0 && downloaded >= total { return "checkmark.circle.fill" }
        if downloaded > 0 { return "arrow.down.circle.fill" }
        return "arrow.down.circle"
    }

    private func startDownload(_ detail: NovelDetail) {
        if isDownloading(detail) {
            store.downloads.pause(novelUrl: detail.url)
            store.showToast("已暂停下载")
            return
        }
        guard !model.orderedChapters(for: detail).isEmpty else {
            store.showToast("暂无可下载章节")
            return
        }
        DownloadManager.shared.download(detail: detail, auth: store.auth)
        store.showToast("开始下载全部章节")
    }

    // MARK: - Bottom bar

    @ViewBuilder
    private var bottomBar: some View {
        if let detail = model.detail {
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 10) {
                    Button {
                        Task { await model.toggleFavorite(store: store) }
                    } label: {
                        Image(systemName: model.isFavorite ? "heart.fill" : "heart")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(model.isFavorite ? store.palette.accent : Color.primary)
                            .frame(width: 46, height: 46)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: Circle())
                    .accessibilityLabel(model.isFavorite ? "取消收藏" : "收藏")

                    Button {
                        startDownload(detail)
                    } label: {
                        Image(systemName: downloadIcon(detail))
                            .font(.system(size: 17, weight: .semibold))
                            .frame(width: 46, height: 46)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: Circle())
                    .accessibilityLabel("下载全部章节")

                    if let chapter = selectedChapter(detail) {
                        NavigationLink(value: AppRoute.reader(readerRoute(detail: detail, chapter: chapter))) {
                            Label(readerButtonTitle(detail), systemImage: "book.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(store.palette.accent)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
            .padding(.bottom, 2)
        }
    }
}
