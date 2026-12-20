import SwiftUI
import Observation

@MainActor
@Observable
final class CloudHistoryCoverModel {
    var covers: [String: String] = [:]
    @ObservationIgnored private var requested = Set<String>()

    func cover(for url: String) -> String {
        covers[url] ?? ""
    }

    func load(items: [CloudHistory], store: AppStore) async {
        guard !store.lowDataMode else { return }
        let auth = store.auth
        var pending: [(url: String, name: String)] = []
        for item in items {
            if !(covers[item.novelUrl] ?? "").isEmpty { continue }
            if let local = localCover(for: item.novelUrl, store: store) {
                covers[item.novelUrl] = local
                continue
            }
            if requested.contains(item.novelUrl) { continue }
            pending.append((item.novelUrl, item.novelTitle))
        }
        guard !pending.isEmpty else { return }
        for target in pending { requested.insert(target.url) }
        var resolved: [(String, String)] = []
        await withTaskGroup(of: (String, String)?.self) { group in
            var index = 0
            while index < 3 && index < pending.count {
                let target = pending[index]
                index += 1
                group.addTask { await Self.fetchCover(url: target.url, name: target.name, auth: auth) }
            }
            while let result = await group.next() {
                if let result = result {
                    resolved.append(result)
                }
                if index < pending.count {
                    let target = pending[index]
                    index += 1
                    group.addTask { await Self.fetchCover(url: target.url, name: target.name, auth: auth) }
                }
            }
        }
        for result in resolved {
            covers[result.0] = result.1
        }
        for target in pending where (covers[target.url] ?? "").isEmpty {
            requested.remove(target.url)
        }
    }

    private func localCover(for novelUrl: String, store: AppStore) -> String? {
        let key = Self.key(novelUrl)
        if let record = store.localHistory.first(where: { Self.key($0.novelUrl) == key }), !record.coverUrl.isEmpty {
            return record.coverUrl
        }
        if let entry = store.bookshelf.first(where: { Self.key($0.url) == key }), !entry.coverUrl.isEmpty {
            return entry.coverUrl
        }
        if let meta = store.downloads.novels.first(where: { Self.key($0.novelUrl) == key }), !meta.coverUrl.isEmpty {
            return meta.coverUrl
        }
        return nil
    }

    private static func key(_ url: String) -> String {
        if let id = EsjzoneURL.novelId(from: url), !id.isEmpty { return "id:\(id)" }
        return "url:" + EsjzoneURL.canonicalCacheURL(EsjzoneURL.resolve(url))
    }

    private static func fetchCover(url: String, name: String, auth: AuthContext) async -> (String, String)? {
        guard let detail = try? await EsjzoneClient.shared.fetchNovelDetail(auth: auth, url: url, name: name),
              !detail.coverUrl.isEmpty else { return nil }
        return (url, detail.coverUrl)
    }
}

struct HistoryView: View {
    @Environment(AppStore.self) private var store
    @State private var mode: Mode = .local
    @State private var cloudItems: [CloudHistory] = []
    @State private var cloudLoading = false
    @State private var cloudLoaded = false
    @State private var cloudError: String?
    @State private var confirmClear = false
    @State private var coverModel = CloudHistoryCoverModel()

    enum Mode: String, CaseIterable, Identifiable {
        case local = "本机历史"
        case cloud = "云端历史"
        var id: String { rawValue }
    }

    private var localItems: [LocalReadingRecord] {
        store.localHistory.filter { record in
            if let adult = record.isAdult, adult, !store.showAdult { return false }
            if store.isNovelHidden(url: record.novelUrl) { return false }
            return true
        }
    }

    private var visibleCloudItems: [CloudHistory] {
        cloudItems.filter { !store.isNovelHidden(url: $0.novelUrl) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("历史来源", selection: $mode) {
                    ForEach(Mode.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                if mode == .local {
                    localList
                } else {
                    cloudList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(store.convert("阅读历史"))
            .toolbar {
                if mode == .local && !localItems.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("清空") { confirmClear = true }
                    }
                }
            }
            .confirmationDialog("清空本机阅读历史？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清空全部", role: .destructive) {
                    store.clearLocalHistory()
                }
                Button("取消", role: .cancel) {}
            }
            .navigationDestination(for: AppRoute.self) { route in
                RouteDestinationView(route: route)
            }
            .task(id: mode) {
                if mode == .local {
                    store.fillMissingCovers()
                } else if !cloudLoaded && store.isLoggedIn {
                    await loadCloud(force: false)
                } else if cloudLoaded {
                    Task { await coverModel.load(items: cloudItems, store: store) }
                }
            }
        }
    }

    @ViewBuilder
    private var localList: some View {
        if localItems.isEmpty {
            ScrollView {
                EmptyStateView(icon: "clock.arrow.circlepath", title: "还没有阅读记录", message: "打开任意小说章节开始阅读，记录会自动保存在本机")
            }
        } else {
            List {
                ForEach(localItems) { record in
                    NavigationLink(value: AppRoute.reader(route(for: record))) {
                        LocalHistoryRow(record: record)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            store.removeLocalHistory(novelUrl: record.novelUrl)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    @ViewBuilder
    private var cloudList: some View {
        if !store.isLoggedIn {
            ScrollView {
                VStack(spacing: 16) {
                    EmptyStateView(icon: "icloud.slash", title: "未登录", message: "登录后可查看 ESJ 云端阅读历史")
                    Button("去登录") {
                        store.guestMode = false
                    }
                    .buttonStyle(.glassProminent)
                    .tint(store.palette.accent)
                }
            }
        } else if cloudLoading && cloudItems.isEmpty {
            LoadingStateView(text: "正在加载云端历史…")
        } else if let error = cloudError, cloudItems.isEmpty {
            ErrorRetryView(message: error) {
                Task { await loadCloud(force: true) }
            }
        } else if visibleCloudItems.isEmpty {
            ScrollView {
                EmptyStateView(icon: "icloud", title: "云端历史为空", message: "在 ESJ 网页或其他设备上的阅读记录会显示在这里")
            }
        } else {
            List {
                ForEach(visibleCloudItems) { item in
                    NavigationLink(value: AppRoute.reader(route(for: item))) {
                        HStack(alignment: .top, spacing: 12) {
                            CoverImage(url: coverModel.cover(for: item.novelUrl), width: 52, height: 72, cornerRadius: 8)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(store.convert(item.novelTitle))
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text(store.convert(item.chapterTitle))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        if !item.vid.isEmpty {
                            Button(role: .destructive) {
                                Task { await deleteCloud(item) }
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .refreshable {
                await loadCloud(force: true)
            }
        }
    }

    private func route(for record: LocalReadingRecord) -> ReaderRoute {
        ReaderRoute(
            novelName: record.novelName,
            novelUrl: record.novelUrl,
            coverUrl: record.coverUrl,
            chapter: Chapter(name: record.chapterName, url: record.chapterUrl, isHistory: true),
            chapters: [],
            initialProgress: record.chapterProgress,
            initialBlockIndex: record.blockIndex,
            isAdult: record.isAdult
        )
    }

    private func route(for item: CloudHistory) -> ReaderRoute {
        ReaderRoute(
            novelName: item.novelTitle,
            novelUrl: item.novelUrl,
            coverUrl: coverModel.cover(for: item.novelUrl),
            chapter: Chapter(name: item.chapterTitle, url: item.chapterUrl, isHistory: true),
            chapters: []
        )
    }

    private func loadCloud(force: Bool) async {
        guard store.isLoggedIn, !cloudLoading else { return }
        cloudLoading = true
        cloudError = nil
        do {
            cloudItems = try await EsjzoneClient.shared.fetchCloudHistory(auth: store.auth, forceRefresh: force)
            cloudLoaded = true
            Task { await coverModel.load(items: cloudItems, store: store) }
        } catch {
            cloudError = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
        }
        cloudLoading = false
    }

    private func deleteCloud(_ item: CloudHistory) async {
        let ok = await EsjzoneClient.shared.deleteCloudHistory(auth: store.auth, vid: item.vid)
        if ok {
            cloudItems.removeAll { $0.id == item.id }
            store.showToast("已删除云端记录")
        } else {
            store.showToast("删除失败，请稍后重试")
        }
    }
}

struct LocalHistoryRow: View {
    let record: LocalReadingRecord
    @Environment(AppStore.self) private var store

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CoverImage(url: record.coverUrl, width: 52, height: 72, cornerRadius: 8)
            VStack(alignment: .leading, spacing: 4) {
                Text(store.convert(record.novelName))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(store.convert(record.chapterName))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let excerpt = record.excerpt, !excerpt.isEmpty {
                    Text(store.convert(excerpt))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                HStack(spacing: 8) {
                    if let progress = record.bookProgress {
                        ProgressView(value: min(max(progress, 0), 1))
                            .frame(width: 70)
                        Text("\(Int(min(max(progress, 0), 1) * 100))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(relativeDateText(record.lastReadAt))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 3)
    }
}
