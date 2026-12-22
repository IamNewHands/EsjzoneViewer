import Foundation
import SwiftUI
import Observation

@MainActor
@Observable
final class AppStore {
    // MARK: - Session

    var currentDomain: String
    var email: String?
    var guestMode: Bool = false
    var isAuthenticated: Bool = false
    var profile: UserProfile?
    var profileNeedsRefresh: Bool = false

    // MARK: - Settings

    var themeMode: ThemeMode
    var palette: Palette
    var showAdult: Bool
    var hideHomeRecommendations: Bool
    var lowDataMode: Bool
    var chineseVariant: ChineseVariant
    var filteredTags: [String]
    var tagFilterEnabled: Bool
    var tagIndexes: [String: TagIndex]
    var tagSyncing: Bool = false
    var reader: ReaderPreferences
    var commentsDescending: Bool

    // MARK: - Local data

    var bookshelf: [BookshelfEntry]
    var localHistory: [LocalReadingRecord]
    var bookmarks: [ReaderBookmark]
    var searchHistory: [String]
    var readingStats: [String: Double]

    // MARK: - UI

    var selectedTab: AppTab = .home
    var toast: String?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var coverFillTask: Task<Void, Never>?
    @ObservationIgnored private var tagSyncPending = false
    @ObservationIgnored private var readerSaveTask: Task<Void, Never>?
    @ObservationIgnored private var novelFilterCacheValid = false
    @ObservationIgnored private var hiddenNovelIdsCache = Set<String>()
    @ObservationIgnored private var hiddenTagKeysCache = Set<String>()

    // MARK: - Init

    init() {
        let defaults = UserDefaults.standard
        let storedDomain = defaults.string(forKey: "esj.domain") ?? EsjzoneURL.defaultDomain
        var domain = EsjzoneURL.domains.contains(storedDomain) ? storedDomain : EsjzoneURL.defaultDomain
        if !SessionStore.shared.hasCredentials(domain), let other = SessionStore.shared.loggedDomains.first {
            domain = other
        }
        let storedEmail = SessionStore.shared.email(for: domain)
        let authenticated = SessionStore.shared.hasCredentials(domain)
        currentDomain = domain
        email = storedEmail
        isAuthenticated = authenticated
        profile = authenticated ? Self.loadProfileCache(domain: domain, email: storedEmail) : nil
        themeMode = ThemeMode(rawValue: defaults.string(forKey: "esj.themeMode") ?? "") ?? .system
        palette = Palette(rawValue: defaults.string(forKey: "esj.palette") ?? "") ?? .crimson
        showAdult = defaults.object(forKey: "esj.showAdult") as? Bool ?? true
        hideHomeRecommendations = defaults.object(forKey: "esj.hideHomeRecommendations") as? Bool ?? true
        lowDataMode = defaults.object(forKey: "esj.lowData") as? Bool ?? false
        chineseVariant = ChineseVariant(rawValue: defaults.string(forKey: "esj.chineseVariant") ?? "") ?? .simplified
        let storedTags = defaults.stringArray(forKey: "esj.filteredTags") ?? ["TS"]
        var uniqueTags: [String] = []
        var seenTagKeys = Set<String>()
        for tag in storedTags {
            let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seenTagKeys.insert(trimmed.lowercased()).inserted else { continue }
            uniqueTags.append(trimmed)
        }
        filteredTags = uniqueTags
        tagFilterEnabled = defaults.object(forKey: "esj.tagFilterEnabled") as? Bool ?? true
        tagIndexes = LocalStore.load([String: TagIndex].self, from: "tag_indexes.json") ?? [:]
        if let data = defaults.data(forKey: "esj.reader"), let decoded = try? JSONDecoder().decode(ReaderPreferences.self, from: data) {
            reader = decoded
        } else {
            reader = ReaderPreferences()
        }
        commentsDescending = defaults.bool(forKey: "esj.commentsDescending")
        let storedShelf = LocalStore.load([BookshelfEntry].self, from: "bookshelf.json") ?? []
        let storedHistory = LocalStore.load([LocalReadingRecord].self, from: "history.json") ?? []
        bookshelf = Self.deduplicatedBookshelf(storedShelf)
        localHistory = Self.deduplicatedHistory(storedHistory)
        bookmarks = LocalStore.load([ReaderBookmark].self, from: "bookmarks.json") ?? []
        searchHistory = LocalStore.load([String].self, from: "search.json") ?? []
        readingStats = LocalStore.load([String: Double].self, from: "stats.json") ?? [:]
        DownloadManager.shared.load()
        if bookshelf.count != storedShelf.count { saveBookshelf() }
        if localHistory.count != storedHistory.count { saveHistory() }
    }

    private static func sameNovel(_ lhs: String, _ rhs: String) -> Bool {
        let identity = EsjzoneURL.novelIdentity(lhs)
        return !identity.isEmpty && identity == EsjzoneURL.novelIdentity(rhs)
    }

    private static func deduplicatedBookshelf(_ entries: [BookshelfEntry]) -> [BookshelfEntry] {
        var result: [BookshelfEntry] = []
        var indexByIdentity: [String: Int] = [:]
        for entry in entries {
            let identity = EsjzoneURL.novelIdentity(entry.url)
            guard !identity.isEmpty else {
                result.append(entry)
                continue
            }
            if let index = indexByIdentity[identity] {
                result[index] = mergedBookshelf(result[index], entry)
            } else {
                indexByIdentity[identity] = result.count
                result.append(entry)
            }
        }
        return result
    }

    private static func mergedBookshelf(_ keep: BookshelfEntry, _ other: BookshelfEntry) -> BookshelfEntry {
        var merged = keep
        let preferOther = other.updatedAt > keep.updatedAt
        if merged.coverUrl.isEmpty || (preferOther && !other.coverUrl.isEmpty) {
            merged.coverUrl = other.coverUrl
        }
        if (merged.author ?? "").isEmpty || (preferOther && !(other.author ?? "").isEmpty) {
            merged.author = other.author
        }
        if let otherLatest = other.latestTitle, !otherLatest.isEmpty,
           (merged.latestTitle ?? "").isEmpty || preferOther {
            merged.latestTitle = otherLatest
            merged.latestUrl = other.latestUrl ?? merged.latestUrl
        }
        if let otherRead = other.lastReadAt, otherRead > (merged.lastReadAt ?? .distantPast) {
            merged.lastReadAt = otherRead
        }
        if merged.isAdult == nil { merged.isAdult = other.isAdult }
        merged.pendingSync = merged.pendingSync || other.pendingSync
        merged.updatedAt = max(merged.updatedAt, other.updatedAt)
        return merged
    }

    private static func deduplicatedHistory(_ records: [LocalReadingRecord]) -> [LocalReadingRecord] {
        var result: [LocalReadingRecord] = []
        var indexByIdentity: [String: Int] = [:]
        for record in records {
            let identity = EsjzoneURL.novelIdentity(record.novelUrl)
            guard !identity.isEmpty else {
                result.append(record)
                continue
            }
            if let index = indexByIdentity[identity] {
                let keep = result[index]
                var merged = keep.lastReadAt >= record.lastReadAt ? keep : record
                merged.duration = keep.duration + record.duration
                if merged.coverUrl.isEmpty {
                    merged.coverUrl = keep.coverUrl.isEmpty ? record.coverUrl : keep.coverUrl
                }
                result[index] = merged
            } else {
                indexByIdentity[identity] = result.count
                result.append(record)
            }
        }
        return result.sorted { $0.lastReadAt > $1.lastReadAt }
    }

    // MARK: - Computed

    var isLoggedIn: Bool { isAuthenticated }
    var isGuest: Bool { !isLoggedIn && guestMode }
    var auth: AuthContext { AuthContext(domain: currentDomain, loggedIn: isLoggedIn, email: email) }
    var downloads: DownloadManager { DownloadManager.shared }

    var hasAnySession: Bool { SessionStore.shared.hasAnyCredentials() }

    func isLoggedIn(domain: String) -> Bool {
        SessionStore.shared.hasCredentials(domain)
    }

    func email(domain: String) -> String? {
        SessionStore.shared.email(for: domain)
    }

    // MARK: - Auth actions

    func login(email: String, password: String) async -> LoginOutcome {
        let result = await EsjzoneClient.shared.loginMirrors(email: email, password: password, preferredDomain: currentDomain)
        if case .success(let session) = result.outcome {
            currentDomain = session.domain
            self.email = session.email
            guestMode = false
            isAuthenticated = true
            selectedTab = .home
            profile = nil
            UserDefaults.standard.set(currentDomain, forKey: "esj.domain")
        }
        return result.outcome
    }

    func logout() async {
        let previousDomain = currentDomain
        let previousEmail = email
        for domain in SessionStore.shared.loggedDomains {
            await EsjzoneClient.shared.logout(domain: domain)
        }
        SessionStore.shared.clear()
        Self.deleteProfileCache(domain: previousDomain, email: previousEmail)
        email = nil
        profile = nil
        guestMode = false
        isAuthenticated = false
        showToast("已退出登录")
    }

    func switchDomain(_ domain: String) {
        guard EsjzoneURL.domains.contains(domain) else { return }
        currentDomain = domain
        email = SessionStore.shared.email(for: domain)
        isAuthenticated = SessionStore.shared.hasCredentials(domain)
        profile = isAuthenticated ? Self.loadProfileCache(domain: domain, email: email) : nil
        UserDefaults.standard.set(domain, forKey: "esj.domain")
        if !isAuthenticated { guestMode = true }
    }

    // MARK: - Profile cache

    private static func profileCacheName(domain: String, email: String?) -> String {
        let raw = "\(domain)|\(email ?? "")"
        let safe = raw.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        return "profile_\(safe).json"
    }

    private static func loadProfileCache(domain: String, email: String?) -> UserProfile? {
        LocalStore.load(UserProfile.self, from: profileCacheName(domain: domain, email: email))
    }

    private static func deleteProfileCache(domain: String, email: String?) {
        LocalStore.delete(profileCacheName(domain: domain, email: email))
    }

    func cacheProfile(_ profile: UserProfile) {
        LocalStore.save(profile, to: Self.profileCacheName(domain: currentDomain, email: email))
    }

    func enterGuestMode() {
        guestMode = true
    }

    // MARK: - Settings actions

    func setThemeMode(_ mode: ThemeMode) {
        themeMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "esj.themeMode")
    }

    func setPalette(_ value: Palette) {
        palette = value
        UserDefaults.standard.set(value.rawValue, forKey: "esj.palette")
    }

    func setShowAdult(_ value: Bool) {
        showAdult = value
        UserDefaults.standard.set(value, forKey: "esj.showAdult")
    }

    func setHideHomeRecommendations(_ value: Bool) {
        hideHomeRecommendations = value
        UserDefaults.standard.set(value, forKey: "esj.hideHomeRecommendations")
    }

    func setLowDataMode(_ value: Bool) {
        lowDataMode = value
        UserDefaults.standard.set(value, forKey: "esj.lowData")
    }

    func setChineseVariant(_ value: ChineseVariant) {
        chineseVariant = value
        UserDefaults.standard.set(value.rawValue, forKey: "esj.chineseVariant")
    }

    func setCommentsDescending(_ value: Bool) {
        commentsDescending = value
        UserDefaults.standard.set(value, forKey: "esj.commentsDescending")
    }

    func convert(_ text: String) -> String {
        ChineseConverter.convert(text, variant: chineseVariant)
    }

    // MARK: - Tag filter

    private func tagKey(_ tag: String) -> String {
        tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func invalidateNovelFilterCache() {
        novelFilterCacheValid = false
    }

    private func rebuildNovelFilterCacheIfNeeded() {
        guard !novelFilterCacheValid else { return }
        novelFilterCacheValid = true
        hiddenTagKeysCache = Set(filteredTags.map { tagKey($0) })
        guard tagFilterEnabled, !hiddenTagKeysCache.isEmpty else {
            hiddenNovelIdsCache = []
            return
        }
        var ids = Set<String>()
        for key in hiddenTagKeysCache {
            if let index = tagIndexes[key] {
                ids.formUnion(index.novelIds)
            }
        }
        hiddenNovelIdsCache = ids
    }

    private func saveTagIndexes() {
        LocalStore.save(tagIndexes, to: "tag_indexes.json")
    }

    private func saveFilteredTags() {
        UserDefaults.standard.set(filteredTags, forKey: "esj.filteredTags")
    }

    func setTagFilterEnabled(_ value: Bool) {
        tagFilterEnabled = value
        invalidateNovelFilterCache()
        UserDefaults.standard.set(value, forKey: "esj.tagFilterEnabled")
        if value {
            Task { await syncTagIndexes(force: false) }
        }
    }

    func addFilteredTag(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let key = tagKey(trimmed)
        guard !filteredTags.contains(where: { tagKey($0) == key }) else { return }
        filteredTags.append(trimmed)
        invalidateNovelFilterCache()
        saveFilteredTags()
        Task { await syncTagIndexes(force: false) }
    }

    func removeFilteredTag(_ tag: String) {
        let key = tagKey(tag)
        filteredTags.removeAll { tagKey($0) == key }
        tagIndexes.removeValue(forKey: key)
        invalidateNovelFilterCache()
        saveFilteredTags()
        saveTagIndexes()
    }

    func tagIndex(for tag: String) -> TagIndex? {
        tagIndexes[tagKey(tag)]
    }

    func isNovelHidden(url: String) -> Bool {
        guard tagFilterEnabled, !filteredTags.isEmpty else { return false }
        rebuildNovelFilterCacheIfNeeded()
        guard !hiddenNovelIdsCache.isEmpty else { return false }
        guard let id = EsjzoneURL.novelId(from: url), !id.isEmpty else { return false }
        return hiddenNovelIdsCache.contains(id)
    }

    func isNovelHidden(detail: NovelDetail) -> Bool {
        guard tagFilterEnabled, !filteredTags.isEmpty else { return false }
        rebuildNovelFilterCacheIfNeeded()
        if !hiddenTagKeysCache.isEmpty {
            let lowered = Set(detail.tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
            if !lowered.isDisjoint(with: hiddenTagKeysCache) { return true }
        }
        guard !hiddenNovelIdsCache.isEmpty, let id = EsjzoneURL.novelId(from: detail.url), !id.isEmpty else { return false }
        return hiddenNovelIdsCache.contains(id)
    }

    func visibleCards(_ cards: [NovelCard]) -> [NovelCard] {
        guard tagFilterEnabled, !filteredTags.isEmpty else { return cards }
        return cards.filter { !isNovelHidden(url: $0.url) }
    }

    func filteredHomeData(_ data: HomeData) -> HomeData {
        guard tagFilterEnabled, !filteredTags.isEmpty else { return data }
        var copy = data
        copy.recentlyUpdateTranslated = visibleCards(data.recentlyUpdateTranslated)
        copy.recentlyUpdateOriginal = visibleCards(data.recentlyUpdateOriginal)
        copy.recentlyUpdateTranslatedR18 = visibleCards(data.recentlyUpdateTranslatedR18)
        copy.recentlyUpdateOriginalR18 = visibleCards(data.recentlyUpdateOriginalR18)
        copy.recommendation = visibleCards(data.recommendation)
        copy.weeklyUpdates = data.weeklyUpdates.map { day in
            var copyDay = day
            copyDay.novels = visibleCards(day.novels)
            return copyDay
        }.filter { !$0.novels.isEmpty }
        return copy
    }

    func recordNovelTags(novelURL: String, tags: [String]) {
        guard tagFilterEnabled, !filteredTags.isEmpty else { return }
        guard let id = EsjzoneURL.novelId(from: novelURL), !id.isEmpty, !tags.isEmpty else { return }
        let lowered = Set(tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        var changed = false
        for tag in filteredTags {
            let key = tagKey(tag)
            var index = tagIndexes[key] ?? TagIndex(tag: tag)
            if lowered.contains(key) {
                if !index.novelIds.contains(id) {
                    index.novelIds.append(id)
                    tagIndexes[key] = index
                    changed = true
                }
            } else if index.novelIds.contains(id) {
                index.novelIds.removeAll { $0 == id }
                tagIndexes[key] = index
                changed = true
            }
        }
        if changed {
            invalidateNovelFilterCache()
            saveTagIndexes()
        }
    }

    func syncTagIndexes(force: Bool = false) async {
        if tagSyncing {
            tagSyncPending = true
            return
        }
        guard tagFilterEnabled, !filteredTags.isEmpty else { return }
        tagSyncing = true
        repeat {
            tagSyncPending = false
            await performTagSync(force: force)
        } while tagSyncPending && !Task.isCancelled
        tagSyncing = false
    }

    private func performTagSync(force: Bool) async {
        guard tagFilterEnabled, !filteredTags.isEmpty else { return }
        let auth = self.auth
        let tags = filteredTags
        let ttl: TimeInterval = 12 * 60 * 60
        let maxPages = 12
        for tag in tags {
            if Task.isCancelled { break }
            let key = tagKey(tag)
            let existing = tagIndexes[key]
            let isFresh = !force && existing != nil &&
                (existing?.lastSync.map { Date().timeIntervalSince($0) < ttl } ?? false) &&
                !(existing?.novelIds.isEmpty ?? true)
            if isFresh { continue }
            let existingIDs = Set(existing?.novelIds ?? [])
            var ids = existingIDs
            var totalPages = 1
            do {
                let first = try await EsjzoneClient.shared.fetchTagPage(auth: auth, tag: tag, page: 1, forceRefresh: force)
                ids.formUnion(first.ids)
                totalPages = min(max(first.totalPages, 1), maxPages)
            } catch {
                continue
            }
            var completed = true
            if totalPages > 1 {
                for page in 2...totalPages {
                    try? await Task.sleep(nanoseconds: 80_000_000)
                    guard !Task.isCancelled else {
                        completed = false
                        break
                    }
                    do {
                        let before = ids.count
                        let result = try await EsjzoneClient.shared.fetchTagPage(auth: auth, tag: tag, page: page)
                        ids.formUnion(result.ids)
                        if !force, !existingIDs.isEmpty, ids.count == before {
                            break
                        }
                    } catch {
                        completed = false
                        break
                    }
                }
            }
            tagIndexes[key] = TagIndex(tag: tag, novelIds: Array(ids), lastSync: completed ? Date() : existing?.lastSync)
            invalidateNovelFilterCache()
            saveTagIndexes()
        }
    }

    func updateReader(_ mutate: (inout ReaderPreferences) -> Void) {
        var copy = reader
        mutate(&copy)
        reader = copy
        scheduleReaderSave()
    }

    private func scheduleReaderSave() {
        readerSaveTask?.cancel()
        readerSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let self = self else { return }
            let snapshot = self.reader
            Task.detached(priority: .utility) {
                guard let data = try? JSONEncoder().encode(snapshot) else { return }
                UserDefaults.standard.set(data, forKey: "esj.reader")
            }
        }
    }

    // MARK: - Toast

    func showToast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if Task.isCancelled { return }
            self?.toast = nil
        }
    }

    // MARK: - Bookshelf

    func isInBookshelf(_ url: String) -> Bool {
        bookshelf.contains { Self.sameNovel($0.url, url) }
    }

    private func saveBookshelf() {
        LocalStore.save(bookshelf, to: "bookshelf.json")
    }

    @discardableResult
    func toggleShelf(
        title: String,
        url: String,
        coverUrl: String = "",
        author: String? = nil,
        latestTitle: String? = nil,
        latestUrl: String? = nil,
        isAdult: Bool? = nil
    ) async -> Bool {
        if let index = bookshelf.firstIndex(where: { Self.sameNovel($0.url, url) }) {
            bookshelf.remove(at: index)
            saveBookshelf()
            if isLoggedIn {
                let ok = await EsjzoneClient.shared.toggleFavorite(auth: auth, novelURL: url)
                if !ok { showToast("已从书架移除（云端同步失败）") }
            }
            return false
        } else {
            var entry = BookshelfEntry(
                title: title,
                url: url,
                coverUrl: coverUrl,
                author: author,
                latestTitle: latestTitle,
                latestUrl: latestUrl,
                addedAt: Date(),
                updatedAt: Date(),
                isAdult: isAdult
            )
            entry.pendingSync = false
            bookshelf.insert(entry, at: 0)
            saveBookshelf()
            if isLoggedIn {
                let ok = await EsjzoneClient.shared.toggleFavorite(auth: auth, novelURL: url)
                if !ok {
                    if let index = bookshelf.firstIndex(where: { Self.sameNovel($0.url, url) }) {
                        bookshelf[index].pendingSync = true
                        saveBookshelf()
                    }
                    showToast("已加入书架（云端同步失败，稍后重试）")
                }
            }
            return true
        }
    }

    func removeFromShelf(url: String) async {
        guard bookshelf.contains(where: { Self.sameNovel($0.url, url) }) else { return }
        bookshelf.removeAll { Self.sameNovel($0.url, url) }
        saveBookshelf()
        if isLoggedIn {
            let ok = await EsjzoneClient.shared.toggleFavorite(auth: auth, novelURL: url)
            if !ok { showToast("云端移除失败，请稍后重试") }
        }
    }

    func syncBookshelfFromCloud(force: Bool = true) async throws {
        guard isLoggedIn else { throw EsjError.notLoggedIn }
        let cloud = try await EsjzoneClient.shared.fetchAllFavorites(auth: auth, forceRefresh: force)
        var changed = false
        for favorite in cloud {
            if let index = bookshelf.firstIndex(where: { Self.sameNovel($0.url, favorite.url) }) {
                var entry = bookshelf[index]
                if let latest = favorite.latestTitle, !latest.isEmpty, entry.latestTitle != latest {
                    entry.latestTitle = latest
                    entry.updatedAt = Date()
                    changed = true
                }
                if let latestURL = favorite.latestUrl, !latestURL.isEmpty, entry.latestUrl != latestURL {
                    entry.latestUrl = latestURL
                    changed = true
                }
                if entry.pendingSync {
                    entry.pendingSync = false
                    changed = true
                }
                bookshelf[index] = entry
            } else {
                let entry = BookshelfEntry(
                    title: favorite.title,
                    url: favorite.url,
                    latestTitle: favorite.latestTitle,
                    latestUrl: favorite.latestUrl,
                    addedAt: Date(),
                    updatedAt: Date()
                )
                bookshelf.insert(entry, at: 0)
                changed = true
            }
        }
        if changed { saveBookshelf() }
    }

    func fillMissingCovers(limit: Int = 24) {
        guard !lowDataMode else { return }
        guard coverFillTask == nil else { return }
        var seen = Set<String>()
        var targets: [(url: String, name: String)] = []
        for entry in bookshelf where entry.coverUrl.isEmpty {
            let identity = EsjzoneURL.novelIdentity(entry.url)
            guard !identity.isEmpty else { continue }
            if seen.insert(identity).inserted { targets.append((entry.url, entry.title)) }
        }
        for record in localHistory where record.coverUrl.isEmpty {
            let identity = EsjzoneURL.novelIdentity(record.novelUrl)
            guard !identity.isEmpty else { continue }
            if seen.insert(identity).inserted { targets.append((record.novelUrl, record.novelName)) }
        }
        let pendingTargets = Array(targets.prefix(limit))
        guard !pendingTargets.isEmpty else { return }
        let currentAuth = auth
        coverFillTask = Task { [weak self] in
            var resolved: [(String, String)] = []
            await withTaskGroup(of: (String, String)?.self) { group in
                var nextIndex = 0
                while nextIndex < 3 && nextIndex < pendingTargets.count {
                    let next = pendingTargets[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        guard let detail = try? await EsjzoneClient.shared.fetchNovelDetail(auth: currentAuth, url: next.url, name: next.name),
                              !detail.coverUrl.isEmpty else { return nil }
                        return (next.url, detail.coverUrl)
                    }
                }
                while let result = await group.next() {
                    if let result = result { resolved.append(result) }
                    if nextIndex < pendingTargets.count {
                        let next = pendingTargets[nextIndex]
                        nextIndex += 1
                        group.addTask {
                            guard let detail = try? await EsjzoneClient.shared.fetchNovelDetail(auth: currentAuth, url: next.url, name: next.name),
                                  !detail.coverUrl.isEmpty else { return nil }
                            return (next.url, detail.coverUrl)
                        }
                    }
                }
            }
            guard let self = self else { return }
            var changedShelf = false
            var changedHistory = false
            for (url, cover) in resolved {
                for index in self.bookshelf.indices where self.bookshelf[index].coverUrl.isEmpty && Self.sameNovel(self.bookshelf[index].url, url) {
                    self.bookshelf[index].coverUrl = cover
                    changedShelf = true
                }
                for index in self.localHistory.indices where self.localHistory[index].coverUrl.isEmpty && Self.sameNovel(self.localHistory[index].novelUrl, url) {
                    self.localHistory[index].coverUrl = cover
                    changedHistory = true
                }
            }
            if changedShelf { self.saveBookshelf() }
            if changedHistory { self.saveHistory() }
            self.coverFillTask = nil
        }
    }

    func refreshShelfMetadata(from detail: NovelDetail) {
        guard let index = bookshelf.firstIndex(where: { Self.sameNovel($0.url, detail.url) }) else { return }
        var entry = bookshelf[index]
        var changed = false
        if entry.coverUrl.isEmpty, !detail.coverUrl.isEmpty {
            entry.coverUrl = detail.coverUrl
            changed = true
        }
        if (entry.author ?? "").isEmpty, !detail.author.isEmpty {
            entry.author = detail.author
            changed = true
        }
        if let last = detail.orderedChapters.last, entry.latestTitle != last.name {
            entry.latestTitle = last.name
            entry.latestUrl = last.url
            entry.updatedAt = Date()
            changed = true
        }
        if entry.isAdult != detail.isAdult {
            entry.isAdult = detail.isAdult
            changed = true
        }
        if changed {
            bookshelf[index] = entry
            saveBookshelf()
        }
    }

    // MARK: - Reading history

    private func saveHistory() {
        LocalStore.save(localHistory, to: "history.json")
    }

    func historyRecord(for novelUrl: String) -> LocalReadingRecord? {
        localHistory.first { Self.sameNovel($0.novelUrl, novelUrl) }
    }

    func recordReading(
        novelName: String,
        novelUrl: String,
        coverUrl: String,
        chapter: Chapter,
        chapterIndex: Int,
        totalChapters: Int,
        progress: Double,
        blockIndex: Int,
        excerpt: String,
        isAdult: Bool?,
        elapsed: TimeInterval = 0
    ) {
        guard !novelUrl.isEmpty else { return }
        let existing = localHistory.first { Self.sameNovel($0.novelUrl, novelUrl) }
        let bookProgress: Double
        if totalChapters > 0 {
            bookProgress = min(1, (Double(chapterIndex) + progress) / Double(totalChapters))
        } else {
            bookProgress = progress
        }
        let record = LocalReadingRecord(
            novelName: novelName,
            novelUrl: existing?.novelUrl ?? novelUrl,
            coverUrl: coverUrl.isEmpty ? (existing?.coverUrl ?? "") : coverUrl,
            chapterName: chapter.name,
            chapterUrl: chapter.url,
            chapterIndex: chapterIndex,
            totalChapters: totalChapters,
            chapterProgress: progress,
            bookProgress: bookProgress,
            blockIndex: blockIndex,
            excerpt: excerpt.isEmpty ? existing?.excerpt : excerpt,
            lastReadAt: Date(),
            duration: (existing?.duration ?? 0) + elapsed,
            isAdult: isAdult ?? existing?.isAdult
        )
        localHistory.removeAll { Self.sameNovel($0.novelUrl, novelUrl) }
        localHistory.insert(record, at: 0)
        if localHistory.count > 300 {
            localHistory = Array(localHistory.prefix(300))
        }
        saveHistory()

        var changedShelf = false
        for index in bookshelf.indices where Self.sameNovel(bookshelf[index].url, novelUrl) {
            bookshelf[index].lastReadAt = record.lastReadAt
            changedShelf = true
        }
        if changedShelf { saveBookshelf() }
        if elapsed > 1 {
            addReadingTime(elapsed)
        }
    }

    func removeLocalHistory(novelUrl: String) {
        localHistory.removeAll { Self.sameNovel($0.novelUrl, novelUrl) }
        saveHistory()
    }

    func clearLocalHistory() {
        localHistory.removeAll()
        saveHistory()
    }

    // MARK: - Reading stats

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    func addReadingTime(_ seconds: TimeInterval) {
        guard seconds > 1 else { return }
        let key = Self.dayFormatter.string(from: Date())
        readingStats[key, default: 0] += seconds
        LocalStore.save(readingStats, to: "stats.json")
    }

    var totalReadingSeconds: TimeInterval {
        readingStats.values.reduce(0, +)
    }

    var readingDays: Int {
        readingStats.values.filter { $0 > 30 }.count
    }

    // MARK: - Bookmarks

    private func saveBookmarks() {
        LocalStore.save(bookmarks, to: "bookmarks.json")
    }

    @discardableResult
    func toggleBookmark(
        novelName: String,
        novelUrl: String,
        chapter: Chapter,
        excerpt: String,
        progress: Double,
        blockIndex: Int
    ) -> Bool {
        if let index = bookmarks.firstIndex(where: { $0.chapterUrl == chapter.url && abs($0.progress - progress) < 0.03 }) {
            bookmarks.remove(at: index)
            saveBookmarks()
            return false
        }
        let bookmark = ReaderBookmark(
            chapterUrl: chapter.url,
            chapterName: chapter.name,
            novelName: novelName,
            novelUrl: novelUrl,
            excerpt: excerpt,
            progress: progress,
            blockIndex: blockIndex
        )
        bookmarks.insert(bookmark, at: 0)
        saveBookmarks()
        return true
    }

    func removeBookmark(id: String) {
        bookmarks.removeAll { $0.id == id }
        saveBookmarks()
    }

    func bookmarks(for novelUrl: String) -> [ReaderBookmark] {
        bookmarks.filter { $0.novelUrl == novelUrl }
    }

    // MARK: - Search history

    func addSearchHistory(_ keyword: String) {
        let value = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        searchHistory.removeAll { $0 == value }
        searchHistory.insert(value, at: 0)
        if searchHistory.count > 20 { searchHistory = Array(searchHistory.prefix(20)) }
        LocalStore.save(searchHistory, to: "search.json")
    }

    func removeSearchHistory(_ keyword: String) {
        searchHistory.removeAll { $0 == keyword }
        LocalStore.save(searchHistory, to: "search.json")
    }

    func clearSearchHistory() {
        searchHistory.removeAll()
        LocalStore.save(searchHistory, to: "search.json")
    }

    // MARK: - Cache

    func clearCache() {
        PageCache.shared.clear()
        CommentCache.shared.clear()
        if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            try? FileManager.default.removeItem(at: support.appendingPathComponent("Esjzone/home_snapshot.json"))
        }
        URLCache.shared.removeAllCachedResponses()
    }

    func cacheSizeBytes() -> Int64 {
        PageCache.shared.sizeBytes() + CommentCache.shared.sizeBytes() + Int64(URLCache.shared.currentDiskUsage) + Int64(URLCache.shared.currentMemoryUsage)
    }

    func formattedBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
