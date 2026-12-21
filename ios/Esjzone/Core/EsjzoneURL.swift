import Foundation

enum EsjzoneURL {
    static let domains = ["www.esjzone.cc", "www.esjzone.one"]
    static let defaultDomain = domains[0]

    static func baseForDomain(_ domain: String) -> String {
        let host = domain.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^https?://", with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return "https://\(host)"
    }

    static func isEsjHost(_ host: String) -> Bool {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "www.", with: "")
        return domains.contains { domain in
            let d = domain.lowercased().replacingOccurrences(of: "www.", with: "")
            return normalized == d || normalized.hasSuffix(".\(d)")
        }
    }

    static func normalizeHTTP(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var components = URLComponents(string: trimmed) else { return nil }
        guard components.user == nil, components.password == nil else { return nil }
        guard let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        if components.scheme?.lowercased() == "http" {
            components.scheme = "https"
            if components.port == 80 { components.port = 443 }
        }
        return components.url?.absoluteString
    }

    private static let resolveCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 2000
        cache.totalCostLimit = 2 * 1024 * 1024
        return cache
    }()

    private static let normalizedBaseCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 32
        return cache
    }()

    private static func normalizedBase(_ rawBase: String) -> String {
        let key = rawBase as NSString
        if let cached = normalizedBaseCache.object(forKey: key) { return cached as String }
        let value = normalizeHTTP(rawBase) ?? "https://\(defaultDomain)"
        normalizedBaseCache.setObject(value as NSString, forKey: key)
        return value
    }

    static func resolve(_ raw: String, base baseURL: String? = nil) -> String {
        let url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if url.isEmpty { return "" }
        let baseString = normalizedBase(baseURL ?? "https://\(defaultDomain)")
        let cacheKey = "\(baseString)|\(url)" as NSString
        if let cached = resolveCache.object(forKey: cacheKey) { return cached as String }
        guard let base = URL(string: baseString) else { return "" }
        let baseWithSlash: URL = {
            if baseString.hasSuffix("/") { return base }
            return URL(string: baseString + "/") ?? base
        }()

        var candidate: URL?
        let lower = url.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            candidate = URL(string: url)
        } else {
            candidate = URL(string: url, relativeTo: baseWithSlash)?.absoluteURL
        }
        guard let parsed = candidate, var components = URLComponents(url: parsed, resolvingAgainstBaseURL: true) else {
            return ""
        }
        if let host = components.host, isEsjHost(host), let baseComps = URLComponents(string: baseString) {
            components.scheme = baseComps.scheme
            components.host = baseComps.host
            components.port = baseComps.port
        }
        let result = normalizeHTTP(components.string ?? "") ?? ""
        resolveCache.setObject(result as NSString, forKey: cacheKey, cost: (result.utf8.count + url.utf8.count) * 2)
        return result
    }

    static func normalizedImageURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("https://") { return trimmed }
        if lower.hasPrefix("http://") { return "https://" + trimmed.dropFirst(7) }
        return resolve(trimmed)
    }

    static func baseForSession(_ auth: AuthContext) -> String {
        baseForDomain(auth.domain.isEmpty ? defaultDomain : auth.domain)
    }

    static func canonicalCacheURL(_ rawURL: String) -> String {
        guard let components = URLComponents(string: rawURL) else { return rawURL }
        var copy = components
        copy.fragment = nil
        if let host = copy.host, domains.contains(host.lowercased()) {
            copy.host = domains[0]
        }
        return copy.string ?? rawURL
    }

    /// Stable identity shared by bookshelf and local history records: the detail
    /// id when available, otherwise the canonical URL without host aliases.
    static func novelIdentity(_ rawURL: String) -> String {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let id = novelId(from: trimmed), !id.isEmpty { return "id:\(id)" }
        let canonical = canonicalCacheURL(resolve(trimmed))
        return canonical.isEmpty ? trimmed : canonical
    }

    private static let novelIdRegex = try! NSRegularExpression(pattern: "/detail/(\\d{1,20})\\.html")
    private static let forumBoardDetailRegex = try! NSRegularExpression(pattern: "^/forum/[0-9]+/([0-9]+)$")
    private static let forumIdsRegex = try! NSRegularExpression(pattern: "/forum/(\\d+)/(\\d+)\\.html")
    private static let uidRegex = try! NSRegularExpression(pattern: "uid=(\\d+)")
    private static let novelIdCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 3000
        return cache
    }()

    static func novelId(from rawURL: String) -> String? {
        let key = rawURL as NSString
        if let cached = novelIdCache.object(forKey: key) {
            return cached.length > 0 ? cached as String : nil
        }
        let path = URLComponents(string: rawURL)?.path ?? rawURL
        let ns = path as NSString
        let id: String
        if let match = novelIdRegex.firstMatch(in: path, range: NSRange(location: 0, length: ns.length)),
           match.numberOfRanges > 1 {
            id = ns.substring(with: match.range(at: 1))
        } else {
            id = ""
        }
        novelIdCache.setObject(id as NSString, forKey: key, cost: rawURL.utf8.count * 2)
        return id.isEmpty ? nil : id
    }

    static func novelDetailURL(fromForumBoard rawURL: String) -> String? {
        let path = URLComponents(string: rawURL)?.path ?? rawURL
        let ns = path as NSString
        guard let match = forumBoardDetailRegex.firstMatch(in: path, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return nil }
        let id = ns.substring(with: match.range(at: 1))
        return id.isEmpty ? nil : "/detail/\(id).html"
    }

    private static let pathSegmentAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func encodePathSegment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed) ?? value
    }

    /// Route: `/tags/{keyword}/` for the default first page, otherwise `/tags-{category}{sort}/...`
    static func tagsURL(keyword: String, category: Int? = nil, sort: Int? = nil, page: Int? = nil, domain: String = defaultDomain) -> String {
        let categorySpecified = category != nil
        let safeCategory = [0, 1, 2, 3].contains(category ?? 0) ? (category ?? 0) : 0
        let safeSort = min(max(sort ?? 1, 1), 8)
        let legacy = !categorySpecified && sort == nil && page == nil
        let defaultFirst = safeCategory == 0 && safeSort == 1 && page == nil
        let route = (legacy || defaultFirst) ? "tags" : "tags-\(safeCategory)\(safeSort)"
        var path = "/\(route)/\(encodePathSegment(keyword))/"
        if let page = page { path += "\(page).html" }
        return baseForDomain(domain) + path
    }

    /// Tag index page used for local tag filtering: `/tags-01/{tag}/` and `/tags-01/{tag}/{page}.html`
    static func tagIndexURL(tag: String, page: Int = 1, domain: String = defaultDomain) -> String {
        var path = "/tags-01/\(encodePathSegment(tag))/"
        if page > 1 { path += "\(page).html" }
        return baseForDomain(domain) + path
    }

    /// Returns `(board, thread)` from `/forum/{board}/{thread}.html`
    static func forumIds(from rawURL: String) -> (board: String, thread: String)? {
        let path = URLComponents(string: rawURL)?.path ?? rawURL
        let ns = path as NSString
        guard let match = forumIdsRegex.firstMatch(in: path, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 2 else { return nil }
        return (ns.substring(with: match.range(at: 1)), ns.substring(with: match.range(at: 2)))
    }

    static func uid(fromProfileURL rawURL: String?) -> String? {
        guard let raw = rawURL, !raw.isEmpty else { return nil }
        let ns = raw as NSString
        if let match = uidRegex.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)), match.numberOfRanges > 1 {
            return ns.substring(with: match.range(at: 1))
        }
        return nil
    }

    static func listURL(category: Int, sort: Int, page: Int? = nil, domain: String = defaultDomain) -> String {
        let route = String(format: "list-%d%02d", category, sort)
        var path = "/\(route)/"
        if let page = page, page > 1 { path += "\(page).html" }
        return baseForDomain(domain) + path
    }

    static func favoritePageURL(sort: String, page: Int, domain: String = defaultDomain) -> String {
        let safePage = max(page, 1)
        let isUpdate = sort.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "udate"
        let base = baseForDomain(domain) + "/my/favorite"
        if isUpdate {
            return safePage == 1 ? "\(base)/udate/" : "\(base)/udate/\(safePage)"
        }
        return safePage == 1 ? "\(base)/new/" : "\(base)/\(safePage)"
    }

    static let missingCoverNames: Set<String> = [
        "empty.jpg", "empty.jpeg", "empty.png", "empty.webp",
        "no-cover.jpg", "no-cover.png", "no-cover.webp",
        "no_cover.jpg", "no_cover.png", "no_cover.webp",
        "empty-cover.jpg", "empty-cover.png", "empty-cover.webp",
        "empty_cover.jpg", "empty_cover.png", "empty_cover.webp",
        "nocover.jpg", "nocover.png", "nocover.webp"
    ]

    static let missingCoverStems: Set<String> = [
        "empty", "empty_cover", "empty-cover", "no_cover", "no-cover", "nocover",
        "noimage", "no_image", "no-image", "nophoto", "no_photo", "no-photo",
        "placeholder", "default_cover", "default-cover", "cover_default", "cover-default"
    ]

    static let missingCoverFingerprints: Set<String> = ["861e5157abc25f92f6b49af0f1465927"]

    static func coverOrEmpty(_ rawURL: String?, baseURL: String? = nil) -> String {
        let value = rawURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if value.isEmpty { return "" }
        let resolved = resolve(value, base: baseURL ?? "https://\(defaultDomain)")
        guard !resolved.isEmpty else { return "" }
        let path = URLComponents(string: resolved)?.path ?? value
        let fileName = (path as NSString).lastPathComponent.lowercased()
        let stem = (fileName as NSString).deletingPathExtension
        if missingCoverNames.contains(fileName) || missingCoverStems.contains(stem) ||
            missingCoverFingerprints.contains(stem) ||
            missingCoverStems.contains(where: { stem.hasPrefix($0 + "_") || stem.hasPrefix($0 + "-") }) {
            return ""
        }
        return resolved
    }

    static func resolveImageURL(_ rawURL: String?, baseURL: String? = nil) -> String {
        let value = rawURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if value.isEmpty { return "" }
        let lower = value.lowercased()
        if lower.hasPrefix("data:") { return "" }
        return resolve(value, base: baseURL ?? "https://\(defaultDomain)")
    }
}
