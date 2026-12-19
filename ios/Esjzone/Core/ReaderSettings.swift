import Foundation
import SwiftUI

enum ThemeMode: String, Codable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum Palette: String, Codable, CaseIterable, Identifiable {
    case crimson
    case ink
    case sakura
    case ocean

    var id: String { rawValue }

    var label: String {
        switch self {
        case .crimson: return "绯红"
        case .ink: return "水墨"
        case .sakura: return "樱花"
        case .ocean: return "深海"
        }
    }

    var accent: Color {
        switch self {
        case .crimson: return Color(red: 0.69, green: 0.11, blue: 0.11)
        case .ink: return Color(red: 0.16, green: 0.22, blue: 0.32)
        case .sakura: return Color(red: 0.76, green: 0.18, blue: 0.42)
        case .ocean: return Color(red: 0.05, green: 0.42, blue: 0.72)
        }
    }

    var accentSoft: Color {
        switch self {
        case .crimson: return Color(red: 0.95, green: 0.78, blue: 0.76)
        case .ink: return Color(red: 0.72, green: 0.78, blue: 0.86)
        case .sakura: return Color(red: 0.97, green: 0.78, blue: 0.86)
        case .ocean: return Color(red: 0.72, green: 0.86, blue: 0.95)
        }
    }
}

enum ReaderTheme: String, Codable, CaseIterable, Identifiable {
    case system
    case paper
    case sepia
    case dark
    case mint
    case lavender
    case slate
    case oled

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .paper: return "纸白"
        case .sepia: return "羊皮纸"
        case .dark: return "深色"
        case .mint: return "薄荷"
        case .lavender: return "薰衣草"
        case .slate: return "石板"
        case .oled: return "纯黑"
        }
    }

    func background(_ scheme: ColorScheme) -> Color {
        switch self {
        case .system:
            return Color(uiColor: .systemBackground)
        case .paper:
            return Color(red: 0.98, green: 0.973, blue: 0.953)
        case .sepia:
            return Color(red: 0.957, green: 0.925, blue: 0.847)
        case .dark:
            return Color(red: 0.11, green: 0.11, blue: 0.118)
        case .mint:
            return Color(red: 0.918, green: 0.957, blue: 0.933)
        case .lavender:
            return Color(red: 0.941, green: 0.925, blue: 0.969)
        case .slate:
            return Color(red: 0.165, green: 0.184, blue: 0.227)
        case .oled:
            return Color.black
        }
    }

    func foreground(_ scheme: ColorScheme) -> Color {
        switch self {
        case .system:
            return Color(uiColor: .label)
        case .paper:
            return Color(red: 0.17, green: 0.17, blue: 0.17)
        case .sepia:
            return Color(red: 0.29, green: 0.23, blue: 0.16)
        case .dark:
            return Color(red: 0.90, green: 0.90, blue: 0.91)
        case .mint:
            return Color(red: 0.14, green: 0.21, blue: 0.17)
        case .lavender:
            return Color(red: 0.18, green: 0.16, blue: 0.24)
        case .slate:
            return Color(red: 0.89, green: 0.90, blue: 0.93)
        case .oled:
            return Color(red: 0.91, green: 0.91, blue: 0.91)
        }
    }

    func secondary(_ scheme: ColorScheme) -> Color {
        switch self {
        case .system:
            return Color(uiColor: .secondaryLabel)
        case .paper:
            return Color(red: 0.54, green: 0.52, blue: 0.48)
        case .sepia:
            return Color(red: 0.55, green: 0.48, blue: 0.39)
        case .dark:
            return Color(red: 0.60, green: 0.60, blue: 0.62)
        case .mint:
            return Color(red: 0.42, green: 0.52, blue: 0.47)
        case .lavender:
            return Color(red: 0.48, green: 0.45, blue: 0.57)
        case .slate:
            return Color(red: 0.60, green: 0.64, blue: 0.70)
        case .oled:
            return Color(red: 0.56, green: 0.56, blue: 0.58)
        }
    }

    var isDark: Bool {
        switch self {
        case .dark, .slate, .oled: return true
        case .system: return false
        default: return false
        }
    }
}

enum ReaderFontChoice: String, Codable, CaseIterable, Identifiable {
    case system
    case serif
    case sans
    case kai
    case mono
    case rounded

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "系统"
        case .serif: return "宋体"
        case .sans: return "黑体"
        case .kai: return "楷体"
        case .mono: return "等宽"
        case .rounded: return "圆体"
        }
    }

    var previewName: String {
        switch self {
        case .system: return "默认字体"
        case .serif: return "Songti SC"
        case .sans: return "PingFang SC"
        case .kai: return "Kaiti SC"
        case .mono: return "Menlo"
        case .rounded: return "SF Pro Rounded"
        }
    }

    func font(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        switch self {
        case .system:
            return .system(size: size, weight: weight)
        case .serif:
            return .custom("Songti SC", size: size).weight(weight)
        case .sans:
            return .custom("PingFang SC", size: size).weight(weight)
        case .kai:
            return .custom("Kaiti SC", size: size).weight(weight)
        case .mono:
            return .system(size: size, weight: weight, design: .monospaced)
        case .rounded:
            return .system(size: size, weight: weight, design: .rounded)
        }
    }
}

struct ReaderPreferences: Codable, Equatable {
    var theme: ReaderTheme = .system
    var font: ReaderFontChoice = .system
    var fontSize: Double = 18
    var lineSpacing: Double = 10
    var paragraphSpacing: Double = 12
    var horizontalPadding: Double = 20
    var firstLineIndent: Int = 0
    var brightness: Double = 1.0
    var eyeProtection: Bool = false
    var showChapterName: Bool = true
}
