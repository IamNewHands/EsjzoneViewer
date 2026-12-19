import SwiftUI

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var cacheSize: Int64 = 0
    @State private var confirmClearCache = false
    @State private var confirmLogout = false
    @State private var showReaderSettings = false

    var body: some View {
        Form {
            Section("站点") {
                Picker("当前站点", selection: Binding(
                    get: { store.currentDomain },
                    set: { store.switchDomain($0) }
                )) {
                    ForEach(EsjzoneURL.domains, id: \.self) { domain in
                        Text(domain).tag(domain)
                    }
                }
                ForEach(EsjzoneURL.domains, id: \.self) { domain in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(domain)
                                .font(.subheadline)
                            Text(store.isLoggedIn(domain: domain) ? (store.email(domain: domain) ?? "已登录") : "未登录")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if store.isLoggedIn(domain: domain) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        } else {
                            Image(systemName: "circle")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Text("登录时会同时尝试两个镜像；切换到未登录站点将以游客模式浏览。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("账号") {
                if store.isLoggedIn {
                    LabeledContent("当前邮箱", value: store.email ?? "-")
                    Button(role: .destructive) {
                        confirmLogout = true
                    } label: {
                        Text("退出登录")
                    }
                } else {
                    Button("登录") {
                        store.guestMode = false
                    }
                }
            }

            Section("外观") {
                Picker("主题模式", selection: Binding(
                    get: { store.themeMode },
                    set: { store.setThemeMode($0) }
                )) {
                    ForEach(ThemeMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                Picker("强调色", selection: Binding(
                    get: { store.palette },
                    set: { store.setPalette($0) }
                )) {
                    ForEach(Palette.allCases) { palette in
                        HStack {
                            Circle().fill(palette.accent).frame(width: 12, height: 12)
                            Text(palette.label)
                        }
                        .tag(palette)
                    }
                }
                Toggle("显示成人内容（R18）", isOn: Binding(
                    get: { store.showAdult },
                    set: { store.setShowAdult($0) }
                ))
                Toggle("隐藏首页推荐", isOn: Binding(
                    get: { store.hideHomeRecommendations },
                    set: { store.setHideHomeRecommendations($0) }
                ))
            }

            Section("阅读") {
                Button {
                    showReaderSettings = true
                } label: {
                    HStack {
                        Label("默认阅读设置", systemImage: "textformat.size")
                        Spacer()
                        Text("字号 \(Int(store.reader.fontSize)) · \(store.reader.theme.label)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                NavigationLink(value: AppRoute.stats) {
                    Label("阅读统计", systemImage: "chart.bar")
                }
                NavigationLink(value: AppRoute.bookmarks) {
                    Label("书签", systemImage: "bookmark")
                }
            }

            Section("数据") {
                Button {
                    cacheSize = store.cacheSizeBytes()
                    confirmClearCache = true
                } label: {
                    HStack {
                        Label("清除页面缓存", systemImage: "trash")
                        Spacer()
                        Text(store.formattedBytes(cacheSize))
                            .foregroundStyle(.secondary)
                    }
                }
                NavigationLink(value: AppRoute.downloads) {
                    Label("离线下载", systemImage: "arrow.down.circle")
                }
            }

            Section("关于") {
                LabeledContent("版本", value: "1.0.0")
                NavigationLink(value: AppRoute.licenses) {
                    Label("开源许可", systemImage: "doc.text")
                }
                NavigationLink(value: AppRoute.web(url: "https://github.com/IamNewHands/EsjzoneViewer")) {
                    Label("GitHub 项目", systemImage: "link")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            cacheSize = store.cacheSizeBytes()
        }
        .sheet(isPresented: $showReaderSettings) {
            ReaderSettingsSheet()
        }
        .confirmationDialog("清除页面缓存？", isPresented: $confirmClearCache, titleVisibility: .visible) {
            Button("清除缓存", role: .destructive) {
                store.clearCache()
                cacheSize = store.cacheSizeBytes()
                store.showToast("缓存已清除")
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("确定退出登录？", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) {
                Task { await store.logout() }
            }
            Button("取消", role: .cancel) {}
        }
    }
}
