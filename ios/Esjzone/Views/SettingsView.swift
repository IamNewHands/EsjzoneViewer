import SwiftUI

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var diagnostics = Diagnostics.shared
    @State private var cacheSize: Int64 = 0
    @State private var confirmClearCache = false
    @State private var confirmLogout = false
    @State private var showReaderSettings = false
    @State private var checkingUpdate = false
    @State private var updateInfo: UpdateInfo?

    var body: some View {
        Form {
            Section(header: Text(store.convert("站点"))) {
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

            Section(header: Text(store.convert("账号"))) {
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

            Section(header: Text(store.convert("外观"))) {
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
                Toggle("低流量模式（不加载图片）", isOn: Binding(
                    get: { store.lowDataMode },
                    set: { store.setLowDataMode($0) }
                ))
                Picker("简繁转换", selection: Binding(
                    get: { store.chineseVariant },
                    set: { store.setChineseVariant($0) }
                )) {
                    ForEach(ChineseVariant.allCases) { variant in
                        Text(variant.label).tag(variant)
                    }
                }
            }

            Section(header: Text(store.convert("内容过滤"))) {
                NavigationLink(value: AppRoute.tagFilter) {
                    HStack {
                        Label("标签过滤", systemImage: "line.3.horizontal.decrease.circle")
                        Spacer()
                        Text(store.convert(store.tagFilterEnabled ? "\(store.filteredTags.count) 个标签" : "已关闭"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section(header: Text(store.convert("阅读"))) {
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
            }

            Section(header: Text(store.convert("数据"))) {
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

            Section(header: Text(store.convert("诊断"))) {
                NavigationLink(value: AppRoute.diagnostics) {
                    HStack {
                        Label("诊断日志", systemImage: "stethoscope")
                        Spacer()
                        Text(store.convert(diagnostics.enabled ? "记录中" : "已关闭"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section(header: Text(store.convert("关于"))) {
                Button {
                    checkUpdate()
                } label: {
                    HStack {
                        Label("检查更新", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if checkingUpdate {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("当前 \(UpdateChecker.currentVersion)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(checkingUpdate)
                .sheet(item: $updateInfo) { info in
                    UpdateInfoSheet(info: info)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(store.convert("设置"))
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

    private func checkUpdate() {
        guard !checkingUpdate else { return }
        checkingUpdate = true
        Task {
            do {
                let info = try await UpdateChecker.check()
                checkingUpdate = false
                if info.hasUpdate {
                    updateInfo = info
                } else {
                    store.showToast("已是最新版本 \(info.currentVersion)")
                }
            } catch {
                checkingUpdate = false
                store.showToast("检查更新失败：\((error as? EsjError)?.localizedDescription ?? error.localizedDescription)")
            }
        }
    }
}

struct UpdateInfoSheet: View {
    let info: UpdateInfo
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var downloader = UpdateDownloader()
    @State private var shareURL: URL?
    @State private var showShare = false

    private var lcSignAvailable: Bool {
        UpdateInstaller.isLCSignInstalled
    }

    private var canDirectInstall: Bool {
        lcSignAvailable && !info.ipaDownloadURL.isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("发现新版本 \(info.latestVersion)")
                                .font(.headline)
                            Text("当前版本 \(info.currentVersion)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !info.releaseName.isEmpty {
                        Text(info.releaseName)
                            .font(.subheadline.weight(.medium))
                    }
                    if !info.releaseNotes.isEmpty {
                        Text(info.releaseNotes)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("暂无更新说明")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if downloader.isDownloading {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("正在下载更新…")
                                Spacer()
                                Text("\(Int(downloader.progress * 100))%")
                                    .monospacedDigit()
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            ProgressView(value: downloader.progress)
                        }
                        Button {
                            downloader.cancel()
                        } label: {
                            Label("取消下载", systemImage: "xmark.circle")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                        }
                        .buttonStyle(.glass)
                    } else {
                        Button {
                            primaryAction()
                        } label: {
                            Label(primaryButtonTitle, systemImage: primaryButtonIcon)
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(.green)

                        if let error = downloader.error {
                            Text("下载失败：\(error)")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }

                        if canDirectInstall || downloader.downloadedFile != nil {
                            Button {
                                openReleasePage()
                            } label: {
                                Label("前往 GitHub Release 页面", systemImage: "safari")
                                    .font(.subheadline.weight(.medium))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 46)
                            }
                            .buttonStyle(.glass)
                        }
                    }
                }
                .padding(18)
            }
            .navigationTitle("版本更新")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onChange(of: downloader.downloadedFile) { _, file in
            guard let file else { return }
            shareURL = file
            showShare = true
        }
        .sheet(isPresented: $showShare) {
            if let shareURL {
                ActivityShareSheet(items: [shareURL])
            }
        }
    }

    private var primaryButtonTitle: String {
        if lcSignAvailable {
            if downloader.downloadedFile != nil { return "导入 LCSign" }
            if !info.ipaDownloadURL.isEmpty { return "下载并导入 LCSign" }
        }
        return "前往发布页下载"
    }

    private var primaryButtonIcon: String {
        if lcSignAvailable {
            if downloader.downloadedFile != nil { return "square.and.arrow.up" }
            if !info.ipaDownloadURL.isEmpty { return "arrow.down.circle" }
        }
        return "safari"
    }

    private func primaryAction() {
        if lcSignAvailable {
            if let file = downloader.downloadedFile {
                shareURL = file
                showShare = true
                return
            }
            if !info.ipaDownloadURL.isEmpty {
                let name = info.ipaFileName.isEmpty ? "Esjzone-unsigned.ipa" : info.ipaFileName
                downloader.start(urlString: info.ipaDownloadURL, fileName: name)
                return
            }
        }
        openReleasePage()
    }

    private func openReleasePage() {
        if let url = URL(string: info.releaseURL) {
            openURL(url)
        }
    }
}
