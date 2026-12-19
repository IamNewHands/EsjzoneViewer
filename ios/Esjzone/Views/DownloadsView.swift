import SwiftUI

struct DownloadsView: View {
    @Environment(AppStore.self) private var store
    @State private var confirmDeleteAll = false

    var body: some View {
        List {
            let activeEntries = Array(store.downloads.active.filter { $0.value.isRunning })
            if !activeEntries.isEmpty {
                Section("正在下载") {
                    ForEach(activeEntries, id: \.key) { entry in
                        let key = entry.key
                        let state = entry.value
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(store.downloads.novels.first(where: { $0.novelUrl == key })?.title ?? "小说")
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Spacer()
                                Text("\(state.completed)/\(state.total)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Button("取消") {
                                    store.downloads.cancel(novelUrl: key)
                                }
                                .font(.caption)
                            }
                            ProgressView(value: state.fraction)
                            if !state.currentChapter.isEmpty {
                                Text(state.currentChapter)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            if store.downloads.novels.isEmpty && activeEntries.isEmpty {
                Section {
                    EmptyStateView(icon: "arrow.down.circle", title: "还没有离线内容", message: "在小说详情页点击下载按钮，即可离线阅读全部章节")
                }
            } else if !store.downloads.novels.isEmpty {
                Section {
                    ForEach(store.downloads.novels) { meta in
                        NavigationLink(value: AppRoute.novel(url: meta.novelUrl, name: meta.title)) {
                            HStack(alignment: .top, spacing: 12) {
                                CoverImage(url: meta.coverUrl, width: 52, height: 72, cornerRadius: 8)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(meta.title)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(2)
                                    if let author = meta.author, !author.isEmpty {
                                        Text(author)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    let count = store.downloads.downloadedCount(novelUrl: meta.novelUrl)
                                    HStack(spacing: 8) {
                                        Label("\(count)/\(max(meta.totalChapters, count)) 章", systemImage: "arrow.down.circle.fill")
                                            .font(.caption2)
                                            .foregroundStyle(store.palette.accent)
                                        Text(store.formattedBytes(store.downloads.sizeBytes(novelUrl: meta.novelUrl)))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text("更新于 \(relativeDateText(meta.updatedAt))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 3)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                store.downloads.delete(novelUrl: meta.novelUrl)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    Text("已下载 \(store.downloads.novels.count) 本 · \(store.formattedBytes(store.downloads.totalSizeBytes()))")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("离线下载")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !store.downloads.novels.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("全部清除", role: .destructive) {
                        confirmDeleteAll = true
                    }
                }
            }
        }
        .confirmationDialog("删除全部离线内容？", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("全部删除", role: .destructive) {
                for meta in store.downloads.novels {
                    store.downloads.delete(novelUrl: meta.novelUrl)
                }
            }
            Button("取消", role: .cancel) {}
        }
        .onAppear {
            store.downloads.reload()
        }
    }
}
