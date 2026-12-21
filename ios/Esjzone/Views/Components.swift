import SwiftUI
import UIKit
import ImageIO
import CryptoKit

// MARK: - Formatting

func formatCount(_ value: Int) -> String {
    if value >= 100_000_000 {
        return String(format: "%.1f亿", Double(value) / 100_000_000)
    }
    if value >= 10_000 {
        return String(format: "%.1f万", Double(value) / 10_000)
    }
    return "\(value)"
}

private let relativeDateFormatter: RelativeDateTimeFormatter = {
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .short
    formatter.locale = Locale(identifier: "zh_Hans_CN")
    return formatter
}()

func relativeDateText(_ date: Date) -> String {
    relativeDateFormatter.localizedString(for: date, relativeTo: Date())
}

func formattedDuration(_ seconds: TimeInterval) -> String {
    let total = Int(seconds)
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    if hours > 0 { return "\(hours) 小时 \(minutes) 分钟" }
    if minutes > 0 { return "\(minutes) 分钟" }
    return "\(total) 秒"
}

// MARK: - Image pipeline

final class ImagePipeline: @unchecked Sendable {
    static let shared = ImagePipeline()

    private let cache = NSCache<NSString, UIImage>()
    private let avatarCache = NSCache<NSString, UIImage>()
    private let avatarDiskDirectory = LocalStore.rootDirectory.appendingPathComponent("avatars", isDirectory: true)
    private let lock = NSLock()
    private var avatarDiskMisses = Set<String>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private let session: URLSession

    private init() {
        cache.countLimit = 300
        cache.totalCostLimit = 100 * 1024 * 1024
        avatarCache.countLimit = 120
        avatarCache.totalCostLimit = 32 * 1024 * 1024
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache.shared
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 20
        config.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: config)
    }

    static func cacheKey(url: String, maxPixel: CGFloat, scale: CGFloat) -> String {
        "\(url)#\(Int(max(1, maxPixel * scale)))"
    }

    private static let canonicalCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 2000
        return cache
    }()

    static func canonicalURLString(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let key = trimmed as NSString
        if let cached = canonicalCache.object(forKey: key) { return cached as String }
        let result: String
        if let url = URL(string: trimmed) {
            result = url.absoluteString
        } else {
            result = trimmed.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? trimmed
        }
        canonicalCache.setObject(result as NSString, forKey: key)
        return result
    }

    func cachedImage(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    static func avatarIdentity(_ raw: String) -> String {
        let canonical = canonicalURLString(raw)
        guard !canonical.isEmpty, let url = URL(string: canonical), !url.path.isEmpty else { return canonical }
        return url.path
    }

    func cachedAvatar(for urlString: String) -> UIImage? {
        let key = Self.avatarIdentity(urlString)
        guard !key.isEmpty else { return nil }
        return avatarCache.object(forKey: key as NSString)
    }

    func storeAvatar(_ image: UIImage, for urlString: String) {
        let key = Self.avatarIdentity(urlString)
        guard !key.isEmpty else { return }
        avatarCache.setObject(image, forKey: key as NSString, cost: image.decodedByteCost)
    }

    private func avatarDiskURL(for urlString: String) -> URL? {
        let key = Self.avatarIdentity(urlString)
        guard !key.isEmpty else { return nil }
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return avatarDiskDirectory.appendingPathComponent(digest + ".img")
    }

    func cachedAvatarFromDisk(for urlString: String) -> UIImage? {
        let key = Self.avatarIdentity(urlString)
        guard !key.isEmpty else { return nil }
        if let cached = avatarCache.object(forKey: key as NSString) { return cached }
        if lock.withLock({ avatarDiskMisses.contains(key) }) { return nil }
        guard let file = avatarDiskURL(for: urlString),
              let data = try? Data(contentsOf: file),
              let image = UIImage(data: data) else {
            lock.withLock { _ = avatarDiskMisses.insert(key) }
            return nil
        }
        avatarCache.setObject(image, forKey: key as NSString, cost: image.decodedByteCost)
        return image
    }

    func saveAvatarToDisk(_ image: UIImage, for urlString: String) {
        let key = Self.avatarIdentity(urlString)
        guard !key.isEmpty,
              let file = avatarDiskURL(for: urlString),
              let data = image.jpegData(compressionQuality: 0.9) else { return }
        let directory = avatarDiskDirectory
        lock.withLock { _ = avatarDiskMisses.remove(key) }
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    func image(url: URL, maxPixel: CGFloat) async -> UIImage? {
        let scale = await MainActor.run { UIScreen.main.scale }
        let pixel = max(1, maxPixel * scale)
        let key = Self.cacheKey(url: url.absoluteString, maxPixel: maxPixel, scale: scale)
        if let cached = cachedImage(for: key) { return cached }

        let task: Task<UIImage?, Never> = lock.withLock {
            if let existing = inFlight[key] { return existing }
            let created = Task<UIImage?, Never> { [session] in
                do {
                    var request = URLRequest(url: url)
                    request.setValue(
                        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                        forHTTPHeaderField: "User-Agent"
                    )
                    request.setValue("image/avif,image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
                    let (data, response) = try await session.data(for: request)
                    guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
                    return Self.downsample(data: data, maxPixel: pixel) ?? UIImage(data: data)
                } catch {
                    return nil
                }
            }
            inFlight[key] = created
            return created
        }

        let image = await task.value
        lock.withLock { inFlight[key] = nil }
        if let image = image {
            cache.setObject(image, forKey: key as NSString, cost: image.decodedByteCost)
        }
        return image
    }

    private static func downsample(data: Data, maxPixel: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixel)
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

private extension UIImage {
    var decodedByteCost: Int {
        Int(size.width * scale * size.height * scale * 4)
    }
}

struct CachedAvatarView: View {
    let urlString: String
    let accent: Color
    var size: CGFloat = 64

    @Environment(AppStore.self) private var store
    @State private var image: UIImage?
    @State private var loadedURL = ""

    private var normalized: String {
        EsjzoneURL.normalizedImageURL(urlString)
    }

    private var canonicalURL: String {
        ImagePipeline.canonicalURLString(normalized)
    }

    private var cacheIdentity: String {
        ImagePipeline.avatarIdentity(canonicalURL)
    }

    private var cacheKey: String? {
        guard !canonicalURL.isEmpty else { return nil }
        return ImagePipeline.cacheKey(url: canonicalURL, maxPixel: size, scale: UIScreen.main.scale)
    }

    var body: some View {
        ZStack {
            if let displayImage {
                Image(uiImage: displayImage)
                    .resizable()
                    .scaledToFill()
            } else {
                Circle().fill(accent.opacity(0.16))
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.44))
                    .foregroundStyle(accent)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(accent.opacity(0.35), lineWidth: 2))
        .task(id: "\(cacheIdentity)|\(store.lowDataMode)") {
            if store.lowDataMode {
                image = nil
                return
            }
            await load()
        }
    }

    private var displayImage: UIImage? {
        if store.lowDataMode { return nil }
        if let image { return image }
        if let cached = ImagePipeline.shared.cachedAvatar(for: canonicalURL) { return cached }
        guard let key = cacheKey else { return nil }
        return ImagePipeline.shared.cachedImage(for: key)
    }

    @MainActor
    private func load() async {
        let target = canonicalURL
        guard !target.isEmpty, let url = URL(string: target) else { return }
        if loadedURL != target, ImagePipeline.avatarIdentity(loadedURL) != ImagePipeline.avatarIdentity(target) {
            image = nil
        }
        let key = ImagePipeline.cacheKey(url: target, maxPixel: size, scale: UIScreen.main.scale)
        if let cached = ImagePipeline.shared.cachedAvatar(for: target)
            ?? ImagePipeline.shared.cachedImage(for: key) {
            ImagePipeline.shared.storeAvatar(cached, for: target)
            image = cached
            loadedURL = target
            Diagnostics.log("Avatar", "cache hit \(url.path)")
            return
        }
        let diskCached = await Task.detached(priority: .userInitiated) {
            ImagePipeline.shared.cachedAvatarFromDisk(for: target)
        }.value
        if Task.isCancelled { return }
        if let diskCached {
            ImagePipeline.shared.storeAvatar(diskCached, for: target)
            image = diskCached
            loadedURL = target
            Diagnostics.log("Avatar", "disk cache hit \(url.path)")
            return
        }
        if loadedURL != target {
            let samePath = ImagePipeline.avatarIdentity(loadedURL) == ImagePipeline.avatarIdentity(target)
            loadedURL = target
            if !samePath {
                image = nil
            }
            Diagnostics.log("Avatar", "cache miss \(url.absoluteString) samePath=\(samePath)")
        }
        let loaded = await ImagePipeline.shared.image(url: url, maxPixel: size)
        if Task.isCancelled { return }
        if let loaded {
            ImagePipeline.shared.storeAvatar(loaded, for: target)
            ImagePipeline.shared.saveAvatarToDisk(loaded, for: target)
            image = loaded
        } else if image == nil {
            image = nil
        }
        Diagnostics.log("Avatar", "loaded \(url.path) ok=\(loaded != nil)")
    }
}

// MARK: - Cover

struct CoverImage: View {
    let url: String
    var width: CGFloat
    var height: CGFloat
    var cornerRadius: CGFloat = 12

    @Environment(AppStore.self) private var store
    @State private var image: UIImage?
    @State private var loadedURL: String = ""

    private var pixelSize: CGFloat { max(width, height) }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .task(id: "\(url)|\(store.lowDataMode)") {
            if store.lowDataMode {
                image = nil
                return
            }
            await load()
        }
    }

    @MainActor
    private func load() async {
        if store.lowDataMode {
            image = nil
            return
        }
        if loadedURL != url {
            loadedURL = url
            image = nil
        }
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            image = nil
            return
        }
        let normalized = EsjzoneURL.normalizedImageURL(trimmed)
        let parsed = URL(string: normalized)
            ?? URL(string: normalized.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? normalized)
        guard let parsed = parsed else {
            image = nil
            return
        }
        let key = ImagePipeline.cacheKey(url: parsed.absoluteString, maxPixel: pixelSize, scale: UIScreen.main.scale)
        if let cached = ImagePipeline.shared.cachedImage(for: key) {
            image = cached
            return
        }
        let loaded = await ImagePipeline.shared.image(url: parsed, maxPixel: pixelSize)
        if Task.isCancelled { return }
        image = loaded
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.80, green: 0.78, blue: 0.76), Color(red: 0.64, green: 0.62, blue: 0.60)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "book.closed.fill")
                .font(.system(size: max(12, min(width, height) * 0.3)))
                .foregroundStyle(.white.opacity(0.75))
        }
    }
}

// MARK: - Cards

struct NovelGridCard: View {
    let card: NovelCard
    var width: CGFloat = 112
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                CoverImage(url: card.coverUrl, width: width, height: width * 1.42, cornerRadius: 12)
                if card.isAdult {
                    Text("R18")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.ultraThinMaterial, in: Capsule())
                        .foregroundStyle(.red)
                        .padding(6)
                }
            }
            Text(store.convert(card.name))
                .font(.footnote.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .foregroundStyle(.primary)
                .frame(width: width, alignment: .leading)
            if let latest = card.latestTitle, !latest.isEmpty {
                Text(store.convert(latest))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: width, alignment: .leading)
            }
            HStack(spacing: 8) {
                if card.views > 0 {
                    Label(formatCount(card.views), systemImage: "eye")
                }
                if card.likes > 0 {
                    Label(formatCount(card.likes), systemImage: "heart")
                }
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .frame(width: width, alignment: .leading)
    }
}

struct NovelListRow: View {
    let card: NovelCard
    var showAuthor: Bool = true
    @Environment(AppStore.self) private var store

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CoverImage(url: card.coverUrl, width: 64, height: 92, cornerRadius: 10)
            VStack(alignment: .leading, spacing: 5) {
                Text(store.convert(card.name))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.primary)
                if showAuthor, let author = card.author, !author.isEmpty {
                    Label(store.convert(author), systemImage: "person")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let latest = card.latestTitle, !latest.isEmpty {
                    Label(store.convert(latest), systemImage: "clock")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    if card.views > 0 { Label(formatCount(card.views), systemImage: "eye") }
                    if card.likes > 0 { Label(formatCount(card.likes), systemImage: "heart") }
                    if let words = card.words, words > 0 { Label(formatCount(words), systemImage: "doc.text") }
                    if let articles = card.articleCount, articles > 0 { Label("\(articles)", systemImage: "text.alignleft") }
                    if card.isAdult {
                        Text("R18").font(.system(size: 9, weight: .bold)).foregroundStyle(.red)
                    }
                }
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Headers / states

struct SectionHeader<Trailing: View>: View {
    let title: String
    let trailing: Trailing
    @Environment(AppStore.self) private var store

    init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(store.convert(title))
                .font(.title3.weight(.bold))
            Spacer()
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.init(title) { EmptyView() }
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
    }
}

struct ErrorRetryView: View {
    let message: String
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)
            Text("加载失败")
                .font(.headline)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("重试", action: onRetry)
                .buttonStyle(.glassProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
    }
}

struct LoadingStateView: View {
    var text: String = "加载中…"

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
    }
}

// MARK: - Glass buttons

struct GlassCircleButton: View {
    let systemName: String
    var isEnabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
        .glassEffect(.regular.interactive(), in: Circle())
    }
}

struct GlassNavigationButton<Destination: View>: View {
    let systemName: String
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink(destination: destination) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
    }
}

// MARK: - Flow layout

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxWidth = max(maxWidth, x - spacing)
        }
        return CGSize(width: proposal.width ?? maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = bounds.width
        var x: CGFloat = bounds.minX
        var y: CGFloat = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.minX + width {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Tag pill

struct TagPill: View {
    let text: String
    var color: Color = .accentColor

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
    }
}

// MARK: - Toast

struct ToastOverlay: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack {
            if let toast = store.toast {
                Text(toast)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassEffect(.regular, in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
        }
        .animation(.spring(duration: 0.35), value: store.toast)
        .allowsHitTesting(false)
    }
}

// MARK: - Comment row

private final class AttributedTextCacheBox: NSObject {
    let value: AttributedString
    init(_ value: AttributedString) { self.value = value }
}

private enum CommentTextCache {
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private static let cache: NSCache<NSString, AttributedTextCacheBox> = {
        let cache = NSCache<NSString, AttributedTextCacheBox>()
        cache.countLimit = 300
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    static func attributed(for text: String, variant: ChineseVariant) -> AttributedString {
        let key = "\(variant.rawValue)\u{1}\(text)" as NSString
        if let cached = cache.object(forKey: key) { return cached.value }
        let converted = ChineseConverter.convert(text, variant: variant)
        let result: AttributedString
        if let detector = detector {
            let ns = converted as NSString
            let matches = detector.matches(in: converted, range: NSRange(location: 0, length: ns.length))
            if matches.isEmpty {
                result = AttributedString(converted)
            } else {
                var output = AttributedString()
                var cursor = 0
                for match in matches {
                    if match.range.location > cursor {
                        let chunk = ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                        output.append(AttributedString(chunk))
                    }
                    var linkPart = AttributedString(ns.substring(with: match.range))
                    if let url = match.url { linkPart.link = url }
                    output.append(linkPart)
                    cursor = match.range.location + match.range.length
                }
                if cursor < ns.length {
                    output.append(AttributedString(ns.substring(from: cursor)))
                }
                result = output
            }
        } else {
            result = AttributedString(converted)
        }
        cache.setObject(AttributedTextCacheBox(result), forKey: key, cost: converted.utf8.count * 4)
        return result
    }
}

struct CommentRow: View {
    let comment: Comment
    @Environment(AppStore.self) private var store

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            avatar
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if let uid = comment.authorUid, !uid.isEmpty {
                        NavigationLink(value: AppRoute.userProfile(uid: uid, name: comment.authorName ?? "")) {
                            Text(store.convert(comment.authorName ?? "匿名"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(store.palette.accent)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text(store.convert(comment.authorName ?? "匿名"))
                            .font(.subheadline.weight(.semibold))
                    }
                    if let floor = comment.floor, !floor.isEmpty {
                        Text(store.convert(floor))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if let date = comment.createdAt, !date.isEmpty {
                        Text(store.convert(date))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                if let quoted = comment.quotedContentText, !quoted.isEmpty {
                    Text(store.convert(quoted))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .padding(.leading, 8)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(Color.primary.opacity(0.2)).frame(width: 2)
                        }
                }
                Text(commentText)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6)
    }

    private var avatar: some View {
        CachedAvatarView(urlString: comment.authorAvatarUrl ?? "", accent: store.palette.accent, size: 34)
    }

    private var commentText: AttributedString {
        CommentTextCache.attributed(for: comment.contentText, variant: store.chineseVariant)
    }
}
