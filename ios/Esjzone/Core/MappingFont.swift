import Foundation
import SwiftSoup
import CryptoKit
import Compression
import CoreText
import UIKit
import WebKit
import SwiftUI

struct MappingFontSpec {
    let family: String
    let mediaType: String
    let data: Data
}

private func mappingFontShort(_ value: String, limit: Int = 64) -> String {
    let cleaned = value
        .replacingOccurrences(of: "\n", with: " ")
        .replacingOccurrences(of: "\r", with: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard cleaned.count > limit else { return cleaned }
    return String(cleaned.prefix(limit)) + "..."
}

private func mappingFontMagicHex(_ data: Data) -> String {
    data.prefix(4).map { String(format: "%02x", $0) }.joined()
}

// MARK: - Extraction

enum MappingFontExtractor {
    private struct FontDeclaration {
        let family: String
        let url: String
    }

    static func extract(content: Element, doc: Document, extraHTML: String? = nil) -> MappingFontSpec? {
        var usedFamilies = Set<String>()
        var usedFamilyList: [String] = []
        func walk(_ element: Element) {
            if let family = ContentParser.firstFontFamily(inStyle: element.attrT("style")) {
                let normalized = family.lowercased()
                if usedFamilies.insert(normalized).inserted {
                    usedFamilyList.append(family)
                }
            }
            for child in element.childrenArray() {
                walk(child)
            }
        }
        walk(content)

        var documents = [doc]
        if let extraHTML, let extraDoc = HTMLParsers.parseDocument(extraHTML, baseURL: "https://" + EsjzoneURL.defaultDomain) {
            documents.append(extraDoc)
        }
        var fontDeclarations: [FontDeclaration] = []
        for (index, document) in documents.enumerated() {
            let found = declarations(in: document)
            if !found.isEmpty {
                let names = found.prefix(6).map { mappingFontShort($0.family, limit: 40) }.joined(separator: ",")
                Diagnostics.log("MappingFont", "extract doc#\(index) decls=\(found.count) families=[\(names)]")
            }
            fontDeclarations += found
        }
        let usedSummary = usedFamilyList.map { mappingFontShort($0, limit: 32) }.joined(separator: ",")
        guard !usedFamilies.isEmpty else {
            let declarationSummary = fontDeclarations.prefix(6).map {
                "\(mappingFontShort($0.family, limit: 32))=\(mappingFontShort($0.url, limit: 32))"
            }.joined(separator: ",")
            var ancestorFamilies: [String] = []
            for ancestor in content.parents() {
                if let family = ContentParser.firstFontFamily(inStyle: ancestor.attrT("style")) {
                    ancestorFamilies.append(mappingFontShort(family, limit: 32))
                }
            }
            let ancestorSummary = ancestorFamilies.joined(separator: ",")
            let styleCount = doc.q("style").count
            let linkCount = doc.q("link").count
            let rawHTML = ((try? doc.outerHtml()) ?? "").lowercased()
            let markerSummary = [
                "fontFace=\(rawHTML.contains("@font-face"))",
                "fontFamilyHits=\(rawHTML.components(separatedBy: "font-family").count - 1)",
                "woff=\(rawHTML.contains("woff"))",
                "dataFont=\(rawHTML.contains("data:font") || rawHTML.contains("data:application/font"))",
                "styleFont=\(rawHTML.contains("style=") && rawHTML.contains("font"))"
            ].joined(separator: " ")
            let stylesheetHrefs = doc.q("link[rel=stylesheet]").compactMap { link -> String? in
                let href = mappingFontShort(link.attrT("href"), limit: 48)
                return href.isEmpty ? nil : href
            }.prefix(4).joined(separator: ",")
            let scriptFontHits = doc.q("script").filter { script in
                let text = script.htmlT().lowercased()
                return text.contains("@font-face") || text.contains("font-family") || text.contains("woff")
            }.count
            let contentText = (try? content.text()) ?? ""
            let textSample = mappingFontShort(contentText, limit: 200)
            let scalarHex = contentText.unicodeScalars.prefix(24)
                .map { String(format: "%04x", $0.value) }
                .joined(separator: ",")
            let contentAttrs = "class=\(mappingFontShort(content.attrT("class"), limit: 48)) id=\(mappingFontShort(content.id(), limit: 24)) style=\(mappingFontShort(content.attrT("style"), limit: 48))"
            Diagnostics.log("MappingFont", "extract: no inline font-family in content \(contentAttrs) ancestorFonts=[\(ancestorSummary)] docStyles=\(styleCount) docLinks=\(linkCount) stylesheets=[\(stylesheetHrefs)] scriptFontHits=\(scriptFontHits) docDecls=\(fontDeclarations.count) decls=[\(declarationSummary)] \(markerSummary) sample=[\(textSample)] hex=[\(scalarHex)]")
            let styleSnippets = doc.q("style").enumerated().map { index, style -> String in
                let dataText = style.data()
                let css = dataText.isEmpty ? style.htmlT() : dataText
                return "s\(index)(\(css.count))=[\(mappingFontShort(css, limit: 360))]"
            }.joined(separator: " ")
            Diagnostics.log("MappingFont", "extract: styles \(styleSnippets)")
            let inlineScripts = doc.q("script").filter { $0.attrT("src").isEmpty }
            let inlineScriptSnippets = inlineScripts.enumerated().filter { _, script in
                let text = script.htmlT().lowercased()
                return text.contains("font") || text.contains("style") || text.contains("decode") || text.contains("replace")
                    || text.contains("base64") || text.contains("atob") || text.contains("fromcharcode") || text.contains("innerhtml")
            }.prefix(4).map { index, script -> String in
                "j\(index)(\(script.htmlT().count))=[\(mappingFontShort(script.htmlT(), limit: 200))]"
            }.joined(separator: " ")
            Diagnostics.log("MappingFont", "extract: inlineScripts total=\(inlineScripts.count) matched=[\(inlineScriptSnippets)]")
            let contentHTML = (try? content.html()) ?? ""
            let tagCounts = ["span", "p", "div", "font", "ruby", "br", "img", "style", "script", "em", "i", "b", "s", "strong", "small"].map { tag in
                "\(tag)=\(content.q(tag).count)"
            }.joined(separator: ",")
            let styleAttrSamples = content.q("[style]").prefix(4).compactMap { element -> String? in
                let value = mappingFontShort(element.attrT("style"), limit: 80)
                return value.isEmpty ? nil : "\(element.tagName())[\(value)]"
            }.joined(separator: " ")
            let classNames = Array(Set(content.q("[class]").map { $0.attrT("class") })).prefix(6)
            let classSummary = classNames.joined(separator: ",")
            Diagnostics.log("MappingFont", "extract: contentHTML bytes=\(contentHTML.count) tags=[\(tagCounts)] styleAttrs=[\(styleAttrSamples)] classes=[\(classSummary)] prefix=[\(mappingFontShort(contentHTML, limit: 360))]")
            return nil
        }
        Diagnostics.log("MappingFont", "extract: used=[\(usedSummary)] docDecls=\(fontDeclarations.count)")
        for declaration in fontDeclarations {
            let normalized = declaration.family
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                .lowercased()
            guard usedFamilies.contains(normalized) else { continue }
            let familySummary = mappingFontShort(normalized, limit: 40)
            guard let parsed = decodeDataURL(declaration.url) else {
                Diagnostics.log("MappingFont", "extract: family=\(familySummary) dataURL invalid prefix=\(mappingFontShort(declaration.url, limit: 40))")
                continue
            }
            let media = parsed.mediaType.lowercased()
            let isFont = media.contains("woff2") || media.contains("woff") || media.contains("ttf")
                || media.contains("truetype") || media.contains("opentype") || media.contains("otf")
            guard isFont, !parsed.data.isEmpty else {
                Diagnostics.log("MappingFont", "extract: family=\(familySummary) media=\(media) bytes=\(parsed.data.count) magic=\(mappingFontMagicHex(parsed.data)) rejected")
                continue
            }
            Diagnostics.log("MappingFont", "extract: matched family=\(familySummary) media=\(media) bytes=\(parsed.data.count) magic=\(mappingFontMagicHex(parsed.data))")
            return MappingFontSpec(family: declaration.family, mediaType: media, data: parsed.data)
        }
        Diagnostics.log("MappingFont", "extract: no matching font payload used=[\(usedSummary)] decls=\(fontDeclarations.count)")
        return nil
    }

    private static func declarations(in document: Document) -> [FontDeclaration] {
        var result: [FontDeclaration] = []
        for link in document.q("link") {
            let href = link.attrT("href")
            guard href.lowercased().hasPrefix("data:text/css") else { continue }
            guard let decoded = decodeDataURL(href),
                  let css = String(data: decoded.data, encoding: .utf8) else { continue }
            result += parseFontFaces(css)
        }
        for style in document.q("style") {
            let dataText = style.data()
            let css = dataText.isEmpty ? style.htmlT() : dataText
            result += parseFontFaces(css)
        }
        for element in document.q("[onerror]") {
            let script = element.attrT("onerror")
            if !script.isEmpty {
                result += parseFontFaces(script)
            }
        }
        return result
    }

    private static func parseFontFaces(_ css: String) -> [FontDeclaration] {
        guard !css.isEmpty else { return [] }
        let ns = css as NSString
        let blockRegex = try? NSRegularExpression(
            pattern: "@font-face\\s*\\{([^}]*)\\}",
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        )
        let familyRegex = try? NSRegularExpression(
            pattern: "font-family\\s*:\\s*(?:\\\\?\"([^\"]+)\\\\?\"|\\\\?'([^']+)'|([^;}]+))",
            options: [.caseInsensitive]
        )
        let urlRegex = try? NSRegularExpression(
            pattern: "url\\(\\s*(?:\\\\?['\"])?(data:[^)'\"]+)(?:\\\\?['\"])?\\s*\\)",
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        )
        guard let blockRegex, let familyRegex, let urlRegex else { return [] }
        let matches = blockRegex.matches(in: css, range: NSRange(location: 0, length: ns.length))
        var result: [FontDeclaration] = []
        for match in matches where match.numberOfRanges > 1 {
            let block = ns.substring(with: match.range(at: 1))
            let nsBlock = block as NSString
            guard let familyMatch = familyRegex.firstMatch(in: block, range: NSRange(location: 0, length: nsBlock.length)) else { continue }
            var family = ""
            for group in 1..<familyMatch.numberOfRanges where familyMatch.range(at: group).location != NSNotFound {
                family = nsBlock.substring(with: familyMatch.range(at: group))
                if !family.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { break }
            }
            family = (family.split(separator: ",", maxSplits: 1).first.map(String.init) ?? family)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            guard !family.isEmpty else { continue }
            guard let urlMatch = urlRegex.firstMatch(in: block, range: NSRange(location: 0, length: nsBlock.length)),
                  urlMatch.numberOfRanges > 1 else { continue }
            let url = nsBlock.substring(with: urlMatch.range(at: 1))
            result.append(FontDeclaration(family: family, url: url))
        }
        return result
    }

    static func decodeDataURL(_ raw: String) -> (mediaType: String, data: Data)? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.lowercased().hasPrefix("data:"), let comma = value.firstIndex(of: ",") else { return nil }
        let metaStart = value.index(value.startIndex, offsetBy: 5)
        let meta = String(value[metaStart..<comma])
        let parts = meta.split(separator: ";").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let mediaType = parts.first ?? "text/plain"
        let isBase64 = parts.dropFirst().contains("base64")
        let payload = String(value[value.index(after: comma)...])
        if isBase64 {
            guard let data = Data(base64Encoded: payload, options: [.ignoreUnknownCharacters]) else { return nil }
            return (mediaType, data)
        }
        guard let decoded = payload.removingPercentEncoding else { return nil }
        return (mediaType, Data(decoded.utf8))
    }
}

// MARK: - Store & preparation

final class MappingFontStore: @unchecked Sendable {
    static let shared = MappingFontStore()
    static let tokenPrefix = "esjmap-"

    private let lock = NSLock()
    private var fonts: [String: CGFont] = [:]
    private var missing = Set<String>()
    private let directory: URL

    private init() {
        directory = LocalStore.rootDirectory.appendingPathComponent("MappingFonts", isDirectory: true)
    }

    func font(token: String) -> CGFont? {
        guard token.hasPrefix(Self.tokenPrefix) else { return nil }
        if let cached = cachedFont(token: token) { return cached }
        if isKnownMissing(token: token) { return nil }
        let url = directory.appendingPathComponent(token + ".ttf")
        let exists = FileManager.default.fileExists(atPath: url.path)
        guard exists, let data = try? Data(contentsOf: url), let font = Self.makeCGFont(data) else {
            Diagnostics.log("MappingFont", "font load FAILED token=\(mappingFontShort(token, limit: 24)) exists=\(exists)")
            markMissing(token: token)
            return nil
        }
        store(font, token: token)
        return font
    }

    func ctFont(token: String, size: CGFloat) -> CTFont? {
        guard let font = font(token: token) else { return nil }
        return CTFontCreateWithGraphicsFont(font, size, nil, nil)
    }

    func uiFont(token: String, size: CGFloat) -> UIFont? {
        guard let ctFont = ctFont(token: token, size: size) else { return nil }
        return ctFont as UIFont
    }

    func swiftUIFont(token: String, size: CGFloat) -> Font? {
        guard let ctFont = ctFont(token: token, size: size) else { return nil }
        return Font(ctFont)
    }

    static func mappingToken(from family: String?) -> String? {
        guard let family, family.hasPrefix(tokenPrefix) else { return nil }
        return family
    }

    func prepare(token: String, spec: MappingFontSpec) async -> Bool {
        if font(token: token) != nil { return true }
        let media = spec.mediaType.lowercased()
        let sourceMagic = mappingFontMagicHex(spec.data)
        let converted: Data?
        if media.contains("woff2") {
            converted = await Woff2Converter.shared.convert(spec.data)
        } else if media.contains("woff") {
            converted = WoffConverter.decode(spec.data)
        } else {
            converted = Self.normalizeSFNT(spec.data)
        }
        guard let ttf = converted, !ttf.isEmpty else {
            Diagnostics.log("MappingFont", "prepare FAILED token=\(mappingFontShort(token, limit: 16)) media=\(media) srcBytes=\(spec.data.count) magic=\(sourceMagic) converted=nil")
            return false
        }
        guard let font = Self.makeCGFont(ttf) else {
            Diagnostics.log("MappingFont", "prepare FAILED token=\(mappingFontShort(token, limit: 16)) media=\(media) ttfBytes=\(ttf.count) sfntMagic=\(mappingFontMagicHex(ttf)) CGFont=nil")
            return false
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var diskError: String?
        do {
            try ttf.write(to: directory.appendingPathComponent(token + ".ttf"), options: .atomic)
        } catch {
            diskError = error.localizedDescription
        }
        store(font, token: token)
        let diskState = diskError.map { "failed: \(mappingFontShort($0, limit: 80))" } ?? "ok"
        Diagnostics.log("MappingFont", "prepare OK token=\(mappingFontShort(token, limit: 16)) media=\(media) srcBytes=\(spec.data.count) ttfBytes=\(ttf.count) sfntMagic=\(mappingFontMagicHex(ttf)) disk=\(diskState)")
        return true
    }

    func ensureLoaded(_ tokens: Set<String>) {
        for token in tokens {
            _ = font(token: token)
        }
    }

    private func cachedFont(token: String) -> CGFont? {
        lock.lock()
        defer { lock.unlock() }
        return fonts[token]
    }

    private func isKnownMissing(token: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return missing.contains(token)
    }

    private func markMissing(token: String) {
        lock.lock()
        missing.insert(token)
        lock.unlock()
    }

    private func store(_ font: CGFont, token: String) {
        lock.lock()
        fonts[token] = font
        missing.remove(token)
        lock.unlock()
    }

    private static func normalizeSFNT(_ data: Data) -> Data? {
        guard data.count >= 12 else { return nil }
        let signature = data.prefix(4).map { UInt8($0) }
        let valid = signature == [0x00, 0x01, 0x00, 0x00]
            || signature == Array("OTTO".utf8)
            || signature == Array("true".utf8)
        return valid ? data : nil
    }

    private static func makeCGFont(_ data: Data) -> CGFont? {
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGFont(provider)
    }
}

enum MappingFontPreparer {
    static func apply(_ font: MappingFontSpec?, to content: inout ChapterContent) async -> Bool {
        guard let font else { return true }
        let digest = SHA256.hash(data: font.data).map { String(format: "%02x", $0) }.joined()
        let token = MappingFontStore.tokenPrefix + String(digest.prefix(20))
        guard await MappingFontStore.shared.prepare(token: token, spec: font) else {
            Diagnostics.log("MappingFont", "apply FAILED family=\(mappingFontShort(font.family, limit: 40)) media=\(font.mediaType) bytes=\(font.data.count) token=\(mappingFontShort(token, limit: 16))")
            return false
        }
        let target = font.family
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            .lowercased()
        var totalParts = 0
        var rewritten = 0
        var unresolved = Set<String>()
        for blockIndex in content.blocks.indices {
            for partIndex in content.blocks[blockIndex].parts.indices {
                totalParts += 1
                guard let rawFamily = content.blocks[blockIndex].parts[partIndex].fontFamily else { continue }
                let family = rawFamily
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    .lowercased()
                if family == target {
                    content.blocks[blockIndex].parts[partIndex].fontFamily = token
                    rewritten += 1
                } else if !family.hasPrefix(MappingFontStore.tokenPrefix) {
                    unresolved.insert(rawFamily)
                }
            }
        }
        let unresolvedSummary = unresolved.prefix(4).map { mappingFontShort($0, limit: 32) }.joined(separator: ",")
        Diagnostics.log("MappingFont", "apply OK family=\(mappingFontShort(font.family, limit: 40)) media=\(font.mediaType) bytes=\(font.data.count) token=\(mappingFontShort(token, limit: 16)) parts=\(totalParts) rewritten=\(rewritten) unresolved=\(unresolved.count) [\(unresolvedSummary)]")
        return true
    }

    static func ensureLoaded(for content: ChapterContent) {
        var tokens = Set<String>()
        var unresolved = Set<String>()
        var totalParts = 0
        var fontParts = 0
        for block in content.blocks {
            for part in block.parts {
                totalParts += 1
                guard let family = part.fontFamily, !family.isEmpty else { continue }
                fontParts += 1
                if family.hasPrefix(MappingFontStore.tokenPrefix) {
                    tokens.insert(family)
                } else {
                    unresolved.insert(family.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
        var loaded = 0
        for token in tokens where MappingFontStore.shared.font(token: token) != nil {
            loaded += 1
        }
        let html = content.contentHTML ?? ""
        let hasFontFamilyMarkup = html.range(of: "font-family", options: .caseInsensitive) != nil
        let hasStyleMarkup = html.range(of: "style=", options: .caseInsensitive) != nil
        let unresolvedSummary = unresolved.prefix(4).map { mappingFontShort($0, limit: 32) }.joined(separator: ",")
        Diagnostics.log("MappingFont", "ensureLoaded parts=\(totalParts) fontParts=\(fontParts) tokens=\(tokens.count) loaded=\(loaded) unresolved=\(unresolved.count) htmlBytes=\(html.count) htmlFontFamily=\(hasFontFamilyMarkup) htmlStyle=\(hasStyleMarkup) [\(unresolvedSummary)]")
    }
}

// MARK: - WOFF 1.0

enum WoffConverter {
    static func decode(_ data: Data) -> Data? {
        guard data.count >= 44 else { return nil }
        func u16(_ offset: Int) -> Int {
            (Int(data[offset]) << 8) | Int(data[offset + 1])
        }
        func u32(_ offset: Int) -> UInt32 {
            (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16)
                | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])
        }
        guard u32(0) == 0x774F4646 else { return nil }
        let flavor = u32(4)
        let numTables = u16(12)
        guard numTables > 0, data.count >= 44 + numTables * 20 else { return nil }
        var tables: [(tag: UInt32, data: Data)] = []
        for index in 0..<numTables {
            let record = 44 + index * 20
            let tag = u32(record)
            let offset = Int(u32(record + 4))
            let compressedLength = Int(u32(record + 8))
            let originalLength = Int(u32(record + 12))
            guard offset >= 44, compressedLength >= 0, originalLength >= 0,
                  offset + compressedLength <= data.count else { return nil }
            let chunk = data.subdata(in: offset..<(offset + compressedLength))
            let tableData: Data
            if compressedLength < originalLength {
                guard let inflated = inflateZlib(chunk, expected: originalLength) else { return nil }
                tableData = inflated
            } else {
                tableData = chunk
            }
            guard tableData.count == originalLength else { return nil }
            tables.append((tag: tag, data: tableData))
        }
        return buildSFNT(flavor: flavor, tables: tables)
    }

    private static func inflateZlib(_ data: Data, expected: Int) -> Data? {
        guard expected > 0 else { return Data() }
        if let result = inflate(data, expected: expected) { return result }
        // 兼容仅接受裸 deflate 的实现：去掉 zlib 头和 Adler-32 尾部再试。
        guard data.count > 6 else { return nil }
        let header = (Int(data[data.startIndex]) << 8) | Int(data[data.startIndex + 1])
        if header % 31 == 0 {
            let raw = data.subdata(in: (data.startIndex + 2)..<(data.endIndex - 4))
            return inflate(raw, expected: expected)
        }
        return nil
    }

    private static func inflate(_ data: Data, expected: Int) -> Data? {
        var destination = Data(count: expected)
        let written = destination.withUnsafeMutableBytes { dstBuffer -> Int in
            guard let dst = dstBuffer.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return data.withUnsafeBytes { srcBuffer -> Int in
                guard let src = srcBuffer.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dst, expected, src, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expected else { return nil }
        return destination
    }

    private static func buildSFNT(flavor: UInt32, tables: [(tag: UInt32, data: Data)]) -> Data? {
        let sorted = tables.sorted { $0.tag < $1.tag }
        let count = sorted.count
        guard count > 0 else { return nil }
        var pow2 = 1
        var selector = 0
        while pow2 * 2 <= count {
            pow2 *= 2
            selector += 1
        }
        let searchRange = pow2 * 16
        let rangeShift = count * 16 - searchRange

        var header = Data()
        func appendU16(_ value: Int, to target: inout Data) {
            target.append(UInt8((value >> 8) & 0xFF))
            target.append(UInt8(value & 0xFF))
        }
        func appendU32(_ value: UInt32, to target: inout Data) {
            appendU16(Int((value >> 16) & 0xFFFF), to: &target)
            appendU16(Int(value & 0xFFFF), to: &target)
        }
        appendU32(flavor, to: &header)
        appendU16(count, to: &header)
        appendU16(searchRange, to: &header)
        appendU16(selector, to: &header)
        appendU16(rangeShift, to: &header)

        var prepared: [(tag: UInt32, offset: Int, length: Int, checksum: UInt32, data: Data)] = []
        var offset = 12 + count * 16
        for table in sorted {
            var tableData = table.data
            if table.tag == 0x68656164, tableData.count >= 12 {
                for index in 8..<12 {
                    tableData[tableData.startIndex + index] = 0
                }
            }
            let checksum = Self.checksum(tableData)
            prepared.append((table.tag, offset, tableData.count, checksum, tableData))
            let padded = tableData.count + ((4 - tableData.count % 4) % 4)
            offset += padded
        }

        var directory = Data()
        for item in prepared {
            appendU32(item.tag, to: &directory)
            appendU32(item.checksum, to: &directory)
            appendU32(UInt32(item.offset), to: &directory)
            appendU32(UInt32(item.length), to: &directory)
        }
        var output = header
        output.append(directory)
        for item in prepared {
            output.append(item.data)
            let padding = (4 - item.data.count % 4) % 4
            if padding > 0 { output.append(Data(count: padding)) }
        }
        if let head = prepared.first(where: { $0.tag == 0x68656164 }), head.length >= 12 {
            let checksum = Self.checksum(output)
            let adjustment = 0xB1B0AFBA &- checksum
            let start = head.offset + 8
            output[start] = UInt8((adjustment >> 24) & 0xFF)
            output[start + 1] = UInt8((adjustment >> 16) & 0xFF)
            output[start + 2] = UInt8((adjustment >> 8) & 0xFF)
            output[start + 3] = UInt8(adjustment & 0xFF)
        }
        return output
    }

    private static func checksum(_ data: Data) -> UInt32 {
        var sum: UInt32 = 0
        var index = 0
        let count = data.count
        while index < count {
            var word: UInt32 = 0
            for byteIndex in 0..<4 {
                word <<= 8
                if index + byteIndex < count {
                    word |= UInt32(data[data.startIndex + index + byteIndex])
                }
            }
            sum = sum &+ word
            index += 4
        }
        return sum
    }
}

// MARK: - WOFF 2.0 (WKWebView + wawoff2)

@MainActor
final class Woff2Converter {
    static let shared = Woff2Converter()

    func convert(_ data: Data) async -> Data? {
        let started = Date()
        Diagnostics.log("MappingFont", "woff2 convert start in=\(data.count)B magic=\(mappingFontMagicHex(data))")
        guard let script = Self.bindingScript() else {
            Diagnostics.log("MappingFont", "woff2 binding resource missing")
            return nil
        }
        let html = """
        <!doctype html><html><head><meta charset="utf-8"><script>
        var Module = { onRuntimeInitialized: function() { window.__woff2Ready = true; } };
        setTimeout(function() { window.__woff2Error = true; }, 10000);
        </script><script>\(script)</script></head><body></body></html>
        """
        let session = Woff2Session()
        do {
            try await session.load(html: html)
        } catch {
            Diagnostics.log("MappingFont", "woff2 page load failed \(Int(Date().timeIntervalSince(started) * 1000))ms: \(error.localizedDescription)")
            return nil
        }
        guard let webView = session.webView else { return nil }
        let body = """
        await new Promise((resolve, reject) => {
          const started = Date.now();
          const timer = setInterval(() => {
            if (window.__woff2Ready) { clearInterval(timer); resolve(); }
            else if (window.__woff2Error || Date.now() - started > 12000) {
              clearInterval(timer);
              reject(new Error("woff2 init timeout"));
            }
          }, 25);
        });
        const input = Uint8Array.from(atob(fontBase64), c => c.charCodeAt(0));
        const output = Module.decompress(input);
        if (!output) throw new Error("woff2 decode failed");
        let binary = "";
        const chunk = 0x8000;
        for (let i = 0; i < output.length; i += chunk) {
          binary += String.fromCharCode.apply(null, output.subarray(i, i + chunk));
        }
        return btoa(binary);
        """
        do {
            let result = try await webView.callAsyncJavaScript(
                body,
                arguments: ["fontBase64": data.base64EncodedString()],
                in: nil,
                contentWorld: .page
            )
            guard let base64 = result as? String, let decoded = Data(base64Encoded: base64) else {
                Diagnostics.log("MappingFont", "woff2 conversion returned invalid data \(Int(Date().timeIntervalSince(started) * 1000))ms")
                return nil
            }
            Diagnostics.log("MappingFont", "woff2 convert OK in=\(data.count)B out=\(decoded.count)B \(Int(Date().timeIntervalSince(started) * 1000))ms")
            return decoded
        } catch {
            Diagnostics.log("MappingFont", "woff2 conversion failed \(Int(Date().timeIntervalSince(started) * 1000))ms: \(error.localizedDescription)")
            return nil
        }
    }

    private static func bindingScript() -> String? {
        guard let url = Bundle.main.url(forResource: "MappingFontWoff2", withExtension: "js"),
              let script = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return script
    }
}

@MainActor
private final class Woff2Session: NSObject, WKNavigationDelegate {
    private(set) var webView: WKWebView?
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var timeoutTask: Task<Void, Never>?

    func load(html: String) async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        view.navigationDelegate = self
        webView = view
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            loadContinuation = continuation
            view.loadHTMLString(html, baseURL: nil)
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard !Task.isCancelled else { return }
                self?.finish(.failure(NSError(domain: "MappingFont", code: 1)))
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    private func finish(_ result: Result<Void, Error>) {
        timeoutTask?.cancel()
        timeoutTask = nil
        guard let continuation = loadContinuation else { return }
        loadContinuation = nil
        continuation.resume(with: result)
    }
}
