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

    func parents() -> [Element] {
        var result: [Element] = []
        var current = parent()
        while let element = current as? Element {
            result.append(element)
            current = element.parent()
        }
        return result
    }

    func childrenArray() -> [Element] { children().array() }
    func hasClassT(_ name: String) -> Bool { hasClass(name) }
}

extension Document {
    func q(_ css: String) -> [Element] {
        ((try? select(css))?.array()) ?? []
    }

    func q1(_ css: String) -> Element? {
        (try? select(css))?.first()
    }

    func byId(_ id: String) -> Element? {
        try? getElementById(id)
    }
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

    static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)), match.numberOfRanges > 1 else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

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
            latestUrl: latestLink?.attrT("href").nonEmpty,
            author: isList ? authorLink?.txt().nonEmpty : nil,
            authorUrl: isList ? authorLink?.attrT("href").nonEmpty : nil,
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
        let nodes = block.childNodes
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
        guard let body = doc.body() else { return nil }
        let bodyDivs = body.childrenArray().filter { $0.tagLower() == "div" }
        guard bodyDivs.count >= 3 else { return nil }
        let third = bodyDivs[2]
        guard let section = third.childrenArray().first(where: { $0.tagLower() == "section" }) else { return nil }
        guard let firstDiv = section.childrenArray().first(where: { $0.tagLower() == "div" }) else { return nil }
        let containers = firstDiv.childrenArray().filter { $0.tagLower() == "div" }
        guard let container = containers.first else { return nil }
        let divs = container.childrenArray().filter { $0.tagLower() == "div" }
        if divs.count >= index { return divs[index - 1] }
        let fallbackDivs = firstDiv.childrenArray().filter { $0.tagLower() == "div" }
        if fallbackDivs.count >= index { return fallbackDivs[index - 1] }
        return nil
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
        let dateRegex = try? NSRegularExpression(pattern: "\\d{4}-\\d{2}-\\d{2}")
        var tabs: [(date: String, id: String)] = []
        var seenDates = Set<String>()
        for tab in doc.q("a[href^='#tab']") {
            let text = tab.txt()
            let ns = text as NSString
            guard let match = dateRegex?.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { continue }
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
        let resolvedName = (detailInfo?.q1("h2")?.txt()).nonEmpty ?? fallbackName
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
            comments: comments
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
            let title = !dataTitle.isEmpty ? dataTitle : (anchor.q1("p")?.txt().nonEmpty ?? anchor.txt())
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
        guard let doc = parseDocument(html, baseURL: url) else { throw EsjError.parse("章节解析失败") }
        if isPasswordProtectedChapter(doc) { throw EsjError.passwordRequired }
        guard let contentElement = selectChapterContent(doc) else { throw EsjError.emptyContent }
        let blocks = ContentParser.parseBlocks(from: contentElement, baseURL: url)
        if blocks.isEmpty { throw EsjError.emptyContent }
        let previous = parseChapterNav(doc.q1("a.btn-prev, a[rel='prev'], a[data-direction='previous']"), baseURL: url)
        let next = parseChapterNav(doc.q1("a.btn-next, a[rel='next'], a[data-direction='next']"), baseURL: url)
        return ChapterContent(
            title: chapter.name,
            url: url,
            blocks: blocks,
            contentHTML: contentElement.htmlT(),
            previous: previous,
            next: next,
            source: .esj
        )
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
            let authorURL = author?.absURL("href").nonEmpty
            let avatar = element.q1(".comment-author-ava .lazyload-author-ava, .comment-header img, .comment-title img, .comment-author img, img.avatar, [data-avatar], .lazyload-author-ava")
            let avatarURL = resolveCommentImageURL(avatar, baseURL: baseURL)
            let contentText = content?.txt() ?? ""
            let quoted = element.q1(".comment-body > blockquote")?.txt().nonEmpty
            let rawID = element.id().replacingOccurrences(of: "comment-", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            let id = rawID.isEmpty ? "\(abs(contentText.hashValue))-\(comments.count)" : rawID
            if !seen.insert(id).inserted { continue }
            let authorName = element.q1(".comment-header .comment-title")?.txt().nonEmpty ?? author?.txt().nonEmpty
            let floor = element.q1(".comment-floor")?.txt().nonEmpty
            let createdAt = resolveCommentTimestamp(element)
            comments.append(Comment(
                id: id,
                authorName: authorName,
                authorAvatarUrl: avatarURL,
                authorUrl: authorURL,
                floor: floor,
                createdAt: createdAt,
                contentText: contentText,
                quotedContentText: quoted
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
        let timestampRegex = try? NSRegularExpression(pattern: "\\d{4}[-/.]\\d{1,2}[-/.]\\d{1,2}(?:\\s+\\d{1,2}:\\d{2}(?::\\d{2})?)?")
        var firstNonBlank: String? = nil
        for candidate in candidates {
            let values = [candidate.attrT("datetime"), candidate.attrT("data-time")].filter { !$0.isEmpty }
            let visible = candidate.txt()
            let all = values + (visible.isEmpty ? [] : [visible])
            for raw in all where !raw.isEmpty {
                if firstNonBlank == nil { firstNonBlank = raw }
                let ns = raw as NSString
                if let match = timestampRegex?.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) {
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
        let name = doc.q1("aside h4, form.form-edit h4, .profile-username, [data-profile-username]")?.txt().nonEmpty ?? "User"
        let avatarElement = doc.q1("aside img, .profile-avatar, [data-profile-avatar], img[data-avatar]")
        var avatarRaw = avatarElement?.attrT("data-src") ?? ""
        if avatarRaw.isEmpty { avatarRaw = avatarElement?.attrT("src") ?? "" }
        let avatarURL = avatarRaw.isEmpty ? "" : EsjzoneURL.resolveImageURL(avatarRaw, baseURL: baseURL)

        var cardTexts: [String] = []
        for element in doc.q("aside, .user-info, .profile-card, .profile-summary, [data-profile-card]") {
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

        var level: String? = doc.q1(".profile-level, [data-profile-level], [data-level], .user-level")?.txt().nonEmpty
        if level == nil {
            for text in cardTexts {
                if let raw = firstMatch(in: text, pattern: "(?i)([A-Za-z]{1,4}\\s*[級级]\\s*(?:Lv\\.?\\s*\\d+|Max))") {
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

        var expRequired: Int? = nil
        for label in doc.q("div.user-cover .info-label, .user-cover .info-label") {
            let candidates = [label.attrT("data-original-title"), label.attrT("title"), label.attrT("data-bs-original-title")]
            for raw in candidates where !raw.isEmpty {
                if let value = firstMatch(in: raw, pattern: "([\\d,]+)\\s*/\\s*([\\d,]+)") {
                    if let number = Int(value.replacingOccurrences(of: ",", with: "")), number > 0 {
                        expRequired = number
                        break
                    }
                }
            }
            if expRequired != nil { break }
        }

        return UserProfile(
            name: name,
            avatarUrl: avatarURL,
            exp: exp,
            level: level,
            registerDate: registerDate,
            expRequired: expRequired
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
                latestUrl: latest?.q1("a")?.attrT("href").nonEmpty.map { EsjzoneURL.resolve($0, base: url) },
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
            let vid = row.q1(".view-del[data-id]")?.attrT("data-id").nonEmpty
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
            guard let title = row.q1("td > h5.product-title, h5.product-title")?.txt().nonEmpty else { continue }
            let date = (row.q1("div.book-ep > span") ?? row.q1("div.book-ep"))?.txt() ?? ""
            items.append(SystemMessage(title: title, date: date))
        }
        return items
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
