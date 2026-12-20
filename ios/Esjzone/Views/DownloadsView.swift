import SwiftUI

private struct DownloadActiveEntry: Identifiable {
    let key: String
    let state: DownloadProgressState
    var id: String { key }
}

struct DownloadsView: View {
    @Environment(AppStore.self) private var store
    @State private var confirmDeleteAll = false

    private var activeEntries: [DownloadActiveEntry] {
        store.downloads.active
            .map { DownloadActiveEntry(key: $0.key, state: $0.value) }
            .sorted { $0.key < $1.key }
    }

    private var pausedMetas: [DownloadedNovelMeta] {
        store.downloads.incomplete.filter { store.downloads.active[$0.novelUrl] == nil }
    }

    private var hasActiveOrPaused: Bool {
        !activeEntries.isEmpty || !pausedMetas.isEmpty
    }

    var body: some View {
        List {
            if hasActiveOrPaused {
                Section("正在下载") {
                    ForEach(activeEntries) { entry in
                        activeRow(key: entry.key, state: entry.state)
                    }
                    ForEach(pausedMetas) { meta in
                        pausedRow(meta)
                    }
                }
            }

            if store.downloads.novels.isEmpty && !hasActiveOrPaused {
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
                                    if let failures = meta.failedChapters, !failures.isEmpty, let reason = failures.values.first {
                                        Text("有 \(failures.count) 章下载失败：\(reason)")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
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
            if !store.downloads.novels.isEmpty || !store.downloads.incomplete.isEmpty {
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
                for meta in store.downloads.incomplete {
                    store.downloads.delete(novelUrl: meta.novelUrl)
                }
            }
            Button("取消", role: .cancel) {}
        }
        .onAppear {
            store.downloads.reload()
        }
    }

    private func activeRow(key: String, state: DownloadProgressState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(store.downloads.title(for: key) ?? "小说")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text(state.isPaused ? "已暂停 \(state.completed)/\(state.total)" : "\(state.completed)/\(state.total)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button(state.isPaused ? "继续" : "暂停") {
                    if state.isPaused {
                        store.downloads.resume(novelUrl: key)
                    } else {
                        store.downloads.pause(novelUrl: key)
                    }
                }
                .font(.caption)
            }
            ProgressView(value: state.fraction)
            if !state.isPaused && !state.currentChapter.isEmpty {
                Text(state.currentChapter)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if state.failed > 0 {
                Text("有 \(state.failed) 章下载失败：\(state.firstFailureReason ?? "未知错误")")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    private func pausedRow(_ meta: DownloadedNovelMeta) -> some View {
        let completed = meta.downloadedChapterUrls.count
        let total = max(meta.totalChapters, completed)
        let failures = meta.failedChapters ?? [:]
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(meta.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text("已暂停 \(completed)/\(total)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button("继续") {
                    store.downloads.resumeIncomplete(meta: meta, auth: store.auth)
                }
                .font(.caption)
            }
            ProgressView(value: total > 0 ? min(1, Double(completed) / Double(total)) : 0)
            if let reason = failures.values.first {
                Text("有 \(failures.count) 章下载失败：\(reason)")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                store.downloads.delete(novelUrl: meta.novelUrl)
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }
}
