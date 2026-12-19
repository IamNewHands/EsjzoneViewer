import SwiftUI

struct ReaderSettingsSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    themeSection
                    fontSection
                    sliderSection
                    togglesSection
                    resetButton
                }
                .padding(16)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("阅读设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var themeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("背景主题")
                .font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 10)], spacing: 10) {
                ForEach(ReaderTheme.allCases) { theme in
                    let selected = store.reader.theme == theme
                    Button {
                        store.updateReader { $0.theme = theme }
                    } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(theme.background(colorScheme))
                                    .frame(height: 50)
                                Text("文")
                                    .font(.system(size: 20, weight: .medium, design: .serif))
                                    .foregroundStyle(theme.foreground(colorScheme))
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(selected ? store.palette.accent : Color.primary.opacity(0.12), lineWidth: selected ? 2 : 0.5)
                            )
                            Text(theme.label)
                                .font(.caption2)
                                .foregroundStyle(selected ? store.palette.accent : Color.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private var fontSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("字体")
                .font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ReaderFontChoice.allCases) { font in
                        let selected = store.reader.font == font
                        Button {
                            store.updateReader { $0.font = font }
                        } label: {
                            VStack(spacing: 4) {
                                Text("Aa 文")
                                    .font(font.font(size: 16, weight: .medium))
                                Text(font.label)
                                    .font(.caption2)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(minWidth: 66)
                            .background(selected ? store.palette.accent.opacity(0.14) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(selected ? store.palette.accent : Color.clear, lineWidth: 1.5)
                            )
                            .foregroundStyle(selected ? store.palette.accent : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private var sliderSection: some View {
        VStack(spacing: 14) {
            sliderRow(
                title: "字号",
                value: Binding(
                    get: { store.reader.fontSize },
                    set: { value in store.updateReader { $0.fontSize = value } }
                ),
                range: 14...30,
                step: 1,
                display: "\(Int(store.reader.fontSize))"
            )
            sliderRow(
                title: "行间距",
                value: Binding(
                    get: { store.reader.lineSpacing },
                    set: { value in store.updateReader { $0.lineSpacing = value } }
                ),
                range: 0...24,
                step: 1,
                display: "\(Int(store.reader.lineSpacing))"
            )
            sliderRow(
                title: "段间距",
                value: Binding(
                    get: { store.reader.paragraphSpacing },
                    set: { value in store.updateReader { $0.paragraphSpacing = value } }
                ),
                range: 0...32,
                step: 1,
                display: "\(Int(store.reader.paragraphSpacing))"
            )
            sliderRow(
                title: "页边距",
                value: Binding(
                    get: { store.reader.horizontalPadding },
                    set: { value in store.updateReader { $0.horizontalPadding = value } }
                ),
                range: 12...44,
                step: 2,
                display: "\(Int(store.reader.horizontalPadding))"
            )
            sliderRow(
                title: "亮度",
                value: Binding(
                    get: { store.reader.brightness },
                    set: { value in store.updateReader { $0.brightness = value } }
                ),
                range: 0.35...1.0,
                step: 0.05,
                display: "\(Int(store.reader.brightness * 100))%"
            )
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func sliderRow(title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, display: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(display)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
                .tint(store.palette.accent)
        }
    }

    private var togglesSection: some View {
        VStack(spacing: 0) {
            Toggle(isOn: Binding(
                get: { store.reader.firstLineIndent > 0 },
                set: { _ in store.updateReader { $0.firstLineIndent = $0.firstLineIndent > 0 ? 0 : 2 } }
            )) {
                Label("首行缩进两字符", systemImage: "text.alignleft")
            }
            .padding(.vertical, 10)
            Divider()
            Toggle(isOn: Binding(
                get: { store.reader.eyeProtection },
                set: { value in store.updateReader { $0.eyeProtection = value } }
            )) {
                Label("护眼模式", systemImage: "sun.max.fill")
            }
            .padding(.vertical, 10)
            Divider()
            Toggle(isOn: Binding(
                get: { store.reader.showChapterName },
                set: { value in store.updateReader { $0.showChapterName = value } }
            )) {
                Label("显示章节标题", systemImage: "textformat")
            }
            .padding(.vertical, 10)
        }
        .tint(store.palette.accent)
        .padding(.horizontal, 14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var resetButton: some View {
        Button {
            store.updateReader { $0 = ReaderPreferences() }
        } label: {
            Label("恢复默认设置", systemImage: "arrow.counterclockwise")
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity)
                .frame(height: 46)
        }
        .buttonStyle(.glass)
    }
}

struct ReaderTOCSheet: View {
    let chapters: [Chapter]
    let currentChapter: Chapter
    let isLoading: Bool
    let onSelect: (Chapter) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var descending = false

    private var filtered: [Chapter] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? chapters : chapters.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
        return descending ? Array(base.reversed()) : base
    }

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    LoadingStateView(text: "正在加载目录…")
                } else if chapters.isEmpty {
                    EmptyStateView(icon: "list.bullet", title: "暂无目录", message: "该小说暂无可用目录")
                } else {
                    List {
                        Section {
                            ForEach(filtered) { chapter in
                                let current = chapter.url == currentChapter.url
                                Button {
                                    onSelect(chapter)
                                } label: {
                                    HStack(spacing: 8) {
                                        Text(chapter.name)
                                            .font(.subheadline.weight(current ? .semibold : .regular))
                                            .foregroundStyle(current ? Color.accentColor : Color.primary)
                                            .lineLimit(2)
                                        Spacer(minLength: 4)
                                        if current {
                                            Image(systemName: "bookmark.fill")
                                                .font(.caption)
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    .padding(.vertical, 2)
                                }
                                .buttonStyle(.plain)
                            }
                        } header: {
                            Text("共 \(chapters.count) 章")
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle(currentChapter.name)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索章节")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        descending.toggle()
                    } label: {
                        Label(descending ? "倒序" : "正序", systemImage: "arrow.up.arrow.down")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

struct ReaderBookmarksSheet: View {
    let novelUrl: String
    let onSelect: (ReaderBookmark) -> Void

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private var items: [ReaderBookmark] {
        store.bookmarks(for: novelUrl)
    }

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    EmptyStateView(icon: "bookmark", title: "还没有书签", message: "阅读时点击底部书签按钮，即可保存当前位置")
                } else {
                    List {
                        ForEach(items) { bookmark in
                            Button {
                                onSelect(bookmark)
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(bookmark.chapterName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(Color.primary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text("\(Int(bookmark.progress * 100))%")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    if !bookmark.excerpt.isEmpty {
                                        Text(bookmark.excerpt)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                    Text(relativeDateText(bookmark.createdAt))
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.vertical, 3)
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button(role: .destructive) {
                                    store.removeBookmark(id: bookmark.id)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("书签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
