import SwiftUI

struct ReaderSettingsSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    themeSection
                    fontSection
                    pageTurnSection
                    sliderSection
                    togglesSection
                    tapSection
                    resetButton
                }
                .padding(16)
                .padding(.bottom, 16)
            }
            .scrollContentBackground(.hidden)
            .background(Color.clear)
            .navigationTitle("阅读设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
        .presentationContentInteraction(.scrolls)
        .presentationBackground(.ultraThinMaterial)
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

    private var pageTurnSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("翻页动画")
                .font(.headline)
            Picker("翻页动画", selection: Binding(
                get: { store.reader.pageTurnAnimation },
                set: { value in store.updateReader { $0.pageTurnAnimation = value } }
            )) {
                ForEach(PageTurnAnimation.allCases) { option in
                    Text(option.label).tag(option)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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
            Divider()
            Toggle(isOn: Binding(
                get: { store.reader.toolbarTapProtection },
                set: { value in store.updateReader { $0.toolbarTapProtection = value } }
            )) {
                Label("点击防误触（单击切换菜单，双击执行操作）", systemImage: "hand.tap")
            }
            .padding(.vertical, 10)
        }
        .tint(store.palette.accent)
        .padding(.horizontal, 14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var tapSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("点击翻页区域")
                .font(.headline)
            TapZoneEditor()
        }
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

struct TapZoneEditor: View {
    @Environment(AppStore.self) private var store

    private var layout: TapLayout { store.reader.tapLayout }
    private var actions: [TapAction] {
        let list = store.reader.actions(for: layout)
        return list.count >= layout.zoneCount ? list : TapLayout.defaultActions(for: layout)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("区域划分")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Menu {
                    ForEach(TapLayout.allCases) { item in
                        Button {
                            store.updateReader { $0.tapLayout = item }
                        } label: {
                            if item == layout {
                                Label(item.label, systemImage: "checkmark")
                            } else {
                                Text(item.label)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(layout.label)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(store.palette.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(store.palette.accent.opacity(0.10), in: Capsule())
                }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: layout.columns), spacing: 8) {
                ForEach(Array(actions.prefix(layout.zoneCount).enumerated()), id: \.offset) { index, action in
                    zoneCell(index: index, action: action)
                }
            }

            Text("点击上方区域可自定义触发操作；阅读时按所选划分响应点击。翻页按屏幕高度上下滚动。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func zoneCell(index: Int, action: TapAction) -> some View {
        Menu {
            ForEach(TapAction.allCases) { option in
                Button {
                    setAction(option, at: index)
                } label: {
                    if option == action {
                        Label(option.label, systemImage: "checkmark")
                    } else {
                        Text(option.label)
                    }
                }
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: action.icon)
                    .font(.system(size: 14, weight: .semibold))
                Text(action.shortLabel)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .frame(height: cellHeight)
            .background(store.palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(store.palette.accent.opacity(0.25), lineWidth: 0.8)
            )
            .foregroundStyle(store.palette.accent)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("区域 \(index + 1)：\(action.label)")
    }

    private var cellHeight: CGFloat {
        layout.rows == 1 ? 72 : 48
    }

    private func setAction(_ action: TapAction, at index: Int) {
        store.updateReader { prefs in
            var list = prefs.actions(for: layout)
            guard index < list.count else { return }
            list[index] = action
            prefs.setActions(list, for: layout)
        }
    }
}

struct ReaderTOCSheet: View {
    let chapters: [Chapter]
    let currentChapter: Chapter
    let isLoading: Bool
    let onSelect: (Chapter) -> Void

    @Environment(AppStore.self) private var store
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
                                        Text(store.convert(chapter.name))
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
                            Text(store.convert("共 \(chapters.count) 章"))
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle(store.convert(currentChapter.name))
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
                                        Text(store.convert(bookmark.chapterName))
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(Color.primary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text("\(Int(bookmark.progress * 100))%")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    if !bookmark.excerpt.isEmpty {
                                        Text(store.convert(bookmark.excerpt))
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
