import SwiftUI
import Observation

@MainActor
@Observable
final class PagedNovelModel {
    enum Source {
        case category(category: Int, sort: Int)
        case search(keyword: String, category: Int, sort: Int)
    }

    var source: Source
    var items: [NovelCard] = []
    var page = 0
    var totalPages = 1
    var isLoading = false
    var isLoadingMore = false
    var error: String?
    var loaded = false
    @ObservationIgnored private var generation = 0

    init(source: Source) {
        self.source = source
    }

    var hasMore: Bool { page < totalPages }

    func reset(source: Source) {
        generation += 1
        self.source = source
        items = []
        page = 0
        totalPages = 1
        error = nil
        loaded = false
        isLoading = false
        isLoadingMore = false
    }

    func load(store: AppStore, force: Bool = false) async {
        generation += 1
        let token = generation
        isLoading = true
        error = nil
        do {
            let result = try await fetch(page: 1, store: store, force: force)
            guard token == generation else { return }
            items = result.cards
            page = 1
            totalPages = result.totalPages
            loaded = true
        } catch {
            guard token == generation else { return }
            if items.isEmpty {
                self.error = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
            }
        }
        if token == generation { isLoading = false }
    }

    func loadMore(store: AppStore) async {
        guard !isLoading, !isLoadingMore, hasMore, loaded else { return }
        let token = generation
        isLoadingMore = true
        do {
            let next = page + 1
            let result = try await fetch(page: next, store: store, force: false)
            guard token == generation else { return }
            let existing = Set(items.map { $0.url })
            items.append(contentsOf: result.cards.filter { !existing.contains($0.url) })
            page = next
            totalPages = result.totalPages
        } catch {
            // Keep current items; a retry happens on the next scroll or refresh.
        }
        if token == generation { isLoadingMore = false }
    }

    private func fetch(page: Int, store: AppStore, force: Bool) async throws -> (cards: [NovelCard], totalPages: Int) {
        switch source {
        case .category(let category, let sort):
            return try await EsjzoneClient.shared.fetchList(auth: store.auth, category: category, sort: sort, page: page, forceRefresh: force)
        case .search(let keyword, let category, let sort):
            return try await EsjzoneClient.shared.search(auth: store.auth, keyword: keyword, category: category, sort: sort, page: page, forceRefresh: force)
        }
    }
}

struct NovelListView: View {
    let category: Int
    let sort: Int
    let title: String

    @Environment(AppStore.self) private var store
    @State private var model: PagedNovelModel
    @State private var layout: LayoutMode = .grid

    private enum LayoutMode {
        case grid
        case list
    }

    init(category: Int, sort: Int, title: String) {
        self.category = category
        self.sort = sort
        self.title = title
        _model = State(initialValue: PagedNovelModel(source: .category(category: category, sort: sort)))
    }

    private var visibleItems: [NovelCard] {
        store.visibleCards(model.items)
    }

    var body: some View {
        let items = visibleItems
        ScrollView {
            if items.isEmpty && model.isLoading {
                LoadingStateView()
            } else if let error = model.error, items.isEmpty {
                ErrorRetryView(message: error) {
                    Task { await model.load(store: store, force: true) }
                }
            } else if items.isEmpty && model.loaded {
                EmptyStateView(icon: "books.vertical", title: "暂无小说", message: "稍后再来看看吧")
            } else {
                LazyVStack(spacing: 14) {
                    if layout == .grid {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 14)], spacing: 18) {
                            ForEach(items) { card in
                                NavigationLink(value: AppRoute.novel(url: card.url, name: card.name)) {
                                    NovelGridCard(card: card, width: 108)
                                }
                                .buttonStyle(.plain)
                                .onAppear {
                                    if card.id == items.last?.id {
                                        Task { await model.loadMore(store: store) }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(items) { card in
                                NavigationLink(value: AppRoute.novel(url: card.url, name: card.name)) {
                                    NovelListRow(card: card)
                                }
                                .buttonStyle(.plain)
                                .onAppear {
                                    if card.id == items.last?.id {
                                        Task { await model.loadMore(store: store) }
                                    }
                                }
                                if card.id != items.last?.id {
                                    Divider().padding(.leading, 76)
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }

                    if model.isLoadingMore {
                        ProgressView().padding(.vertical, 10)
                    } else if model.hasMore {
                        Button("加载更多") {
                            Task { await model.loadMore(store: store) }
                        }
                        .buttonStyle(.glass)
                        .padding(.vertical, 6)
                    } else if !items.isEmpty {
                        Text(store.convert("已经到底了"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 12)
                    }
                }
                .padding(.vertical, 12)
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(store.convert(title))
        .navigationBarTitleDisplayMode(.inline)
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
        .refreshable {
            await model.load(store: store, force: true)
        }
        .task {
            if !model.loaded {
                await model.load(store: store)
            }
        }
    }
}
