import Foundation
import SwiftSoup

struct AuthContext: Hashable, Sendable {
    var domain: String
    var loggedIn: Bool
    var email: String?
}

enum EsjError: Error, LocalizedError {
    case invalidURL
    case network(String)
    case http(Int)
    case parse(String)
    case removed
    case untrusted
    case notLoggedIn
    case emptyResponse
    case emptyContent
    case passwordRequired
    case passwordRejected(String)
    case challenge(String)
    case unsupportedExternal
    case invalidToken

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "链接无效"
        case .network(let message): return "网络错误：\(message)"
        case .http(let code): return "服务器返回 HTTP \(code)"
        case .parse(let message): return message
        case .removed: return "此小说可能已被下架或删除"
        case .untrusted: return "站点返回了登录页或异常页面，请检查登录状态"
        case .notLoggedIn: return "请先登录"
        case .emptyResponse: return "服务器返回了空响应"
        case .emptyContent: return "章节内容为空"
        case .passwordRequired: return "该章节需要密码"
        case .passwordRejected(let message): return message
        case .challenge(let url): return "需要完成人机验证：\(url)"
        case .unsupportedExternal: return "不支持的外部章节链接"
        case .invalidToken: return "授权令牌获取失败"
        }
    }
}

enum PageKind {
    case generic
    case home
    case detail
    case chapter
    case account
    case list
    case search
    case weeklyUpdate
}

enum LoginOutcome {
    case success(SiteSession)
    case failed(String)
}

private struct ForumThreadCachePayload: Codable {
    var title: String
    var blocks: [ReaderBlock]
    var comments: [Comment]
}

private struct ListCachePayload: Codable {
    var cards: [NovelCard]
    var totalPages: Int
}

private final class TempCookieJar {
    var cookies: [String: String] = [:]
}

private func extractSetCookies(_ response: HTTPURLResponse, url: URL) -> [String: String] {
    var fields: [String: String] = [:]
    for (key, value) in response.allHeaderFields {
        if let name = key as? String {
            fields[name] = "\(value)"
            if name.lowercased() == "set-cookie" {
                fields["Set-Cookie"] = "\(value)"
            }
        }
    }
    guard fields["Set-Cookie"] != nil else { return [:] }
    let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
    var result: [String: String] = [:]
    for cookie in cookies {
        result[cookie.name] = cookie.value
    }
    return result
}

private func mergeCookieDictionaries(_ base: [String: String], _ extra: [String: String]) -> [String: String] {
    var merged = base
    for (key, value) in extra {
        if value.isEmpty || value.lowercased() == "deleted" {
            merged.removeValue(forKey: key)
        } else {
            merged[key] = value
        }
    }
    return merged
}

private final class RedirectCookieCollector: NSObject, URLSessionTaskDelegate {
    private let lock = NSLock()
    private var collected: [String: String] = [:]
    private let initialCookieHeader: String

    init(cookieHeader: String) {
        self.initialCookieHeader = cookieHeader
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var updated = request
        if let url = response.url {
            let cookies = extractSetCookies(response, url: url)
            if !cookies.isEmpty {
                lock.lock()
                collected = mergeCookieDictionaries(collected, cookies)
                let merged = collected
                lock.unlock()

                var pairs: [String: String] = [:]
                let existing = updated.value(forHTTPHeaderField: "Cookie") ?? initialCookieHeader
                for part in existing.split(separator: ";") {
                    let pieces = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    if pieces.count == 2 { pairs[pieces[0]] = pieces[1] }
                }
                for (key, value) in merged { pairs[key] = value }
                let header = pairs.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
                updated.setValue(header, forHTTPHeaderField: "Cookie")
            }
        }
        completionHandler(updated)
    }

    func takeCollected() -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        let result = collected
        collected = [:]
        return result
    }
}

private actor LoginGate {
    private var continuation: CheckedContinuation<(outcome: LoginOutcome, domain: String), Never>?
    private let preferred: String
    private var remaining: Int
    private var preferredFailure: (LoginOutcome, String)?
    private var otherFailure: (LoginOutcome, String)?
    private var finished = false

    init(continuation: CheckedContinuation<(outcome: LoginOutcome, domain: String), Never>, preferred: String, total: Int) {
        self.continuation = continuation
        self.preferred = preferred
        self.remaining = total
    }

    func finish(domain: String, outcome: LoginOutcome) {
        guard !finished else { return }
        switch outcome {
        case .success:
            finished = true
            continuation?.resume(returning: (outcome, domain))
            continuation = nil
        case .failed:
            remaining -= 1
            if domain == preferred {
                preferredFailure = (outcome, domain)
            } else {
                otherFailure = (outcome, domain)
            }
            if remaining <= 0 {
                finished = true
                let result = preferredFailure ?? otherFailure ?? (outcome, domain)
                continuation?.resume(returning: result)
                continuation = nil
            }
        }
    }
}

final class EsjzoneClient: @unchecked Sendable {
    static let shared = EsjzoneClient()

    private let session: URLSession
    private let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    private let pageInFlightLock = NSLock()
    private var pageInFlight: [String: Task<String, Error>] = [:]

    private init() {
        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 120
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: config)
    }

    // MARK: - Helpers

    private func baseHeaders() -> [String: String] {
        [
            "User-Agent": userAgent,
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": "zh-TW,zh;q=0.9,en;q=0.8"
        ]
    }

    private func sessionDomain(for host: String) -> String? {
        let normalized = host.lowercased().replacingOccurrences(of: "www.", with: "")
        for domain in EsjzoneURL.domains {
            let candidate = domain.lowercased().replacingOccurrences(of: "www.", with: "")
            if candidate == normalized { return domain }
        }
        return nil
    }

    private func cookieHeader(for url: URL) -> String {
        guard let host = url.host, let domain = sessionDomain(for: host) else { return "" }
        return SessionStore.shared.cookieHeader(for: domain)
    }

    private func percentEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._*")) ?? value
    }

    private func formEncode(_ form: [(String, String)]) -> String {
        form.map { "\(percentEncode($0.0))=\(percentEncode($0.1))" }.joined(separator: "&")
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse, [String: String]) {
        let collector = RedirectCookieCollector(cookieHeader: request.value(forHTTPHeaderField: "Cookie") ?? "")
        let started = Date()
        let method = request.httpMethod ?? "GET"
        let path = request.url?.path ?? ""
        do {
            let (data, response) = try await session.data(for: request, delegate: collector)
            guard let http = response as? HTTPURLResponse else { throw EsjError.network("服务器响应无效") }
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            Diagnostics.log("Net", "\(method) \(path) -> \(http.statusCode) \(elapsed)ms \(data.count)B")
            return (data, http, collector.takeCollected())
        } catch let error as EsjError {
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            Diagnostics.log("Net", "\(method) \(path) FAILED \(elapsed)ms \(error.localizedDescription)")
            throw error
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            Diagnostics.log("Net", "\(method) \(path) FAILED \(elapsed)ms \(error.localizedDescription)")
            throw EsjError.network(error.localizedDescription)
        }
    }

    private func decodeText(_ data: Data, contentType: String?) -> String {
        if let type = contentType?.lowercased(), type.contains("gbk") || type.contains("gb2312") || type.contains("gb18030") {
            if let decoded = decodeGBK(data) { return decoded }
        }
        if let decoded = String(data: data, encoding: .utf8) { return decoded }
        if let decoded = decodeGBK(data) { return decoded }
        return String(decoding: data, as: UTF8.self)
    }

    private func decodeGBK(_ data: Data) -> String? {
        let encoding = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String(data: data, encoding: String.Encoding(rawValue: encoding))
    }

    private func jsonStatus(_ body: String) -> Int? {
        guard let data = body.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = object["status"] else { return nil }
        if let value = raw as? Int { return value }
        if let value = raw as? String { return Int(value.trimmingCharacters(in: .whitespacesAndNewlines)) }
        if let value = raw as? Double { return Int(value) }
        if let value = raw as? NSNumber { return value.intValue }
        return nil
    }

    // MARK: - Validation

    private func hasEsjStructureMarker(_ lower: String) -> Bool {
        lower.contains("id=\"integration\"") ||
            lower.contains("class=\"comments-section") ||
            lower.contains("class=\"book-detail") ||
            lower.contains("class=\"product-item") ||
            (lower.contains("<nav") && lower.contains("<section"))
    }

    private func looksLikeLoginPage(_ lower: String) -> Bool {
        let hasPassword = lower.contains("name=\"pwd\"") || lower.contains("name='pwd'") || lower.contains("type=\"password\"")
        return hasPassword && (lower.contains("login") || lower.contains("登录"))
    }

    private func hasScriptLoginRedirect(_ body: String) -> Bool {
        if body.lowercased().contains("<html") { return false }
        return body.range(of: "window\\s*\\.\\s*location\\s*\\.\\s*href\\s*=\\s*['\"]/?my/login", options: [.regularExpression, .caseInsensitive]) != nil
    }

    private func hasRemovedScript(_ body: String) -> Bool {
        if body.lowercased().contains("<html") { return false }
        let alert = body.range(of: "alert\\s*\\(\\s*['\"][^'\"]*此[小書书][說说]可能已被下架或[刪删]除", options: [.regularExpression, .caseInsensitive]) != nil
        let homeRedirect = body.range(of: "window\\s*\\.\\s*location\\s*\\.\\s*href\\s*=\\s*['\"]/(?:['\"])", options: [.regularExpression, .caseInsensitive]) != nil
        return alert && homeRedirect
    }

    private func looksLikeBlockPage(_ lower: String) -> Bool {
        if hasEsjStructureMarker(lower) { return false }
        let markers = [
            "challenge-stage", "challenge-form", "cf-turnstile", "challenge-error",
            "cf-error-", "just a moment", "attention required", "access denied",
            "403 forbidden", "cf-chl-", "turnstile", "captcha", "security check",
            "rate limited", "temporarily blocked", "verify you are human",
            "checking your browser", "enable javascript and cookies"
        ]
        return markers.contains { lower.contains($0) }
    }

    private func validateBody(_ body: String, kind: PageKind, url: String) -> EsjError? {
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .emptyResponse }
        let lower = body.lowercased()
        if kind == .detail || kind == .chapter {
            if hasRemovedScript(body) { return .removed }
        }
        if hasScriptLoginRedirect(body) || looksLikeLoginPage(lower) {
            return .untrusted
        }
        if looksLikeBlockPage(lower) {
            return .challenge(url)
        }
        if !lower.contains("<html") || !lower.contains("<body") {
            return .untrusted
        }
        if !(lower.contains("esjzone") || hasEsjStructureMarker(lower)) {
            return .untrusted
        }
        return nil
    }

    // MARK: - Low-level requests

    private func fetchHTML(url: String, kind: PageKind, timeout: TimeInterval = 45) async throws -> String {
        guard let parsed = URL(string: url) else { throw EsjError.invalidURL }
        var request = URLRequest(url: parsed)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        var headers = baseHeaders()
        let cookieHeader = cookieHeader(for: parsed)
        if !cookieHeader.isEmpty { headers["Cookie"] = cookieHeader }
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let (data, http, redirectCookies) = try await perform(request)
        if let host = parsed.host, let domain = sessionDomain(for: host) {
            var cookies = redirectCookies
            cookies = mergeCookieDictionaries(cookies, extractSetCookies(http, url: parsed))
            if !cookies.isEmpty {
                SessionStore.shared.mergeCookies(domain: domain, cookies: cookies)
            }
        }
        guard (200...299).contains(http.statusCode) else {
            throw EsjError.http(http.statusCode)
        }
        let body = decodeText(data, contentType: http.value(forHTTPHeaderField: "Content-Type"))
        if let error = validateBody(body, kind: kind, url: url) {
            throw error
        }
        return body
    }

    private func rawForm(url: String, form: [(String, String)], headers: [String: String], jar: TempCookieJar) async throws -> String {
        guard let parsed = URL(string: url) else { throw EsjError.invalidURL }
        var request = URLRequest(url: parsed)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = formEncode(form).data(using: .utf8)
        if !jar.cookies.isEmpty {
            request.setValue(jar.cookies.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        }
        let (data, http, redirectCookies) = try await perform(request)
        jar.cookies = mergeCookieDictionaries(jar.cookies, redirectCookies)
        jar.cookies = mergeCookieDictionaries(jar.cookies, extractSetCookies(http, url: parsed))
        guard (200...299).contains(http.statusCode) else {
            throw EsjError.http(http.statusCode)
        }
        return decodeText(data, contentType: http.value(forHTTPHeaderField: "Content-Type"))
    }

    private func postForm(url: String, form: [(String, String)], auth: AuthContext, headers: [String: String]) async throws -> String {
        guard let parsed = URL(string: url) else { throw EsjError.invalidURL }
        var request = URLRequest(url: parsed)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        var allHeaders = baseHeaders()
        allHeaders["Accept"] = headers["Accept"] ?? "application/json, text/javascript, */*; q=0.01"
        allHeaders["X-Requested-With"] = "XMLHttpRequest"
        for (key, value) in headers { allHeaders[key] = value }
        let cookieHeader = cookieHeader(for: parsed)
        if !cookieHeader.isEmpty { allHeaders["Cookie"] = cookieHeader }
        for (key, value) in allHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = formEncode(form).data(using: .utf8)
        let (data, http, redirectCookies) = try await perform(request)
        if let host = parsed.host, let domain = sessionDomain(for: host) {
            var cookies = redirectCookies
            cookies = mergeCookieDictionaries(cookies, extractSetCookies(http, url: parsed))
            if !cookies.isEmpty {
                SessionStore.shared.mergeCookies(domain: domain, cookies: cookies)
            }
        }
        guard (200...299).contains(http.statusCode) else {
            throw EsjError.http(http.statusCode)
        }
        return decodeText(data, contentType: http.value(forHTTPHeaderField: "Content-Type"))
    }

    // MARK: - Page cache

    private func pageCacheKey(auth: AuthContext, url: String) -> String {
        let scope = auth.loggedIn ? "account" : "guest"
        return "\(scope)|\(EsjzoneURL.canonicalCacheURL(url))"
    }

    private func fetchPageCoalesced(key: String, url: String, kind: PageKind, timeout: TimeInterval) async throws -> String {
        let task: Task<String, Error> = pageInFlightLock.withLock {
            if let existing = pageInFlight[key] { return existing }
            let created = Task<String, Error> { [weak self] in
                guard let self = self else { throw EsjError.network("请求已取消") }
                defer {
                    self.pageInFlightLock.withLock { self.pageInFlight[key] = nil }
                }
                return try await self.fetchHTML(url: url, kind: kind, timeout: timeout)
            }
            pageInFlight[key] = created
            return created
        }
        return try await task.value
    }

    func getPage(
        auth: AuthContext,
        url: String,
        maxAge: TimeInterval,
        forceRefresh: Bool = false,
        kind: PageKind = .generic,
        timeout: TimeInterval = 45
    ) async throws -> String {
        let resolved = EsjzoneURL.resolve(url, base: EsjzoneURL.baseForSession(auth))
        guard !resolved.isEmpty else { throw EsjError.invalidURL }
        let key = pageCacheKey(auth: auth, url: resolved)
        let path = URL(string: resolved)?.path ?? resolved

        if !forceRefresh, let cached = PageCache.shared.read(key: key, maxAge: maxAge) {
            Diagnostics.log("Cache", "hit \(path)")
            return cached
        }
        let stale = PageCache.shared.readStale(key: key)
        do {
            let body = try await fetchPageCoalesced(key: key, url: resolved, kind: kind, timeout: timeout)
            PageCache.shared.write(key: key, body: body)
            return body
        } catch let error as EsjError {
            if case .removed = error {
                if !forceRefresh, let stale = stale { return stale }
                throw error
            }
            if case .passwordRequired = error { throw error }
            if let stale = stale { return stale }
            throw error
        } catch {
            if let stale = stale { return stale }
            throw error
        }
    }

    // MARK: - Login / Logout

    func login(email: String, password: String, domain: String) async -> LoginOutcome {
        let base = EsjzoneURL.baseForDomain(domain)
        let jar = TempCookieJar()
        do {
            let loginPageURL = EsjzoneURL.resolve("/my/login", base: base)
            let tokenBody = try await rawForm(url: loginPageURL, form: [("plxf", "getAuthToken")], headers: baseHeaders(), jar: jar)
            guard let token = HTMLParsers.firstMatch(in: tokenBody, pattern: "<JinJing>([^<]+)</JinJing>"), !token.isEmpty else {
                return .failed("登录令牌获取失败")
            }
            var headers = baseHeaders()
            headers["Authorization"] = token
            let endpoint = EsjzoneURL.resolve("/inc/mem_login.php", base: base)
            let body = try await rawForm(
                url: endpoint,
                form: [("email", email), ("pwd", password), ("remember_me", "on")],
                headers: headers,
                jar: jar
            )
            guard let status = jsonStatus(body) else {
                return .failed("登录响应无效")
            }
            if status == 206 { return .failed("邮箱或密码错误") }
            if status != 200 { return .failed("登录失败（状态 \(status)）") }
            let key = jar.cookies["ews_key"] ?? ""
            let tokenCookie = jar.cookies["ews_token"] ?? ""
            if key.isEmpty || tokenCookie.isEmpty {
                return .failed("登录成功但缺少会话 Cookie")
            }
            let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let session = SiteSession(domain: domain, cookies: jar.cookies, email: normalizedEmail, updatedAt: Date())
            SessionStore.shared.save(session)
            return .success(session)
        } catch {
            let message = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
            return .failed(message)
        }
    }

    func loginMirrors(email: String, password: String, preferredDomain: String) async -> (outcome: LoginOutcome, domain: String) {
        await withCheckedContinuation { continuation in
            let gate = LoginGate(continuation: continuation, preferred: preferredDomain, total: EsjzoneURL.domains.count)
            for domain in EsjzoneURL.domains {
                Task.detached { [weak self] in
                    guard let self = self else { return }
                    let outcome = await self.login(email: email, password: password, domain: domain)
                    await gate.finish(domain: domain, outcome: outcome)
                }
            }
        }
    }

    func logout(domain: String) async {
        let base = EsjzoneURL.baseForDomain(domain)
        let url = EsjzoneURL.resolve("/my/logout", base: base)
        _ = try? await fetchHTML(url: url, kind: .generic)
        SessionStore.shared.clear(domain: domain)
        PageCache.shared.clear()
    }

    // MARK: - Auth token

    func requestAuthToken(auth: AuthContext, url: String) async throws -> String {
        let body = try await postForm(
            url: url,
            form: [("plxf", "getAuthToken")],
            auth: auth,
            headers: ["Accept": "text/javascript, text/html, application/xml, text/xml, */*"]
        )
        guard let token = HTMLParsers.firstMatch(in: body, pattern: "<JinJing>([^<]+)</JinJing>"), !token.isEmpty else {
            throw EsjError.invalidToken
        }
        return token
    }

    // MARK: - Home / lists / search

    func fetchHome(auth: AuthContext, forceRefresh: Bool = false) async throws -> HomeData {
        let base = EsjzoneURL.baseForSession(auth)
        let homeURL = base + "/"
        let weeklyURL = base + "/update/"
        let cacheKey = "home-parsed|" + pageCacheKey(auth: auth, url: homeURL)
        if !forceRefresh, let cached = PageCache.shared.readJSON(HomeData.self, key: cacheKey, maxAge: PageCacheTTL.home) {
            Diagnostics.log("Cache", "hit home parsed")
            return cached
        }
        let stale = PageCache.shared.readStaleJSON(HomeData.self, key: cacheKey)
        do {
            let weeklyTask = Task { [weak self] () -> [WeeklyUpdateDay] in
                guard let self = self else { return [] }
                do {
                    let html = try await self.getPage(auth: auth, url: weeklyURL, maxAge: PageCacheTTL.weeklyUpdate, forceRefresh: forceRefresh, kind: .weeklyUpdate)
                    return try HTMLParsers.parseWeeklyUpdates(html, baseURL: weeklyURL)
                } catch {
                    return []
                }
            }
            let html = try await getPage(auth: auth, url: homeURL, maxAge: PageCacheTTL.home, forceRefresh: forceRefresh, kind: .home)
            var data = try HTMLParsers.parseHome(html, baseURL: homeURL)
            data.weeklyUpdates = await weeklyTask.value
            PageCache.shared.writeJSON(data, key: cacheKey)
            return data
        } catch {
            if let stale { return stale }
            throw error
        }
    }

    func enrichWeeklyPopular(auth: AuthContext, item: WeeklyPopular) async throws -> WeeklyPopular {
        let base = EsjzoneURL.baseForSession(auth)
        let url = EsjzoneURL.resolve(item.url, base: base)
        guard !url.isEmpty else { throw EsjError.invalidURL }
        let html = try await getPage(auth: auth, url: url, maxAge: PageCacheTTL.detail, kind: .detail)
        guard let doc = HTMLParsers.parseDocument(html, baseURL: url) else { throw EsjError.parse("详情解析失败") }
        let detail = doc.q1(".book-detail") ?? doc.body()
        var preview = ""
        if let element = doc.q1(".book-description, #description, .description, [data-description]") {
            let blocks = ContentParser.parseBlocks(from: element, baseURL: url)
            preview = blocks.compactMap { block -> String? in
                guard block.kind == .paragraph else { return nil }
                let text = block.parts.map { $0.text }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            }.joined(separator: " ")
            preview = preview.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            preview = preview.replacingOccurrences(of: "^(?:小说|小說)(?:web版)?(?:简介|簡介)[:：]\\s*", with: "", options: .regularExpression)
            if preview.count > 100 { preview = String(preview.prefix(99)) + "…" }
        }
        var seenTags = Set<String>()
        var tags: [String] = []
        for tag in doc.q(".widget-tags a, .widget-tags a.tag, a.tag[href*='/tags/'], .book-detail .tags a, .book-tags a") {
            let text = tag.txt()
            if !text.isEmpty && seenTags.insert(text).inserted { tags.append(text) }
        }
        let type = HTMLParsers.stripDetailLabel(detail?.q1("ul li[data-field='type'], ul li")?.txt() ?? "")
        let views = Int((doc.q1("#vtimes")?.txt() ?? "").filter { $0.isNumber }) ?? 0
        let likes = Int((doc.q1("#favorite")?.txt() ?? "").filter { $0.isNumber }) ?? 0
        let author = detail?.q1("ul li a[href^='/tags/'], a[href^='/tags/']")?.txt()
        let name = detail?.q1("h2")?.txt()

        var enriched = item
        let resolvedCover = HTMLParsers.coverURL(fromImage: doc.q1(".product-gallery img, .book-detail img"), baseURL: url)
        if !resolvedCover.isEmpty {
            enriched.coverUrl = resolvedCover
        }
        enriched.descriptionPreview = preview
        enriched.type = type
        if views > 0 { enriched.views = views }
        if likes > 0 { enriched.likes = likes }
        enriched.isAdult = item.isAdult || tags.contains { $0.lowercased() == "r18" }
        if let author = author, !author.isEmpty { enriched.author = author }
        if let name = name, !name.isEmpty { enriched.name = name }
        enriched.enriched = true
        return enriched
    }

    func fetchList(auth: AuthContext, category: Int, sort: Int, page: Int, forceRefresh: Bool = false) async throws -> (cards: [NovelCard], totalPages: Int) {
        let url = EsjzoneURL.listURL(category: category, sort: sort, page: page > 1 ? page : nil, domain: auth.domain)
        return try await fetchListPayload(auth: auth, url: url, maxAge: PageCacheTTL.list, forceRefresh: forceRefresh, kind: .list, cachePrefix: "list-parsed")
    }

    func search(auth: AuthContext, keyword: String, category: Int, sort: Int, page: Int, forceRefresh: Bool = false) async throws -> (cards: [NovelCard], totalPages: Int) {
        let url = EsjzoneURL.tagsURL(keyword: keyword, category: category, sort: sort, page: page > 1 ? page : nil, domain: auth.domain)
        return try await fetchListPayload(auth: auth, url: url, maxAge: PageCacheTTL.search, forceRefresh: forceRefresh, kind: .search, cachePrefix: "search-parsed")
    }

    private func fetchListPayload(
        auth: AuthContext,
        url: String,
        maxAge: TimeInterval,
        forceRefresh: Bool,
        kind: PageKind,
        cachePrefix: String
    ) async throws -> (cards: [NovelCard], totalPages: Int) {
        let cacheKey = cachePrefix + "|" + pageCacheKey(auth: auth, url: url)
        if !forceRefresh, let cached = PageCache.shared.readJSON(ListCachePayload.self, key: cacheKey, maxAge: maxAge) {
            return (cached.cards, cached.totalPages)
        }
        let stale = PageCache.shared.readStaleJSON(ListCachePayload.self, key: cacheKey)
        do {
            let html = try await getPage(auth: auth, url: url, maxAge: maxAge, forceRefresh: forceRefresh, kind: kind)
            let parsed = try HTMLParsers.parseListPage(html, baseURL: url)
            PageCache.shared.writeJSON(ListCachePayload(cards: parsed.cards, totalPages: parsed.totalPages), key: cacheKey)
            return parsed
        } catch {
            if let stale { return (stale.cards, stale.totalPages) }
            throw error
        }
    }

    // MARK: - Detail

    func fetchNovelDetail(auth: AuthContext, url: String, name: String, forceRefresh: Bool = false) async throws -> NovelDetail {
        let base = EsjzoneURL.baseForSession(auth)
        let resolved = EsjzoneURL.resolve(url, base: base)
        guard !resolved.isEmpty else { throw EsjError.invalidURL }
        let cacheKey = "detail-parsed|" + pageCacheKey(auth: auth, url: resolved)
        if !forceRefresh, let cached = PageCache.shared.readJSON(NovelDetail.self, key: cacheKey, maxAge: PageCacheTTL.detail) {
            Diagnostics.log("Detail", "cache hit id=\(cached.novelId)")
            return cached
        }
        let stale = PageCache.shared.readStaleJSON(NovelDetail.self, key: cacheKey)
        let started = Date()
        do {
            let html = try await getPage(auth: auth, url: resolved, maxAge: PageCacheTTL.detail, forceRefresh: forceRefresh, kind: .detail)
            let parseStarted = Date()
            let detail = try HTMLParsers.parseNovelDetail(html, url: resolved, fallbackName: name)
            PageCache.shared.writeJSON(detail, key: cacheKey)
            let parseMS = Int(Date().timeIntervalSince(parseStarted) * 1000)
            let totalMS = Int(Date().timeIntervalSince(started) * 1000)
            Diagnostics.log("Detail", "loaded id=\(detail.novelId) total=\(totalMS)ms parse=\(parseMS)ms html=\(html.count)B")
            return detail
        } catch {
            if let stale { return stale }
            throw error
        }
    }

    // MARK: - Chapter

    func chapterSource(for url: String) -> ChapterSource {
        guard let host = URLComponents(string: url)?.host?.lowercased() else { return .external }
        if EsjzoneURL.isEsjHost(host) { return .esj }
        if host.contains("wenku8") { return .wenku8 }
        return .external
    }

    func getChapter(auth: AuthContext, chapter: Chapter, novelUrl: String?, forceRefresh: Bool = false, allowDownloaded: Bool = true) async throws -> ChapterContent {
        let base = EsjzoneURL.baseForSession(auth)
        let targetURL = EsjzoneURL.resolve(chapter.url, base: base)
        guard !targetURL.isEmpty else { throw EsjError.invalidURL }
        let chapterPath = URL(string: targetURL)?.path ?? targetURL
        if allowDownloaded, let downloaded = DownloadManager.shared.chapter(novelUrl: novelUrl, chapterUrl: targetURL) {
            Diagnostics.log("Chapter", "source=downloaded path=\(chapterPath)")
            MappingFontPreparer.ensureLoaded(for: downloaded)
            return downloaded
        }
        let source = chapterSource(for: targetURL)
        switch source {
        case .esj:
            let key = pageCacheKey(auth: auth, url: targetURL)
            let parsedKey = "chapter-parsed-v4|" + key
            if !forceRefresh, let cached = PageCache.shared.readJSON(ChapterContent.self, key: parsedKey, maxAge: PageCacheTTL.chapter),
               cached.comments != nil {
                Diagnostics.log("Chapter", "source=parsed-cache path=\(chapterPath)")
                MappingFontPreparer.ensureLoaded(for: cached)
                return cached
            }
            if !forceRefresh, let cachedHTML = PageCache.shared.read(key: key, maxAge: PageCacheTTL.chapter),
               let result = try? HTMLParsers.parseChapterWithFont(cachedHTML, chapter: chapter, url: targetURL) {
                Diagnostics.log("Chapter", "source=html-cache path=\(chapterPath) htmlBytes=\(cachedHTML.count)")
                var content = result.content
                var prepared = true
                if let font = result.font {
                    prepared = await MappingFontPreparer.apply(font, to: &content)
                }
                if prepared || result.font == nil {
                    PageCache.shared.writeJSON(content, key: parsedKey)
                }
                return content
            }
            let staleParsed = PageCache.shared.readStaleJSON(ChapterContent.self, key: parsedKey)
            let staleHTML = PageCache.shared.readStale(key: key)
            func staleContent() async -> ChapterContent? {
                if let staleParsed {
                    Diagnostics.log("Chapter", "source=stale-parsed path=\(chapterPath)")
                    MappingFontPreparer.ensureLoaded(for: staleParsed)
                    return staleParsed
                }
                if let staleHTML, let result = try? HTMLParsers.parseChapterWithFont(staleHTML, chapter: chapter, url: targetURL) {
                    Diagnostics.log("Chapter", "source=stale-html path=\(chapterPath) htmlBytes=\(staleHTML.count)")
                    var content = result.content
                    if let font = result.font {
                        _ = await MappingFontPreparer.apply(font, to: &content)
                    }
                    return content
                }
                return nil
            }
            do {
                let html = try await fetchHTML(url: targetURL, kind: .chapter)
                Diagnostics.log("Chapter", "source=network path=\(chapterPath) htmlBytes=\(html.count)")
                let result = try HTMLParsers.parseChapterWithFont(html, chapter: chapter, url: targetURL)
                var content = result.content
                var prepared = true
                if let font = result.font {
                    prepared = await MappingFontPreparer.apply(font, to: &content)
                }
                PageCache.shared.write(key: key, body: html)
                if prepared || result.font == nil {
                    PageCache.shared.writeJSON(content, key: parsedKey)
                }
                return content
            } catch let error as EsjError {
                if case .passwordRequired = error { throw error }
                if case .removed = error {
                    if !forceRefresh, let stale = await staleContent() { return stale }
                    throw error
                }
                if let stale = await staleContent() { return stale }
                throw error
            }
        case .wenku8:
            let html = try await fetchExternalHTML(url: targetURL)
            return try parseExternalChapterHTML(html, chapter: chapter, url: targetURL)
        case .external:
            throw EsjError.unsupportedExternal
        }
    }

    func prefetchChapter(auth: AuthContext, chapter: Chapter, novelUrl: String?) {
        let base = EsjzoneURL.baseForSession(auth)
        let targetURL = EsjzoneURL.resolve(chapter.url, base: base)
        guard !targetURL.isEmpty, chapterSource(for: targetURL) == .esj else { return }
        let parsedKey = "chapter-parsed-v4|" + pageCacheKey(auth: auth, url: targetURL)
        if PageCache.shared.readJSON(ChapterContent.self, key: parsedKey, maxAge: PageCacheTTL.chapter) != nil { return }
        Task.detached(priority: .utility) { [weak self] in
            _ = try? await self?.getChapter(auth: auth, chapter: chapter, novelUrl: novelUrl, forceRefresh: false, allowDownloaded: true)
        }
    }

    func unlockChapter(auth: AuthContext, chapter: Chapter, password: String) async throws -> ChapterContent {
        let base = EsjzoneURL.baseForSession(auth)
        let targetURL = EsjzoneURL.resolve(chapter.url, base: base)
        guard !targetURL.isEmpty else { throw EsjError.invalidURL }
        let html = try await fetchHTML(url: targetURL, kind: .chapter)
        guard let doc = HTMLParsers.parseDocument(html, baseURL: targetURL) else { throw EsjError.parse("章节解析失败") }
        if !HTMLParsers.isPasswordProtectedChapter(doc) {
            let result = try HTMLParsers.parseChapterWithFont(html, chapter: chapter, url: targetURL)
            var content = result.content
            if let font = result.font {
                _ = await MappingFontPreparer.apply(font, to: &content)
            }
            return content
        }
        let token = try await requestAuthToken(auth: auth, url: targetURL)
        let endpoint = EsjzoneURL.resolve("/inc/forum_pw.php", base: base)
        let body = try await postForm(
            url: endpoint,
            form: [("pw", password)],
            auth: auth,
            headers: ["Authorization": token, "X-Requested-With": "XMLHttpRequest", "Accept": "application/json, text/javascript, */*; q=0.01"]
        )
        guard let data = body.data(using: .utf8),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw EsjError.parse("密码响应无效")
        }
        let status: Int? = {
            if let value = payload["status"] as? Int { return value }
            if let value = payload["status"] as? String { return Int(value) }
            if let value = payload["status"] as? Double { return Int(value) }
            if let value = payload["status"] as? NSNumber { return value.intValue }
            return nil
        }()
        if status == 206 {
            throw EsjError.passwordRejected((payload["msg"] as? String)?.nonEmpty ?? "密码错误")
        }
        guard status == 200 else { throw EsjError.passwordRejected("密码验证失败") }
        guard let unlockedHTML = payload["html"] as? String, !unlockedHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw EsjError.emptyContent
        }
        let blocks: [ReaderBlock]
        var fragmentContent: Element?
        do {
            let fragmentDoc = try SwiftSoup.parseBodyFragment(unlockedHTML, targetURL)
            guard let fragmentBody = fragmentDoc.body() else { throw EsjError.emptyContent }
            fragmentContent = fragmentBody
            blocks = ContentParser.parseBlocks(from: fragmentBody, baseURL: targetURL)
        } catch let error as EsjError {
            throw error
        } catch {
            throw EsjError.parse("解锁内容解析失败")
        }
        if blocks.isEmpty { throw EsjError.emptyContent }
        let previous = HTMLParsers.parseChapterNav(doc.q1("a.btn-prev, a[rel='prev'], a[data-direction='previous']"), baseURL: targetURL)
        let next = HTMLParsers.parseChapterNav(doc.q1("a.btn-next, a[rel='next'], a[data-direction='next']"), baseURL: targetURL)
        var content = ChapterContent(
            title: chapter.name,
            url: targetURL,
            blocks: blocks,
            contentHTML: unlockedHTML,
            previous: previous,
            next: next,
            source: .esj
        )
        if let fragmentContent {
            let font = MappingFontExtractor.extract(content: fragmentContent, doc: doc, extraHTML: unlockedHTML)
            if let font {
                _ = await MappingFontPreparer.apply(font, to: &content)
            }
        }
        return content
    }

    // MARK: - Wenku8 external

    private func fetchExternalHTML(url: String) async throws -> String {
        guard let parsed = URL(string: url) else { throw EsjError.invalidURL }
        var request = URLRequest(url: parsed)
        request.httpMethod = "GET"
        request.timeoutInterval = 22
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.wenku8.net/", forHTTPHeaderField: "Referer")
        request.setValue("zh-TW,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        let (data, http, _) = try await perform(request)
        guard (200...299).contains(http.statusCode) else { throw EsjError.http(http.statusCode) }
        let body = decodeText(data, contentType: http.value(forHTTPHeaderField: "Content-Type"))
        let lower = body.lowercased()
        if http.value(forHTTPHeaderField: "cf-mitigated") != nil ||
            lower.contains("just a moment") || lower.contains("challenge-platform") || lower.contains("cf-chl-") ||
            lower.contains("verify you are human") || lower.contains("turnstile") {
            throw EsjError.challenge(url)
        }
        guard let doc = HTMLParsers.parseDocument(body, baseURL: url) else { throw EsjError.parse("文库章节解析失败") }
        guard let content = doc.q1("#content") else { throw EsjError.parse("文库章节内容缺失") }
        let length = content.txt().count
        if length < 20 && content.q("img").isEmpty { throw EsjError.emptyContent }
        return body
    }

    func parseExternalChapterHTML(_ html: String, chapter: Chapter, url: String) throws -> ChapterContent {
        guard let doc = HTMLParsers.parseDocument(html, baseURL: url) else { throw EsjError.parse("章节解析失败") }
        guard let content = doc.q1("#content") else { throw EsjError.parse("章节内容缺失") }
        let blocks = ContentParser.parseBlocks(from: content, baseURL: url)
        if blocks.isEmpty { throw EsjError.emptyContent }
        return ChapterContent(
            title: chapter.name,
            url: url,
            blocks: blocks,
            contentHTML: content.htmlT(),
            previous: nil,
            next: nil,
            source: .wenku8
        )
    }

    // MARK: - Favorites

    func fetchFavorites(auth: AuthContext, sort: String = "udate", page: Int = 1, forceRefresh: Bool = false) async throws -> (items: [CloudFavorite], totalPages: Int) {
        let url = EsjzoneURL.favoritePageURL(sort: sort, page: page, domain: auth.domain)
        let html = try await getPage(auth: auth, url: url, maxAge: PageCacheTTL.accountList, forceRefresh: forceRefresh, kind: .account)
        return try HTMLParsers.parseFavoritePage(html, url: url)
    }

    func fetchAllFavorites(auth: AuthContext, forceRefresh: Bool = true) async throws -> [CloudFavorite] {
        var all: [CloudFavorite] = []
        var page = 1
        var totalPages = 1
        repeat {
            let result = try await fetchFavorites(auth: auth, sort: "udate", page: page, forceRefresh: forceRefresh && page == 1)
            all.append(contentsOf: result.items)
            totalPages = min(max(result.totalPages, 1), 200)
            page += 1
        } while page <= totalPages
        var seen = Set<String>()
        return all.filter { seen.insert($0.url).inserted }
    }

    func toggleFavorite(auth: AuthContext, novelURL: String) async -> Bool {
        let base = EsjzoneURL.baseForSession(auth)
        let fullURL = EsjzoneURL.resolve(novelURL, base: base)
        guard !fullURL.isEmpty else { return false }
        do {
            let token = try await requestAuthToken(auth: auth, url: fullURL)
            let endpoint = EsjzoneURL.resolve("/inc/mem_favorite.php", base: base)
            let body = try await postForm(
                url: endpoint,
                form: [],
                auth: auth,
                headers: ["Authorization": token, "X-Requested-With": "XMLHttpRequest", "Accept": "application/json, text/javascript, */*; q=0.01"]
            )
            let ok = jsonStatus(body) == 200
            if ok {
                let cacheKey = pageCacheKey(auth: auth, url: fullURL)
                PageCache.shared.remove(key: cacheKey)
                PageCache.shared.remove(key: "detail-parsed|" + cacheKey)
            }
            return ok
        } catch {
            return false
        }
    }

    // MARK: - Cloud history

    func fetchCloudHistory(auth: AuthContext, forceRefresh: Bool = false) async throws -> [CloudHistory] {
        let base = EsjzoneURL.baseForSession(auth)
        let url = EsjzoneURL.resolve("/my/view", base: base)
        let html = try await getPage(auth: auth, url: url, maxAge: PageCacheTTL.accountList, forceRefresh: forceRefresh, kind: .account)
        return HTMLParsers.parseHistoryPage(html, baseURL: url)
    }

    func deleteCloudHistory(auth: AuthContext, vid: String) async -> Bool {
        guard !vid.isEmpty else { return false }
        let base = EsjzoneURL.baseForSession(auth)
        let viewURL = EsjzoneURL.resolve("/my/view", base: base)
        do {
            let token = try await requestAuthToken(auth: auth, url: viewURL)
            let endpoint = EsjzoneURL.resolve("/inc/mem_view_del.php", base: base)
            let body = try await postForm(
                url: endpoint,
                form: [("vid", vid)],
                auth: auth,
                headers: ["Authorization": token, "X-Requested-With": "XMLHttpRequest", "Accept": "application/json, text/javascript, */*; q=0.01"]
            )
            let ok = jsonStatus(body) == 200
            if ok { PageCache.shared.remove(key: pageCacheKey(auth: auth, url: viewURL)) }
            return ok
        } catch {
            return false
        }
    }

    // MARK: - Profile / comments / messages

    func fetchProfile(auth: AuthContext, forceRefresh: Bool = false) async throws -> UserProfile {
        let base = EsjzoneURL.baseForSession(auth)
        let url = EsjzoneURL.resolve("/my/profile", base: base)
        let html = try await getPage(auth: auth, url: url, maxAge: PageCacheTTL.profile, forceRefresh: forceRefresh, kind: .account)
        return HTMLParsers.parseProfile(html, baseURL: url)
    }

    func fetchComments(auth: AuthContext, pageURL: String, forceRefresh: Bool = false) async throws -> [Comment] {
        let base = EsjzoneURL.baseForSession(auth)
        let resolved = EsjzoneURL.resolve(pageURL, base: base)
        guard !resolved.isEmpty else { throw EsjError.invalidURL }
        let kind: PageKind = resolved.lowercased().contains("/forum/") ? .chapter : .detail
        let cacheKey = "comments-parsed|" + pageCacheKey(auth: auth, url: resolved)
        if !forceRefresh, let cached = PageCache.shared.readJSON([Comment].self, key: cacheKey, maxAge: PageCacheTTL.detail) {
            return CommentCache.shared.merge(pageURL: resolved, incoming: cached)
        }
        let stale = PageCache.shared.readStaleJSON([Comment].self, key: cacheKey)
        do {
            let html = try await getPage(auth: auth, url: resolved, maxAge: PageCacheTTL.detail, forceRefresh: forceRefresh, kind: kind)
            guard let doc = HTMLParsers.parseDocument(html, baseURL: resolved) else {
                if let cached = CommentCache.shared.load(pageURL: resolved) { return cached }
                return stale.map { CommentCache.shared.merge(pageURL: resolved, incoming: $0) } ?? []
            }
            let fresh = HTMLParsers.parseComments(doc, baseURL: resolved)
            let comments = CommentCache.shared.merge(pageURL: resolved, incoming: fresh)
            PageCache.shared.writeJSON(comments, key: cacheKey)
            return comments
        } catch {
            if let cached = CommentCache.shared.load(pageURL: resolved) { return cached }
            if let stale { return CommentCache.shared.merge(pageURL: resolved, incoming: stale) }
            throw error
        }
    }

    func fetchSystemMessages(auth: AuthContext, forceRefresh: Bool = false) async throws -> [SystemMessage] {
        let base = EsjzoneURL.baseForSession(auth)
        let url = EsjzoneURL.resolve("/my/sys", base: base)
        let html = try await getPage(auth: auth, url: url, maxAge: PageCacheTTL.accountList, forceRefresh: forceRefresh, kind: .account)
        return HTMLParsers.parseSystemMessages(html, baseURL: url)
    }

    // MARK: - Chapter like / tag index

    func likeChapter(auth: AuthContext, chapterURL: String) async throws -> Int {
        guard auth.loggedIn else { throw EsjError.notLoggedIn }
        let base = EsjzoneURL.baseForSession(auth)
        let resolved = EsjzoneURL.resolve(chapterURL, base: base)
        guard !resolved.isEmpty, let ids = EsjzoneURL.forumIds(from: resolved) else { throw EsjError.invalidURL }
        let endpoint = EsjzoneURL.resolve("/inc/forum_likes.php", base: base)

        func send(token: String) async throws -> [String: Any]? {
            let body = try await postForm(
                url: endpoint,
                form: [("code", ids.board), ("id", ids.thread)],
                auth: auth,
                headers: [
                    "Authorization": token,
                    "Referer": resolved,
                    "Origin": base,
                    "X-Requested-With": "XMLHttpRequest",
                    "Accept": "application/json, text/javascript, */*; q=0.01"
                ]
            )
            return jsonObject(body)
        }

        let profileToken = (try? await requestAuthToken(auth: auth, url: EsjzoneURL.resolve("/my/profile", base: base))) ?? ""
        if !profileToken.isEmpty {
            do {
                if let payload = try await send(token: profileToken) {
                    if intValue(payload["status"]) == 200 {
                        PageCache.shared.remove(key: pageCacheKey(auth: auth, url: resolved))
                        Diagnostics.log("Like", "success via profile token")
                        return intValue(payload["likes"]) ?? 0
                    }
                    Diagnostics.log("Like", "profile token rejected status=\(stringValue(payload["status"])), retry chapter token")
                } else {
                    Diagnostics.log("Like", "profile token response invalid, retry chapter token")
                }
            } catch let error as EsjError {
                if case .http = error {
                    Diagnostics.log("Like", "profile token http failed, retry chapter token")
                } else {
                    throw error
                }
            } catch {
                throw error
            }
        }

        let chapterToken = try await requestAuthToken(auth: auth, url: resolved)
        guard let payload = try await send(token: chapterToken) else { throw EsjError.parse("点赞响应无效") }
        let status = intValue(payload["status"])
        guard status == 200 else {
            let message = stringValue(payload["msg"]).nonEmpty ?? "点赞失败"
            throw EsjError.parse(message)
        }
        PageCache.shared.remove(key: pageCacheKey(auth: auth, url: resolved))
        Diagnostics.log("Like", "success via chapter token")
        return intValue(payload["likes"]) ?? 0
    }

    func fetchTagPage(auth: AuthContext, tag: String, page: Int, forceRefresh: Bool = false) async throws -> (ids: [String], totalPages: Int) {
        let url = EsjzoneURL.tagIndexURL(tag: tag, page: page, domain: auth.domain)
        let result = try await fetchListPayload(auth: auth, url: url, maxAge: PageCacheTTL.search, forceRefresh: forceRefresh, kind: .search, cachePrefix: "tag-parsed")
        let ids = result.cards.compactMap { EsjzoneURL.novelId(from: $0.url) }
        return (ids, result.totalPages)
    }

    // MARK: - Comments interaction

    private func jsonObject(_ body: String) -> [String: Any]? {
        guard let data = body.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func stringValue(_ raw: Any?) -> String {
        if let value = raw as? String { return value }
        if let value = raw as? NSNumber { return value.stringValue }
        if let value = raw as? Int { return String(value) }
        if let value = raw as? Double { return String(value) }
        return raw.map { "\($0)" } ?? ""
    }

    private func intValue(_ raw: Any?) -> Int? {
        if let value = raw as? Int { return value }
        if let value = raw as? NSNumber { return value.intValue }
        if let value = raw as? Double { return Int(value) }
        if let value = raw as? String { return Int(value.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private func htmlEscape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private func dataType(for url: String) -> String {
        if url.contains("/forum/") || url.contains("/read/") { return "forum" }
        return "books"
    }

    private func actionMessage(payload: [String: Any], fallback: String) -> String {
        let swal = stringValue(payload["swal"]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !swal.isEmpty { return swal }
        let msg = stringValue(payload["msg"]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !msg.isEmpty { return msg }
        return fallback
    }

    func postComment(
        auth: AuthContext,
        pageURL: String,
        content: String,
        replyTo: String? = nil,
        nickname: String? = nil
    ) async -> CommentActionResult {
        guard auth.loggedIn else { return CommentActionResult(success: false, message: "请先登录") }
        let base = EsjzoneURL.baseForSession(auth)
        let target = EsjzoneURL.resolve(pageURL, base: base)
        guard !target.isEmpty else { return CommentActionResult(success: false, message: "链接无效") }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return CommentActionResult(success: false, message: "请输入评论内容") }
        let data = dataType(for: target)
        if data == "forum" {
            _ = try? await getPage(auth: auth, url: target, maxAge: 0, forceRefresh: true, kind: .chapter)
        }
        var token = (try? await requestAuthToken(auth: auth, url: target)) ?? ""
        if token.isEmpty {
            token = (try? await requestAuthToken(auth: auth, url: EsjzoneURL.resolve("/my/login", base: base))) ?? ""
        }
        let bodyContent = htmlEscape(trimmed).replacingOccurrences(of: "\n", with: "<br>")
        let html = "<p>\(bodyContent)</p>"
        var form: [(String, String)] = [("content", html), ("data", data)]
        var forumID = "0"
        if data == "forum" {
            if let ids = EsjzoneURL.forumIds(from: target) { forumID = ids.thread }
            form.append(("forum_id", forumID))
        }
        if let replyTo = replyTo?.trimmingCharacters(in: .whitespacesAndNewlines), !replyTo.isEmpty {
            form.append(("reply", replyTo))
            if data != "forum" { form.append(("forum_id", forumID)) }
        }
        if let nickname = nickname?.trimmingCharacters(in: .whitespacesAndNewlines), !nickname.isEmpty {
            form.append(("nickname", nickname))
        }
        do {
            let body = try await postForm(
                url: EsjzoneURL.resolve("/inc/forum_reply.php", base: base),
                form: form,
                auth: auth,
                headers: [
                    "Authorization": token,
                    "Referer": target,
                    "Origin": base,
                    "X-Requested-With": "XMLHttpRequest",
                    "Accept": "application/json, text/javascript, */*; q=0.01"
                ]
            )
            guard let payload = jsonObject(body) else {
                if body.contains("login") || body.contains("登入") {
                    return CommentActionResult(success: false, message: "发表失败，请确认登录状态")
                }
                return CommentActionResult(success: false, message: "服务器响应无效")
            }
            let status = intValue(payload["status"])
            let msg = actionMessage(payload: payload, fallback: "")
            let reload = stringValue(payload["reload"])
            let anchor = stringValue(payload["anchor"])
            let comments = stringValue(payload["comments"])
            let url = stringValue(payload["url"])
            let id = stringValue(payload["id"])
            let isExplicitError = status == 303 || status == 403 || url.contains("login") ||
                msg.contains("請先登入") || msg.contains("请先登录") || msg.contains("未登入") || msg.contains("未登录") ||
                msg.contains("失敗") || msg.contains("失败") || msg.contains("禁止") || msg.contains("權限") || msg.contains("权限")
            let isSuccess = !isExplicitError && (reload == "1" || reload == "true" ||
                !comments.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                (!anchor.isEmpty && anchor != "#") || !id.isEmpty ||
                msg.contains("成功") || msg.contains("已送出") || msg.contains("感謝") || msg.contains("发表") || msg.contains("發布"))
            if isSuccess {
                return CommentActionResult(success: true, message: msg.isEmpty ? "评论已发表" : msg)
            }
            return CommentActionResult(success: false, message: msg.isEmpty ? "发表失败，请稍后重试" : msg)
        } catch {
            return CommentActionResult(success: false, message: (error as? EsjError)?.localizedDescription ?? error.localizedDescription)
        }
    }

    func deleteComment(auth: AuthContext, pageURL: String, commentID: String, type: String = "reply") async -> CommentActionResult {
        guard auth.loggedIn else { return CommentActionResult(success: false, message: "请先登录") }
        let base = EsjzoneURL.baseForSession(auth)
        let target = EsjzoneURL.resolve(pageURL, base: base)
        guard !target.isEmpty else { return CommentActionResult(success: false, message: "链接无效") }
        let data = dataType(for: target)
        _ = try? await getPage(auth: auth, url: target, maxAge: 0, forceRefresh: true, kind: data == "forum" ? .chapter : .detail)
        var token = (try? await requestAuthToken(auth: auth, url: target)) ?? ""
        if token.isEmpty {
            token = (try? await requestAuthToken(auth: auth, url: EsjzoneURL.resolve("/my/login", base: base))) ?? ""
        }
        let rid = commentID.split(separator: "-").first.map(String.init) ?? commentID
        let endpoint = target.contains("guestbook")
            ? EsjzoneURL.resolve("/inc/ga_del.php", base: base)
            : EsjzoneURL.resolve("/inc/forum_del.php", base: base)
        let headers = [
            "Authorization": token,
            "Referer": target,
            "Origin": base,
            "X-Requested-With": "XMLHttpRequest",
            "Accept": "application/json, text/javascript, */*; q=0.01"
        ]
        let variants: [[(String, String)]] = type == "post"
            ? [[("type", "post"), ("data", data), ("rid", rid)]]
            : [
                [("type", ""), ("data", data), ("rid", rid)],
                [("type", "reply"), ("data", data), ("rid", rid)],
                [("data", data), ("rid", rid)]
            ]
        for form in variants {
            do {
                let body = try await postForm(url: endpoint, form: form, auth: auth, headers: headers)
                if let payload = jsonObject(body), intValue(payload["status"]) == 200 {
                    return CommentActionResult(success: true, message: actionMessage(payload: payload, fallback: "已删除评论"))
                }
            } catch {
                continue
            }
        }
        return CommentActionResult(success: false, message: "删除失败，请确认是否为本人评论或登录状态")
    }

    func reportComment(auth: AuthContext, pageURL: String, commentID: String, category: String, memo: String) async -> CommentActionResult {
        guard auth.loggedIn else { return CommentActionResult(success: false, message: "请先登录") }
        let base = EsjzoneURL.baseForSession(auth)
        let target = EsjzoneURL.resolve(pageURL, base: base)
        guard !target.isEmpty else { return CommentActionResult(success: false, message: "链接无效") }
        let data = dataType(for: target)
        let token = (try? await requestAuthToken(auth: auth, url: target)) ?? ""
        let rid = commentID.split(separator: "-").first.map(String.init) ?? commentID
        do {
            let body = try await postForm(
                url: EsjzoneURL.resolve("/inc/forum_report.php", base: base),
                form: [("category", category), ("rid", rid), ("data", data), ("memo", memo)],
                auth: auth,
                headers: [
                    "Authorization": token,
                    "Referer": target,
                    "Origin": base,
                    "X-Requested-With": "XMLHttpRequest",
                    "Accept": "application/json, text/javascript, */*; q=0.01"
                ]
            )
            if let payload = jsonObject(body) {
                let status = intValue(payload["status"])
                let msg = actionMessage(payload: payload, fallback: "举报已提交")
                let success = status == 200 || payload["swal"] != nil || msg.contains("成功") || msg.contains("感謝") || msg.contains("已")
                return CommentActionResult(success: success, message: msg)
            }
            return CommentActionResult(success: true, message: "举报已提交")
        } catch {
            return CommentActionResult(success: false, message: (error as? EsjError)?.localizedDescription ?? error.localizedDescription)
        }
    }

    // MARK: - Forum board / thread

    private func authorizedGet(url: String, auth: AuthContext, headers: [String: String]) async throws -> String {
        guard let parsed = URL(string: url) else { throw EsjError.invalidURL }
        var request = URLRequest(url: parsed)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        var allHeaders = baseHeaders()
        allHeaders["Accept"] = "application/json, text/javascript, */*; q=0.01"
        allHeaders["X-Requested-With"] = "XMLHttpRequest"
        for (key, value) in headers { allHeaders[key] = value }
        let cookieHeader = cookieHeader(for: parsed)
        if !cookieHeader.isEmpty { allHeaders["Cookie"] = cookieHeader }
        for (key, value) in allHeaders { request.setValue(value, forHTTPHeaderField: key) }
        let (data, http, redirectCookies) = try await perform(request)
        if let host = parsed.host, let domain = sessionDomain(for: host) {
            var cookies = redirectCookies
            cookies = mergeCookieDictionaries(cookies, extractSetCookies(http, url: parsed))
            if !cookies.isEmpty { SessionStore.shared.mergeCookies(domain: domain, cookies: cookies) }
        }
        guard (200...299).contains(http.statusCode) else { throw EsjError.http(http.statusCode) }
        return decodeText(data, contentType: http.value(forHTTPHeaderField: "Content-Type"))
    }

    func fetchForumPosts(auth: AuthContext, forumURL: String, forceRefresh: Bool = false) async throws -> [ForumPost] {
        let base = EsjzoneURL.baseForSession(auth)
        let resolved = EsjzoneURL.resolve(forumURL, base: base)
        guard !resolved.isEmpty else { throw EsjError.invalidURL }
        let cacheKey = "forum-posts|" + pageCacheKey(auth: auth, url: resolved)
        if !forceRefresh, let cached = PageCache.shared.readJSON([ForumPost].self, key: cacheKey, maxAge: PageCacheTTL.forum), !cached.isEmpty {
            Diagnostics.log("Cache", "hit forum posts \(URL(string: resolved)?.path ?? resolved)")
            return cached
        }
        let stale = PageCache.shared.readStaleJSON([ForumPost].self, key: cacheKey).flatMap { $0.isEmpty ? nil : $0 }
        do {
            let html = try await getPage(auth: auth, url: resolved, maxAge: PageCacheTTL.detail, forceRefresh: forceRefresh, kind: .generic)
            var total = 0
            if let doc = HTMLParsers.parseDocument(html, baseURL: resolved) {
                let dataURL = doc.q1("#dataTable")?.attrT("data-url") ?? ""
                if let raw = HTMLParsers.firstMatch(in: dataURL, pattern: "=([0-9]+)") {
                    total = Int(raw) ?? 0
                }
            }
            let totalRows = min(max(20, ((max(total, 1) + 19) / 20) * 20), 1000)
            let limit = min(max(total, 20), 1000)
            let token = (try? await requestAuthToken(auth: auth, url: resolved)) ?? ""
            var components = URLComponents(string: base + "/inc/forum_list_data.php")
            components?.queryItems = [
                URLQueryItem(name: "totalRows", value: "\(totalRows)"),
                URLQueryItem(name: "sort", value: "cdate"),
                URLQueryItem(name: "order", value: "asc"),
                URLQueryItem(name: "offset", value: "0"),
                URLQueryItem(name: "limit", value: "\(limit)")
            ]
            guard let endpoint = components?.url?.absoluteString else { return stale ?? [] }
            let body = try await authorizedGet(url: endpoint, auth: auth, headers: ["Authorization": token, "Referer": resolved, "Origin": base])
            guard let payload = jsonObject(body), intValue(payload["status"]) == 200 else {
                return stale ?? []
            }
            let rawRows = (payload["rows"] as? [[String: Any]]) ?? []
            let posts = HTMLParsers.parseForumRows(rawRows, baseURL: resolved)
            if !posts.isEmpty {
                PageCache.shared.writeJSON(posts, key: cacheKey)
                return posts
            }
            return stale ?? posts
        } catch {
            if let stale { return stale }
            throw error
        }
    }

    func fetchForumThread(auth: AuthContext, url: String, forceRefresh: Bool = false) async throws -> (title: String, blocks: [ReaderBlock], comments: [Comment]) {
        let base = EsjzoneURL.baseForSession(auth)
        let resolved = EsjzoneURL.resolve(url, base: base)
        guard !resolved.isEmpty else { throw EsjError.invalidURL }
        let cacheKey = "forum-thread|" + pageCacheKey(auth: auth, url: resolved)
        if !forceRefresh, let cached = PageCache.shared.readJSON(ForumThreadCachePayload.self, key: cacheKey, maxAge: PageCacheTTL.forum) {
            Diagnostics.log("Cache", "hit forum thread \(URL(string: resolved)?.path ?? resolved)")
            return (cached.title, cached.blocks, cached.comments)
        }
        do {
            let html = try await getPage(auth: auth, url: resolved, maxAge: PageCacheTTL.detail, forceRefresh: forceRefresh, kind: .chapter)
            guard let doc = HTMLParsers.parseDocument(html, baseURL: resolved) else { throw EsjError.parse("贴文解析失败") }
            let title = doc.q1("h2")?.txt() ?? ""
            let contentElement = HTMLParsers.selectChapterContent(doc) ?? doc.q1(".forum-content")
            var blocks: [ReaderBlock] = []
            if let contentElement = contentElement {
                blocks = ContentParser.parseBlocks(from: contentElement, baseURL: resolved)
            }
            let comments = HTMLParsers.parseComments(doc, baseURL: resolved)
            let payload = ForumThreadCachePayload(title: title, blocks: blocks, comments: comments)
            PageCache.shared.writeJSON(payload, key: cacheKey)
            return (title, blocks, comments)
        } catch {
            if let stale = PageCache.shared.readStaleJSON(ForumThreadCachePayload.self, key: cacheKey) {
                return (stale.title, stale.blocks, stale.comments)
            }
            throw error
        }
    }

    // MARK: - Account lists / messages

    func fetchAccountItems(auth: AuthContext, kind: AccountListKind, forceRefresh: Bool = false) async throws -> [AccountListItem] {
        let base = EsjzoneURL.baseForSession(auth)
        let url = EsjzoneURL.resolve(kind.path, base: base)
        let started = Date()
        do {
            let html = try await getPage(auth: auth, url: url, maxAge: PageCacheTTL.accountList, forceRefresh: forceRefresh, kind: .account, timeout: 60)
            let items: [AccountListItem]
            if kind == .messages {
                items = HTMLParsers.parseMessageConversations(html, baseURL: url)
            } else {
                items = HTMLParsers.parseAccountItems(html, baseURL: url)
            }
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            Diagnostics.log("Account", "\(kind.rawValue) loaded \(items.count) items \(elapsed)ms html=\(html.count)")
            return items
        } catch {
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            Diagnostics.log("Account", "\(kind.rawValue) failed \(elapsed)ms: \(error.localizedDescription)")
            throw error
        }
    }

    func fetchPrivateMessageThread(auth: AuthContext, chatDataID: String, targetName: String = "", pageURL: String? = nil) async throws -> MessageThread {
        guard auth.loggedIn else { throw EsjError.notLoggedIn }
        let base = EsjzoneURL.baseForSession(auth)
        let page = EsjzoneURL.resolve(pageURL ?? "/my/message", base: base)
        let token = (try? await requestAuthToken(auth: auth, url: page)) ?? ""
        let body = try await postForm(
            url: EsjzoneURL.resolve("/inc/load_msg.php", base: base),
            form: [("uid", chatDataID)],
            auth: auth,
            headers: [
                "Authorization": token,
                "Referer": page,
                "Origin": base,
                "X-Requested-With": "XMLHttpRequest",
                "Accept": "application/json, text/javascript, */*; q=0.01"
            ]
        )
        guard let payload = jsonObject(body) else { throw EsjError.parse("私信响应无效") }
        guard intValue(payload["status"]) == 200 else {
            throw EsjError.parse(actionMessage(payload: payload, fallback: "加载私信失败"))
        }
        let room = stringValue(payload["room"])
        let uid = stringValue(payload["uid"])
        let html = stringValue(payload["html"])
        let messages = HTMLParsers.parseChatMessages(html, baseURL: base)
        let title = targetName.isEmpty ? "私信对话" : "与 \(targetName) 的对话"
        return MessageThread(room: room, uid: uid, title: title, targetName: targetName, sendEndpoint: "mem_msg", messages: messages)
    }

    func sendPrivateMessage(auth: AuthContext, room: String, uid: String, content: String) async -> CommentActionResult {
        guard auth.loggedIn else { return CommentActionResult(success: false, message: "请先登录") }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return CommentActionResult(success: false, message: "请输入私信内容") }
        if trimmed.count > 500 { return CommentActionResult(success: false, message: "私信内容不可超过 500 字") }
        let base = EsjzoneURL.baseForSession(auth)
        let page = EsjzoneURL.resolve("/my/message", base: base)
        let token = (try? await requestAuthToken(auth: auth, url: page)) ?? ""
        let formatted = htmlEscape(trimmed)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: "<br>")
        do {
            let body = try await postForm(
                url: EsjzoneURL.resolve("/inc/mem_msg.php", base: base),
                form: [("room", room), ("uid", uid), ("content", formatted)],
                auth: auth,
                headers: [
                    "Authorization": token,
                    "Referer": page,
                    "Origin": base,
                    "X-Requested-With": "XMLHttpRequest",
                    "Accept": "application/json, text/javascript, */*; q=0.01"
                ]
            )
            if let payload = jsonObject(body) {
                let status = intValue(payload["status"])
                let messageHTML = stringValue(payload["message"])
                let msg = actionMessage(payload: payload, fallback: "")
                let success = !messageHTML.isEmpty || (status == 200 && msg.isEmpty)
                return CommentActionResult(success: success, message: msg.isEmpty ? (success ? "私信已发送" : "私信发送失败") : msg)
            }
            return CommentActionResult(success: false, message: "服务器响应无效")
        } catch {
            return CommentActionResult(success: false, message: (error as? EsjError)?.localizedDescription ?? error.localizedDescription)
        }
    }

    // MARK: - Profile edit / public profile

    func fetchProfileEdit(auth: AuthContext, forceRefresh: Bool = true) async throws -> ProfileEditData {
        let base = EsjzoneURL.baseForSession(auth)
        let url = EsjzoneURL.resolve("/my/profile", base: base)
        let html = try await getPage(auth: auth, url: url, maxAge: 0, forceRefresh: forceRefresh, kind: .account)
        return HTMLParsers.parseProfileEdit(html, baseURL: url)
    }

    func updateProfile(auth: AuthContext, data: ProfileEditData, password: String?, confirmPassword: String?) async -> CommentActionResult {
        guard auth.loggedIn else { return CommentActionResult(success: false, message: "请先登录") }
        let base = EsjzoneURL.baseForSession(auth)
        let page = EsjzoneURL.resolve("/my/profile", base: base)
        let token = (try? await requestAuthToken(auth: auth, url: page)) ?? ""
        var form: [(String, String)] = [
            ("nickname", data.nickname.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("old_nick", data.oldNick.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("age", data.age),
            ("open_msg", data.openMsg),
            ("display_post", data.displayPost),
            ("blacklist", data.blacklist),
            ("rmlist", data.rmlist),
            ("content", data.bio)
        ]
        if let password = password?.trimmingCharacters(in: .whitespacesAndNewlines), !password.isEmpty {
            form.append(("pwd", password))
            form.append(("pwd2", confirmPassword?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""))
        }
        do {
            let body = try await postForm(
                url: EsjzoneURL.resolve("/inc/mem_edit.php", base: base),
                form: form,
                auth: auth,
                headers: [
                    "Authorization": token,
                    "Referer": page,
                    "Origin": base,
                    "X-Requested-With": "XMLHttpRequest",
                    "Accept": "application/json, text/javascript, */*; q=0.01"
                ]
            )
            if let payload = jsonObject(body) {
                let status = intValue(payload["status"])
                let msg = actionMessage(payload: payload, fallback: "个人资料已保存")
                let success = status == 200 || status == 1 || payload["swal"] != nil || msg.contains("成功") || msg.contains("已")
                return CommentActionResult(success: success, message: msg)
            }
            return CommentActionResult(success: true, message: "个人资料已保存")
        } catch {
            return CommentActionResult(success: false, message: (error as? EsjError)?.localizedDescription ?? error.localizedDescription)
        }
    }

    func fetchUserProfile(auth: AuthContext, uid: String, forceRefresh: Bool = false) async throws -> UserProfile {
        let base = EsjzoneURL.baseForSession(auth)
        var url = EsjzoneURL.resolve("/my/profile.html", base: base)
        if !uid.isEmpty { url += "?uid=\(uid)" }
        let html = try await getPage(auth: auth, url: url, maxAge: PageCacheTTL.profile, forceRefresh: forceRefresh, kind: .account)
        var profile = HTMLParsers.parseProfile(html, baseURL: url)
        if profile.uid == nil, !uid.isEmpty { profile.uid = uid }
        return profile
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
