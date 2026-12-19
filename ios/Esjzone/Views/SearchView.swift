import SwiftUI

struct SearchOption: Identifiable, Hashable {
    let id: Int
    let label: String
}

struct SearchView: View {
    @Environment(AppStore.self) private var store
    @State private var keyword: String
    @State private var category = 0
    @State private var sort = 1
    @State private var submitted: Bool
    @State private var layout: LayoutMode = .grid
    @State private var model = PagedNovelModel(source: .search(keyword: "", category: 0, sort: 1))

    private enum LayoutMode {
        case grid
        case list
    }

    init(initialKeyword: String = "") {
        let trimmed = initialKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        _keyword = State(initialValue: trimmed)
        _submitted = State(initialValue: !trimmed.isEmpty)
    }

    private let categories: [SearchOption] = [
        SearchOption(id: 0, label: "全部"),
        SearchOption(id: 1, label: "日轻"),
        SearchOption(id: 2, label: "原创"),
        SearchOption(id: 3, label: "韩轻")
    ]

    private let sortOptions: [SearchOption] = [
        SearchOption(id: 1, label: "最近更新"),
        SearchOption(id: 2, label: "最近上传"),
        SearchOption(id: 3, label: "最高评分"),
        SearchOption(id: 4, label: "最多观看"),
        SearchOption(id: 5, label: "最多章节"),
        SearchOption(id: 6, label: "最多讨论"),
        SearchOption(id: 7, label: "最多收藏"),
        SearchOption(id: 8, label: "最多字数")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                filterBar
                if submitted {
                    resultsSection
                } else {
                    historySection
                    hintSection
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(store.convert("搜索"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $keyword, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索小说名、作者或标签")
        .onSubmit(of: .search) {
            performSearch(force: true)
        }
        .toolbar {
            if submitted {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        layout = layout == .grid ? .list : .grid
                    } label: {
                        Image(systemName: layout == .grid ? "list.bullet" : "square.grid.2x2")
                    }
                }
            }
        }
        .task {
            if submitted && !model.loaded && model.items.isEmpty {
                performSearch(force: true)
            }
        }
    }

    // MARK: - Filters

    private var categoryLabel: String {
        categories.first(where: { $0.id == category })?.label ?? "全部"
    }

    private var sortLabel: String {
        sortOptions.first(where: { $0.id == sort })?.label ?? "最近更新"
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(categories) { option in
                    Button {
                        setCategory(option.id)
                    } label: {
                        if option.id == category {
                            Label(option.label, systemImage: "checkmark")
                        } else {
                            Text(option.label)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(categoryLabel)
                    Image(systemName: "chevron.down").font(.caption2)
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .frame(height: 38)
                .glassEffect(.regular.interactive(), in: Capsule())
            }

            Menu {
                ForEach(sortOptions) { option in
                    Button {
                        setSort(option.id)
                    } label: {
                        if option.id == sort {
                            Label(option.label, systemImage: "checkmark")
                        } else {
                            Text(option.label)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(sortLabel)
                    Image(systemName: "chevron.down").font(.caption2)
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .frame(height: 38)
                .glassEffect(.regular.interactive(), in: Capsule())
            }

            Spacer()
        }
        .padding(.horizontal, 16)
    }

    // MARK: - History

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !store.searchHistory.isEmpty {
                SectionHeader("最近搜索") {
                    Button("清空") {
                        withAnimation(.snappy) { store.clearSearchHistory() }
                    }
                    .font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, 16)
                FlowLayout(spacing: 8) {
                    ForEach(store.searchHistory, id: \.self) { term in
                        HStack(spacing: 6) {
                            Button {
                                keyword = term
                                performSearch(force: true)
                            } label: {
                                Text(term)
                                    .font(.subheadline)
                            }
                            .buttonStyle(.plain)
                            Button {
                                withAnimation(.snappy) { store.removeSearchHistory(term) }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.secondary)
                                    .padding(4)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("删除搜索记录 \(term)")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var hintSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("搜索提示")
                .padding(.horizontal, 16)
            VStack(alignment: .leading, spacing: 10) {
                hintRow(icon: "character.book.closed", text: "输入小说名、作者名或标签关键词")
                hintRow(icon: "line.3.horizontal.decrease.circle", text: "使用上方筛选器切换分类与排序")
                hintRow(icon: "clock.arrow.circlepath", text: "支持按最近更新、评分、观看等排序")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 16)
        }
    }

    private func hintRow(icon: String, text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(store.palette.accent)
                .frame(width: 22)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Results

    @ViewBuilder
    private var resultsSection: some View {
        let items = store.visibleCards(model.items)
        if items.isEmpty && model.isLoading {
            LoadingStateView(text: "正在搜索…")
        } else if let error = model.error, items.isEmpty {
            ErrorRetryView(message: error) {
                Task { await model.load(store: store, force: true) }
            }
        } else if items.isEmpty && model.loaded {
            EmptyStateView(icon: "magnifyingglass", title: "没有找到相关小说", message: "试试更换关键词或调整分类、排序")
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
            .padding(.vertical, 4)
        }
    }

    // MARK: - Actions

    private func setCategory(_ value: Int) {
        guard category != value else { return }
        category = value
        if submitted { performSearch(force: true) }
    }

    private func setSort(_ value: Int) {
        guard sort != value else { return }
        sort = value
        if submitted { performSearch(force: true) }
    }

    private func performSearch(force: Bool) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            submitted = false
            model.reset(source: .search(keyword: "", category: category, sort: sort))
            return
        }
        keyword = trimmed
        store.addSearchHistory(trimmed)
        submitted = true
        model.reset(source: .search(keyword: trimmed, category: category, sort: sort))
        Task { await model.load(store: store, force: force) }
    }
}
