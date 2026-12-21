import SwiftUI
import Observation

@MainActor
@Observable
final class HomeModel {
    var data: HomeData?
    var isLoading = false
    var error: String?
    var enrichedURLs = Set<String>()
    @ObservationIgnored private var snapshotTask: Task<Void, Never>?

    init() {
        if let url = Self.snapshotURL,
           let raw = try? Data(contentsOf: url),
           let cached = try? JSONDecoder().decode(HomeData.self, from: raw) {
            data = cached
        }
    }

    nonisolated private static var snapshotURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Esjzone/home_snapshot.json")
    }

    private func saveSnapshot(_ snapshot: HomeData) {
        snapshotTask?.cancel()
        snapshotTask = Task { [snapshot] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            let url = Self.snapshotURL
            Task.detached(priority: .utility) {
                guard let url = url, let raw = try? JSONEncoder().encode(snapshot) else { return }
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? raw.write(to: url, options: .atomic)
            }
        }
    }

    func load(store: AppStore, force: Bool = false) async {
        if isLoading { return }
        if data == nil { isLoading = true }
        error = nil
        do {
            let loaded = try await EsjzoneClient.shared.fetchHome(auth: store.auth, forceRefresh: force)
            let merged = Self.mergeWeeklyPopular(loaded, cached: data?.weeklyPopular ?? [])
            data = merged
            saveSnapshot(merged)
            let covers = merged.weeklyPopular.filter { !$0.coverUrl.isEmpty }.count
            Diagnostics.log("Home", "loaded popular=\(merged.weeklyPopular.count) covers=\(covers)")
            isLoading = false
            let allIndices = Array(merged.weeklyPopular.indices)
            Task { [weak self] in
                await self?.enrichCarousel(store: store, indices: allIndices)
            }
            return
        } catch {
            Diagnostics.log("Home", "load failed: \((error as? EsjError)?.localizedDescription ?? error.localizedDescription)")
            if data == nil {
                self.error = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
            }
        }
        isLoading = false
    }

    private static func carouselKey(_ url: String) -> String {
        if let id = EsjzoneURL.novelId(from: url), !id.isEmpty { return "id:\(id)" }
        return "url:" + EsjzoneURL.canonicalCacheURL(EsjzoneURL.resolve(url))
    }

    private static func mergeWeeklyPopular(_ loaded: HomeData, cached: [WeeklyPopular]) -> HomeData {
        guard !cached.isEmpty else { return loaded }
        var byKey: [String: WeeklyPopular] = [:]
        for item in cached {
            byKey[carouselKey(item.url)] = item
        }
        var copy = loaded
        copy.weeklyPopular = loaded.weeklyPopular.map { item in
            guard let old = byKey[carouselKey(item.url)] else { return item }
            var merged = item
            if merged.coverUrl.isEmpty { merged.coverUrl = old.coverUrl }
            if merged.descriptionPreview.isEmpty { merged.descriptionPreview = old.descriptionPreview }
            if merged.type.isEmpty { merged.type = old.type }
            if merged.views == 0 { merged.views = old.views }
            if merged.likes == 0 { merged.likes = old.likes }
            merged.isAdult = merged.isAdult || old.isAdult
            if merged.author == nil || merged.author?.isEmpty == true { merged.author = old.author }
            if !merged.coverUrl.isEmpty { merged.enriched = true }
            return merged
        }
        return copy
    }

    func enrichCarousel(store: AppStore, indices: [Int]) async {
        guard let current = data else { return }
        var targets: [WeeklyPopular] = []
        for index in indices {
            guard index >= 0, index < current.weeklyPopular.count else { continue }
            let item = current.weeklyPopular[index]
            guard item.coverUrl.isEmpty || item.descriptionPreview.isEmpty || !item.enriched else { continue }
            guard !enrichedURLs.contains(item.url) else { continue }
            targets.append(item)
        }
        guard !targets.isEmpty else { return }
        let auth = store.auth
        for item in targets { enrichedURLs.insert(item.url) }
        var enrichedResults: [WeeklyPopular] = []
        var failedURLs: [String] = []
        await withTaskGroup(of: (WeeklyPopular, WeeklyPopular?)?.self) { group in
            var nextIndex = 0
            let maxConcurrent = 3
            while nextIndex < maxConcurrent && nextIndex < targets.count {
                let next = targets[nextIndex]
                nextIndex += 1
                group.addTask {
                    guard !Task.isCancelled else { return nil }
                    do {
                        let enriched = try await EsjzoneClient.shared.enrichWeeklyPopular(auth: auth, item: next)
                        return (next, enriched)
                    } catch {
                        return (next, nil)
                    }
                }
            }
            while let result = await group.next() {
                if let (item, enriched) = result {
                    if let enriched {
                        enrichedResults.append(enriched)
                        Diagnostics.log("Home", "carousel enriched #\(item.rank) cover=\(!enriched.coverUrl.isEmpty) preview=\(!enriched.descriptionPreview.isEmpty)")
                    } else {
                        failedURLs.append(item.url)
                        Diagnostics.log("Home", "carousel enrich #\(item.rank) failed")
                    }
                }
                if nextIndex < targets.count {
                    let next = targets[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        guard !Task.isCancelled else { return nil }
                        do {
                            let enriched = try await EsjzoneClient.shared.enrichWeeklyPopular(auth: auth, item: next)
                            return (next, enriched)
                        } catch {
                            return (next, nil)
                        }
                    }
                }
            }
        }
        for url in failedURLs { enrichedURLs.remove(url) }
        guard !enrichedResults.isEmpty, var latest = self.data else { return }
        for enriched in enrichedResults {
            if let index = latest.weeklyPopular.firstIndex(where: { $0.url == enriched.url }) {
                latest.weeklyPopular[index] = enriched
            }
        }
        self.data = latest
        saveSnapshot(latest)
    }
}

struct HomeView: View {
    @Environment(AppStore.self) private var store
    @State private var model = HomeModel()

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if let rawData = model.data {
                        let data = store.filteredHomeData(rawData)
                        if !data.weeklyPopular.isEmpty {
                            WeeklyPopularCarousel(items: data.weeklyPopular, onSelectionChange: { index in
                                Task {
                                    await model.enrichCarousel(store: store, indices: [index, index + 1])
                                }
                            })
                        }
                        if !data.weeklyUpdates.isEmpty {
                            WeeklyUpdatesSection(days: data.weeklyUpdates)
                        }
                        if !data.recentlyUpdateTranslated.isEmpty {
                            NovelShelfSection(
                                title: "最新更新 · 翻译小说",
                                cards: data.recentlyUpdateTranslated,
                                seeAll: .list(category: 1, sort: 1, title: "日轻 · 最近更新")
                            )
                        }
                        if !data.recentlyUpdateOriginal.isEmpty {
                            NovelShelfSection(
                                title: "最新更新 · 原创小说",
                                cards: data.recentlyUpdateOriginal,
                                seeAll: .list(category: 2, sort: 1, title: "原创 · 最近更新")
                            )
                        }
                        if !store.hideHomeRecommendations, !data.recommendation.isEmpty {
                            NovelShelfSection(
                                title: "编辑推荐",
                                cards: data.recommendation,
                                seeAll: .list(category: 0, sort: 3, title: "全部 · 最高评分")
                            )
                        }
                        if store.showAdult {
                            if !data.recentlyUpdateTranslatedR18.isEmpty {
                                NovelShelfSection(
                                    title: "最新更新 · 翻译 R18",
                                    cards: data.recentlyUpdateTranslatedR18,
                                    seeAll: .list(category: 1, sort: 1, title: "日轻 · 最近更新")
                                )
                            }
                            if !data.recentlyUpdateOriginalR18.isEmpty {
                                NovelShelfSection(
                                    title: "最新更新 · 原创 R18",
                                    cards: data.recentlyUpdateOriginalR18,
                                    seeAll: .list(category: 2, sort: 1, title: "原创 · 最近更新")
                                )
                            }
                        }
                    } else if model.isLoading {
                        HomeSkeleton()
                    } else if let error = model.error {
                        ErrorRetryView(message: error) {
                            Task { await model.load(store: store, force: true) }
                        }
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(HomeBackground())
            .navigationTitle("Esjzone")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink(value: AppRoute.list(category: 0, sort: 1, title: "全部小说")) {
                        Image(systemName: "square.grid.2x2")
                    }
                    .accessibilityLabel("分类列表")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: AppRoute.search) {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel("搜索")
                }
            }
            .navigationDestination(for: AppRoute.self) { route in
                RouteDestinationView(route: route)
            }
            .refreshable {
                await model.load(store: store, force: true)
            }
            .task {
                await model.load(store: store)
            }
        }
    }
}

struct HomeBackground: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
            LinearGradient(
                colors: [store.palette.accent.opacity(0.10), .clear],
                startPoint: .top,
                endPoint: .center
            )
        }
        .ignoresSafeArea()
    }
}

struct WeeklyPopularCarousel: View {
    let items: [WeeklyPopular]
    var onSelectionChange: ((Int) -> Void)? = nil
    @Environment(AppStore.self) private var store
    @State private var selection = 0

    var body: some View {
        VStack(spacing: 10) {
            TabView(selection: $selection) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    NavigationLink(value: AppRoute.novel(url: item.url, name: item.name)) {
                        card(item)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 208)

            HStack(spacing: 6) {
                ForEach(items.indices, id: \.self) { index in
                    Capsule()
                        .fill(index == selection ? store.palette.accent : Color.primary.opacity(0.18))
                        .frame(width: index == selection ? 18 : 6, height: 6)
                        .animation(.spring(duration: 0.3), value: selection)
                }
            }
        }
        .onChange(of: selection) { _, newValue in
            onSelectionChange?(newValue)
        }
    }

    private func card(_ item: WeeklyPopular) -> some View {
        HStack(alignment: .top, spacing: 14) {
            CoverImage(url: item.coverUrl, width: 104, height: 156, cornerRadius: 14)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text("#\(item.rank)")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(store.palette.accent.opacity(0.16), in: Capsule())
                        .foregroundStyle(store.palette.accent)
                    if item.isAdult {
                        Text("R18")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.red.opacity(0.14), in: Capsule())
                            .foregroundStyle(.red)
                    }
                    Spacer(minLength: 0)
                }
                Text(store.convert(item.name))
                    .font(.headline)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.primary)
                if let author = item.author, !author.isEmpty {
                    Label(store.convert(author), systemImage: "person")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !item.descriptionPreview.isEmpty {
                    Text(store.convert(item.descriptionPreview))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    Label(formatCount(item.weeklyViews), systemImage: "flame.fill")
                    if item.views > 0 {
                        Label(formatCount(item.views), systemImage: "eye.fill")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 164, alignment: .topLeading)
        .glassEffect(.regular.tint(store.palette.accent.opacity(0.16)), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

struct WeeklyUpdatesSection: View {
    let days: [WeeklyUpdateDay]
    @Environment(AppStore.self) private var store
    @State private var selectedDate: String = ""

    private var selectedDay: WeeklyUpdateDay? {
        days.first(where: { $0.date == selectedDate }) ?? days.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("一周更新")
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(days) { day in
                        let active = day.date == (selectedDay?.date ?? "")
                        Button {
                            withAnimation(.snappy) { selectedDate = day.date }
                        } label: {
                            VStack(spacing: 2) {
                                Text(shortDate(day.date))
                                    .font(.caption.weight(.semibold))
                                Text("\(day.novels.count) 本")
                                    .font(.system(size: 9))
                                    .opacity(0.75)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(active ? store.palette.accent : Color.primary.opacity(0.06), in: Capsule())
                            .foregroundStyle(active ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            if let day = selectedDay, !day.novels.isEmpty {
                LazyVStack(spacing: 0) {
                    ForEach(day.novels) { card in
                        NavigationLink(value: AppRoute.novel(url: card.url, name: card.name)) {
                            NovelListRow(card: card)
                        }
                        .buttonStyle(.plain)
                        if card.id != day.novels.last?.id {
                            Divider().padding(.leading, 76)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(.horizontal, 16)
            }
        }
    }

    private func shortDate(_ date: String) -> String {
        let parts = date.split(separator: "-")
        if parts.count == 3 { return "\(parts[1])/\(parts[2])" }
        return date
    }
}

struct NovelShelfSection: View {
    let title: String
    let cards: [NovelCard]
    var seeAll: AppRoute? = nil
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title) {
                if let seeAll = seeAll {
                    NavigationLink(value: seeAll) {
                        HStack(spacing: 2) {
                            Text(store.convert("查看全部"))
                            Image(systemName: "chevron.right").font(.caption2)
                        }
                        .font(.subheadline.weight(.medium))
                    }
                }
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(cards) { card in
                        NavigationLink(value: AppRoute.novel(url: card.url, name: card.name)) {
                            NovelGridCard(card: card, width: 112)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
            }
        }
    }
}

struct HomeSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Color.primary.opacity(0.08))
                .frame(height: 200)
                .padding(.horizontal, 16)
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 12) {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 140, height: 22)
                        .padding(.horizontal, 16)
                    HStack(spacing: 14) {
                        ForEach(0..<3, id: \.self) { _ in
                            VStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(Color.primary.opacity(0.08))
                                    .frame(width: 112, height: 159)
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(Color.primary.opacity(0.08))
                                    .frame(width: 96, height: 12)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
        .redacted(reason: .placeholder)
    }
}
