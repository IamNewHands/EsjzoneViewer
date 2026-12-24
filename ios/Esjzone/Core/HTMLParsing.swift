import Foundation
import SwiftSoup

// MARK: - SwiftSoup helpers

extension Element {
    func q(_ css: String) -> [Element] {
        ((try? select(css))?.array()) ?? []
    }

    func q1(_ css: String) -> Element? {
        (try? select(css))?.first()
    }

    func txt() -> String {
        ((try? text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func attrT(_ key: String) -> String {
        ((try? attr(key)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func absURL(_ key: String) -> String {
        let abs = (try? absUrl(key)) ?? ""
        if !abs.isEmpty { return abs }
        return attrT(key)
    }

    func htmlT() -> String { (try? html()) ?? "" }
    func outerT() -> String { (try? outerHtml()) ?? "" }
    func tagLower() -> String { tagName().lowercased() }
    func parentEl() -> Element? { parent() as? Element }

    func childrenArray() -> [Element] { children().array() }
    func hasClassT(_ name: String) -> Bool { hasClass(name) }
}

extension Document {
    func byId(_ id: String) -> Element? {
        try? getElementById(id)
    }
}

func nonEmptyString(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
    return trimmed
}

// MARK: - Card parsing

enum NovelCardLayout {
    case home
    case list
}

enum HTMLParsers {
    static func parseDocument(_ html: String, baseURL: String) -> Document? {
        try? SwiftSoup.parse(html, baseURL)
    }

    static let cardNumberRegex = try! NSRegularExpression(pattern: "[0-9]{1,3}(?:[,\u{00a0} ][0-9]{3})+(?![0-9])|[0-9]+")

    static func parseOptionalCardCount(_ raw: String?) -> Int? {
        let text = raw ?? ""
        guard let match = cardNumberRegex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else { return nil }
        let value = (text as NSString).substring(with: match.range)
        let digits = value.filter { $0.isNumber }
        return Int(digits)
    }

    static func parseCardCount(_ raw: String?) -> Int {
        parseOptionalCardCount(raw) ?? 0
    }

    private static let coverSourceSelector = "img, [data-src], [data-original], [data-lazy-src], [data-original-src], [data-background-image]"
    private static let imageURLAttributes = ["data-src", "data-original", "data-lazy-src", "data-original-src", "data-background-image", "src"]

    static func coverURL(fromNovelCard card: Element?, baseURL: String) -> String {
        guard let card = card else { return "" }
        for image in card.q(coverSourceSelector) {
            for attribute in imageURLAttributes {
                let raw = image.attrT(attribute)
                if raw.isEmpty || raw.lowercased().hasPrefix("data:") { continue }
                let resolved = image.absURL(attribute)
                let candidate = resolved.isEmpty ? raw : resolved
                let cover = EsjzoneURL.coverOrEmpty(candidate, baseURL: baseURL)
                if !cover.isEmpty { return cover }
            }
        }
        for element in card.q("[style*='background-image']") {
            let style = element.attrT("style")
            if let raw = firstMatch(in: style, pattern: "background-image\\s*:\\s*url\\(\\s*['\"]?([^'\"\\)]+)") {
                let cover = EsjzoneURL.coverOrEmpty(raw, baseURL: baseURL)
                if !cover.isEmpty { return cover }
            }
        }
        return ""
    }

    static func coverURL(fromImage image: Element?, baseURL: String) -> String {
        guard let image = image else { return "" }
        for attribute in imageURLAttributes {
            let raw = image.attrT(attribute)
            if raw.isEmpty || raw.lowercased().hasPrefix("data:") { continue }
            let resolved = image.absURL(attribute)
            let candidate = resolved.isEmpty ? raw : resolved
            let cover = EsjzoneURL.coverOrEmpty(candidate, baseURL: baseURL)
            if !cover.isEmpty { return cover }
        }
        return ""
    }

    static func resolveImageURL(_ image: Element?, baseURL: String) -> String {
        guard let image = image else { return "" }
        let attributes = ["data-src", "data-original", "data-lazy-src", "data-actualsrc", "data-url", "data-origin", "data-file", "src"]
        for attribute in attributes {
            let raw = image.attrT(attribute)
            if raw.isEmpty || raw.hasPrefix("#") { continue }
            let resolved = EsjzoneURL.resolveImageURL(raw, baseURL: baseURL)
            if !resolved.isEmpty { return resolved }
        }
        let style = image.attrT("style")
        if let raw = firstMatch(in: style, pattern: "background-image\\s*:\\s*url\\(\\s*['\"]?([^'\"\\)]+)") {
            return EsjzoneURL.resolveImageURL(raw, baseURL: baseURL)
        }
        return ""
    }

    private static let regexCache: NSCache<NSString, NSRegularExpression> = {
        let cache = NSCache<NSString, NSRegularExpression>()
        cache.countLimit = 128
        return cache
    }()

    static func regex(for pattern: String, caseInsensitive: Bool = true) -> NSRegularExpression? {
        let key = (caseInsensitive ? "i\u{1}" : "c\u{1}") + pattern as NSString
        if let cached = regexCache.object(forKey: key) { return cached }
        let options: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        regexCache.setObject(regex, forKey: key)
        return regex
    }

    static func firstMatch(in text: String, pattern: String, group: Int = 1) -> String? {
        guard let regex = regex(for: pattern) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)), match.numberOfRanges > group else { return nil }
        return ns.substring(with: match.range(at: group))
    }

    private static let isoDateRegex = try! NSRegularExpression(pattern: "\\d{4}-\\d{2}-\\d{2}")
    private static let commentTimestampRegex = try! NSRegularExpression(pattern: "\\d{4}[-/.]\\d{1,2}[-/.]\\d{1,2}(?:\\s+\\d{1,2}:\\d{2}(?::\\d{2})?)?")

    static func parseNovelCard(_ card: Element, r18: Bool, layout: NovelCardLayout, baseURL: String) -> NovelCard? {
        let titleLink = card.q1("h5.card-title a, h5 a[href*='/detail/'], a.card-title[href*='/detail/']")
        let imageLink = card.q1(".card-img-tiles[href], a[href*='/detail/']")
        let stats = card.q(".card-other")
        let latestLink = card.q1(".card-ep a")
        let latestText = latestLink?.txt() ?? card.q1(".card-ep")?.txt()
        let authorLink = card.q1(".card-author a")

        let name = (titleLink?.txt().isEmpty == false ? titleLink!.txt() : card.attrT("title"))
        let rawURL = firstNonBlank(titleLink?.attrT("href"), imageLink?.attrT("href"))
        guard !name.isEmpty, !rawURL.isEmpty else { return nil }
        let url = EsjzoneURL.resolve(rawURL, base: baseURL)
        guard !url.isEmpty else { return nil }

        let isList = layout == .list
        let views = statCount(stats, iconSelector: ".icon-eye, [class*='icon-eye'], [class*='feather-eye'], [data-feather='eye'], [data-icon='eye']")
        let likes = statCount(stats, iconSelector: ".icon-heart, [class*='icon-heart'], [class*='feather-heart'], [data-feather='heart'], [data-icon='heart']")

        return NovelCard(
            name: name,
            url: url,
            coverUrl: coverURL(fromNovelCard: card, baseURL: baseURL),
            views: views ?? 0,
            likes: likes ?? 0,
            isAdult: r18 || card.q1(".product-badge.top") != nil,
            latestTitle: latestText?.isEmpty == false ? latestText : nil,
            latestUrl: nonEmptyString(latestLink?.attrT("href")),
            author: isList ? nonEmptyString(authorLink?.txt()) : nil,
            authorUrl: isList ? nonEmptyString(authorLink?.attrT("href")) : nil,
            words: isList ? statCount(stats, iconSelector: ".icon-file-text, [class*='icon-file-text'], [class*='feather-file-text'], [data-feather='file-text'], [data-icon='file-text']") : nil,
            articleCount: isList ? statCount(stats, iconSelector: ".icon-feather, [class*='icon-feather'], [class*='feather-feather'], [data-feather='feather'], [data-icon='feather']") : nil,
            discussionCount: isList ? statCount(stats, iconSelector: ".icon-message-square, [class*='icon-message-square'], [class*='feather-message-square'], [data-feather='message-square'], [data-icon='message-square']") : nil
        )
    }

    private static let statIconTokens = ["eye", "heart", "file-text", "feather", "message-square"]

    private static func statCount(_ blocks: [Element], iconSelector: String) -> Int? {
        for block in blocks {
            guard let icon = block.q1(iconSelector) else { continue }
            var node: Element? = icon
            for _ in 0..<5 {
                guard let candidate = node else { break }
                if candidate !== block {
                    if let value = parseOptionalCardCount(candidate.txt()) { return value }
                } else {
                    if let value = directSiblingCount(icon: icon, block: block) { return value }
                }
                node = candidate.parentEl()
            }
        }
        return nil
    }

    private static func isStatIcon(_ element: Element) -> Bool {
        let dataName = element.attrT("data-feather").isEmpty ? element.attrT("data-icon") : element.attrT("data-feather")
        if statIconTokens.contains(dataName) { return true }
        let classes = (try? element.classNames()) ?? []
        return classes.contains { className in
            statIconTokens.contains { token in className.contains("icon-\(token)") || className.contains("feather-\(token)") }
        }
    }

    private static func directSiblingCount(icon: Element, block: Element) -> Int? {
        let nodes = block.getChildNodes()
        guard let index = nodes.firstIndex(where: { $0 === icon }) else { return nil }
        for step in 1...3 {
            let nextIndex = index + step
            if nextIndex < nodes.count {
                let node = nodes[nextIndex]
                if let element = node as? Element {
                    if element !== block && isStatIcon(element) { break }
                    if let value = parseOptionalCardCount(element.txt()) { return value }
                } else if let textNode = node as? TextNode {
                    if let value = parseOptionalCardCount(textNode.text()) { return value }
                }
            }
        }
        for step in 1...3 {
            let prevIndex = index - step
            if prevIndex >= 0 {
                let node = nodes[prevIndex]
                if let element = node as? Element {
                    if element !== block && isStatIcon(element) { break }
                    if let value = parseOptionalCardCount(element.txt()) { return value }
                } else if let textNode = node as? TextNode {
                    if let value = parseOptionalCardCount(textNode.text()) { return value }
                }
            }
        }
        return nil
    }

    private static func firstNonBlank(_ values: String?...) -> String {
        for value in values {
            if let v = value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { return v }
        }
        return ""
    }

    // MARK: - Home

    private static let homeSectionMarkers: [(marker: String, index: Int, r18: Bool)] = [
        ("[data-home-section='recent-translated'], [data-section='recent-translated'], #recent-translated, .recently-update-translated", 3, false),
        ("[data-home-section='recent-original'], [data-section='recent-original'], #recent-original, .recently-update-original", 5, false),
        ("[data-home-section='recent-translated-r18'], [data-section='recent-translated-r18'], #recent-translated-r18, .recently-update-translated-r18", 7, true),
        ("[data-home-section='recent-original-r18'], [data-section='recent-original-r18'], #recent-original-r18, .recently-update-original-r18", 9, true),
        ("[data-home-section='recommendation'], [data-section='recommendation'], #recommendation, .recommendation", 11, false)
    ]

    private static func selectHomeSectionCards(_ doc: Document, marker: String, index: Int) -> [Element] {
        var roots = doc.q(marker)
        if roots.isEmpty, let root = positionalHomeRoot(doc, index: index) {
            roots = [root]
        }
        var seen = Set<String>()
        var cards: [Element] = []
        for root in roots {
            for card in root.q(".card.mb-30, .card") {
                let hasTitle = card.q1("h5.card-title a[href], h5 a[href*='/detail/']") != nil
                if !hasTitle { continue }
                let key = card.outerT()
                if seen.insert(key).inserted { cards.append(card) }
            }
        }
        return cards
    }

    private static func positionalHomeRoot(_ doc: Document, index: Int) -> Element? {
        let selector = "html > body > div:nth-of-type(3) > section > div > div:nth-of-type(1) > div:nth-of-type(\(index))"
        return doc.q1(selector)
    }

    static func parseHome(_ html: String, baseURL: String) throws -> HomeData {
        guard let doc = parseDocument(html, baseURL: baseURL) else { throw EsjError.parse("主页解析失败") }
        var home = HomeData()

        func cards(for markerIndex: Int, r18: Bool) -> [NovelCard] {
            let spec = homeSectionMarkers[markerIndex]
            var seen = Set<String>()
            var result: [NovelCard] = []
            for element in selectHomeSectionCards(doc, marker: spec.marker, index: spec.index) {
                guard let card = parseNovelCard(element, r18: spec.r18, layout: .home, baseURL: baseURL) else { continue }
                if seen.insert(card.url).inserted { result.append(card) }
            }
            return result
        }

        home.recentlyUpdateTranslated = cards(for: 0, r18: false)
        home.recentlyUpdateOriginal = cards(for: 1, r18: false)
        home.recentlyUpdateTranslatedR18 = cards(for: 2, r18: true)
        home.recentlyUpdateOriginalR18 = cards(for: 3, r18: true)
        home.recommendation = cards(for: 4, r18: false)

        if home.recentlyUpdateTranslated.isEmpty && home.recentlyUpdateOriginal.isEmpty &&
            home.recentlyUpdateTranslatedR18.isEmpty && home.recentlyUpdateOriginalR18.isEmpty &&
            home.recommendation.isEmpty {
            throw EsjError.parse("主页未找到小说卡片")
        }

        home.weeklyPopular = doc.q(".widget-categories-hot li").prefix(10).enumerated().compactMap { index, item in
            guard let link = item.q1("a[href*='/detail/']") else { return nil }
            let name = link.txt()
            let url = link.attrT("href")
            if name.isEmpty || url.isEmpty { return nil }
            let weeklyViews = parseOptionalCardCount(item.q1("span")?.txt()) ?? 0
            return WeeklyPopular(
                rank: index + 1,
                weeklyViews: weeklyViews,
                name: name,
                url: url,
                views: weeklyViews
            )
        }
        return home
    }

    static func parseWeeklyUpdates(_ html: String, baseURL: String) throws -> [WeeklyUpdateDay] {
        guard let doc = parseDocument(html, baseURL: baseURL) else { throw EsjError.parse("更新页解析失败") }
        let dateRegex = isoDateRegex
        var tabs: [(date: String, id: String)] = []
        var seenDates = Set<String>()
        for tab in doc.q("a[href^='#tab']") {
            let text = tab.txt()
            let ns = text as NSString
            guard let match = dateRegex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { continue }
            let date = ns.substring(with: match.range)
            let target = tab.attrT("href").replacingOccurrences(of: "#", with: "")
            if target.isEmpty || seenDates.contains(date) { continue }
            seenDates.insert(date)
            tabs.append((date, target))
        }
        var days: [WeeklyUpdateDay] = []
        for tab in tabs {
            guard let pane = doc.byId(tab.id) else { continue }
            var seenURLs = Set<String>()
            var novels: [NovelCard] = []
            for card in pane.q(".card") {
                if card.q1("a[href*='/detail/']") == nil { continue }
                guard let parsed = parseNovelCard(card, r18: false, layout: .home, baseURL: baseURL) else { continue }
                if parsed.name.isEmpty || parsed.url.isEmpty { continue }
                if seenURLs.insert(parsed.url).inserted { novels.append(parsed) }
            }
            days.append(WeeklyUpdateDay(date: tab.date, novels: novels))
        }
        if days.isEmpty { throw EsjError.parse("更新页没有可识别的日期标签") }
        return days.sorted { $0.date > $1.date }
    }

    // MARK: - Lists

    static func parseListPage(_ html: String, baseURL: String) throws -> (cards: [NovelCard], totalPages: Int) {
        guard let doc = parseDocument(html, baseURL: baseURL) else { throw EsjError.parse("列表解析失败") }
        let elements = doc.q(".card.mb-30").filter { $0.q1("h5.card-title a[href], h5 a[href*='/detail/']") != nil }
        var seen = Set<String>()
        var cards: [NovelCard] = []
        for element in elements {
            guard let card = parseNovelCard(element, r18: false, layout: .list, baseURL: baseURL) else { continue }
            if seen.insert(card.url).inserted { cards.append(card) }
        }
        let pages = pageCount(doc)
        return (cards, pages)
    }

    static func pageCount(_ doc: Document) -> Int {
        for script in doc.q("script") {
            let content = script.htmlT()
            if let raw = firstMatch(in: content, pattern: "total:\\s*([0-9]+)"), let value = Int(raw) {
                return max(value, 1)
            }
        }
        return 1
    }

    // MARK: - Detail

    static func parseNovelDetail(_ html: String, url: String, fallbackName: String) throws -> NovelDetail {
        guard let doc = parseDocument(html, baseURL: url) else { throw EsjError.parse("详情解析失败") }
        let cover = coverURL(fromImage: doc.q1(".product-gallery img, .book-detail img"), baseURL: url)
        let views = Int((doc.q1("#vtimes, .book-detail [data-field='views'], .book-detail .book-views")?.txt() ?? "0").filter { $0.isNumber }) ?? 0
        let likes = Int((doc.q1("#favorite, .book-detail [data-field='likes'], .book-detail .book-likes")?.txt() ?? "0").filter { $0.isNumber }) ?? 0
        let words = Int((doc.q1("#txt, .book-detail [data-field='words'], .book-detail .book-words")?.txt() ?? "0").filter { $0.isNumber }) ?? 0
        let detailInfo = doc.q1(".book-detail")
        let resolvedName = nonEmptyString(detailInfo?.q1("h2")?.txt()) ?? fallbackName
        let type = stripDetailLabel(detailInfo?.q1("ul li[data-field='type'], ul li")?.txt() ?? "")
        let author = detailInfo?.q1("ul li a[href^='/tags/'], a[href^='/tags/']")?.txt() ?? ""
        let forumRaw = doc.q1(".book-detail a.btn-forum, a.btn-forum, .book-detail a[href*='/forum/'][href$='/']")?.attrT("href") ?? ""
        let forumURL = forumRaw.isEmpty ? "" : EsjzoneURL.resolve(forumRaw, base: url)
        let updatedAt = extractUpdatedAt(detailInfo ?? doc.body())
        var seenTags = Set<String>()
        var tags: [String] = []
        for tag in doc.q(".widget-tags a, .widget-tags a.tag, a.tag[href*='/tags/'], .book-detail .tags a, .book-tags a, .tags a, [data-tags] a") {
            let text = tag.txt()
            if !text.isEmpty && seenTags.insert(text).inserted { tags.append(text) }
        }
        let favoriteText = doc.q1("button.btn-favorite")?.txt() ?? ""
        let isFavorite = favoriteText == "已收藏"

        let descriptionElement = doc.q1(".book-description, #description, .description, [data-description]")
        var descriptionBlocks: [ReaderBlock] = []
        var descriptionText = ""
        if let element = descriptionElement {
            descriptionBlocks = ContentParser.parseBlocks(from: element, baseURL: url)
            descriptionText = descriptionBlocks.compactMap { block -> String? in
                guard block.kind == .paragraph else { return nil }
                let text = block.parts.map { $0.text }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            }.joined(separator: "\n")
            descriptionText = descriptionText.replacingOccurrences(of: "^(?:小说|小說)(?:web版)?(?:简介|簡介)[:：]\\s*", with: "", options: .regularExpression)
        }

        let sections = parseTOC(doc.q1("#integration"), baseURL: url)
        let comments = parseComments(doc, baseURL: url)
        let ratingRaw = doc.q1(".text-center > div, .rating-value, .book-rating")?.txt() ?? ""
        let rating = Double(firstMatch(in: ratingRaw, pattern: "([0-9]+(?:\\.[0-9]+)?)") ?? "")
        let parsedCommentCount = parseOptionalCardCount(doc.q1(".icon-message-square")?.parentEl()?.txt())
        let commentCount = max(parsedCommentCount ?? 0, comments.count)

        return NovelDetail(
            name: resolvedName,
            url: url,
            coverUrl: cover,
            views: views,
            likes: likes,
            words: words,
            type: type,
            author: author,
            forumUrl: forumURL,
            tags: tags,
            isAdult: tags.contains { $0.lowercased() == "r18" },
            isFavorite: isFavorite,
            descriptionHTML: descriptionElement?.htmlT() ?? "",
            descriptionText: descriptionText,
            descriptionBlocks: descriptionBlocks,
            sections: sections,
            updatedAt: updatedAt,
            sourceUrl: nil,
            comments: comments,
            commentCount: commentCount,
            rating: rating
        )
    }

    static func stripDetailLabel(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[^：:]+[：:]\\s*", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func extractUpdatedAt(_ element: Element?) -> String? {
        guard let element = element else { return nil }
        let text = element.txt().replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        if let raw = firstMatch(in: text, pattern: "(?:更新日期|更新日|最后更新|最後更新|更新)\\s*[：:]?\\s*(\\d{4}[-/.]\\d{1,2}[-/.]\\d{1,2}(?:\\s+\\d{1,2}:\\d{2}(?::\\d{2})?)?)") {
            return raw
        }
        if let time = element.q1("time[datetime], [data-updated-at]") {
            let dt = time.attrT("datetime")
            if !dt.isEmpty { return dt }
            let data = time.attrT("data-updated-at")
            if !data.isEmpty { return data }
            let t = time.txt()
            if !t.isEmpty { return t }
        }
        return firstMatch(in: text, pattern: "\\d{4}[-/.]\\d{1,2}[-/.]\\d{1,2}(?:\\s+\\d{1,2}:\\d{2}(?::\\d{2})?)?")
    }

    // MARK: - TOC

    static func parseTOC(_ root: Element?, baseURL: String) -> [TocSection] {
        guard let root = root else { return [] }
        var sections: [TocSection] = []
        var loose: [Chapter] = []
        var looseTitle: String? = nil

        func chapter(from anchor: Element) -> Chapter? {
            let href = anchor.attrT("href")
            if href.isEmpty { return nil }
            let lower = href.lowercased()
            let hasDataTitle = anchor.hasAttr("data-title")
            if !hasDataTitle && !lower.contains("/forum/") { return nil }
            let dataTitle = anchor.attrT("data-title")
            let title = !dataTitle.isEmpty ? dataTitle : (nonEmptyString(anchor.q1("p")?.txt()) ?? anchor.txt())
            if title.isEmpty { return nil }
            let isHistory = anchor.hasClass("active") || anchor.q1(".active") != nil
            let resolved = EsjzoneURL.resolve(href, base: baseURL)
            return Chapter(name: title, url: resolved.isEmpty ? href : resolved, isHistory: isHistory)
        }

        func collectChapters(_ element: Element) -> [Chapter] {
            var result: [Chapter] = []
            for child in element.childrenArray() {
                let tag = child.tagLower()
                if tag == "a" {
                    if let c = chapter(from: child) { result.append(c) }
                } else if tag == "details" {
                    for sub in child.childrenArray() where sub.tagLower() != "summary" {
                        if sub.tagLower() == "a" {
                            if let c = chapter(from: sub) { result.append(c) }
                        } else {
                            result.append(contentsOf: collectChapters(sub))
                        }
                    }
                } else if ["summary", "button", "script", "style"].contains(tag) {
                    continue
                } else {
                    result.append(contentsOf: collectChapters(child))
                }
            }
            return result
        }

        func flushLoose() {
            guard !loose.isEmpty else { return }
            sections.append(TocSection(
                id: "section-\(sections.count)-\(loose.first?.url ?? "")",
                title: looseTitle,
                chapters: loose,
                initiallyExpanded: false
            ))
            loose = []
            looseTitle = nil
        }

        func walk(_ element: Element) {
            for child in element.childrenArray() {
                let tag = child.tagLower()
                if tag == "details" {
                    flushLoose()
                    let title = child.childrenArray().first(where: { $0.tagLower() == "summary" })?.txt() ?? ""
                    var chapters: [Chapter] = []
                    for sub in child.childrenArray() where sub.tagLower() != "summary" {
                        if sub.tagLower() == "a" {
                            if let c = chapter(from: sub) { chapters.append(c) }
                        } else {
                            chapters.append(contentsOf: collectChapters(sub))
                        }
                    }
                    if !chapters.isEmpty || child.q1("details") != nil {
                        sections.append(TocSection(
                            id: "section-\(sections.count)-\(chapters.first?.url ?? title)",
                            title: title.isEmpty ? nil : title,
                            chapters: chapters,
                            initiallyExpanded: child.hasAttr("open")
                        ))
                    }
                } else if tag == "a" {
                    if let c = chapter(from: child) { loose.append(c) }
                } else if ["summary", "button", "script", "style"].contains(tag) {
                    continue
                } else if tag == "p" && child.q1("a[href], details") == nil {
                    let text = child.txt()
                    if !text.isEmpty {
                        flushLoose()
                        looseTitle = text
                    }
                } else {
                    walk(child)
                }
            }
        }

        walk(root)
        flushLoose()
        return sections
    }

    // MARK: - Chapter

    static func isPasswordGate(_ element: Element) -> Bool {
        guard element.q1("#oops") != nil, element.q1(".btn-send-pw") != nil else { return false }
        guard let pw = element.q1("#pw") else { return false }
        return pw.attrT("name") == "pw"
    }

    static func selectChapterContent(_ doc: Document) -> Element? {
        let all = doc.q(".forum-content").filter { element in
            if element.hasClass("comments-section") || element.hasClass("comment") { return false }
            return !element.parents().contains { $0.hasClass("comments-section") || $0.hasClass("comment") }
        }
        let preferred = all.filter { $0.hasClass("mt-3") }
        let use = preferred.isEmpty ? all : preferred
        let topLevel = use.filter { candidate in
            !candidate.parents().contains { parent in use.contains { $0 === parent } }
        }
        if topLevel.count == 1 { return topLevel[0] }
        if let gate = topLevel.first(where: { isPasswordGate($0) }) { return gate }
        func score(_ element: Element) -> Int {
            let chars = element.txt().filter { !$0.isWhitespace }.count
            let images = element.q("img").filter { !resolveImageURL($0, baseURL: "").isEmpty }.count
            return chars + images * 200
        }
        return topLevel.max { score($0) < score($1) }
    }

    static func isPasswordProtectedChapter(_ doc: Document) -> Bool {
        guard let content = selectChapterContent(doc) else { return false }
        return isPasswordGate(content)
    }

    static func parseChapter(_ html: String, chapter: Chapter, url: String) throws -> ChapterContent {
        try parseChapterWithFont(html, chapter: chapter, url: url).content
    }

    static func parseChapterWithFont(
        _ html: String,
        chapter: Chapter,
        url: String,
        extraHTML: String? = nil
    ) throws -> (content: ChapterContent, font: MappingFontSpec?) {
        guard let doc = parseDocument(html, baseURL: url) else { throw EsjError.parse("章节解析失败") }
        if isPasswordProtectedChapter(doc) { throw EsjError.passwordRequired }
        guard let contentElement = selectChapterContent(doc) else { throw EsjError.emptyContent }
        let hiddenRemoved = ContentParser.stripHiddenElements(from: contentElement)
        let flexBlocks = ContentParser.flexOrderBlockCount(in: contentElement)
        if hiddenRemoved > 0 || flexBlocks > 0 {
            Diagnostics.log("Chapter", "stripped hidden elements=\(hiddenRemoved) flexBlocks=\(flexBlocks) url=\(url)")
        }
        if flexBlocks > 0 {
            Diagnostics.log("Chapter", "flexSample \(ContentParser.describeFlexParagraphs(in: contentElement))")
        }
        let blocks = ContentParser.parseBlocks(from: contentElement, baseURL: url)
        if blocks.isEmpty { throw EsjError.emptyContent }
        let previous = parseChapterNav(doc.q1("a.btn-prev, a[rel='prev'], a[data-direction='previous']"), baseURL: url)
        let next = parseChapterNav(doc.q1("a.btn-next, a[rel='next'], a[data-direction='next']"), baseURL: url)
        let likeButton = doc.q1(".btn-likes")
        let likes = parseOptionalCardCount(likeButton?.txt()) ?? 0
        let isLiked = likeButton?.hasClass("btn-warning") == true || likeButton?.hasClass("active") == true
        let content = ChapterContent(
            title: chapter.name,
            url: url,
            blocks: blocks,
            contentHTML: contentElement.htmlT(),
            previous: previous,
            next: next,
            source: .esj,
            likes: likes,
            isLiked: isLiked,
            comments: parseComments(doc, baseURL: url)
        )
        let font = MappingFontExtractor.extract(content: contentElement, doc: doc, extraHTML: extraHTML)
        return (content, font)
    }

    static func parseChapterNav(_ element: Element?, baseURL: String) -> Chapter? {
        guard let element = element else { return nil }
        if element.hasClass("disabled") { return nil }
        let href = element.attrT("href")
        if href.isEmpty || href == "#" || href.lowercased().hasPrefix("javascript:") { return nil }
        let resolved = EsjzoneURL.resolve(href, base: baseURL)
        if resolved.isEmpty { return nil }
        let title = element.attrT("data-title").isEmpty ? element.txt() : element.attrT("data-title")
        return Chapter(name: title, url: resolved, isHistory: false)
    }

    // MARK: - Comments

    static func parseComments(_ doc: Document, baseURL: String) -> [Comment] {
        let sections = doc.q(".comments-section, [class*=comments-page-], section.comment-list, #comments")
        var elements = sections.flatMap { $0.q(".comment") }
        if elements.isEmpty { elements = doc.q(".comment") }
        var seen = Set<String>()
        var comments: [Comment] = []
        for element in elements {
            let content = element.q1(".comment-text, .comment-content")
            let author = element.q1(".comment-header a[href*='/my/profile'], .comment-title a[href*='/my/profile']")
                ?? element.q1(".comment-header a, .comment-title a")
            let authorURL = nonEmptyString(author?.absURL("href"))
            let avatar = element.q1(".comment-author-ava .lazyload-author-ava, .comment-header img, .comment-title img, .comment-author img, img.avatar, [data-avatar], .lazyload-author-ava")
            let avatarURL = resolveCommentImageURL(avatar, baseURL: baseURL)
            let contentText = content?.txt() ?? ""
            let quoted = nonEmptyString(element.q1(".comment-body > blockquote")?.txt())
            func ownedButton(_ selector: String) -> Element? {
                for candidate in element.q(selector) {
                    var ancestor = candidate.parentEl()
                    var belongs = true
                    while let node = ancestor, node !== element {
                        if node.hasClassT("comment") {
                            belongs = false
                            break
                        }
                        ancestor = node.parentEl()
                    }
                    if belongs { return candidate }
                }
                return nil
            }
            let delBtn = ownedButton(".forum_del, a[class*='forum_del'], [class*='forum_del']")
            let reportBtn = ownedButton(".forum_report, a[class*='forum_report']")
            let replyBtn = ownedButton(".forum_reply, a[class*='forum_reply']")
            let replyParam = nonEmptyString(replyBtn?.attrT("data-comment")) ?? nonEmptyString(replyBtn?.attrT("data-id"))
            let rawID = element.id().replacingOccurrences(of: "comment-", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            var cleanID = nonEmptyString(delBtn?.attrT("data-comment")) ?? ""
            if cleanID.isEmpty { cleanID = rawID }
            if cleanID.isEmpty { cleanID = nonEmptyString(reportBtn?.attrT("data-comment")) ?? "" }
            if cleanID.isEmpty, let replyParam = replyParam, let first = replyParam.split(separator: "-").first {
                cleanID = String(first)
            }
            let id = cleanID.isEmpty ? "\(abs(contentText.hashValue))-\(comments.count)" : cleanID
            if !seen.insert(id).inserted { continue }
            let authorName = nonEmptyString(element.q1(".comment-header .comment-title")?.txt()) ?? nonEmptyString(author?.txt())
            let floor = nonEmptyString(element.q1(".comment-floor")?.txt())
            let createdAt = resolveCommentTimestamp(element)
            var authorUid = EsjzoneURL.uid(fromProfileURL: authorURL)
            if authorUid == nil {
                let avatarProfile = element.q1(".comment-author-ava a[href*='/my/profile']")?.absURL("href")
                authorUid = EsjzoneURL.uid(fromProfileURL: avatarProfile)
            }
            if authorUid == nil, let replyParam = replyParam, replyParam.contains("-") {
                authorUid = replyParam.split(separator: "-").last.map(String.init)
            }
            if authorUid == nil {
                let modalBtn = ownedButton(".comment-title .btn-load-modal-data, .comment-header .btn-load-modal-data, .btn-load-modal-data")
                if modalBtn?.attrT("data-path") == "profile" {
                    authorUid = nonEmptyString(modalBtn?.attrT("data-id"))
                }
            }
            let deleteType = nonEmptyString(delBtn?.attrT("data-type"))
            comments.append(Comment(
                id: id,
                authorName: authorName,
                authorAvatarUrl: avatarURL,
                authorUrl: authorURL,
                floor: floor,
                createdAt: createdAt,
                contentText: contentText,
                quotedContentText: quoted,
                authorUid: authorUid,
                replyParam: replyParam,
                canDelete: delBtn != nil,
                canReply: replyBtn != nil || replyParam != nil,
                deleteType: deleteType
            ))
        }
        return comments
    }

    private static func resolveCommentImageURL(_ image: Element?, baseURL: String) -> String? {
        guard let image = image else { return nil }
        let attributes = ["data-src", "data-original", "data-lazy-src", "data-original-src", "data-avatar", "data-url", "srcset", "src"]
        for attribute in attributes {
            var raw = image.attrT(attribute)
            if raw.isEmpty { continue }
            raw = raw.components(separatedBy: ",").first ?? raw
            raw = raw.components(separatedBy: " ").first ?? raw
            raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty { continue }
            let resolved = EsjzoneURL.resolveImageURL(raw, baseURL: baseURL)
            if !resolved.isEmpty { return resolved }
        }
        let style = image.attrT("style")
        if let raw = firstMatch(in: style, pattern: "url\\(\\s*['\"]?([^'\"\\)]+)") {
            let resolved = EsjzoneURL.resolveImageURL(raw, baseURL: baseURL)
            if !resolved.isEmpty { return resolved }
        }
        return nil
    }

    private static func resolveCommentTimestamp(_ element: Element) -> String? {
        let candidates = element.q("time[datetime], [datetime], [data-time], .comment-date, .comment-meta:not(.comment-floor)")
        let timestampRegex = commentTimestampRegex
        var firstNonBlank: String? = nil
        for candidate in candidates {
            let values = [candidate.attrT("datetime"), candidate.attrT("data-time")].filter { !$0.isEmpty }
            let visible = candidate.txt()
            let all = values + (visible.isEmpty ? [] : [visible])
            for raw in all where !raw.isEmpty {
                if firstNonBlank == nil { firstNonBlank = raw }
                let ns = raw as NSString
                if let match = timestampRegex.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) {
                    return ns.substring(with: match.range)
                }
            }
        }
        return firstNonBlank
    }

    // MARK: - Profile

    static func parseProfile(_ html: String, baseURL: String) -> UserProfile {
        guard let doc = parseDocument(html, baseURL: baseURL) else {
            return UserProfile(name: "User")
        }
        let name = nonEmptyString(doc.q1("input[name='nickname']")?.attrT("value"))
            ?? nonEmptyString(doc.q1(".member-info h4, aside h4, form.form-edit h4, .profile-username, [data-profile-username]")?.txt())
            ?? "User"
        let avatarElement = doc.q1(".member-info .avatar-photo, .user-info .user-avatar img, .user-avatar img, aside img, .profile-avatar, [data-profile-avatar], img[data-avatar]")
        var avatarRaw = avatarElement?.attrT("data-src") ?? ""
        if avatarRaw.isEmpty { avatarRaw = avatarElement?.attrT("src") ?? "" }
        if avatarRaw.contains("nophoto") || avatarRaw.contains("empty.jpg") { avatarRaw = "" }
        let avatarURL = avatarRaw.isEmpty ? "" : EsjzoneURL.resolveImageURL(avatarRaw, baseURL: baseURL)

        var cardTexts: [String] = []
        for element in doc.q(".member-info, .user-info, .profile-card, .profile-summary, [data-profile-card], aside") {
            let text = element.txt()
            if !text.isEmpty { cardTexts.append(text) }
        }
        if let body = doc.body() {
            let text = body.txt()
            if !text.isEmpty { cardTexts.append(text) }
        }

        var exp: Int? = nil
        for text in cardTexts {
            if let raw = firstMatch(in: text, pattern: "(?i)(?<![\\d\\w])([\\d,]+)\\s*(?:exp|經驗值|经验值)") {
                exp = Int(raw.replacingOccurrences(of: ",", with: ""))
                if exp != nil { break }
            }
        }

        var level: String? = nonEmptyString(doc.q1(".profile-level, [data-profile-level], [data-level], .user-level")?.txt())
        let levelLabel = doc.q1(".member-info .info-label, .info-label")
        if level == nil, let label = levelLabel {
            var title = label.attrT("data-original-title")
            if title.isEmpty { title = label.attrT("title") }
            if !title.isEmpty, let raw = firstMatch(in: title, pattern: "([^：:]+)[：:]") {
                level = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if level == nil {
            for text in cardTexts {
                if let raw = firstMatch(in: text, pattern: "(?i)([A-Za-z]{1,4}\\s*[級级]\\s*(?:Lv\\.?\\s*\\d+|Max)|\\d+\\s*[級级])") {
                    level = raw.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
                    break
                }
            }
        }

        var registerDate: String? = nil
        for span in doc.q("div.user-data > span, .user-data span") {
            let text = span.txt()
            if text.range(of: "^\\s*(?:註冊|注册)日期\\s*[：:]?\\s*", options: .regularExpression) != nil {
                registerDate = text.replacingOccurrences(of: "^\\s*(?:註冊|注册)日期\\s*[：:]?\\s*", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if registerDate?.isEmpty == true { registerDate = nil }
                if registerDate != nil { break }
            }
        }
        if registerDate == nil, let text = firstMatch(in: cardTexts.first ?? "", pattern: "(?:註冊|注册)日期\\s*[：:]?\\s*(\\d{4}-\\d{2}-\\d{2})") {
            registerDate = text
        }

        var expRequired: Int? = nil
        for label in doc.q("div.user-cover .info-label, .user-cover .info-label, .member-info .info-label, .info-label") {
            let candidates = [label.attrT("data-original-title"), label.attrT("title"), label.attrT("data-bs-original-title")]
            for raw in candidates where !raw.isEmpty {
                if let value = firstMatch(in: raw, pattern: "([\\d,]+)\\s*/\\s*([\\d,]+)", group: 2) {
                    if let number = Int(value.replacingOccurrences(of: ",", with: "")), number > 0 {
                        expRequired = number
                        break
                    }
                }
            }
            if expRequired != nil { break }
        }

        let profileHref = doc.q1("a.url, a[href*='profile?uid='], a[href*='/my/profile?uid=']")?.absURL("href")
        let uid = EsjzoneURL.uid(fromProfileURL: profileHref)
            ?? firstMatch(in: doc.q1(".member-info .url, .url")?.txt() ?? "", pattern: "uid=(\\d+)")
        let bio = nonEmptyString(doc.q1(".member-info .profile-bio, .profile-bio, .member-info p, .fr-view")?.txt())

        return UserProfile(
            name: name,
            avatarUrl: avatarURL,
            exp: exp,
            level: level,
            registerDate: registerDate,
            expRequired: expRequired,
            uid: uid,
            bio: bio
        )
    }

    static func hasProfileMarker(_ html: String, baseURL: String) -> Bool {
        guard let doc = parseDocument(html, baseURL: baseURL) else { return false }
        return doc.q1("aside h4, form.form-edit h4, .profile-username, [data-profile-username]")?.txt().isEmpty == false
    }

    // MARK: - Favorites

    static func parseFavoritePage(_ html: String, url: String) throws -> (items: [CloudFavorite], totalPages: Int) {
        guard let doc = parseDocument(html, baseURL: url) else { throw EsjError.parse("收藏页解析失败") }
        var items: [CloudFavorite] = []
        for row in doc.q("table.table tr") {
            guard let link = row.q1(".product-title > a, h5 a[href^='/detail/']") else { continue }
            let href = link.attrT("href")
            let title = link.txt()
            if href.isEmpty || title.isEmpty { continue }
            let episodes = row.q(".book-ep > div")
            let latest = episodes.first
            let watched = episodes.count > 1 ? episodes[1] : nil
            var latestTitle = latest?.txt() ?? ""
            for prefix in ["最新：", "最新:"] where latestTitle.hasPrefix(prefix) {
                latestTitle.removeFirst(prefix.count)
            }
            var watchedTitle = watched?.txt() ?? ""
            for prefix in ["最後觀看：", "最后观看："] where watchedTitle.hasPrefix(prefix) {
                watchedTitle.removeFirst(prefix.count)
            }
            var updatedAt = row.q1(".book-update")?.txt() ?? ""
            for prefix in ["更新日期：", "更新日期:"] where updatedAt.hasPrefix(prefix) {
                updatedAt.removeFirst(prefix.count)
            }
            items.append(CloudFavorite(
                title: title,
                url: EsjzoneURL.resolve(href, base: url),
                latestTitle: latestTitle.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty,
                latestUrl: nonEmptyString(latest?.q1("a")?.attrT("href")).map { EsjzoneURL.resolve($0, base: url) },
                lastViewedTitle: watchedTitle.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty,
                updatedAt: updatedAt.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
            ))
        }
        if items.isEmpty && !html.lowercased().contains("my/favorite") && doc.q("table").isEmpty {
            throw EsjError.parse("收藏页缺少必要标记")
        }
        return (items, pageCount(doc))
    }

    // MARK: - Cloud history

    static func parseHistoryPage(_ html: String, baseURL: String) -> [CloudHistory] {
        guard let doc = parseDocument(html, baseURL: baseURL) else { return [] }
        var items: [CloudHistory] = []
        var seen = Set<String>()
        for row in doc.q("table.table tr, tr.view-log") {
            let vid = nonEmptyString(row.q1(".view-del[data-id]")?.attrT("data-id"))
                ?? (row.id().hasPrefix("view_") ? String(row.id().dropFirst(5)) : "")
            guard let novelLink = row.q1(".view-log h5 a[href*='/detail/'], h5 a[href*='/detail/']"),
                  let chapterLink = row.q1(".book-ep a[href*='/forum/'], a[href*='/forum/']") else { continue }
            let novelURL = EsjzoneURL.resolve(novelLink.attrT("href"), base: baseURL)
            let chapterURL = EsjzoneURL.resolve(chapterLink.attrT("href"), base: baseURL)
            let key = novelURL + "|" + chapterURL
            if !seen.insert(key).inserted { continue }
            items.append(CloudHistory(
                vid: vid,
                novelTitle: novelLink.txt(),
                novelUrl: novelURL,
                chapterTitle: chapterLink.txt(),
                chapterUrl: chapterURL
            ))
        }
        return items
    }

    // MARK: - System messages

    static func parseSystemMessages(_ html: String, baseURL: String) -> [SystemMessage] {
        guard let doc = parseDocument(html, baseURL: baseURL) else { return [] }
        var rows = doc.q("div.col-lg-8 div.table-responsive table.table > tbody > tr")
        if rows.isEmpty { rows = doc.q("table.table > tbody > tr") }
        var items: [SystemMessage] = []
        for row in rows {
            guard let title = nonEmptyString(row.q1("td > h5.product-title, h5.product-title")?.txt()) else { continue }
            let date = (row.q1("div.book-ep > span") ?? row.q1("div.book-ep"))?.txt() ?? ""
            items.append(SystemMessage(title: title, date: date))
        }
        return items
    }

    // MARK: - Profile edit

    static func stringValue(_ raw: Any?) -> String {
        if let value = raw as? String { return value }
        if let value = raw as? NSNumber { return value.stringValue }
        if let value = raw as? Int { return String(value) }
        if let value = raw as? Double { return String(value) }
        return raw.map { "\($0)" } ?? ""
    }

    private static func inputValue(_ doc: Document, name: String) -> String {
        guard let input = doc.q1("input[name='\(name)'], textarea[name='\(name)']") else { return "" }
        let value = input.attrT("value")
        if !value.isEmpty { return value }
        return input.txt()
    }

    private static func selectState(_ doc: Document, name: String, fallback: String) -> (value: String, options: [ProfileFormOption]) {
        guard let select = doc.q1("select[name='\(name)']") else { return (fallback, []) }
        var options: [ProfileFormOption] = []
        var selected = ""
        for option in select.q("option") {
            let value = option.attrT("value")
            let label = option.txt()
            if value.isEmpty && label.isEmpty { continue }
            let resolvedValue = value.isEmpty ? label : value
            options.append(ProfileFormOption(value: resolvedValue, label: label.isEmpty ? resolvedValue : label))
            if option.hasAttr("selected") { selected = resolvedValue }
        }
        if selected.isEmpty { selected = options.first?.value ?? fallback }
        return (selected, options)
    }

    static func parseProfileEdit(_ html: String, baseURL: String) -> ProfileEditData {
        guard let doc = parseDocument(html, baseURL: baseURL) else { return ProfileEditData() }
        let nickname = inputValue(doc, name: "nickname")
        let oldNick = inputValue(doc, name: "old_nick")
        var email = inputValue(doc, name: "email")
        if email.isEmpty { email = doc.q1("#reg-email")?.attrT("value") ?? "" }
        let avatarElement = doc.q1(".user-info .user-avatar img, .user-avatar img, .edit-avatar + img, .member-info .avatar-photo")
        var avatarRaw = avatarElement?.attrT("data-src") ?? ""
        if avatarRaw.isEmpty { avatarRaw = avatarElement?.attrT("src") ?? "" }
        if avatarRaw.contains("nophoto") || avatarRaw.contains("empty.jpg") { avatarRaw = "" }
        let avatarURL = avatarRaw.isEmpty ? "" : EsjzoneURL.resolveImageURL(avatarRaw, baseURL: baseURL)
        let age = selectState(doc, name: "age", fallback: "0")
        let openMsg = selectState(doc, name: "open_msg", fallback: "1")
        let displayPost = selectState(doc, name: "display_post", fallback: "1")
        let blacklist = inputValue(doc, name: "blacklist")
        let rmlist = inputValue(doc, name: "rmlist")
        var bio = inputValue(doc, name: "content")
        if bio.isEmpty { bio = doc.q1("#form-edit .fr-view, .fr-view")?.txt() ?? "" }
        let metaTitle = doc.q1("meta[property='og:title']")?.attrT("content") ?? ""
        let headerName = doc.q1(".user-info h4, .member-info h4")?.txt() ?? ""
        let resolvedName = nickname.isEmpty ? (metaTitle.isEmpty ? headerName : metaTitle) : nickname
        return ProfileEditData(
            nickname: resolvedName,
            oldNick: oldNick.isEmpty ? resolvedName : oldNick,
            email: email,
            avatarUrl: avatarURL,
            age: age.value,
            openMsg: openMsg.value,
            displayPost: displayPost.value,
            blacklist: blacklist,
            rmlist: rmlist,
            bio: bio,
            ageOptions: age.options,
            openMsgOptions: openMsg.options,
            displayPostOptions: displayPost.options
        )
    }

    // MARK: - Account lists / messages

    private static func mainAccountRoot(_ doc: Document) -> Element? {
        for column in doc.q(".col-lg-8, .col-xl-9, .col-md-8, .col-md-9") {
            if column.q1("nav.list-group, .user-info-wrapper") == nil { return column }
        }
        return doc.body()
    }

    private static func isSidebarNode(_ element: Element) -> Bool {
        var current: Element? = element
        while let node = current {
            let tag = node.tagLower()
            let cls = node.attrT("class")
            if tag == "nav" || tag == "header" || tag == "footer" || tag == "aside" ||
                cls.contains("user-info-wrapper") || cls.contains("offcanvas-container") ||
                cls.contains("site-menu") || node.id() == "mobile-menu" {
                return true
            }
            current = node.parentEl()
        }
        return false
    }

    private static func dateString(in text: String) -> String {
        firstMatch(in: text, pattern: "(\\d{4}-\\d{2}-\\d{2}(?:\\s+\\d{2}:\\d{2}(?::\\d{2})?)?)") ?? ""
    }

    static func parseAccountItems(_ html: String, baseURL: String) -> [AccountListItem] {
        guard let doc = parseDocument(html, baseURL: baseURL) else { return [] }
        let root: Element = mainAccountRoot(doc) ?? doc
        var items: [AccountListItem] = []
        var seen = Set<String>()
        for row in root.q("table tbody tr, table tr") {
            if isSidebarNode(row) || row.q1("th") != nil { continue }
            let modalBtn = row.q1(".btn-load-modal-data")
            let modalPath = modalBtn?.attrT("data-path") ?? ""
            let modalId = modalBtn?.attrT("data-id") ?? ""
            var primaryLink: Element? = nil
            for link in row.q("a") {
                let text = link.txt()
                let href = link.attrT("href")
                if text.isEmpty || text == "删除" || text == "檢舉" || text == "检举" { continue }
                if href.contains("/detail/") || href.contains("/forum/") || link.hasClassT("btn-load-modal-data") {
                    primaryLink = link
                    break
                }
                if primaryLink == nil { primaryLink = link }
            }
            let cellTexts = row.q("td").map { $0.txt() }.filter { !$0.isEmpty }
            var title = primaryLink?.txt() ?? ""
            if title.isEmpty { title = cellTexts.first ?? "" }
            if title.isEmpty { title = modalBtn?.txt() ?? "" }
            if title.isEmpty { title = row.q1("h5, h6, strong, b")?.txt() ?? "" }
            if title.isEmpty { continue }
            let fullText = row.txt()
            let date = dateString(in: fullText)
            if title == "查看" || title == "檢視" || title == "讀取" || title == "回覆" {
                if let ct = cellTexts.first(where: { $0 != date && $0 != "查看" && $0 != "檢視" && $0 != "刪除" }) {
                    title = ct
                }
            }
            if title.isEmpty || (title.contains("標題") && (title.contains("狀態") || title.contains("時間") || title.contains("日期"))) { continue }
            var subtitleParts: [String] = []
            for ct in cellTexts {
                if ct == title || ct == date || ct == "查看" || ct == "檢視" || ct == "刪除" { continue }
                let cleaned = ct.replacingOccurrences(of: date, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty && cleaned != title { subtitleParts.append(cleaned) }
            }
            var href = primaryLink?.attrT("href") ?? ""
            if href.hasPrefix("javascript:") || href == "#" { href = "" }
            let fullURL = href.isEmpty ? "" : EsjzoneURL.resolve(href, base: baseURL)
            let avatarEl = row.q1("img")
            var avatarRaw = avatarEl?.attrT("data-src") ?? ""
            if avatarRaw.isEmpty { avatarRaw = avatarEl?.attrT("src") ?? "" }
            let cover = avatarRaw.contains("empty.jpg") ? "" : EsjzoneURL.resolveImageURL(avatarRaw, baseURL: baseURL)
            let extra: String
            if fullText.contains("已審核上線") || fullText.contains("已审核上线") {
                extra = "已审核上线"
            } else if fullText.contains("審核中") || fullText.contains("审核中") {
                extra = "审核中"
            } else if fullText.contains("未讀") || fullText.contains("未读") || row.q1(".badge-danger, .text-danger, .unread") != nil {
                extra = "未读"
            } else if modalPath == "load_msg" {
                extra = "点击查看对话"
            } else {
                extra = ""
            }
            let isUnread = extra == "未读" || ((try? row.classNames()) ?? []).contains("unread") || row.q1(".badge-danger, .badge-primary, .unread") != nil
            let key = "\(title)|\(modalId)|\(date)|\(fullURL)"
            if !seen.insert(key).inserted { continue }
            let targetUid = modalId.contains("-") ? (modalId.split(separator: "-").last.map(String.init) ?? "") : ""
            items.append(AccountListItem(
                title: title,
                subtitle: subtitleParts.joined(separator: " · "),
                extra: extra,
                date: date,
                url: fullURL,
                coverUrl: cover,
                isUnread: isUnread,
                chatDataId: modalPath == "load_msg" ? modalId : "",
                targetUid: targetUid
            ))
        }
        if items.isEmpty {
            for item in root.q(".btn-load-modal-data, .comment, .media, .list-group-item") {
                if isSidebarNode(item) { continue }
                let cls = item.attrT("class")
                let itemHref = item.attrT("href")
                if cls.contains("list-group-item") && (itemHref.contains("/my/profile") || itemHref.contains("/my/favorite") || itemHref.contains("/my/view") || itemHref.contains("/my/book") || itemHref.contains("/my/post") || itemHref.contains("/my/reply") || itemHref.contains("/my/message") || itemHref.contains("/my/record") || itemHref.contains("/my/sys") || itemHref.contains("/my/ticket") || itemHref.contains("/my/fixed")) { continue }
                let modalBtn: Element? = item.hasClassT("btn-load-modal-data") ? item : item.q1(".btn-load-modal-data")
                let modalPath = modalBtn?.attrT("data-path") ?? ""
                let modalId = modalBtn?.attrT("data-id") ?? ""
                let link: Element? = item.tagLower() == "a" ? item : item.q1("a")
                var rawHref = link?.attrT("href") ?? ""
                if rawHref.hasPrefix("javascript:") || rawHref == "#" { rawHref = "" }
                let rawText = item.txt()
                if rawText.isEmpty { continue }
                let date = dateString(in: rawText)
                var title = item.q1(".comment-title, .media-heading, h5, h6, strong, b")?.txt() ?? ""
                if title.isEmpty { title = link?.txt() ?? rawText.replacingOccurrences(of: date, with: "").trimmingCharacters(in: .whitespacesAndNewlines) }
                if title.isEmpty { continue }
                var subtitle = item.q1(".comment-body p, .comment-text, p")?.txt() ?? ""
                if subtitle == title { subtitle = "" }
                let avatarEl = item.q1(".lazyload-author-ava, .comment-author-ava img, img")
                var avatarRaw = avatarEl?.attrT("data-src") ?? ""
                if avatarRaw.isEmpty { avatarRaw = avatarEl?.attrT("src") ?? "" }
                let avatar = avatarRaw.contains("empty.jpg") ? "" : EsjzoneURL.resolveImageURL(avatarRaw, baseURL: baseURL)
                let fullURL = rawHref.isEmpty ? "" : EsjzoneURL.resolve(rawHref, base: baseURL)
                let isUnread = cls.contains("unread") || item.q1(".badge-danger, .badge-primary, .unread") != nil
                let key = "\(title)|\(modalId)|\(date)|\(fullURL)"
                if !seen.insert(key).inserted { continue }
                let targetUid = modalId.contains("-") ? (modalId.split(separator: "-").last.map(String.init) ?? "") : ""
                items.append(AccountListItem(
                    title: title,
                    subtitle: subtitle,
                    extra: modalPath == "load_msg" ? "点击查看对话" : "",
                    date: date,
                    url: fullURL,
                    coverUrl: avatar,
                    isUnread: isUnread,
                    chatDataId: modalPath == "load_msg" ? modalId : "",
                    targetUid: targetUid,
                    targetName: item.q1("#target")?.txt() ?? ""
                ))
            }
        }
        return items
    }

    static func parseMessageConversations(_ html: String, baseURL: String) -> [AccountListItem] {
        guard let doc = parseDocument(html, baseURL: baseURL) else { return [] }
        let root: Element = mainAccountRoot(doc) ?? doc
        var items: [AccountListItem] = []
        var seen = Set<String>()
        for element in root.q(".comment.chat-list-box, .chat-list-box") {
            if isSidebarNode(element) { continue }
            let chatDataId = element.attrT("data-id")
            let targetName = nonEmptyString(element.q1("#target")?.txt()) ?? nonEmptyString(element.q1(".comment-title a")?.txt()) ?? ""
            let titleText = nonEmptyString(element.q1(".comment-title")?.txt()) ?? targetName
            let profileHref = element.q1(".comment-title a, .comment-author-ava a")?.attrT("href")
            var uid = EsjzoneURL.uid(fromProfileURL: profileHref) ?? ""
            if uid.isEmpty, chatDataId.contains("-"), let last = chatDataId.split(separator: "-").last {
                uid = String(last)
            }
            let date = element.q1(".comment-meta")?.txt() ?? ""
            let subtitle = element.q1("p.comment-text, .comment-text")?.txt() ?? ""
            let avatarEl = element.q1(".lazyload-author-ava, .comment-author-ava img")
            var avatarRaw = avatarEl?.attrT("data-src") ?? ""
            if avatarRaw.isEmpty { avatarRaw = avatarEl?.attrT("src") ?? "" }
            let avatar = avatarRaw.contains("empty.jpg") ? "" : EsjzoneURL.resolveImageURL(avatarRaw, baseURL: baseURL)
            let isUnread = ((try? element.classNames()) ?? []).contains("unread") || element.q1(".badge-danger, .badge-primary, .unread") != nil
            let key = "\(chatDataId)|\(date)|\(subtitle)"
            if !seen.insert(key).inserted { continue }
            items.append(AccountListItem(
                title: titleText.isEmpty ? targetName : titleText,
                subtitle: subtitle,
                extra: isUnread ? "未读" : "",
                date: date,
                url: baseURL,
                coverUrl: avatar,
                isUnread: isUnread,
                chatDataId: chatDataId,
                targetUid: uid,
                targetName: targetName.isEmpty ? titleText : targetName
            ))
        }
        if items.isEmpty { return parseAccountItems(html, baseURL: baseURL) }
        return items
    }

    // MARK: - Forum board / chat

    static func parseForumRows(_ rows: [[String: Any]], baseURL: String) -> [ForumPost] {
        var posts: [ForumPost] = []
        var seen = Set<String>()
        for row in rows {
            let subject = stringValue(row["subject"])
            let dateHTML = stringValue(row["cdate"])
            let views = stringValue(row["vtimes"])
            let lastReply = stringValue(row["last_reply"])
            guard !subject.isEmpty,
                  let fragment = try? SwiftSoup.parseBodyFragment(subject, baseURL),
                  let body = fragment.body() else { continue }
            let link = body.q1("a[href]") ?? body.q1("a")
            let href = link?.attrT("href") ?? ""
            let title = nonEmptyString(link?.txt()) ?? nonEmptyString(body.txt()) ?? ""
            guard !title.isEmpty else { continue }
            let url = EsjzoneURL.resolve(href, base: baseURL)
            let dateParts = forumCellParts(dateHTML)
            let date = [dateParts.main, dateParts.desc]
                .filter { !$0.isEmpty }
                .joined(separator: " ")
                .replacingOccurrences(of: "-", with: "/")
            let viewParts = forumCellParts(views)
            let viewsText = viewParts.desc.isEmpty ? viewParts.main : viewParts.desc
            let replyText = forumCellParts(lastReply).main
            let id = nonEmptyString(href) ?? title
            if !seen.insert(id).inserted { continue }
            posts.append(ForumPost(id: id, title: title, url: url, date: date, views: viewsText, lastReply: replyText))
        }
        return posts
    }

    private static func forumCellParts(_ html: String) -> (main: String, desc: String) {
        let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (main: "", desc: "") }
        guard let fragment = try? SwiftSoup.parseBodyFragment(trimmed), let body = fragment.body() else {
            let stripped = trimmed
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (stripped, "")
        }
        let desc = (body.q1(".forum-desc")?.txt() ?? "")
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var main = body.txt()
        if !desc.isEmpty, let range = main.range(of: desc) {
            main.removeSubrange(range)
        }
        main = main
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (main, desc)
    }

    static func parseChatMessages(_ html: String, baseURL: String) -> [ChatMessageItem] {
        guard !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let fragment = try? SwiftSoup.parseBodyFragment(html, baseURL) else { return [] }
        var result: [ChatMessageItem] = []
        for (index, element) in fragment.q("li.chat-left, li.chat-right, li").enumerated() {
            let classes = (try? element.classNames()) ?? []
            let hasMarker = classes.contains("chat-left") || classes.contains("chat-right") || element.q1(".chat-text, .chat-avatar, .chat-body") != nil
            if !hasMarker { continue }
            let isSelf = classes.contains("chat-right") || element.q1(".chat-text.right") != nil
            let avatarEl = element.q1(".chat-avatar img, .chat-avatar .lazyload-author-ava")
            var avatarRaw = avatarEl?.attrT("src") ?? ""
            if avatarRaw.isEmpty { avatarRaw = avatarEl?.attrT("data-src") ?? "" }
            let avatar = avatarRaw.contains("empty.jpg") ? "" : EsjzoneURL.resolveImageURL(avatarRaw, baseURL: baseURL)
            let author = element.q1(".chat-name")?.txt() ?? ""
            let hour = element.q1(".chat-hour")
            let date = hour?.txt() ?? ""
            let contentEl = element.q1(".chat-text") ?? element.q1(".chat-body") ?? element
            let rawHTML = contentEl.htmlT()
                .replacingOccurrences(of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
                .replacingOccurrences(of: "(?i)</p>", with: "\n", options: .regularExpression)
            var plain = contentEl.txt()
            if let doc = try? SwiftSoup.parseBodyFragment(rawHTML, baseURL), let body = doc.body() {
                plain = body.txt()
            }
            let cleaned = plain
                .replacingOccurrences(of: "\u{00a0}", with: " ")
                .replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.isEmpty { continue }
            let isRead = hour?.q1("span") != nil
            result.append(ChatMessageItem(
                id: "\(index)-\(date)-\(cleaned.prefix(24))",
                authorName: author,
                avatarUrl: avatar,
                date: date,
                text: cleaned,
                isSelf: isSelf,
                isRead: isRead
            ))
        }
        if !result.isEmpty { return result }
        for (index, element) in fragment.q(".comment, .chat-item, .media").enumerated() {
            let cls = element.attrT("class")
            let isSelf = cls.contains("right") || cls.contains("self") || cls.contains("me") || cls.contains("comment-reply")
            let contentEl = element.q1(".comment-text, .chat-text, .media-body, p") ?? element
            let plain = contentEl.txt()
            if plain.isEmpty { continue }
            let avatarEl = element.q1(".lazyload-author-ava, .comment-author-ava img, img")
            var avatarRaw = avatarEl?.attrT("data-src") ?? ""
            if avatarRaw.isEmpty { avatarRaw = avatarEl?.attrT("src") ?? "" }
            let avatar = avatarRaw.contains("empty.jpg") ? "" : EsjzoneURL.resolveImageURL(avatarRaw, baseURL: baseURL)
            result.append(ChatMessageItem(
                id: "fallback-\(index)-\(plain.prefix(24))",
                authorName: element.q1(".comment-title, .media-heading")?.txt() ?? "",
                avatarUrl: avatar,
                date: element.q1(".comment-meta")?.txt() ?? "",
                text: plain,
                isSelf: isSelf,
                isRead: false
            ))
        }
        return result
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
