import SwiftUI
import Observation

@MainActor
@Observable
final class CommentsModel {
    var comments: [Comment] = []
    var isLoading = false
    var loaded = false
    var error: String?
    var submitting = false

    func load(store: AppStore, pageURL: String, force: Bool = false) async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        let resolved = EsjzoneURL.resolve(pageURL, base: EsjzoneURL.baseForSession(store.auth))
        var hadLocalSnapshot = false
        if comments.isEmpty, !resolved.isEmpty {
            if let cached = CommentCache.shared.load(pageURL: resolved) {
                comments = cached
                loaded = true
                hadLocalSnapshot = true
            } else if let downloaded = DownloadManager.shared.downloadedComments(chapterUrl: resolved) {
                comments = CommentCache.shared.merge(pageURL: resolved, incoming: downloaded)
                loaded = true
                hadLocalSnapshot = true
            }
        }
        do {
            comments = try await EsjzoneClient.shared.fetchComments(auth: store.auth, pageURL: pageURL, forceRefresh: force)
            loaded = true
        } catch {
            if comments.isEmpty && !hadLocalSnapshot {
                self.error = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
            } else {
                loaded = true
            }
        }
        isLoading = false
    }

    func post(store: AppStore, pageURL: String, content: String, replyTo: String?) async -> CommentActionResult {
        guard !submitting else { return CommentActionResult(success: false, message: "") }
        submitting = true
        defer { submitting = false }
        let result = await EsjzoneClient.shared.postComment(auth: store.auth, pageURL: pageURL, content: content, replyTo: replyTo)
        if result.success {
            await load(store: store, pageURL: pageURL, force: true)
        }
        return result
    }

    func delete(store: AppStore, pageURL: String, comment: Comment) async -> CommentActionResult {
        let result = await EsjzoneClient.shared.deleteComment(
            auth: store.auth,
            pageURL: pageURL,
            commentID: comment.id,
            type: comment.deleteType ?? "reply"
        )
        if result.success {
            comments.removeAll { $0.id == comment.id }
            let resolved = EsjzoneURL.resolve(pageURL, base: EsjzoneURL.baseForSession(store.auth))
            if !resolved.isEmpty {
                CommentCache.shared.remove(pageURL: resolved, commentID: comment.id)
            }
            loaded = true
            await load(store: store, pageURL: pageURL, force: true)
        }
        return result
    }

    func report(store: AppStore, pageURL: String, comment: Comment, category: String, memo: String) async -> CommentActionResult {
        await EsjzoneClient.shared.reportComment(auth: store.auth, pageURL: pageURL, commentID: comment.id, category: category, memo: memo)
    }
}

struct CommentsView: View {
    let pageURL: String
    let title: String

    @Environment(AppStore.self) private var store
    @State private var model = CommentsModel()
    @State private var draft = ""
    @State private var replyTarget: Comment?
    @State private var reportTarget: Comment?
    @State private var deletingComment: Comment?

    var body: some View {
        let orderedComments = store.commentsDescending ? Array(model.comments.reversed()) : model.comments
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                composer
                if model.isLoading && model.comments.isEmpty && !model.loaded {
                    LoadingStateView(text: "正在加载评论…")
                        .frame(minHeight: 240)
                } else if let error = model.error, model.comments.isEmpty {
                    ErrorRetryView(message: error) {
                        Task { await model.load(store: store, pageURL: pageURL, force: true) }
                    }
                    .frame(minHeight: 240)
                } else if model.comments.isEmpty && model.loaded {
                    EmptyStateView(icon: "bubble.left.and.bubble.right", title: "暂无评论", message: "还没有人发表评论")
                        .frame(minHeight: 200)
                } else {
                    if !model.comments.isEmpty {
                        HStack {
                            Text(store.convert("共 \(model.comments.count) 条评论"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                withAnimation(.snappy) {
                                    store.setCommentsDescending(!store.commentsDescending)
                                }
                            } label: {
                                Label(store.commentsDescending ? "倒序" : "正序", systemImage: "arrow.up.arrow.down")
                                    .font(.subheadline.weight(.medium))
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(orderedComments) { comment in
                            commentBlock(comment)
                            if comment.id != orderedComments.last?.id {
                                Divider()
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(store.convert("评论"))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await model.load(store: store, pageURL: pageURL, force: true)
        }
        .task {
            if !model.loaded {
                await model.load(store: store, pageURL: pageURL)
            }
        }
        .sheet(item: $reportTarget) { comment in
            ReportCommentSheet(comment: comment) { category, memo in
                Task {
                    let result = await model.report(store: store, pageURL: pageURL, comment: comment, category: category, memo: memo)
                    store.showToast(result.message)
                }
            }
        }
        .confirmationDialog(
            "确定删除这条评论？",
            isPresented: Binding(
                get: { deletingComment != nil },
                set: { if !$0 { deletingComment = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let target = deletingComment {
                    deletingComment = nil
                    Task {
                        let result = await model.delete(store: store, pageURL: pageURL, comment: target)
                        store.showToast(result.message)
                    }
                }
            }
            Button("取消", role: .cancel) {
                deletingComment = nil
            }
        }
    }

    @ViewBuilder
    private var composer: some View {
        if store.isLoggedIn {
            VStack(alignment: .leading, spacing: 8) {
                if let target = replyTarget {
                    HStack(spacing: 6) {
                        Text(store.convert("回复 @\(target.authorName ?? "匿名")"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("取消回复") {
                            replyTarget = nil
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(store.palette.accent)
                    }
                }
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("写评论…", text: $draft, axis: .vertical)
                        .lineLimit(1...5)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Color(.systemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    Button {
                        send()
                    } label: {
                        Group {
                            if model.submitting {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "paperplane.fill")
                            }
                        }
                        .frame(width: 42, height: 42)
                        .contentShape(Circle())
                    }
                    .buttonStyle(.glassProminent)
                    .tint(store.palette.accent)
                    .disabled(model.submitting || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("发表评论")
                }
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        } else {
            Button {
                store.guestMode = false
            } label: {
                Label("登录后参与评论", systemImage: "person.crop.circle.badge.plus")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
            }
            .buttonStyle(.glass)
        }
    }

    @ViewBuilder
    private func commentBlock(_ comment: Comment) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            CommentRow(comment: comment)
            HStack(spacing: 16) {
                if store.isLoggedIn {
                    Button {
                        replyTarget = comment
                    } label: {
                        Label("回复", systemImage: "arrowshape.turn.up.left")
                    }
                    .buttonStyle(.plain)
                    Button {
                        reportTarget = comment
                    } label: {
                        Label("举报", systemImage: "flag")
                    }
                    .buttonStyle(.plain)
                    if comment.canDelete == true {
                        Button(role: .destructive) {
                            deletingComment = comment
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                    }
                }
                Spacer(minLength: 0)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.leading, 44)
            .padding(.bottom, 6)
        }
    }

    private func send() {
        let content = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        let replyTo = replyTarget.map { $0.replyParam ?? $0.id }
        Task {
            let result = await model.post(store: store, pageURL: pageURL, content: content, replyTo: replyTo)
            if result.success {
                draft = ""
                replyTarget = nil
                store.showToast(result.message)
            } else if !result.message.isEmpty {
                store.showToast(result.message)
            }
        }
    }
}

struct ReportCommentSheet: View {
    let comment: Comment
    let onSubmit: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(AppStore.self) private var store
    @State private var category = "3"
    @State private var memo = ""

    private let categories: [ProfileFormOption] = [
        ProfileFormOption(value: "1", label: "剧透"),
        ProfileFormOption(value: "2", label: "辱骂攻击"),
        ProfileFormOption(value: "3", label: "垃圾广告"),
        ProfileFormOption(value: "4", label: "其他")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("举报原因") {
                    Picker("类型", selection: $category) {
                        ForEach(categories) { item in
                            Text(store.convert(item.label)).tag(item.value)
                        }
                    }
                }
                Section("补充说明") {
                    TextField("可填写具体问题（选填）", text: $memo, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .navigationTitle(store.convert("举报评论"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("提交") {
                        onSubmit(category, memo)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
