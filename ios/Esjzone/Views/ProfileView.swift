import SwiftUI

struct ProfileView: View {
    @Environment(AppStore.self) private var store
    @State private var profile: UserProfile?
    @State private var loading = false
    @State private var error: String?
    @State private var showLogoutConfirm = false
    @State private var path = NavigationPath()

    private var appVersionText: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    private var currentProfile: UserProfile? {
        store.isLoggedIn ? store.profile : nil
    }

    private var displayName: String {
        if let name = currentProfile?.name, !name.isEmpty { return name }
        if store.isLoggedIn { return store.email ?? "ESJ 用户" }
        return "游客"
    }

    private var avatarURL: String {
        if let url = currentProfile?.avatarUrl, !url.isEmpty { return url }
        return ""
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 18) {
                    profileCard
                    menuGroups
                    if store.isLoggedIn {
                        Button(role: .destructive) {
                            showLogoutConfirm = true
                        } label: {
                            Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                        }
                        .buttonStyle(.glass)
                        .tint(.red)
                        .padding(.horizontal, 16)
                    }
                    footer
                }
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .background(ProfileBackground())
            .navigationTitle(store.convert("我的"))
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: AppRoute.self) { route in
                RouteDestinationView(route: route)
            }
            .refreshable {
                await loadProfile(force: true)
            }
            .task(id: store.currentDomain) {
                profile = store.profile
                if profile == nil || store.profileNeedsRefresh {
                    let force = store.profileNeedsRefresh
                    store.profileNeedsRefresh = false
                    await loadProfile(force: force)
                }
            }
            .onChange(of: store.isLoggedIn) { _, loggedIn in
                profile = loggedIn ? store.profile : nil
                if loggedIn && profile == nil {
                    Task { await loadProfile(force: false) }
                }
            }
            .onChange(of: path.count) { oldValue, newValue in
                if newValue < oldValue, store.profileNeedsRefresh {
                    store.profileNeedsRefresh = false
                    Task { await loadProfile(force: true) }
                }
            }
            .confirmationDialog("确定退出登录？", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
                Button("退出登录", role: .destructive) {
                    Task { await store.logout() }
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private var profileCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                avatar
                VStack(alignment: .leading, spacing: 5) {
                    Text(store.convert(displayName))
                        .font(.title3.weight(.bold))
                    if store.isLoggedIn {
                        HStack(spacing: 6) {
                            if let level = currentProfile?.level, !level.isEmpty {
                                TagPill(text: store.convert(level), color: store.palette.accent)
                            }
                            Text(store.email ?? store.currentDomain)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    } else {
                        Text("游客模式 · 仅保存本机数据")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }

            if store.isLoggedIn {
                if let exp = currentProfile?.exp {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("经验值")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let required = currentProfile?.expRequired {
                                Text("\(exp) / \(required)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("\(exp)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if let required = currentProfile?.expRequired, required > 0 {
                            ProgressView(value: min(Double(exp) / Double(required), 1))
                                .tint(store.palette.accent)
                        }
                    }
                }
                HStack(spacing: 8) {
                    if let registerDate = currentProfile?.registerDate, !registerDate.isEmpty {
                        Label("注册于 \(registerDate)", systemImage: "calendar")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Label(store.currentDomain.replacingOccurrences(of: "www.", with: ""), systemImage: "globe")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Button {
                    store.guestMode = false
                } label: {
                    Label("登录 / 切换账号", systemImage: "person.crop.circle.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                }
                .buttonStyle(.glassProminent)
                .tint(store.palette.accent)
            }

            if let error = error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(store.palette.accent.opacity(0.14)), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var avatar: some View {
        if !avatarURL.isEmpty {
            CachedAvatarView(urlString: avatarURL, accent: store.palette.accent, size: 64)
        } else {
            avatarPlaceholder
        }
    }

    private var avatarPlaceholder: some View {
        ZStack {
            Circle().fill(store.palette.accent.opacity(0.16))
            Image(systemName: "person.fill")
                .font(.system(size: 28))
                .foregroundStyle(store.palette.accent)
        }
        .frame(width: 64, height: 64)
    }

    private var menuGroups: some View {
        VStack(spacing: 14) {
            VStack(spacing: 0) {
                menuRow(
                    icon: "chart.bar.fill",
                    title: "阅读统计",
                    subtitle: "\(store.readingDays) 天 · \(formattedDuration(store.totalReadingSeconds))",
                    route: .stats
                )
                Divider().padding(.leading, 52)
                menuRow(
                    icon: "bookmark.fill",
                    title: "书签",
                    subtitle: "\(store.bookmarks.count) 个",
                    route: .bookmarks
                )
                Divider().padding(.leading, 52)
                menuRow(
                    icon: "arrow.down.circle.fill",
                    title: "离线下载",
                    subtitle: "\(store.downloads.novels.count) 本 · \(store.formattedBytes(store.downloads.totalSizeBytes()))",
                    route: .downloads
                )
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 16)

            if store.isLoggedIn {
                VStack(spacing: 0) {
                    menuRow(
                        icon: "person.text.rectangle.fill",
                        title: "个人信息",
                        subtitle: "修改昵称、密码、简介与黑名单",
                        route: .profileEditor
                    )
                    Divider().padding(.leading, 52)
                    menuRow(
                        icon: "doc.text.fill",
                        title: "我的贴文",
                        subtitle: "查看发表过的贴文",
                        route: .accountList(kind: .posts)
                    )
                    Divider().padding(.leading, 52)
                    menuRow(
                        icon: "arrowshape.turn.up.left.fill",
                        title: "我的回覆",
                        subtitle: "查看回复过的内容",
                        route: .accountList(kind: .replies)
                    )
                    Divider().padding(.leading, 52)
                    menuRow(
                        icon: "message.fill",
                        title: "私信",
                        subtitle: "查看与发送站内私信",
                        route: .accountList(kind: .messages)
                    )
                    Divider().padding(.leading, 52)
                    menuRow(
                        icon: "bell.badge.fill",
                        title: "系统消息",
                        subtitle: "站内通知与回复",
                        route: .systemMessages
                    )
                }
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(.horizontal, 16)

                VStack(spacing: 0) {
                    menuRow(
                        icon: "list.bullet.rectangle.fill",
                        title: "经验记录",
                        subtitle: "签到与经验变动记录",
                        route: .accountList(kind: .records)
                    )
                    Divider().padding(.leading, 52)
                    menuRow(
                        icon: "text.badge.xmark",
                        title: "错漏字回报",
                        subtitle: "查看提交的错漏字回报",
                        route: .accountList(kind: .fixed)
                    )
                    Divider().padding(.leading, 52)
                    menuRow(
                        icon: "questionmark.bubble.fill",
                        title: "问题与建议",
                        subtitle: "查看反馈与处理进度",
                        route: .accountList(kind: .tickets)
                    )
                }
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(.horizontal, 16)
            }

            VStack(spacing: 0) {
                menuRow(
                    icon: "gearshape.fill",
                    title: "设置",
                    subtitle: "账号、外观、阅读与数据",
                    route: .settings
                )
                Divider().padding(.leading, 52)
                menuRow(
                    icon: "info.circle.fill",
                    title: "关于与开源许可",
                    subtitle: "版本 \(appVersionText)",
                    route: .licenses
                )
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 16)
        }
    }

    private func menuRow(icon: String, title: String, subtitle: String, route: AppRoute) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(store.palette.accent.opacity(0.14))
                        .frame(width: 34, height: 34)
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(store.palette.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.convert(title))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.primary)
                    Text(store.convert(subtitle))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        VStack(spacing: 4) {
            Text("Esjzone iOS \(appVersionText)")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text("原生 SwiftUI iOS 客户端 · 基于 EsjzoneViewer 移植")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.top, 6)
    }

    private func loadProfile(force: Bool) async {
        guard store.isLoggedIn, !loading else { return }
        loading = true
        error = nil
        let previousAvatar = avatarURL
        do {
            var loaded = try await EsjzoneClient.shared.fetchProfile(auth: store.auth, forceRefresh: force)
            let previousIdentity = ImagePipeline.avatarIdentity(previousAvatar)
            if loaded.avatarUrl.isEmpty, !previousAvatar.isEmpty {
                loaded.avatarUrl = previousAvatar
            } else if !previousIdentity.isEmpty, ImagePipeline.avatarIdentity(loaded.avatarUrl) == previousIdentity {
                loaded.avatarUrl = previousAvatar
            }
            profile = loaded
            store.profile = loaded
            store.cacheProfile(loaded)
            Diagnostics.log("Profile", "loaded force=\(force) avatarChanged=\(previousAvatar != loaded.avatarUrl) avatarEmpty=\(loaded.avatarUrl.isEmpty) url=\(loaded.avatarUrl)")
        } catch {
            Diagnostics.log("Profile", "load failed force=\(force): \((error as? EsjError)?.localizedDescription ?? error.localizedDescription)")
            if profile == nil {
                self.error = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
            }
        }
        loading = false
    }
}

struct ProfileBackground: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
            LinearGradient(
                colors: [store.palette.accent.opacity(0.12), .clear],
                startPoint: .top,
                endPoint: .center
            )
        }
        .ignoresSafeArea()
    }
}
