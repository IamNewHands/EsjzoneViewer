import Foundation
import SwiftSoup

enum ContentParser {
    static let blockTags: Set<String> = [
        "p", "div", "section", "article", "blockquote", "main", "aside",
        "header", "footer", "h1", "h2", "h3", "h4", "h5", "h6",
        "ul", "ol", "li", "pre", "hr", "table", "thead", "tbody", "tfoot",
        "tr", "td", "th", "details", "figure", "figcaption", "dl", "dt", "dd",
        "center", "address", "fieldset", "legend"
    ]

    static let ignoredTags: Set<String> = ["script", "style", "noscript", "template", "rp"]

    static func parseBlocks(from container: Element, baseURL: String) -> [ReaderBlock] {
        var builder = BlockBuilder(baseURL: baseURL)
        builder.currentAlignment = alignment(of: container)
        var baseStyles = InlineStyle()
        baseStyles.fontFamily = firstFontFamily(inStyle: container.attrT("style"))
        builder.visitChildren(of: container, styles: baseStyles, alignment: builder.currentAlignment)
        builder.flush()
        return builder.blocks
    }

    static func firstFontFamily(inStyle style: String) -> String? {
        guard !style.isEmpty,
              let raw = HTMLParsers.firstMatch(in: style, pattern: "font-family\\s*:\\s*([^;}]+)") else { return nil }
        let first = raw.split(separator: ",", maxSplits: 1).first.map(String.init) ?? raw
        let trimmed = first.trimmingCharacters(in: .whitespacesAndNewlines)
        let unquoted = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        guard !unquoted.isEmpty else { return nil }
        let lower = unquoted.lowercased()
        if ["inherit", "initial", "unset", "revert", "revert-layer"].contains(lower) { return nil }
        return unquoted
    }

    static func alignment(of element: Element) -> String? {
        let tag = element.tagLower()
        if tag == "center" { return "center" }
        let alignAttr = element.attrT("align").lowercased()
        if ["left", "right", "center", "justify"].contains(alignAttr) { return alignAttr }
        let style = element.attrT("style")
        if !style.isEmpty {
            if let value = HTMLParsers.firstMatch(in: style, pattern: "text-align\\s*:\\s*(left|right|center|justify)") {
                return value.lowercased()
            }
        }
        return nil
    }

    static func isBlock(_ element: Element) -> Bool {
        blockTags.contains(element.tagLower())
    }

    private static let hiddenClassNames: Set<String> = [
        "sr-only", "visually-hidden", "visuallyhidden", "screen-reader-text", "hidden-text", "decoy"
    ]

    static func isVisuallyHidden(_ element: Element) -> Bool {
        if element.hasAttr("hidden") { return true }
        if element.attrT("aria-hidden").lowercased() == "true" { return true }
        if element.getChildNodes().isEmpty && element.attrT("style").isEmpty { return false }
        let classes = ((try? element.className()) ?? "").lowercased().split(separator: " ").map(String.init)
        if classes.contains(where: { hiddenClassNames.contains($0) }) { return true }
        let css = element.attrT("style").lowercased()
        guard !css.isEmpty else { return false }
        let compact = css.replacingOccurrences(of: " ", with: "")
        if compact.contains("display:none") { return true }
        if compact.contains("visibility:hidden") { return true }
        if HTMLParsers.firstMatch(in: compact, pattern: "opacity:0(?:\\.0+)?(?:!|;|$)") != nil { return true }
        if HTMLParsers.firstMatch(in: compact, pattern: "font-size:0(?:\\.0+)?(?:px|em|rem|%)?(?:!|;|$)") != nil { return true }
        if HTMLParsers.firstMatch(in: compact, pattern: "clip-path:inset\\((?:4[0-9]|50|60)%") != nil { return true }
        if HTMLParsers.firstMatch(in: compact, pattern: "clip:rect\\(0(?:px)?,?0(?:px)?,?0(?:px)?,?0(?:px)?\\)") != nil { return true }
        if compact.contains("overflow:hidden") && HTMLParsers.firstMatch(in: compact, pattern: "(?:width|height|max-width|max-height):[01](?:\\.\\d+)?(?:px|em|rem)") != nil {
            return true
        }
        if HTMLParsers.firstMatch(in: compact, pattern: "(?:text-indent|left|top|margin-left):-[0-9]{3,}px") != nil { return true }
        if compact.contains("transform:scale(0)") || compact.contains("transform:scale3d(0") { return true }
        return false
    }

    @discardableResult
    static func stripHiddenElements(from container: Element) -> Int {
        guard let all = try? container.getAllElements() else { return 0 }
        var targets: [Element] = []
        for element in all where element !== container {
            if isVisuallyHidden(element) { targets.append(element) }
        }
        var removed = 0
        for element in targets {
            try? element.remove()
            removed += 1
        }
        return removed
    }

    static func hasBlockDescendants(_ element: Element) -> Bool {
        element.getChildNodes().contains { containsBlock($0) }
    }

    private static func containsBlock(_ node: Node) -> Bool {
        if let element = node as? Element {
            if isBlock(element) { return true }
            if ignoredTags.contains(element.tagLower()) { return false }
            return element.getChildNodes().contains { containsBlock($0) }
        }
        return false
    }

    static func inlineStyle(for element: Element, base: InlineStyle, baseURL: String) -> InlineStyle {
        var style = base
        switch element.tagLower() {
        case "strong", "b":
            style.bold = true
        case "em", "i":
            style.italic = true
        case "u", "ins":
            style.underline = true
        case "s", "del", "strike":
            style.strike = true
        case "a":
            let href = element.attrT("href")
            if !href.isEmpty {
                let resolved = EsjzoneURL.resolve(href, base: baseURL)
                style.link = resolved.isEmpty ? href : resolved
            }
        case "font":
            if let color = parseColor(element.attrT("color")) { style.color = color }
        default:
            break
        }
        let css = element.attrT("style")
        if !css.isEmpty {
            if let family = firstFontFamily(inStyle: css) {
                style.fontFamily = family
            }
            let compact = css.replacingOccurrences(of: " ", with: "")
            if let bg = parseRGBA(in: compact, pattern: "background-color:rgba?\\(([0-9]+),([0-9]+),([0-9]+)") {
                style.background = bg
            } else if let hex = HTMLParsers.firstMatch(in: compact, pattern: "background-color:#([0-9a-f]{3}|[0-9a-f]{6})(?![0-9a-f])") {
                style.background = parseHex(hex)
            }
            if let fg = parseRGBA(in: compact, pattern: "(?<!background-)color:rgba?\\(([0-9]+),([0-9]+),([0-9]+)") {
                style.color = fg
            } else if let hex = HTMLParsers.firstMatch(in: compact, pattern: "(?<!background-)color:#([0-9a-f]{3}|[0-9a-f]{6})(?![0-9a-f])") {
                style.color = parseHex(hex)
            }
            if let sizeRaw = HTMLParsers.firstMatch(in: compact, pattern: "font-size:([0-9]+)px"), let size = Int(sizeRaw) {
                style.fontSizePx = size
            }
        }
        return style
    }

    private static func parseRGBA(in text: String, pattern: String) -> RGBColor? {
        guard let regex = HTMLParsers.regex(for: pattern) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)), match.numberOfRanges >= 4 else { return nil }
        guard let r = Int(ns.substring(with: match.range(at: 1))),
              let g = Int(ns.substring(with: match.range(at: 2))),
              let b = Int(ns.substring(with: match.range(at: 3))) else { return nil }
        return RGBColor(r: r, g: g, b: b)
    }

    static func parseColor(_ raw: String) -> RGBColor? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.isEmpty { return nil }
        if value.hasPrefix("#") { return parseHex(String(value.dropFirst())) }
        let named: [String: RGBColor] = [
            "white": RGBColor(r: 255, g: 255, b: 255),
            "black": RGBColor(r: 0, g: 0, b: 0),
            "red": RGBColor(r: 255, g: 0, b: 0),
            "gray": RGBColor(r: 128, g: 128, b: 128),
            "grey": RGBColor(r: 128, g: 128, b: 128)
        ]
        return named[value]
    }

    private static func parseHex(_ raw: String) -> RGBColor? {
        let hex = raw.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        guard Scanner(string: hex).scanHexInt64(&value) else { return nil }
        if hex.count == 3 {
            let r = (value >> 8) & 0xF
            let g = (value >> 4) & 0xF
            let b = value & 0xF
            return RGBColor(r: Int(r * 17), g: Int(g * 17), b: Int(b * 17))
        }
        if hex.count == 6 {
            return RGBColor(r: Int((value >> 16) & 0xFF), g: Int((value >> 8) & 0xFF), b: Int(value & 0xFF))
        }
        return nil
    }
}

struct InlineStyle {
    var bold = false
    var italic = false
    var underline = false
    var strike = false
    var fontSizePx: Int? = nil
    var color: RGBColor? = nil
    var background: RGBColor? = nil
    var link: String? = nil
    var ruby: String? = nil
    var fontFamily: String? = nil
}

private struct BlockBuilder {
    let baseURL: String
    var blocks: [ReaderBlock] = []
    var parts: [ReaderText] = []
    var currentAlignment: String? = nil
    var pendingBreak = false

    mutating func visitChildren(of element: Element, styles: InlineStyle, alignment: String?) {
        for node in element.getChildNodes() {
            visit(node: node, styles: styles, alignment: alignment)
        }
    }

    mutating func visit(node: Node, styles: InlineStyle, alignment: String?) {
        if let textNode = node as? TextNode {
            appendText(textNode.getWholeText(), styles: styles)
            return
        }
        guard let element = node as? Element else { return }
        let tag = element.tagLower()
        if ContentParser.ignoredTags.contains(tag) { return }
        let compactStyle = element.attrT("style").lowercased().replacingOccurrences(of: " ", with: "")
        if compactStyle.contains("display:none") || ContentParser.isVisuallyHidden(element) { return }

        if tag == "br" {
            appendBreak()
            return
        }
        if tag == "img" {
            let url = HTMLParsers.resolveImageURL(element, baseURL: baseURL)
            if !url.isEmpty { emitImage(url) }
            return
        }
        if tag == "hr" {
            emitDivider()
            return
        }
        if tag == "ruby" {
            appendRuby(element, styles: styles)
            return
        }
        if tag == "rt" || tag == "rp" { return }

        let elementAlignment = ContentParser.alignment(of: element) ?? alignment
        let isBlock = ContentParser.isBlock(element) || ContentParser.hasBlockDescendants(element)
        if isBlock {
            flush()
            let blockStyles = ContentParser.inlineStyle(for: element, base: styles, baseURL: baseURL)
            let previousAlignment = currentAlignment
            currentAlignment = elementAlignment
            if tag == "details" {
                if let summary = element.childrenArray().first(where: { $0.tagLower() == "summary" }) {
                    var summaryStyles = blockStyles
                    summaryStyles.bold = true
                    visitChildren(of: summary, styles: summaryStyles, alignment: elementAlignment)
                    flush()
                }
                for child in element.getChildNodes() {
                    if let childElement = child as? Element, childElement.tagLower() == "summary" { continue }
                    visit(node: child, styles: blockStyles, alignment: elementAlignment)
                }
                emitDivider()
            } else {
                for child in element.getChildNodes() {
                    visit(node: child, styles: blockStyles, alignment: elementAlignment)
                }
            }
            flush()
            currentAlignment = previousAlignment
            return
        }

        let newStyles = ContentParser.inlineStyle(for: element, base: styles, baseURL: baseURL)
        visitChildren(of: element, styles: newStyles, alignment: alignment)
    }

    mutating func appendText(_ raw: String, styles: InlineStyle) {
        if raw.isEmpty { return }
        if pendingBreak && raw.hasPrefix("\u{3000}") {
            flush()
        }
        if parts.isEmpty && raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return
        }
        pendingBreak = false
        var item = ReaderText(text: raw)
        apply(styles, to: &item)
        parts.append(item)
    }

    mutating func appendBreak() {
        if parts.isEmpty { return }
        if pendingBreak {
            flush()
            return
        }
        pendingBreak = true
        parts.append(ReaderText(text: "\n"))
    }

    mutating func appendRuby(_ ruby: Element, styles: InlineStyle) {
        var baseText = ""
        func collect(_ element: Element) {
            for node in element.getChildNodes() {
                if let textNode = node as? TextNode {
                    baseText += textNode.getWholeText()
                } else if let child = node as? Element {
                    let tag = child.tagLower()
                    if tag == "rt" || tag == "rp" { continue }
                    collect(child)
                }
            }
        }
        collect(ruby)
        let base = baseText.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        if base.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        let reading = ruby.childrenArray().first(where: { $0.tagLower() == "rt" })?.txt() ?? ""
        var style = styles
        if !reading.isEmpty { style.ruby = reading }
        appendText(base, styles: style)
    }

    mutating func flush() {
        pendingBreak = false
        while let first = parts.first, first.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.removeFirst()
        }
        while let last = parts.last, last.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.removeLast()
        }
        guard !parts.isEmpty else { return }
        blocks.append(ReaderBlock(kind: .paragraph, parts: parts, alignment: currentAlignment))
        parts = []
    }

    mutating func emitImage(_ url: String) {
        flush()
        blocks.append(ReaderBlock(kind: .image, image: url))
    }

    mutating func emitDivider() {
        flush()
        blocks.append(ReaderBlock(kind: .divider))
    }

    private func apply(_ style: InlineStyle, to item: inout ReaderText) {
        item.bold = style.bold
        item.italic = style.italic
        item.underline = style.underline
        item.strike = style.strike
        item.fontSizePx = style.fontSizePx
        item.color = style.color
        item.background = style.background
        item.link = style.link
        item.ruby = style.ruby
        item.fontFamily = style.fontFamily
    }
}
