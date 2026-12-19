import SwiftUI
import Observation

@MainActor
@Observable
final class CommentsModel {
    var comments: [Comment] = []
    var isLoading = false
    var loaded = false
    var error: String?

    func load(store: AppStore, pageURL: String, force: Bool = false) async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        do {
            comments = try await EsjzoneClient.shared.fetchComments(auth: store.auth, pageURL: pageURL, forceRefresh: force)
            loaded = true
        } catch {
            if comments.isEmpty {
                self.error = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
            }
        }
        isLoading = false
    }
}

struct CommentsView: View {
    let pageURL: String
    let title: String

    @Environment(AppStore.self) private var store
    @State private var model = CommentsModel()

    var body: some View {
        ScrollView {
            if model.isLoading && model.comments.isEmpty {
                LoadingStateView(text: "正在加载评论…")
            } else if let error = model.error, model.comments.isEmpty {
                ErrorRetryView(message: error) {
                    Task { await model.load(store: store, pageURL: pageURL, force: true) }
                }
            } else if model.comments.isEmpty && model.loaded {
                EmptyStateView(icon: "bubble.left.and.bubble.right", title: "暂无评论", message: "还没有人发表评论")
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.comments) { comment in
                        CommentRow(comment: comment)
                        Divider()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("评论")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await model.load(store: store, pageURL: pageURL, force: true)
        }
        .task {
            if !model.loaded {
                await model.load(store: store, pageURL: pageURL)
            }
        }
    }
}
