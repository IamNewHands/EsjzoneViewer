import SwiftUI

struct BookmarksView: View {
    @Environment(AppStore.self) private var store
    @State private var confirmClear = false

    var body: some View {
        Group {
            if store.bookmarks.isEmpty {
                ScrollView {
                    EmptyStateView(icon: "bookmark", title: "还没有书签", message: "阅读时点击书签按钮即可保存阅读位置")
                }
            } else {
                List {
                    ForEach(store.bookmarks) { bookmark in
                        NavigationLink(value: AppRoute.reader(route(for: bookmark))) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(bookmark.novelName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(Int(bookmark.progress * 100))%")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Text(bookmark.chapterName)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                if !bookmark.excerpt.isEmpty {
                                    Text(bookmark.excerpt)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Text(relativeDateText(bookmark.createdAt))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 3)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                store.removeBookmark(id: bookmark.id)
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
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("书签")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !store.bookmarks.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空") { confirmClear = true }
                }
            }
        }
        .confirmationDialog("清空全部书签？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) {
                for bookmark in store.bookmarks {
                    store.removeBookmark(id: bookmark.id)
                }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func route(for bookmark: ReaderBookmark) -> ReaderRoute {
        ReaderRoute(
            novelName: bookmark.novelName,
            novelUrl: bookmark.novelUrl,
            coverUrl: "",
            chapter: Chapter(name: bookmark.chapterName, url: bookmark.chapterUrl, isHistory: true),
            chapters: [],
            initialProgress: bookmark.progress,
            initialBlockIndex: bookmark.blockIndex
        )
    }
}
