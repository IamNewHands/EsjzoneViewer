import SwiftUI

struct BookshelfView: View {
    @Environment(AppStore.self) private var store
    @State private var filter: Filter = .all
    @State private var sort: SortOption = .recentRead
    @State private var layout: LayoutMode = .grid
    @State private var query = ""
    @State private var syncing = false
    @State private var hasSynced = false
    @State private var errorMessage: String?

    enum Filter: String, CaseIterable, Identifiable {
        case all = "全部"
        case offline = "离线"
        var id: String { rawValue }
    }

    enum SortOption: String, CaseIterable, Identifiable {
        case recentRead = "最近阅读"
        case recentAdded = "最近添加"
        case recentUpdated = "最近更新"
        var id: String { rawValue }
    }

    enum LayoutMode {
        case grid
        case list
    }

    private var items: [BookshelfEntry] {
        var result = store.bookshelf.filter { !store.isNovelHidden(url: $0.url) }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            result = result.filter {
                $0.title.localizedCaseInsensitiveContains(trimmed) ||
                    ($0.author ?? "").localizedCaseInsensitiveContains(trimmed)
            }
        }
        if filter == .offline {
            result = result.filter { store.downloads.downloadedCount(novelUrl: $0.url) > 0 }
        }
        switch sort {
        case .recentRead:
            result.sort { ($0.lastReadAt ?? .distantPast) > ($1.lastReadAt ?? .distantPast) }
        case .recentAdded:
            result.sort { $0.addedAt > $1.addedAt }
        case .recentUpdated:
            result.sort { $0.updatedAt > $1.updatedAt }
        }
        return result
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Picker("筛选", selection: $filter) {
                        ForEach(Filter.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 130)

                    Menu {
                        ForEach(SortOption.allCases) { option in
                            Button {
                                sort = option
                            } label: {
                                if sort == option {
                                    Label(option.rawValue, systemImage: "checkmark")
                                } else {
                                    Text(option.rawValue)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(sort.rawValue)
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .glassEffect(.regular.interactive(), in: Capsule())
                    }

                    if syncing {
                        ProgressView().controlSize(.small)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                content
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(store.convert("书架"))
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索书架")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        layout = layout == .grid ? .list : .grid
                    } label: {
                        Image(systemName: layout == .grid ? "list.bullet" : "square.grid.2x2")
                    }
                    .accessibilityLabel(layout == .grid ? "切换列表视图" : "切换网格视图")
                }
            }
            .navigationDestination(for: AppRoute.self) { route in
                RouteDestinationView(route: route)
            }
            .task {
                if !hasSynced {
                    await sync(force: false)
                }
                store.fillMissingCovers()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if items.isEmpty {
            ScrollView {
                if store.bookshelf.isEmpty {
                    EmptyStateView(icon: "books.vertical", title: "书架空空如也", message: "在小说详情页点击收藏，即可加入书架")
                } else {
                    EmptyStateView(icon: "magnifyingglass", title: "没有匹配的小说", message: "试试其他关键词或筛选条件")
                }
                if let errorMessage = errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }
            .refreshable {
                await sync(force: true)
            }
        } else if layout == .grid {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 14)], spacing: 18) {
                    ForEach(items) { entry in
                        NavigationLink(value: AppRoute.novel(url: entry.url, name: entry.title)) {
                            BookshelfGridCard(entry: entry)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) {
                                Task { await store.removeFromShelf(url: entry.url) }
                            } label: {
                                Label("移出书架", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .refreshable {
                await sync(force: true)
            }
        } else {
            List {
                ForEach(items) { entry in
                    NavigationLink(value: AppRoute.novel(url: entry.url, name: entry.title)) {
                        BookshelfListRow(entry: entry)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            Task { await store.removeFromShelf(url: entry.url) }
                        } label: {
                            Label("移出", systemImage: "trash")
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .refreshable {
                await sync(force: true)
            }
        }
    }

    private func sync(force: Bool) async {
        guard store.isLoggedIn, !syncing else { return }
        syncing = true
        errorMessage = nil
        do {
            try await store.syncBookshelfFromCloud(force: force)
            hasSynced = true
            if force {
                store.showToast("书架已同步")
            }
        } catch {
            errorMessage = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
            if force {
                store.showToast("同步失败：\(errorMessage ?? "")")
            }
        }
        syncing = false
        store.fillMissingCovers()
    }
}

struct BookshelfGridCard: View {
    let entry: BookshelfEntry
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                CoverImage(url: entry.coverUrl, width: 108, height: 153, cornerRadius: 12)
                let downloaded = store.downloads.downloadedCount(novelUrl: entry.url)
                if downloaded > 0 {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 15))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, store.palette.accent)
                        .padding(6)
                }
            }
            Text(store.convert(entry.title))
                .font(.footnote.weight(.medium))
                .lineLimit(2)
                .foregroundStyle(.primary)
                .frame(width: 108, alignment: .leading)
            if let latest = entry.latestTitle, !latest.isEmpty {
                Text(store.convert(latest))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: 108, alignment: .leading)
            } else if let author = entry.author, !author.isEmpty {
                Text(store.convert(author))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: 108, alignment: .leading)
            }
        }
        .frame(width: 108, alignment: .leading)
    }
}

struct BookshelfListRow: View {
    let entry: BookshelfEntry
    @Environment(AppStore.self) private var store

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CoverImage(url: entry.coverUrl, width: 56, height: 80, cornerRadius: 9)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(store.convert(entry.title))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if entry.pendingSync {
                        Image(systemName: "exclamationmark.icloud")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                if let author = entry.author, !author.isEmpty {
                    Text(store.convert(author))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let latest = entry.latestTitle, !latest.isEmpty {
                    Label(store.convert(latest), systemImage: "clock")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                let downloaded = store.downloads.downloadedCount(novelUrl: entry.url)
                HStack(spacing: 8) {
                    if downloaded > 0 {
                        Label("已下载 \(downloaded) 章", systemImage: "arrow.down.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(store.palette.accent)
                    }
                    if let lastRead = entry.lastReadAt {
                        Text("上次阅读 " + relativeDateText(lastRead))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
    }
}
