import SwiftUI

struct SystemMessagesView: View {
    @Environment(AppStore.self) private var store
    @State private var items: [SystemMessage] = []
    @State private var loading = false
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            if loading && items.isEmpty {
                LoadingStateView(text: "正在加载系统消息…")
            } else if let error = error, items.isEmpty {
                ErrorRetryView(message: error) {
                    Task { await load(force: true) }
                }
            } else if items.isEmpty && loaded {
                EmptyStateView(icon: "bell.slash", title: "暂无系统消息", message: "站内通知会显示在这里")
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.title)
                                .font(.subheadline.weight(.medium))
                            if !item.date.isEmpty {
                                Text(item.date)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
                .padding(16)
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("系统消息")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await load(force: true)
        }
        .task {
            if !loaded {
                await load(force: false)
            }
        }
    }

    private func load(force: Bool) async {
        guard store.isLoggedIn, !loading else { return }
        loading = true
        error = nil
        do {
            items = try await EsjzoneClient.shared.fetchSystemMessages(auth: store.auth, forceRefresh: force)
            loaded = true
        } catch {
            self.error = (error as? EsjError)?.localizedDescription ?? error.localizedDescription
        }
        loading = false
    }
}

struct LicensesView: View {
    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                aboutCard
                licenseCard(
                    title: "Esjzone iOS",
                    body: "EsjzoneViewer iOS 是基于 SwiftUI 与 Liquid Glass 开发的原生 iOS 第三方 ESJ Zone 阅读客户端，遵循 GNU General Public License v3.0 发布。\n\n本项目与 ESJ Zone 官方无关，仅作为第三方阅读客户端。"
                )
                licenseCard(
                    title: "SwiftSoup",
                    body: "MIT License\n\nHTML 解析库，用于解析站点页面内容。\nhttps://github.com/scinfu/SwiftSoup"
                )
                licenseCard(
                    title: "Apple 框架",
                    body: "SwiftUI · Foundation · AVFoundation · MediaPlayer · WebKit · SafariServices · Charts · CryptoKit · Security"
                )
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("关于与开源许可")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("EsjzoneViewer iOS")
                    .font(.headline)
                Text("版本 \(appVersion)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("基于 SwiftUI 与 Liquid Glass 开发的原生 iOS ESJ Zone 第三方阅读客户端，仅供学习与个人阅读使用。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            aboutLink(
                title: "iOS 仓库",
                subtitle: "IamNewHands/EsjzoneViewer · iOS 移植与维护 IamNewHands",
                url: "https://github.com/IamNewHands/EsjzoneViewer"
            )
            Divider()
            aboutLink(
                title: "Android 源项目",
                subtitle: "breakyuna/EsjzoneViewer · Android 维护者 breakyuna",
                url: "https://github.com/breakyuna/EsjzoneViewer"
            )
            Divider()
            aboutLink(
                title: "原始项目",
                subtitle: "DeeChael/Esjzone · 原作者 DeeChael",
                url: "https://github.com/DeeChael/Esjzone"
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func aboutLink(title: String, subtitle: String, url: String) -> some View {
        NavigationLink(value: AppRoute.web(url: url)) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right.square")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }

    private func licenseCard(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            Text(body)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
