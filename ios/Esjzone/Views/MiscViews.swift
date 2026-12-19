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
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                licenseCard(
                    title: "Esjzone iOS",
                    body: "本项目是 EsjzoneViewer 的 iOS 原生 SwiftUI 重制版，遵循 GNU General Public License v3.0 发布。\n\n本项目与 ESJ Zone 官方无关，仅作为第三方阅读客户端。"
                )
                licenseCard(
                    title: "SwiftSoup",
                    body: "MIT License\n\nHTML 解析库，用于解析站点页面内容。\nhttps://github.com/scinfu/SwiftSoup"
                )
                licenseCard(
                    title: "Apple 框架",
                    body: "SwiftUI · Foundation · WebKit · SafariServices · Charts · CryptoKit · Security"
                )
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("开源许可")
        .navigationBarTitleDisplayMode(.inline)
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
