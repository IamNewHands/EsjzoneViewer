import SwiftUI
import Observation
import UIKit

@MainActor
@Observable
final class ReaderModel {
    let novelName: String
    let novelUrl: String
    let coverUrl: String
    let isAdult: Bool?

    var chapters: [Chapter]
    var chapter: Chapter
    var content: ChapterContent?
    var isLoading = true
    var error: String?
    var passwordRequired = false
    var passwordError: String?
    var isUnlocking = false
    var webVerifyURL: String?

    var chapterIndex: Int = -1
    var progress: Double = 0
    var blockIndex: Int = 0
    var pendingScrollBlock: Int? = nil
    var pendingScrollToEnd = false
    var pendingScrollAnchorBottom = false

    var showControls = true
    var showTOC = false
    var showSettings = false
    var showBookmarks = false
    var likes: Int = 0
    var isLiked = false
    var likeBusy = false

    @ObservationIgnored private var loadToken = UUID()
    @ObservationIgnored private var sessionStart: Date?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var chaptersTask: Task<Void, Never>?
    @ObservationIgnored private var resetToTop = false
    @ObservationIgnored private var ignoreProgressUntilRestore = false

    init(route: ReaderRoute) {
        novelName = route.novelName
        novelUrl = route.novelUrl
        coverUrl = route.coverUrl
        isAdult = route.isAdult
        chapters = route.chapters
        chapter = route.chapter
        progress = route.initialProgress
        blockIndex = route.initialBlockIndex
        pendingScrollBlock = route.initialBlockIndex > 0 ? route.initialBlockIndex : nil
        if let index = route.chapters.firstIndex(where: { $0.url == route.chapter.url }) {
            chapterIndex = index
        }
    }

    // MARK: - Derived

    func sameChapter(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        return EsjzoneURL.canonicalCacheURL(a) == EsjzoneURL.canonicalCacheURL(b)
    }

    var resolvedChapterIndex: Int {
        if chapterIndex >= 0 && chapterIndex < chapters.count {
            return chapterIndex
        }
        if let index = chapters.firstIndex(where: { sameChapter($0.url, chapter.url) }) {
            return index
        }
        return 0
    }

    var previousChapter: Chapter? {
        if !chapters.isEmpty {
            let index = resolvedChapterIndex
            if index > 0 { return chapters[index - 1] }
        }
        return content?.previous
    }

    var nextChapter: Chapter? {
        if !chapters.isEmpty {
            let index = resolvedChapterIndex
            if index + 1 < chapters.count { return chapters[index + 1] }
        }
        return content?.next
    }

    // MARK: - Loading

    func load(store: AppStore, force: Bool = false) async {
        let token = UUID()
        loadToken = token
        isLoading = true
        error = nil
        passwordRequired = false
        passwordError = nil
        content = nil
        webVerifyURL = nil
        saveElapsed(store: store)
        do {
            let result = try await EsjzoneClient.shared.getChapter(auth: store.auth, chapter: chapter, novelUrl: novelUrl, forceRefresh: force)
            guard loadToken == token else { return }
            applyContent(result, store: store)
        } catch let esjError as EsjError {
            guard loadToken == token else { return }
            switch esjError {
            case .passwordRequired:
                passwordRequired = true
                isLoading = false
            case .challenge(let url):
                webVerifyURL = url
                isLoading = false
                error = nil
            default:
                error = esjError.localizedDescription
                isLoading = false
            }
        } catch is CancellationError {
            return
        } catch {
            guard loadToken == token else { return }
            self.error = error.localizedDescription
            isLoading = false
        }
    }

    private func applyContent(_ result: ChapterContent, store: AppStore) {
        content = result
        isLoading = false
        error = nil
        passwordRequired = false
        webVerifyURL = nil
        likes = result.likes ?? 0
        isLiked = result.isLiked ?? false
        if let index = chapters.firstIndex(where: { sameChapter($0.url, result.url) || sameChapter($0.url, chapter.url) }) {
            chapterIndex = index
            chapter = chapters[index]
        }
        if chapters.isEmpty {
            ensureChapters(store: store)
        }
        let target: Int
        var anchorBottom = false
        if resetToTop {
            target = 0
            progress = 0
            blockIndex = 0
            resetToTop = false
        } else if pendingScrollToEnd {
            target = max(result.blocks.count - 1, 0)
            anchorBottom = true
            progress = 1.0
        } else if let pending = pendingScrollBlock {
            target = pending
        } else if progress > 0 {
            target = Int(progress * Double(max(result.blocks.count - 1, 0)))
        } else {
            target = 0
        }
        pendingScrollToEnd = false
        pendingScrollBlock = target
        pendingScrollAnchorBottom = anchorBottom
        ignoreProgressUntilRestore = target > 0 || anchorBottom
        blockIndex = target
        sessionStart = Date()
        store.recordReading(
            novelName: novelName,
            novelUrl: novelUrl,
            coverUrl: coverUrl,
            chapter: chapter,
            chapterIndex: resolvedChapterIndex,
            totalChapters: chapters.count,
            progress: progress,
            blockIndex: blockIndex,
            excerpt: result.excerpt,
            isAdult: isAdult
        )
        if let next = nextChapter {
            EsjzoneClient.shared.prefetchChapter(auth: store.auth, chapter: next, novelUrl: novelUrl)
        }
    }

    private func ensureChapters(store: AppStore) {
        guard chapters.isEmpty, chaptersTask == nil else { return }
        chaptersTask = Task { [weak self] in
            guard let self = self else { return }
            if let detail = try? await EsjzoneClient.shared.fetchNovelDetail(auth: store.auth, url: self.novelUrl, name: self.novelName),
               !detail.orderedChapters.isEmpty {
                self.chapters = detail.orderedChapters
                if let index = self.chapters.firstIndex(where: { self.sameChapter($0.url, self.chapter.url) }) {
                    self.chapterIndex = index
                }
                store.refreshShelfMetadata(from: detail)
            }
            self.chaptersTask = nil
        }
    }

    func consumeScrollTarget() -> (index: Int, anchorBottom: Bool)? {
        guard let value = pendingScrollBlock else {
            pendingScrollAnchorBottom = false
            return nil
        }
        let bottom = pendingScrollAnchorBottom
        pendingScrollBlock = nil
        pendingScrollAnchorBottom = false
        return (value, bottom)
    }

    // MARK: - Navigation

    func open(_ newChapter: Chapter, store: AppStore, progress: Double = 0, blockIndex: Int = 0, atEnd: Bool = false) {
        if isLoading && sameChapter(chapter.url, newChapter.url) { return }
        saveElapsed(store: store)
        saveProgress(store: store)
        chapter = newChapter
        let startsAtTop = !atEnd && progress <= 0 && blockIndex <= 0
        resetToTop = startsAtTop
        self.progress = atEnd ? 1.0 : progress
        self.blockIndex = atEnd ? 0 : blockIndex
        pendingScrollBlock = atEnd ? nil : (blockIndex > 0 ? blockIndex : nil)
        pendingScrollToEnd = atEnd
        isLoading = true
        if let index = chapters.firstIndex(where: { sameChapter($0.url, newChapter.url) }) {
            chapterIndex = index
        }
        Task { await load(store: store) }
    }

    func openPrevious(store: AppStore, atEnd: Bool = false) {
        guard let previous = previousChapter else { return }
        open(previous, store: store, progress: atEnd ? 1.0 : 0, atEnd: atEnd)
    }

    func openNext(store: AppStore) {
        guard let next = nextChapter else { return }
        open(next, store: store)
    }

    // MARK: - Password / web verify

    func unlock(password: String, store: AppStore) async {
        guard !isUnlocking else { return }
        isUnlocking = true
        passwordError = nil
        do {
            let result = try await EsjzoneClient.shared.unlockChapter(auth: store.auth, chapter: chapter, password: password)
            isUnlocking = false
            applyContent(result, store: store)
        } catch let esjError as EsjError {
            isUnlocking = false
            if case .passwordRejected(let message) = esjError {
                passwordError = message
            } else {
                passwordError = esjError.localizedDescription
            }
        } catch {
            isUnlocking = false
            passwordError = error.localizedDescription
        }
    }

    func handleExternalHTML(_ html: String, store: AppStore) {
        let base = EsjzoneURL.baseForSession(store.auth)
        let target = EsjzoneURL.resolve(chapter.url, base: base)
        do {
            let parsed = try EsjzoneClient.shared.parseExternalChapterHTML(html, chapter: chapter, url: target)
            webVerifyURL = nil
            applyContent(parsed, store: store)
        } catch {
            webVerifyURL = nil
            self.error = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
            isLoading = false
        }
    }

    // MARK: - Progress / persistence

    func finishRestoringPosition() {
        ignoreProgressUntilRestore = false
    }

    func updateProgress(_ value: Double, store: AppStore) {
        guard !isLoading, content != nil, !ignoreProgressUntilRestore else { return }
        let clamped = min(max(value, 0), 1)
        if abs(clamped - progress) > 0.0005 {
            progress = clamped
            let count = content?.blocks.count ?? 1
            blockIndex = Int(clamped * Double(max(count - 1, 0)))
        }
        scheduleSave(store: store)
    }

    private func scheduleSave(store: AppStore) {
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard let self = self else { return }
            self.saveTask = nil
            if Task.isCancelled { return }
            self.saveProgress(store: store)
        }
    }

    func saveProgress(store: AppStore) {
        guard let content = content else { return }
        store.recordReading(
            novelName: novelName,
            novelUrl: novelUrl,
            coverUrl: coverUrl,
            chapter: chapter,
            chapterIndex: resolvedChapterIndex,
            totalChapters: chapters.count,
            progress: progress,
            blockIndex: blockIndex,
            excerpt: content.excerpt,
            isAdult: isAdult
        )
    }

    func saveElapsed(store: AppStore) {
        guard let start = sessionStart else { return }
        let elapsed = Date().timeIntervalSince(start)
        sessionStart = Date()
        guard elapsed > 1, let content = content else { return }
        store.recordReading(
            novelName: novelName,
            novelUrl: novelUrl,
            coverUrl: coverUrl,
            chapter: chapter,
            chapterIndex: resolvedChapterIndex,
            totalChapters: chapters.count,
            progress: progress,
            blockIndex: blockIndex,
            excerpt: content.excerpt,
            isAdult: isAdult,
            elapsed: elapsed
        )
    }

    @discardableResult
    func toggleBookmark(store: AppStore) -> Bool {
        store.toggleBookmark(
            novelName: novelName,
            novelUrl: novelUrl,
            chapter: chapter,
            excerpt: content?.excerpt ?? "",
            progress: progress,
            blockIndex: blockIndex
        )
    }

    func toggleLike(store: AppStore) async {
        guard store.isLoggedIn else {
            store.showToast("请先登录后点赞")
            return
        }
        guard !likeBusy else { return }
        likeBusy = true
        defer { likeBusy = false }
        let targetURL = content?.url ?? chapter.url
        let previousLiked = isLiked
        let previousLikes = likes
        let optimisticLiked = !previousLiked
        isLiked = optimisticLiked
        likes = max(0, previousLikes + (optimisticLiked ? 1 : -1))
        Diagnostics.log("Reader", "like toggle start liked=\(previousLiked)->\(optimisticLiked) likes=\(previousLikes)->\(likes)")
        do {
            let count = try await EsjzoneClient.shared.likeChapter(auth: store.auth, chapterURL: targetURL)
            likes = count
            isLiked = optimisticLiked
            Diagnostics.log("Reader", "like toggle success liked=\(isLiked) likes=\(likes)")
            store.showToast(isLiked ? "已点赞" : "已取消点赞")
        } catch {
            isLiked = previousLiked
            likes = previousLikes
            Diagnostics.log("Reader", "like toggle failed reverted: \((error as? EsjError)?.localizedDescription ?? error.localizedDescription)")
            store.showToast((error as? EsjError)?.localizedDescription ?? error.localizedDescription)
        }
    }
}

private struct ReaderScrollMetrics: Equatable {
    var progress: Double
    var offset: CGFloat
    var viewport: CGFloat
    var maxOffset: CGFloat
}

private final class ReaderScrollMetricsBox {
    var offset: CGFloat = 0
    var viewport: CGFloat = 0
    var maxOffset: CGFloat = 0
}

private final class ReaderScrollProbeBox {
    var probeView: UIView?

    // 实时沿视图层级查找所在 UIScrollView，避免异步查找或滚动视图重建后持有失效引用
    var scrollView: UIScrollView? {
        var node = probeView?.superview
        while let current = node {
            if let scroll = current as? UIScrollView { return scroll }
            node = current.superview
        }
        return nil
    }
}

private struct ReaderScrollProbe: UIViewRepresentable {
    let box: ReaderScrollProbeBox

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        box.probeView = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        box.probeView = uiView
    }
}

private final class ReaderLayoutBox {
    var frames: [Int: CGRect] = [:]
}

private final class ReaderPageLineLayoutCache {
    private struct Key: Equatable {
        var chapterURL: String
        var blockCount: Int
        var font: ReaderFontChoice
        var fontSize: Double
        var lineSpacing: Double
        var paragraphSpacing: Double
        var horizontalPadding: Double
        var firstLineIndent: Int
        var variant: ChineseVariant
    }

    private var key: Key?
    private var frames: [Int: CGRect] = [:]
    private var cached: ReaderPageLineLayout?

    func layout(
        blocks: [ReaderBlock],
        frames newFrames: [Int: CGRect],
        preferences: ReaderPreferences,
        variant: ChineseVariant,
        chapterURL: String
    ) -> ReaderPageLineLayout {
        let newKey = Key(
            chapterURL: chapterURL,
            blockCount: blocks.count,
            font: preferences.font,
            fontSize: preferences.fontSize,
            lineSpacing: preferences.lineSpacing,
            paragraphSpacing: preferences.paragraphSpacing,
            horizontalPadding: preferences.horizontalPadding,
            firstLineIndent: preferences.firstLineIndent,
            variant: variant
        )
        if let cached, key == newKey, frames == newFrames { return cached }
        let computed = ReaderPageLineLayout(blocks: blocks, frames: newFrames, preferences: preferences, variant: variant)
        key = newKey
        frames = newFrames
        cached = computed
        return computed
    }

    func invalidate() {
        key = nil
        frames = [:]
        cached = nil
    }
}

private struct ReaderPageLineLayout {
    struct Line {
        let top: CGFloat
        let bottom: CGFloat
    }

    let lines: [Line]

    init(blocks: [ReaderBlock], frames: [Int: CGRect], preferences: ReaderPreferences, variant: ChineseVariant) {
        var result: [Line] = []
        for (index, block) in blocks.enumerated() {
            guard let frame = frames[index], frame.height > 0.5 else { continue }
            switch block.kind {
            case .paragraph:
                let fragments = Self.lineFragments(for: block, width: max(frame.width, 1), preferences: preferences, variant: variant)
                guard let first = fragments.first, let last = fragments.last else {
                    result.append(Line(top: frame.minY, bottom: frame.maxY))
                    continue
                }
                let minY = first.minY
                let textHeight = max(last.maxY - minY, 1)
                let scale = frame.height / textHeight
                for fragment in fragments {
                    let top = frame.minY + (fragment.minY - minY) * scale
                    let bottom = frame.minY + (fragment.maxY - minY) * scale
                    result.append(Line(top: top, bottom: bottom))
                }
            case .image:
                result.append(Line(top: frame.minY, bottom: frame.maxY))
            case .divider, .lineBreak:
                continue
            }
        }
        lines = result.sorted { $0.top < $1.top }
    }

    private static func lineFragments(
        for block: ReaderBlock,
        width: CGFloat,
        preferences: ReaderPreferences,
        variant: ChineseVariant
    ) -> [CGRect] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = CGFloat(preferences.lineSpacing)
        switch block.alignment?.lowercased() {
        case "center": paragraph.alignment = .center
        case "right": paragraph.alignment = .right
        default: paragraph.alignment = .left
        }

        let baseFont = preferences.font.uiFont(size: CGFloat(preferences.fontSize))
        let attributed = NSMutableAttributedString()
        if preferences.firstLineIndent > 0 {
            let indent = String(repeating: "\u{3000}", count: preferences.firstLineIndent)
            attributed.append(NSAttributedString(string: indent, attributes: [.font: baseFont, .paragraphStyle: paragraph]))
        }
        for part in block.parts {
            let rawSize = part.fontSizePx ?? Int(preferences.fontSize)
            let size = CGFloat(min(max(rawSize, 10), 44))
            let mappingToken = MappingFontStore.mappingToken(from: part.fontFamily)
            let customFont = mappingToken.flatMap { MappingFontStore.shared.uiFont(token: $0, size: size) }
            let font = customFont ?? preferences.font.uiFont(size: size, weight: part.bold ? .bold : .regular)
            let text = customFont != nil ? part.text : ChineseConverter.convert(part.text, variant: variant)
            attributed.append(NSAttributedString(string: text, attributes: [.font: font, .paragraphStyle: paragraph]))
            if let ruby = part.ruby, !ruby.isEmpty {
                let rubySize = max(9, size * 0.45)
                let customRubyFont = mappingToken.flatMap { MappingFontStore.shared.uiFont(token: $0, size: rubySize) }
                let rubyFont = customRubyFont ?? preferences.font.uiFont(size: rubySize)
                let rubyText = customRubyFont != nil ? ruby : ChineseConverter.convert(ruby, variant: variant)
                attributed.append(NSAttributedString(string: rubyText, attributes: [
                    .font: rubyFont,
                    .baselineOffset: size * 0.35,
                    .paragraphStyle: paragraph
                ]))
            }
        }
        guard attributed.length > 0 else { return [] }

        let storage = NSTextStorage(attributedString: attributed)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = 0
        container.lineBreakMode = .byWordWrapping
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)

        var fragments: [CGRect] = []
        var glyphIndex = 0
        let glyphCount = layout.numberOfGlyphs
        while glyphIndex < glyphCount {
            var range = NSRange()
            let rect = layout.lineFragmentUsedRect(forGlyphAt: glyphIndex, effectiveRange: &range)
            fragments.append(rect)
            let next = NSMaxRange(range)
            if next <= glyphIndex { break }
            glyphIndex = next
        }
        return fragments
    }

    func nextPageTop(from current: CGFloat, viewport: CGFloat, maxOffset: CGFloat) -> CGFloat {
        let pageBottom = current + viewport
        for line in lines where line.bottom > pageBottom + 0.5 {
            if line.top > current + 0.5 {
                return min(max(line.top, 0), maxOffset)
            }
            return min(current + viewport, maxOffset)
        }
        return maxOffset
    }

    func previousPageTop(from current: CGFloat, viewport: CGFloat) -> CGFloat {
        guard let index = lines.firstIndex(where: { $0.top >= current - 0.5 }) else {
            guard let last = lines.last else { return 0 }
            let minTop = last.bottom - viewport
            if let first = lines.first(where: { $0.top >= minTop - 0.5 }), first.top > 0.5 {
                return first.top
            }
            return 0
        }
        guard index > 0 else { return 0 }
        let previousLast = lines[index - 1]
        let minTop = previousLast.bottom - viewport
        guard let first = lines.firstIndex(where: { $0.top >= minTop - 0.5 }) else { return 0 }
        if first == 0 { return 0 }
        return min(lines[first].top, max(current - 1, 0))
    }
}

private final class PageCurlHostController: UIViewController {
    let pageVC: UIPageViewController
    var onReady: (() -> Void)?
    private(set) var isReady = false
    private var lastLoggedBounds = CGRect.zero

    init(pageVC: UIPageViewController) {
        self.pageVC = pageVC
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.clipsToBounds = true
        addChild(pageVC)
        pageVC.view.frame = view.bounds
        pageVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pageVC.view.clipsToBounds = true
        view.addSubview(pageVC.view)
        pageVC.didMove(toParent: self)
        Diagnostics.log("PageCurl", "host viewDidLoad frame=\(view.frame) bounds=\(view.bounds)")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Diagnostics.log("PageCurl", "host viewDidAppear frame=\(view.frame) bounds=\(view.bounds) safe=\(view.safeAreaInsets) pageVC=\(pageVC.view.frame)")
        markReadyIfNeeded()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if view.bounds != lastLoggedBounds {
            lastLoggedBounds = view.bounds
            Diagnostics.log("PageCurl", "host layout frame=\(view.frame) bounds=\(view.bounds) safe=\(view.safeAreaInsets) pageVC=\(pageVC.view.frame) window=\(view.window != nil)")
        }
        markReadyIfNeeded()
    }

    private func markReadyIfNeeded() {
        guard !isReady, view.window != nil, view.bounds.width > 0, view.bounds.height > 0 else { return }
        isReady = true
        Diagnostics.log("PageCurl", "host ready bounds=\(view.bounds)")
        let callback = onReady
        onReady = nil
        DispatchQueue.main.async {
            callback?()
        }
    }
}

private struct PageCurlContainer: UIViewControllerRepresentable {
    let from: UIImage
    let to: UIImage?
    let direction: Int
    let background: Color
    let onReady: () -> Void
    let onFinished: () -> Void

    final class Coordinator: NSObject, UIPageViewControllerDataSource {
        var started = false
        var finished = false
        var notifiedReady = false
        var currentVC: UIViewController?
        var nextVC: UIViewController?
        var pendingTarget: UIViewController?
        var pendingDirection: UIPageViewController.NavigationDirection = .forward
        var onReady: (() -> Void)?
        var onFinished: (() -> Void)?
        weak var host: PageCurlHostController?

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
            viewController === nextVC ? currentVC : nil
        }

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
            viewController === currentVC ? nextVC : nil
        }

        func pageViewController(_ pageViewController: UIPageViewController, spineLocationFor orientation: UIInterfaceOrientation) -> UIPageViewController.SpineLocation {
            .min
        }

        func hostDidBecomeReady() {
            if !notifiedReady {
                notifiedReady = true
                onReady?()
            }
            startIfReady()
        }

        func startIfReady() {
            guard !started, let target = pendingTarget, let host = host,
                  host.isReady, host.view.window != nil else { return }
            started = true
            pendingTarget = nil
            // 先把目标页布局到与容器一致的尺寸，避免翻页动画使用屏幕默认尺寸导致图片被纵向缩放
            target.loadViewIfNeeded()
            target.view.frame = host.view.bounds
            target.view.layoutIfNeeded()
            Diagnostics.log("PageCurl", "start animation direction=\(pendingDirection == .forward ? "forward" : "reverse") host=\(host.view.bounds) pageVC=\(host.pageVC.view.bounds) targetView=\(target.view.bounds) targetImage=\((target as? PageImageController)?.imageSize ?? .zero)")
            host.pageVC.setViewControllers(
                [target],
                direction: pendingDirection,
                animated: true
            ) { [weak self] _ in
                DispatchQueue.main.async {
                    self?.finish()
                }
            }
        }

        func finish() {
            guard !finished else { return }
            finished = true
            onFinished?()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> PageCurlHostController {
        let fillColor = UIColor(background)
        let pageVC = UIPageViewController(transitionStyle: .pageCurl, navigationOrientation: .horizontal, options: nil)
        pageVC.loadViewIfNeeded()
        pageVC.dataSource = context.coordinator
        pageVC.view.backgroundColor = fillColor
        let first = PageImageController(image: from, fillColor: fillColor)
        context.coordinator.currentVC = first
        pageVC.setViewControllers([first], direction: .forward, animated: false, completion: nil)
        let host = PageCurlHostController(pageVC: pageVC)
        context.coordinator.onReady = onReady
        host.onReady = { [weak coordinator = context.coordinator] in
            coordinator?.hostDidBecomeReady()
        }
        context.coordinator.host = host
        Diagnostics.log("PageCurl", "container make from=\(from.size) direction=\(direction)")
        return host
    }

    func updateUIViewController(_ uiViewController: PageCurlHostController, context: Context) {
        let coordinator = context.coordinator
        coordinator.onReady = onReady
        coordinator.onFinished = onFinished
        guard !coordinator.started, coordinator.pendingTarget == nil, let to = to else { return }
        Diagnostics.log("PageCurl", "container update to=\(to.size) direction=\(direction)")
        let target = PageImageController(image: to, fillColor: UIColor(background))
        coordinator.nextVC = target
        coordinator.pendingTarget = target
        coordinator.pendingDirection = direction > 0 ? .forward : .reverse
        coordinator.startIfReady()
    }
}

private final class PageImageController: UIViewController {
    private let image: UIImage
    private let fillColor: UIColor
    private var lastLoggedBounds = CGRect.zero

    var imageSize: CGSize { image.size }

    init(image: UIImage, fillColor: UIColor) {
        self.image = image
        self.fillColor = fillColor
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = fillColor
        view.clipsToBounds = true
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleToFill
        imageView.clipsToBounds = true
        imageView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(imageView)
        // 保持图片原始宽高比并顶部对齐，即使翻页动画期间容器尺寸变化也不会压缩正文与段间距
        let aspect = image.size.height / max(image.size.width, 1)
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: view.topAnchor),
            imageView.heightAnchor.constraint(equalTo: imageView.widthAnchor, multiplier: aspect)
        ])
        Diagnostics.log("PageCurl", "page viewDidLoad image=\(image.size) scale=\(image.scale)")
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if view.bounds != lastLoggedBounds {
            lastLoggedBounds = view.bounds
            let imageView = view.subviews.first as? UIImageView
            Diagnostics.log("PageCurl", "page layout view=\(view.bounds) imageView=\(imageView?.frame ?? .zero) image=\(image.size) mode=\(imageView?.contentMode.rawValue ?? 0)")
        }
    }
}

private struct ReaderBlockRow: View, Equatable {
    let block: ReaderBlock
    let preferences: ReaderPreferences
    let theme: ReaderTheme
    let colorScheme: ColorScheme
    let accent: Color
    let variant: ChineseVariant
    let foreground: Color
    let secondary: Color

    static func == (lhs: ReaderBlockRow, rhs: ReaderBlockRow) -> Bool {
        lhs.block == rhs.block &&
            lhs.preferences == rhs.preferences &&
            lhs.theme == rhs.theme &&
            lhs.colorScheme == rhs.colorScheme &&
            lhs.accent == rhs.accent &&
            lhs.variant == rhs.variant &&
            lhs.foreground == rhs.foreground &&
            lhs.secondary == rhs.secondary
    }

    var body: some View {
        switch block.kind {
        case .paragraph:
            let context = ReaderStyleContext(
                preferences: preferences,
                theme: theme,
                colorScheme: colorScheme,
                accent: accent,
                variant: variant
            )
            ReaderTextRenderer.makeText(block: block, context: context)
                .lineSpacing(preferences.lineSpacing)
                .foregroundColor(foreground)
                .multilineTextAlignment(ReaderTextRenderer.textAlignment(for: block.alignment))
                .frame(maxWidth: .infinity, alignment: ReaderTextRenderer.frameAlignment(for: block.alignment))
                .fixedSize(horizontal: false, vertical: true)
        case .image:
            if let urlString = block.image, !urlString.isEmpty, let url = URL(string: urlString) {
                ReaderBlockImageView(url: url)
            }
        case .divider:
            HStack {
                Spacer()
                Image(systemName: "ellipsis")
                    .foregroundStyle(secondary)
                Spacer()
            }
            .padding(.vertical, 4)
        case .lineBreak:
            Spacer().frame(height: 4)
        }
    }
}

struct ReaderView: View {
    let route: ReaderRoute

    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: ReaderModel
    @State private var password = ""
    @State private var scrollPosition = ScrollPosition(edge: .top)
    @State private var restoredContentURL: String?
    @State private var preservedOffset: CGFloat = 0
    @State private var metrics = ReaderScrollMetricsBox()
    @State private var layoutBox = ReaderLayoutBox()
    @State private var lineLayoutCache = ReaderPageLineLayoutCache()
    @State private var speech = SpeechReader()
    @State private var autoSpeakNext = false
    @State private var pageTurnOffset: CGFloat = 0
    @State private var pageTurnOpacity: Double = 1
    @State private var isPageTurning = false
    @State private var scrollProbe = ReaderScrollProbeBox()
    @State private var curlActive = false
    @State private var curlFrom: UIImage?
    @State private var curlTo: UIImage?
    @State private var curlScrollTarget: CGFloat?
    @State private var curlDirection = 0

    init(route: ReaderRoute) {
        self.route = route
        _model = State(initialValue: ReaderModel(route: route))
    }

    private var prefs: ReaderPreferences { store.reader }
    private var theme: ReaderTheme { store.reader.theme }
    private var background: Color { theme.background(colorScheme) }
    private var foreground: Color { theme.foreground(colorScheme) }
    private var secondary: Color { theme.secondary(colorScheme) }

    private var isCurrentBookmarked: Bool {
        store.bookmarks.contains {
            model.sameChapter($0.chapterUrl, model.chapter.url) && abs($0.progress - model.progress) < 0.03
        }
    }

    var body: some View {
        @Bindable var model = model
        ZStack {
            background.ignoresSafeArea()

            contentLayer

            if curlActive, let from = curlFrom {
                PageCurlContainer(
                    from: from,
                    to: curlTo,
                    direction: curlDirection,
                    background: background,
                    onReady: { startCurlScroll() },
                    onFinished: { finishPageCurl() }
                )
                .clipped()
                .allowsHitTesting(false)
            }

            if prefs.brightness < 1 {
                Color.black
                    .opacity((1 - prefs.brightness) * 0.65)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
            if prefs.eyeProtection {
                Color(red: 1.0, green: 0.72, blue: 0.35)
                    .opacity(0.10)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            if model.showControls {
                controlsOverlay
                    .transition(.opacity)
            }
        }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .animation(.snappy(duration: 0.25), value: model.showControls)
        .sheet(isPresented: $model.showTOC) {
            ReaderTOCSheet(
                chapters: model.chapters,
                currentChapter: model.chapter,
                isLoading: model.chapters.isEmpty,
                onSelect: { chapter in
                    model.showTOC = false
                    model.open(chapter, store: store)
                }
            )
        }
        .sheet(isPresented: $model.showSettings) {
            ReaderSettingsSheet()
        }
        .sheet(isPresented: $model.showBookmarks) {
            ReaderBookmarksSheet(
                novelUrl: model.novelUrl,
                onSelect: { bookmark in
                    model.showBookmarks = false
                    model.open(
                        Chapter(name: bookmark.chapterName, url: bookmark.chapterUrl),
                        store: store,
                        progress: bookmark.progress,
                        blockIndex: bookmark.blockIndex
                    )
                }
            )
        }
        .sheet(isPresented: Binding(
            get: { model.webVerifyURL != nil },
            set: { if !$0 { model.webVerifyURL = nil } }
        )) {
            if let urlString = model.webVerifyURL, let url = URL(string: urlString) {
                WebVerifySheet(
                    url: url,
                    onFinish: { html in
                        model.handleExternalHTML(html, store: store)
                    },
                    onCancel: { model.webVerifyURL = nil }
                )
            }
        }
        .task {
            speech.onFinishChapter = {
                guard let next = model.nextChapter else { return }
                autoSpeakNext = true
                model.open(next, store: store)
            }
            speech.onNextChapter = {
                guard let next = model.nextChapter else { return }
                autoSpeakNext = true
                model.open(next, store: store)
            }
            speech.onPreviousChapter = {
                guard let previous = model.previousChapter else { return }
                autoSpeakNext = true
                model.open(previous, store: store)
            }
            if model.content != nil {
                restorePreservedOffsetIfNeeded()
            }
            syncRemoteMetadata()
            if model.content == nil && !model.passwordRequired {
                await model.load(store: store)
            }
            syncRemoteMetadata()
        }
        .onDisappear {
            speech.deactivateRemoteControls()
            if model.content != nil {
                preservedOffset = metrics.offset
            }
            model.saveElapsed(store: store)
            model.saveProgress(store: store)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                model.saveElapsed(store: store)
                model.saveProgress(store: store)
            } else {
                speech.ensureSessionActive()
            }
        }
        .onChange(of: model.chapter.url) { _, _ in
            syncRemoteMetadata()
        }
        .onChange(of: model.chapters.count) { _, _ in
            syncRemoteMetadata()
        }
        .onChange(of: model.content?.url) { _, newValue in
            guard newValue != nil else { return }
            syncRemoteMetadata()
            if autoSpeakNext, let blocks = model.content?.blocks {
                autoSpeakNext = false
                speech.speak(blocks: blocks)
            }
        }
    }

    private func syncRemoteMetadata() {
        speech.updateRemoteMetadata(
            title: store.convert(model.chapter.name),
            artist: store.convert(model.novelName),
            canNext: model.nextChapter != nil,
            canPrevious: model.previousChapter != nil
        )
    }

    // MARK: - Content

    @ViewBuilder
    private var contentLayer: some View {
        if model.passwordRequired {
            passwordView
        } else if let content = model.content {
            readerScroll(content)
        } else if let error = model.error {
            errorView(error)
        } else {
            VStack(spacing: 12) {
                ProgressView().tint(secondary)
                Text("正在加载章节…")
                    .font(.footnote)
                    .foregroundStyle(secondary)
            }
        }
    }

    private func readerScroll(_ content: ChapterContent) -> some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ReaderScrollProbe(box: scrollProbe)
                            .frame(width: 0, height: 0)
                        VStack(alignment: .leading, spacing: prefs.paragraphSpacing) {
                            if prefs.showChapterName {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(store.convert(model.chapter.name))
                                        .font(prefs.font.font(size: prefs.fontSize + 7, weight: .bold))
                                        .foregroundStyle(foreground)
                                    Text(store.convert(model.novelName))
                                        .font(.footnote)
                                        .foregroundStyle(secondary)
                                }
                                .padding(.bottom, 6)
                            }

                            ForEach(Array(content.blocks.enumerated()), id: \.offset) { index, block in
                                ReaderBlockRow(
                                    block: block,
                                    preferences: prefs,
                                    theme: theme,
                                    colorScheme: colorScheme,
                                    accent: store.palette.accent,
                                    variant: store.chineseVariant,
                                    foreground: foreground,
                                    secondary: secondary
                                )
                                .equatable()
                                .id(index)
                                .onGeometryChange(for: CGRect.self) { proxy in
                                    proxy.frame(in: .named("readerContent"))
                                } action: { frame in
                                    layoutBox.frames[index] = frame
                                }
                            }

                            chapterFooter
                        }
                        .padding(.horizontal, prefs.horizontalPadding)
                        .padding(.top, 78)
                        .padding(.bottom, 132)
                    }
                    .coordinateSpace(name: "readerContent")
                }
                .id(model.chapter.url)
                .scrollIndicators(.hidden)
                .scrollEdgeEffectHidden(true)
                .scrollPosition($scrollPosition)
                .offset(x: pageTurnOffset)
                .opacity(pageTurnOpacity)
                .onScrollGeometryChange(for: ReaderScrollMetrics.self) { geometry in
                    let maxOffset = max(geometry.contentSize.height - geometry.containerSize.height, 0)
                    let offset = geometry.contentOffset.y + geometry.contentInsets.top
                    let scrollable = max(maxOffset, 1)
                    let progress = min(max(Double(offset / scrollable), 0), 1)
                    return ReaderScrollMetrics(
                        progress: progress,
                        offset: offset,
                        viewport: geometry.containerSize.height,
                        maxOffset: maxOffset
                    )
                } action: { _, newValue in
                    metrics.offset = newValue.offset
                    metrics.viewport = newValue.viewport
                    metrics.maxOffset = newValue.maxOffset
                    model.updateProgress(newValue.progress, store: store)
                }
                .onChange(of: model.chapter.url) { _, _ in
                    scrollPosition = ScrollPosition(edge: .top)
                    metrics.offset = 0
                    metrics.maxOffset = 0
                    preservedOffset = 0
                    layoutBox.frames = [:]
                    lineLayoutCache.invalidate()
                    pageTurnOffset = 0
                    pageTurnOpacity = 1
                    finishPageCurl()
                    if speech.isSpeaking {
                        speech.stop()
                    }
                }
                .onChange(of: model.content?.url, initial: true) { _, newValue in
                    guard let newValue else { return }
                    lineLayoutCache.invalidate()
                    let target = model.consumeScrollTarget()
                    // 从评论等子页面返回时保持当前阅读位置，不重复执行章节定位
                    guard restoredContentURL != newValue || target != nil else { return }
                    restoredContentURL = newValue
                    scrollPosition.scrollTo(edge: .top)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        guard let target else {
                            scrollPosition.scrollTo(edge: .top)
                            model.finishRestoringPosition()
                            return
                        }
                        if target.anchorBottom {
                            scrollPosition.scrollTo(edge: .bottom)
                        } else if target.index > 0 {
                            proxy.scrollTo(target.index, anchor: .top)
                        } else {
                            scrollPosition.scrollTo(edge: .top)
                        }
                        model.finishRestoringPosition()
                    }
                }
                .simultaneousGesture(
                    SpatialTapGesture()
                        .onEnded { value in
                            handleTap(at: value.location, in: geo.size)
                        },
                    including: (!prefs.toolbarTapProtection && !model.showControls) ? .all : .none
                )
                .simultaneousGesture(
                    ExclusiveGesture(
                        SpatialTapGesture(count: 2).onEnded { value in
                            handleTap(at: value.location, in: geo.size)
                        },
                        SpatialTapGesture(count: 1).onEnded { _ in
                            model.showControls.toggle()
                        }
                    ),
                    including: prefs.toolbarTapProtection ? .all : .none
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 40)
                        .onEnded { value in
                            guard model.content != nil, !isPageTurning else { return }
                            guard prefs.pageTurnAnimation != .vertical else { return }
                            let dx = value.translation.width
                            let dy = value.translation.height
                            guard abs(dx) > abs(dy) * 1.6, abs(dx) > 60 else { return }
                            scrollByPage(dx < 0 ? 1 : -1)
                        }
                )
            }
        }
        .clipped()
    }

    private func handleTap(at location: CGPoint, in size: CGSize) {
        guard model.content != nil else { return }
        let layout = store.reader.tapLayout
        let actions = store.reader.actions(for: layout)
        let zone = layout.zone(for: location, in: size)
        guard zone < actions.count else { return }
        performTapAction(actions[zone])
    }

    private func performTapAction(_ action: TapAction) {
        switch action {
        case .previousChapter:
            model.openPrevious(store: store)
        case .nextChapter:
            model.openNext(store: store)
        case .previousPage:
            scrollByPage(-1)
        case .nextPage:
            scrollByPage(1)
        case .toggleControls:
            model.showControls.toggle()
        case .none:
            break
        }
    }

    private func scrollByPage(_ direction: Int) {
        guard metrics.viewport > 0 else { return }
        let tolerance: CGFloat = 3
        if direction < 0, metrics.offset <= tolerance {
            model.openPrevious(store: store, atEnd: true)
            return
        }
        let target: CGFloat
        if let blocks = model.content?.blocks, !layoutBox.frames.isEmpty {
            let layout = lineLayoutCache.layout(
                blocks: blocks,
                frames: layoutBox.frames,
                preferences: prefs,
                variant: store.chineseVariant,
                chapterURL: model.chapter.url
            )
            if layout.lines.isEmpty {
                let step = max(metrics.viewport, 120)
                target = min(max(metrics.offset + CGFloat(direction) * step, 0), metrics.maxOffset)
            } else if direction > 0 {
                target = layout.nextPageTop(from: metrics.offset, viewport: metrics.viewport, maxOffset: metrics.maxOffset)
            } else {
                target = layout.previousPageTop(from: metrics.offset, viewport: metrics.viewport)
            }
        } else {
            let step = max(metrics.viewport, 120)
            target = min(max(metrics.offset + CGFloat(direction) * step, 0), metrics.maxOffset)
        }
        if direction > 0, model.nextChapter != nil, metrics.offset >= metrics.maxOffset - tolerance {
            // 只有当前已经滚动到整章最底部时才进入下一章。最后一页的内容起始位置可能
            // 超过 maxOffset（受底部留白影响），若此时直接跳章会漏掉章节末尾正文。
            model.openNext(store: store)
            return
        }
        performPageTurn(direction: direction, target: target)
    }

    private func restorePreservedOffsetIfNeeded() {
        guard preservedOffset > 0 else { return }
        let saved = preservedOffset
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            guard model.content != nil else { return }
            let current: CGFloat
            if let scrollView = scrollProbe.scrollView {
                current = scrollView.contentOffset.y + scrollView.contentInset.top
            } else {
                current = metrics.offset
            }
            guard abs(current - saved) > 2 else { return }
            scrollPosition.scrollTo(point: CGPoint(x: 0, y: saved))
        }
    }

    private func performPageTurn(direction: Int, target: CGFloat) {
        guard !isPageTurning else { return }
        switch prefs.pageTurnAnimation {
        case .vertical:
            withAnimation(.easeInOut(duration: 0.22)) {
                scrollPosition.scrollTo(point: CGPoint(x: 0, y: target))
            }
        case .none:
            scrollPosition.scrollTo(point: CGPoint(x: 0, y: target))
        case .horizontal:
            isPageTurning = true
            let width = max(UIScreen.main.bounds.width, 320)
            withAnimation(.easeIn(duration: 0.16)) {
                pageTurnOffset = -CGFloat(direction) * width
                pageTurnOpacity = 0.85
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                scrollPosition.scrollTo(point: CGPoint(x: 0, y: target))
                pageTurnOffset = CGFloat(direction) * width
                pageTurnOpacity = 1
                withAnimation(.easeOut(duration: 0.18)) {
                    pageTurnOffset = 0
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                    pageTurnOffset = 0
                    pageTurnOpacity = 1
                    isPageTurning = false
                }
            }
        case .curl:
            isPageTurning = true
            curlDirection = direction
            Diagnostics.log("PageCurl", "turn start direction=\(direction) targetY=\(target) offset=\(metrics.offset) viewport=\(metrics.viewport) maxOffset=\(metrics.maxOffset) paragraphSpacing=\(prefs.paragraphSpacing) lineSpacing=\(prefs.lineSpacing) fontSize=\(prefs.fontSize)")
            guard let fromImage = snapshotReader(afterUpdates: false) else {
                Diagnostics.log("PageCurl", "turn aborted: from snapshot nil")
                scrollPosition.scrollTo(point: CGPoint(x: 0, y: target))
                isPageTurning = false
                return
            }
            curlFrom = fromImage
            curlTo = nil
            curlScrollTarget = target
            curlActive = true
        }
    }

    private func startCurlScroll() {
        guard curlActive, let target = curlScrollTarget else { return }
        curlScrollTarget = nil
        Diagnostics.log("PageCurl", "overlay ready, scroll to \(target) currentOffset=\(metrics.offset)")
        scrollPosition.scrollTo(point: CGPoint(x: 0, y: target))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard curlActive else { return }
            Diagnostics.log("PageCurl", "capture to offset=\(metrics.offset) viewport=\(metrics.viewport)")
            if let toImage = snapshotReader(afterUpdates: true) {
                curlTo = toImage
            } else {
                finishPageCurl()
            }
        }
    }

    private func finishPageCurl() {
        Diagnostics.log("PageCurl", "finish offset=\(metrics.offset)")
        curlActive = false
        curlFrom = nil
        curlTo = nil
        curlScrollTarget = nil
        isPageTurning = false
    }

    private func snapshotReader(afterUpdates: Bool) -> UIImage? {
        guard let scrollView = scrollProbe.scrollView else {
            Diagnostics.log("PageCurl", "snapshot(\(afterUpdates)) nil: no scrollView")
            return nil
        }
        let bounds = scrollView.bounds
        guard bounds.width > 0, bounds.height > 0 else {
            Diagnostics.log("PageCurl", "snapshot(\(afterUpdates)) nil: bounds=\(bounds)")
            return nil
        }
        // 翻页浮层位于安全区内，快照只保留安全区可见范围
        let visible = bounds.inset(by: scrollView.safeAreaInsets)
        guard visible.width > 0, visible.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreen.main.scale
        format.opaque = true
        let fillColor = UIColor(background).resolvedColor(with: scrollView.traitCollection)
        // 先按完整 bounds 抓取再裁切：drawHierarchy 传入子矩形时会把内容缩放填入导致字体与段间距被压缩
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        let fullImage = renderer.image { context in
            fillColor.setFill()
            context.fill(bounds)
            scrollView.drawHierarchy(in: bounds, afterScreenUpdates: afterUpdates)
        }
        let scale = fullImage.scale
        let cropRect = CGRect(
            x: (visible.minX - bounds.minX) * scale,
            y: (visible.minY - bounds.minY) * scale,
            width: visible.width * scale,
            height: visible.height * scale
        ).integral
        guard let cropped = fullImage.cgImage?.cropping(to: cropRect) else {
            Diagnostics.log("PageCurl", "snapshot(\(afterUpdates)) crop failed full=\(fullImage.size)@\(scale) crop=\(cropRect)")
            return nil
        }
        let image = UIImage(cgImage: cropped, scale: scale, orientation: .up)
        Diagnostics.log("PageCurl", "snapshot(\(afterUpdates)) frame=\(scrollView.frame) bounds=\(bounds) offset=\(scrollView.contentOffset) contentSize=\(scrollView.contentSize) adjustedInset=\(scrollView.adjustedContentInset) safeInset=\(scrollView.safeAreaInsets) visible=\(visible) full=\(fullImage.size)@\(scale) crop=\(cropRect) image=\(image.size)@\(image.scale) window=\(scrollView.window?.bounds ?? .zero)")
        return image
    }

    private var chapterFooter: some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider().overlay(secondary.opacity(0.3))
            HStack {
                Spacer()
                Text("本章完")
                    .font(.caption)
                    .foregroundStyle(secondary)
                Spacer()
            }
        }
        .padding(.top, 18)
    }

    private func toggleSpeech() {
        autoSpeakNext = false
        let blocks = model.content?.blocks ?? []
        Diagnostics.log("Speech", "toggle tapped speaking=\(speech.isSpeaking) paused=\(speech.isPaused) blocks=\(blocks.count)")
        speech.toggle(blocks: blocks)
    }

    private var speechButtonTitle: String {
        if speech.isSpeaking {
            return speech.isPaused ? "继续朗读" : "暂停朗读"
        }
        return "语音朗读"
    }

    private var speechButtonIcon: String {
        if speech.isSpeaking {
            return speech.isPaused ? "play.fill" : "pause.fill"
        }
        return "speaker.wave.2.fill"
    }

    // MARK: - Password / error

    private var passwordView: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(store.palette.accent)
            Text("本章节需要密码")
                .font(.headline)
                .foregroundStyle(foreground)
            Text("请输入 ESJ 章节密码后解锁")
                .font(.footnote)
                .foregroundStyle(secondary)
            SecureField("章节密码", text: $password)
                .textFieldStyle(.plain)
                .padding(.horizontal, 14)
                .frame(height: 46)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .frame(maxWidth: 280)
                .foregroundStyle(foreground)
            if let error = model.passwordError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            Button {
                let value = password
                password = ""
                Task { await model.unlock(password: value, store: store) }
            } label: {
                HStack(spacing: 8) {
                    if model.isUnlocking {
                        ProgressView().controlSize(.small)
                    }
                    Text(model.isUnlocking ? "验证中…" : "解锁章节")
                        .font(.subheadline.weight(.semibold))
                }
                .frame(width: 200, height: 44)
            }
            .buttonStyle(.glassProminent)
            .tint(store.palette.accent)
            .disabled(password.isEmpty || model.isUnlocking)
        }
        .padding(24)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 28)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(secondary)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(foreground)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            HStack(spacing: 12) {
                Button("重试") {
                    Task { await model.load(store: store, force: true) }
                }
                .buttonStyle(.glassProminent)
                .tint(store.palette.accent)
                Button("返回") {
                    dismiss()
                }
                .buttonStyle(.glass)
            }
        }
    }

    // MARK: - Controls

    private var controlsOverlay: some View {
        VStack(spacing: 0) {
            topBar
            if model.content != nil {
                Color.clear
                    .contentShape(Rectangle())
                    .allowsHitTesting(!prefs.toolbarTapProtection)
                    .onTapGesture { model.showControls = false }
            } else {
                Spacer()
            }
            bottomBar
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            GlassCircleButton(systemName: "chevron.left") {
                dismiss()
            }
            Spacer()
            if model.novelUrl.isEmpty {
                titleBadge
            } else {
                NavigationLink(value: AppRoute.novel(url: model.novelUrl, name: model.novelName)) {
                    titleBadge
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看小说详情")
            }
            Spacer()
            Button {
                toggleSpeech()
            } label: {
                Image(systemName: speechButtonIcon)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: Circle())
            .accessibilityLabel(speechButtonTitle)
            GlassCircleButton(systemName: "list.bullet") {
                model.showTOC = true
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    private var titleBadge: some View {
        VStack(spacing: 1) {
            Text(store.convert(model.novelName))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(store.convert(model.chapter.name))
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .frame(maxWidth: 220)
        .glassEffect(.regular, in: Capsule())
    }

    private var bottomBar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                GlassCircleButton(systemName: "backward.end.fill", isEnabled: model.previousChapter != nil) {
                    model.openPrevious(store: store)
                }
                GlassCircleButton(systemName: "forward.end.fill", isEnabled: model.nextChapter != nil) {
                    model.openNext(store: store)
                }
                Spacer()
                Button {
                    Task { await model.toggleLike(store: store) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: model.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                            .font(.system(size: 15, weight: .semibold))
                        if model.likes > 0 {
                            Text("\(model.likes)")
                                .font(.caption2.monospacedDigit())
                        }
                    }
                    .frame(height: 44)
                    .padding(.horizontal, 12)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(model.likeBusy)
                .glassEffect(.regular.interactive(), in: Capsule())
                .accessibilityLabel(model.isLiked ? "取消点赞" : "点赞本章")
                GlassCircleButton(systemName: isCurrentBookmarked ? "bookmark.fill" : "bookmark") {
                    let added = model.toggleBookmark(store: store)
                    store.showToast(added ? "已添加书签" : "已移除书签")
                }
                NavigationLink(value: AppRoute.comments(pageUrl: model.chapter.url, title: model.chapter.name)) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Circle())
                .accessibilityLabel("查看评论")
                GlassCircleButton(systemName: "textformat.size") {
                    model.showSettings = true
                }
            }
            .padding(.horizontal, 12)

            HStack(spacing: 10) {
                Text("\(Int(model.progress * 100))%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(secondary)
                    .frame(width: 36, alignment: .leading)
                ProgressView(value: model.progress)
                    .tint(store.palette.accent)
                if !model.chapters.isEmpty {
                    Text("\(model.resolvedChapterIndex + 1)/\(model.chapters.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 6)
    }
}
