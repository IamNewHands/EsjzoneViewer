import SwiftUI

struct ReaderStyleContext {
    let preferences: ReaderPreferences
    let theme: ReaderTheme
    let colorScheme: ColorScheme
    let accent: Color
    var variant: ChineseVariant = .original

    var foreground: Color { theme.foreground(colorScheme) }
    var secondary: Color { theme.secondary(colorScheme) }
}

enum ReaderTextRenderer {
    static func makeText(block: ReaderBlock, context: ReaderStyleContext) -> Text {
        let preferences = context.preferences
        var output = Text("")
        if preferences.firstLineIndent > 0 {
            output = output + Text(String(repeating: "\u{3000}", count: preferences.firstLineIndent))
                .font(preferences.font.font(size: preferences.fontSize))
        }
        for part in block.parts {
            let rawSize = part.fontSizePx ?? Int(preferences.fontSize)
            let size = CGFloat(min(max(rawSize, 10), 44))
            let mappingToken = MappingFontStore.mappingToken(from: part.fontFamily)
            let mappedFont = mappingToken.flatMap { MappingFontStore.shared.swiftUIFont(token: $0, size: size) }
            var font: Font
            if let mappedFont {
                font = mappedFont
            } else {
                var fallback = preferences.font.font(size: size, weight: part.bold ? .bold : .regular)
                if part.italic { fallback = fallback.italic() }
                font = fallback
            }
            let displayed = mappedFont != nil ? part.text : ChineseConverter.convert(part.text, variant: context.variant)
            var piece = Text(displayed).font(font)
            if part.underline { piece = piece.underline() }
            if part.strike { piece = piece.strikethrough() }
            if let color = part.color {
                piece = piece.foregroundColor(color.color)
            }
            if let link = part.link, !link.isEmpty {
                piece = piece.foregroundColor(context.accent).underline()
            }
            output = output + piece
            if let ruby = part.ruby, !ruby.isEmpty {
                let rubySize = max(9, size * 0.45)
                let rubyMapped = mappingToken.flatMap { MappingFontStore.shared.swiftUIFont(token: $0, size: rubySize) }
                let rubyTextValue = rubyMapped != nil ? ruby : ChineseConverter.convert(ruby, variant: context.variant)
                var rubyText = Text(rubyTextValue)
                    .font(rubyMapped ?? preferences.font.font(size: rubySize))
                    .baselineOffset(size * 0.35)
                if let color = part.color {
                    rubyText = rubyText.foregroundColor(color.color)
                }
                output = output + rubyText
            }
        }
        return output
    }

    static func textAlignment(for value: String?) -> TextAlignment {
        switch value?.lowercased() {
        case "center": return .center
        case "right": return .trailing
        default: return .leading
        }
    }

    static func frameAlignment(for value: String?) -> Alignment {
        switch value?.lowercased() {
        case "center": return .center
        case "right": return .trailing
        default: return .leading
        }
    }
}

struct ReaderBlockImageView: View {
    let url: URL
    @Environment(AppStore.self) private var store

    var body: some View {
        if store.lowDataMode {
            Label("低流量模式已隐藏图片", systemImage: "photo")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            AsyncImage(url: url, transaction: Transaction(animation: .easeInOut(duration: 0.2))) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                case .failure:
                    Label("图片加载失败", systemImage: "photo")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                case .empty:
                    ZStack {
                        Color.primary.opacity(0.04)
                        ProgressView()
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                @unknown default:
                    EmptyView()
                }
            }
        }
    }
}

struct ReaderBlocksView: View {
    let blocks: [ReaderBlock]
    let preferences: ReaderPreferences
    let theme: ReaderTheme
    let colorScheme: ColorScheme
    let accent: Color
    var variant: ChineseVariant = .original

    var body: some View {
        let context = ReaderStyleContext(preferences: preferences, theme: theme, colorScheme: colorScheme, accent: accent, variant: variant)
        VStack(alignment: .leading, spacing: preferences.paragraphSpacing) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block.kind {
                case .paragraph:
                    ReaderTextRenderer.makeText(block: block, context: context)
                        .lineSpacing(preferences.lineSpacing)
                        .foregroundColor(theme.foreground(colorScheme))
                        .multilineTextAlignment(ReaderTextRenderer.textAlignment(for: block.alignment))
                        .frame(maxWidth: .infinity, alignment: ReaderTextRenderer.frameAlignment(for: block.alignment))
                        .fixedSize(horizontal: false, vertical: true)
                case .image:
                    if let urlString = block.image, !urlString.isEmpty, let url = URL(string: urlString) {
                        ReaderBlockImageView(url: url)
                    }
                case .divider:
                    HStack {
                        Spacer()
                        Image(systemName: "ellipsis")
                            .foregroundStyle(theme.secondary(colorScheme))
                        Spacer()
                    }
                    .padding(.vertical, 4)
                case .lineBreak:
                    Spacer().frame(height: 4)
                }
            }
        }
    }
}
