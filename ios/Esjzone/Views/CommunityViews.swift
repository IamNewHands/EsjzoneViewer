import SwiftUI
import Observation

// MARK: - Tag filter

struct TagFilterView: View {
    @Environment(AppStore.self) private var store
    @State private var newTag = ""
    private static let syncDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()

    var body: some View {
        Form {
            Section(
                header: Text(store.convert("过滤开关")),
                footer: Text(store.convert("开启后，命中任一标签的作品会从首页、分类列表、搜索、书架与历史中隐藏。"))
            ) {
                Toggle(isOn: Binding(
                    get: { store.tagFilterEnabled },
                    set: { store.setTagFilterEnabled($0) }
                )) {
                    Label("隐藏指定标签作品", systemImage: "line.3.horizontal.decrease.circle")
                }
            }

            Section(header: Text(store.convert("已配置标签"))) {
                if store.filteredTags.isEmpty {
                    Text("尚未配置标签")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(store.filteredTags, id: \.self) { tag in
                    tagRow(tag)
                }
                HStack(spacing: 10) {
                    TextField("输入要过滤的标签，例如 TS", text: $newTag)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { addTag() }
                    Button("添加") { addTag() }
                        .buttonStyle(.glassProminent)
                        .tint(store.palette.accent)
                        .disabled(newTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            Section(
                header: Text(store.convert("索引同步")),
                footer: Text(store.convert("索引来自站点 /tags-01/{标签}/ 页面与详情页标签，本地缓存 12 小时。详情页打开后会自动校正该作品是否命中标签。"))
            ) {
                Button {
                    Task { await store.syncTagIndexes(force: true) }
                } label: {
                    HStack {
                        Label("刷新标签索引", systemImage: "arrow.clockwise")
                        Spacer()
                        if store.tagSyncing {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(store.tagSyncing || store.filteredTags.isEmpty)
                if store.tagSyncing {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在同步标签索引…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(store.convert("标签过滤"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await store.syncTagIndexes(force: false)
        }
    }

    private func tagRow(_ tag: String) -> some View {
        let index = store.tagIndex(for: tag)
        let count = index?.novelIds.count ?? 0
        let syncText: String = {
            guard let last = index?.lastSync else { return "尚未同步" }
            return "更新于 \(Self.syncDateFormatter.string(from: last))"
        }()
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.convert(tag))
                    .font(.subheadline.weight(.semibold))
                Text(store.convert("已索引 \(count) 部 · \(syncText)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(role: .destructive) {
                store.removeFilteredTag(tag)
            } label: {
                Image(systemName: "trash")
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.red)
            .accessibilityLabel("删除标签 \(tag)")
        }
    }

    private func addTag() {
        let trimmed = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.addFilteredTag(trimmed)
        newTag = ""
    }
}

// MARK: - Forum board

@MainActor
@Observable
final class ForumBoardModel {
    var posts: [ForumPost] = []
    var isLoading = false
    var loaded = false
    var error: String?

    func load(store: AppStore, url: String, force: Bool = false) async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        do {
            posts = try await EsjzoneClient.shared.fetchForumPosts(auth: store.auth, forumURL: url, forceRefresh: force)
            loaded = true
        } catch {
            if posts.isEmpty {
                self.error = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
            }
        }
        isLoading = false
    }
}

struct ForumBoardView: View {
    let url: String
    let title: String

    @Environment(AppStore.self) private var store
    @State private var model = ForumBoardModel()

    var body: some View {
        ScrollView {
            if model.isLoading && model.posts.isEmpty {
                LoadingStateView(text: "正在加载讨论区…")
                    .frame(minHeight: 280)
            } else if let error = model.error, model.posts.isEmpty {
                ErrorRetryView(message: error) {
                    Task { await model.load(store: store, url: url, force: true) }
                }
                .frame(minHeight: 280)
            } else if model.posts.isEmpty && model.loaded {
                EmptyStateView(icon: "bubble.left.and.bubble.right", title: "暂无贴文", message: "讨论区还没有贴文")
                    .frame(minHeight: 260)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(model.posts) { post in
                        NavigationLink(value: AppRoute.forumThread(url: post.url, title: post.title)) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(store.convert(post.title))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                HStack(spacing: 8) {
                                    if !post.date.isEmpty {
                                        Text(post.date)
                                    }
                                    if !post.views.isEmpty {
                                        Label(post.views, systemImage: "eye")
                                    }
                                    if !post.lastReply.isEmpty {
                                        Text(store.convert("最后回复 \(post.lastReply)"))
                                            .lineLimit(1)
                                    }
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                        if post.id != model.posts.last?.id {
                            Divider().padding(.leading, 14)
                        }
                    }
                }
                .padding(.vertical, 6)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(16)
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(store.convert(title))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await model.load(store: store, url: url, force: true)
        }
        .task {
            if !model.loaded {
                await model.load(store: store, url: url)
            }
        }
    }
}

@MainActor
@Observable
final class ForumThreadModel {
    var title = ""
    var blocks: [ReaderBlock] = []
    var comments: [Comment] = []
    var isLoading = false
    var loaded = false
    var error: String?

    func load(store: AppStore, url: String, fallbackTitle: String, force: Bool = false) async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        do {
            let result = try await EsjzoneClient.shared.fetchForumThread(auth: store.auth, url: url, forceRefresh: force)
            title = result.title.isEmpty ? fallbackTitle : result.title
            blocks = result.blocks
            comments = result.comments
            loaded = true
        } catch {
            if blocks.isEmpty {
                self.error = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
            }
        }
        isLoading = false
    }
}

struct ForumThreadView: View {
    let url: String
    let title: String

    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @State private var model = ForumThreadModel()
    @State private var bodyExpanded = false

    private var bodyPreferences: ReaderPreferences {
        var prefs = store.reader
        prefs.fontSize = 16
        prefs.lineSpacing = 5
        prefs.paragraphSpacing = 10
        prefs.firstLineIndent = 0
        prefs.horizontalPadding = 0
        return prefs
    }

    var body: some View {
        ScrollView {
            if model.isLoading && model.blocks.isEmpty && model.comments.isEmpty {
                LoadingStateView(text: "正在加载贴文…")
                    .frame(minHeight: 280)
            } else if let error = model.error, model.blocks.isEmpty {
                ErrorRetryView(message: error) {
                    Task { await model.load(store: store, url: url, fallbackTitle: title, force: true) }
                }
                .frame(minHeight: 280)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    Text(store.convert(model.title.isEmpty ? title : model.title))
                        .font(.title3.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    if model.blocks.isEmpty {
                        Text("暂无正文")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else if bodyExpanded {
                        VStack(alignment: .leading, spacing: 10) {
                            ReaderBlocksView(
                                blocks: model.blocks,
                                preferences: bodyPreferences,
                                theme: .system,
                                colorScheme: colorScheme,
                                accent: store.palette.accent,
                                variant: store.chineseVariant
                            )
                            Button {
                                withAnimation(.snappy) { bodyExpanded = false }
                            } label: {
                                Label("收起正文", systemImage: "chevron.up")
                                    .font(.subheadline.weight(.medium))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 40)
                            }
                            .buttonStyle(.glass)
                        }
                    } else {
                        Button {
                            withAnimation(.snappy) { bodyExpanded = true }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "text.alignleft")
                                    .foregroundStyle(store.palette.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(store.convert("正文已折叠"))
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(store.convert("点击展开查看贴文正文"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    Divider()
                    HStack {
                        Text(store.convert("评论 · \(model.comments.count)"))
                            .font(.headline)
                        Spacer()
                    }
                    if model.comments.isEmpty {
                        Text("暂无评论")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        LazyVStack(spacing: 0) {
                            let preview = Array(model.comments.prefix(5))
                            ForEach(preview) { comment in
                                CommentRow(comment: comment)
                                if comment.id != preview.last?.id {
                                    Divider()
                                }
                            }
                        }
                    }
                    NavigationLink(value: AppRoute.comments(pageUrl: url, title: model.title.isEmpty ? title : model.title)) {
                        Label("查看全部评论 / 回复", systemImage: "bubble.left.and.bubble.right")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                    }
                    .buttonStyle(.glass)
                }
                .padding(16)
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(store.convert("讨论贴文"))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await model.load(store: store, url: url, fallbackTitle: title, force: true)
        }
        .task {
            if !model.loaded {
                await model.load(store: store, url: url, fallbackTitle: title)
            }
        }
    }
}

// MARK: - Account lists

@MainActor
@Observable
final class AccountListModel {
    var items: [AccountListItem] = []
    var isLoading = false
    var loaded = false
    var error: String?

    func load(store: AppStore, kind: AccountListKind, force: Bool = false) async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        do {
            items = try await EsjzoneClient.shared.fetchAccountItems(auth: store.auth, kind: kind, forceRefresh: force)
            loaded = true
        } catch {
            if items.isEmpty {
                self.error = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
            }
        }
        isLoading = false
    }
}

struct AccountListView: View {
    let kind: AccountListKind

    @Environment(AppStore.self) private var store
    @State private var model = AccountListModel()

    var body: some View {
        ScrollView {
            if !store.isLoggedIn {
                EmptyStateView(icon: "person.crop.circle.badge.exclamationmark", title: "请先登录", message: "登录后可查看\(kind.title)")
                    .frame(minHeight: 260)
                Button {
                    store.guestMode = false
                } label: {
                    Label("前往登录", systemImage: "person.crop.circle.badge.plus")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                }
                .buttonStyle(.glass)
                .padding(.horizontal, 16)
            } else if model.isLoading && model.items.isEmpty {
                LoadingStateView(text: "正在加载\(kind.title)…")
                    .frame(minHeight: 280)
            } else if let error = model.error, model.items.isEmpty {
                ErrorRetryView(message: error) {
                    Task { await model.load(store: store, kind: kind, force: true) }
                }
                .frame(minHeight: 280)
            } else if model.items.isEmpty && model.loaded {
                EmptyStateView(icon: "tray", title: "暂无内容", message: "\(kind.title)为空")
                    .frame(minHeight: 260)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(model.items) { item in
                        row(item)
                        if item.id != model.items.last?.id {
                            Divider().padding(.leading, 62)
                        }
                    }
                }
                .padding(.vertical, 6)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(16)
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(store.convert(kind.title))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await model.load(store: store, kind: kind, force: true)
        }
        .task {
            if store.isLoggedIn && !model.loaded {
                await model.load(store: store, kind: kind)
            }
        }
    }

    @ViewBuilder
    private func row(_ item: AccountListItem) -> some View {
        let route = destination(for: item)
        if let route = route {
            NavigationLink(value: route) {
                rowContent(item, showsChevron: true)
            }
            .buttonStyle(.plain)
        } else {
            rowContent(item, showsChevron: false)
        }
    }

    private func rowContent(_ item: AccountListItem, showsChevron: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if !item.coverUrl.isEmpty {
                CachedAvatarView(urlString: item.coverUrl, accent: store.palette.accent, size: 40)
            } else {
                ZStack {
                    Circle().fill(store.palette.accent.opacity(0.14))
                    Image(systemName: kind == .messages ? "message.fill" : "doc.text.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(store.palette.accent)
                }
                .frame(width: 40, height: 40)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(store.convert(item.title))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if item.isUnread {
                        Circle().fill(.red).frame(width: 7, height: 7)
                    }
                }
                if !item.subtitle.isEmpty {
                    Text(store.convert(item.subtitle))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                HStack(spacing: 8) {
                    if !item.date.isEmpty {
                        Text(item.date)
                    }
                    if !item.extra.isEmpty {
                        Text(store.convert(item.extra))
                    }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func destination(for item: AccountListItem) -> AppRoute? {
        if !item.chatDataId.isEmpty {
            return .messageThread(
                chatDataId: item.chatDataId,
                title: item.title,
                targetName: item.targetName,
                targetUid: item.targetUid
            )
        }
        if item.url.contains("/detail/") {
            return .novel(url: item.url, name: item.title)
        }
        if item.url.contains("/forum/") {
            return .forumThread(url: item.url, title: item.title)
        }
        return nil
    }
}

// MARK: - Private messages

@MainActor
@Observable
final class MessageThreadModel {
    var thread: MessageThread?
    var isLoading = false
    var loaded = false
    var error: String?
    var sending = false

    func load(store: AppStore, chatDataId: String, targetName: String, force: Bool = false) async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        do {
            thread = try await EsjzoneClient.shared.fetchPrivateMessageThread(auth: store.auth, chatDataID: chatDataId, targetName: targetName)
            loaded = true
        } catch {
            if thread == nil {
                self.error = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
            }
        }
        isLoading = false
    }

    func send(store: AppStore, chatDataId: String, targetName: String, content: String) async -> CommentActionResult {
        guard !sending else { return CommentActionResult(success: false, message: "") }
        sending = true
        defer { sending = false }
        let room = thread?.room ?? ""
        let uid = thread?.uid ?? chatDataId
        let result = await EsjzoneClient.shared.sendPrivateMessage(auth: store.auth, room: room, uid: uid, content: content)
        if result.success {
            await load(store: store, chatDataId: chatDataId, targetName: targetName, force: true)
        }
        return result
    }
}

struct MessageThreadView: View {
    let chatDataId: String
    let title: String
    let targetName: String
    let targetUid: String

    @Environment(AppStore.self) private var store
    @State private var model = MessageThreadModel()
    @State private var draft = ""

    private var resolvedTitle: String {
        if let name = model.thread?.targetName, !name.isEmpty { return store.convert(name) }
        if !targetName.isEmpty { return store.convert(targetName) }
        return store.convert("私信")
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                if !store.isLoggedIn {
                    EmptyStateView(icon: "person.crop.circle.badge.exclamationmark", title: "请先登录", message: "登录后可查看私信")
                        .frame(minHeight: 260)
                } else if model.isLoading && model.thread == nil {
                    LoadingStateView(text: "正在加载私信…")
                        .frame(minHeight: 280)
                } else if let error = model.error, model.thread == nil {
                    ErrorRetryView(message: error) {
                        Task { await model.load(store: store, chatDataId: chatDataId, targetName: targetName, force: true) }
                    }
                    .frame(minHeight: 280)
                } else if let thread = model.thread {
                    if thread.messages.isEmpty {
                        EmptyStateView(icon: "message", title: "暂无消息", message: "发送第一条私信吧")
                            .frame(minHeight: 240)
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(thread.messages) { message in
                                chatBubble(message)
                            }
                        }
                        .padding(14)
                    }
                }
            }
            .background(Color(.systemGroupedBackground))

            if store.isLoggedIn {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("输入私信内容…", text: $draft, axis: .vertical)
                        .lineLimit(1...4)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    Button {
                        send()
                    } label: {
                        Group {
                            if model.sending {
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
                    .disabled(model.sending || model.thread == nil || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("发送私信")
                }
                .padding(10)
                .background(.bar)
            }
        }
        .navigationTitle(resolvedTitle)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await model.load(store: store, chatDataId: chatDataId, targetName: targetName, force: true)
        }
        .task {
            if store.isLoggedIn && !model.loaded {
                await model.load(store: store, chatDataId: chatDataId, targetName: targetName)
            }
        }
    }

    @ViewBuilder
    private func chatBubble(_ message: ChatMessageItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if message.isSelf { Spacer(minLength: 44) }
            if !message.isSelf, !message.avatarUrl.isEmpty {
                CachedAvatarView(urlString: message.avatarUrl, accent: store.palette.accent, size: 30)
            }
            VStack(alignment: message.isSelf ? .trailing : .leading, spacing: 3) {
                if !message.authorName.isEmpty {
                    Text(store.convert(message.authorName))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(store.convert(message.text))
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        message.isSelf ? store.palette.accent.opacity(0.18) : Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .fixedSize(horizontal: false, vertical: true)
                if !message.date.isEmpty {
                    Text(message.date)
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
            }
            if !message.isSelf { Spacer(minLength: 0) }
            if message.isSelf { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, alignment: message.isSelf ? .trailing : .leading)
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        Task {
            let result = await model.send(store: store, chatDataId: chatDataId, targetName: targetName, content: text)
            if !result.success && !result.message.isEmpty {
                store.showToast(result.message)
            }
        }
    }
}

// MARK: - User profile

struct UserProfileView: View {
    let uid: String
    let name: String

    @Environment(AppStore.self) private var store
    @State private var profile: UserProfile?
    @State private var isLoading = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            if let profile = profile {
                profileCard(profile)
                    .padding(16)
            } else if isLoading {
                LoadingStateView(text: "正在加载用户资料…")
                    .frame(minHeight: 280)
            } else if let error = error {
                ErrorRetryView(message: error) {
                    Task { await load(force: true) }
                }
                .frame(minHeight: 280)
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(store.convert("用户资料"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if profile == nil {
                await load(force: false)
            }
        }
    }

    private func profileCard(_ profile: UserProfile) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 16) {
                CachedAvatarView(urlString: profile.avatarUrl, accent: store.palette.accent, size: 76)
                VStack(alignment: .leading, spacing: 6) {
                    Text(store.convert(profile.name.isEmpty ? name : profile.name))
                        .font(.title3.weight(.bold))
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        if let level = profile.level, !level.isEmpty {
                            TagPill(text: store.convert(level), color: store.palette.accent)
                        }
                        if let exp = profile.exp {
                            Text(store.convert("经验 \(exp)"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let date = profile.registerDate, !date.isEmpty {
                        Label(store.convert("注册于 \(date)"), systemImage: "calendar")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            if let bio = profile.bio, !bio.isEmpty {
                Divider()
                Text(store.convert(bio))
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func load(force: Bool) async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        do {
            profile = try await EsjzoneClient.shared.fetchUserProfile(auth: store.auth, uid: uid, forceRefresh: force)
        } catch {
            self.error = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
        }
        isLoading = false
    }
}

// MARK: - Native profile editor

@MainActor
@Observable
final class ProfileEditModel {
    var data: ProfileEditData?
    var isLoading = false
    var error: String?
    var saving = false

    func load(store: AppStore) async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        do {
            data = try await EsjzoneClient.shared.fetchProfileEdit(auth: store.auth)
        } catch {
            self.error = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
        }
        isLoading = false
    }

    func save(store: AppStore, password: String, confirmPassword: String) async -> CommentActionResult {
        guard let data = data else { return CommentActionResult(success: false, message: "资料尚未加载") }
        let nickname = data.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !nickname.isEmpty else { return CommentActionResult(success: false, message: "昵称不能为空") }
        let pwd = password.trimmingCharacters(in: .whitespacesAndNewlines)
        let confirm = confirmPassword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pwd.isEmpty && pwd != confirm {
            return CommentActionResult(success: false, message: "两次输入的密码不一致")
        }
        guard !saving else { return CommentActionResult(success: false, message: "") }
        saving = true
        defer { saving = false }
        var updated = data
        updated.nickname = nickname
        let result = await EsjzoneClient.shared.updateProfile(
            auth: store.auth,
            data: updated,
            password: pwd.isEmpty ? nil : pwd,
            confirmPassword: pwd.isEmpty ? nil : confirm
        )
        if result.success {
            updated.oldNick = nickname
            self.data = updated
            store.profileNeedsRefresh = true
            if var profile = store.profile {
                profile.name = nickname
                store.profile = profile
                store.cacheProfile(profile)
            }
        }
        return result
    }
}

struct ProfileEditView: View {
    @Environment(AppStore.self) private var store
    @State private var model = ProfileEditModel()
    @State private var newPassword = ""
    @State private var confirmPassword = ""

    var body: some View {
        Group {
            if let data = model.data {
                form(data)
            } else if model.isLoading {
                LoadingStateView(text: "正在加载个人资料…")
                    .frame(maxHeight: .infinity)
            } else if let error = model.error {
                ErrorRetryView(message: error) {
                    Task { await model.load(store: store) }
                }
                .frame(maxHeight: .infinity)
            } else {
                LoadingStateView(text: "正在加载个人资料…")
                    .frame(maxHeight: .infinity)
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(store.convert("个人信息"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if model.data == nil {
                await model.load(store: store)
            }
        }
    }

    private func form(_ data: ProfileEditData) -> some View {
        Form {
            Section(header: Text(store.convert("账号"))) {
                TextField("昵称", text: textBinding(\.nickname))
                if !data.email.isEmpty {
                    LabeledContent("邮箱", value: data.email)
                }
                if !data.oldNick.isEmpty {
                    LabeledContent("原昵称", value: store.convert(data.oldNick))
                }
            }

            Section(header: Text(store.convert("个人资料"))) {
                if data.ageOptions.isEmpty {
                    TextField("年龄", text: textBinding(\.age))
                } else {
                    Picker("年龄", selection: textBinding(\.age)) {
                        ForEach(data.ageOptions) { option in
                            Text(store.convert(option.label)).tag(option.value)
                        }
                    }
                }
                if data.openMsgOptions.isEmpty {
                    TextField("允许私信", text: textBinding(\.openMsg))
                } else {
                    Picker("允许私信", selection: textBinding(\.openMsg)) {
                        ForEach(data.openMsgOptions) { option in
                            Text(store.convert(option.label)).tag(option.value)
                        }
                    }
                }
                if data.displayPostOptions.isEmpty {
                    TextField("显示贴文", text: textBinding(\.displayPost))
                } else {
                    Picker("显示贴文", selection: textBinding(\.displayPost)) {
                        ForEach(data.displayPostOptions) { option in
                            Text(store.convert(option.label)).tag(option.value)
                        }
                    }
                }
                TextField("黑名单（每行一个）", text: textBinding(\.blacklist), axis: .vertical)
                    .lineLimit(2...5)
                TextField("回复黑名单（每行一个）", text: textBinding(\.rmlist), axis: .vertical)
                    .lineLimit(2...5)
                VStack(alignment: .leading, spacing: 6) {
                    Text("个人简介")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: textBinding(\.bio))
                        .frame(minHeight: 110)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(Color(.systemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            Section(header: Text(store.convert("修改密码"))) {
                SecureField("新密码（不修改请留空）", text: $newPassword)
                SecureField("确认新密码", text: $confirmPassword)
            }

            Section {
                Button {
                    save()
                } label: {
                    HStack {
                        Spacer()
                        if model.saving {
                            ProgressView().controlSize(.small)
                        }
                        Text(store.convert(model.saving ? "保存中…" : "保存"))
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                    }
                }
                .disabled(model.saving)

                NavigationLink(value: AppRoute.web(url: EsjzoneURL.resolve("/my/profile", base: EsjzoneURL.baseForSession(store.auth)))) {
                    Label("网页版编辑", systemImage: "safari")
                }
            }
        }
    }

    private func textBinding(_ keyPath: WritableKeyPath<ProfileEditData, String>) -> Binding<String> {
        Binding(
            get: { model.data?[keyPath: keyPath] ?? "" },
            set: { value in
                guard var data = model.data else { return }
                data[keyPath: keyPath] = value
                model.data = data
            }
        )
    }

    private func save() {
        Task {
            let result = await model.save(store: store, password: newPassword, confirmPassword: confirmPassword)
            if result.success {
                newPassword = ""
                confirmPassword = ""
                store.showToast(result.message)
            } else if !result.message.isEmpty {
                store.showToast(result.message)
            }
        }
    }
}
