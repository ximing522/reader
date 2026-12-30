import SwiftUI
import UIKit

/// 阅读主题配色预设
struct ReaderTheme: Identifiable, Hashable {
    let id: String
    let name: String
    let backgroundHex: String
    let textHex: String
    let secondaryTextHex: String
    let isDark: Bool

    var backgroundColor: Color { Color(hex: backgroundHex) }
    var textColor: Color { Color(hex: textHex) }
    var secondaryTextColor: Color { Color(hex: secondaryTextHex) }
    var uiBackgroundColor: UIColor { UIColor(hex: backgroundHex) }
    var uiTextColor: UIColor { UIColor(hex: textHex) }

    static let presets: [ReaderTheme] = [
        ReaderTheme(id: "parchment", name: "羊皮纸", backgroundHex: "#F5EFE0", textHex: "#2C261F", secondaryTextHex: "#7A6F61", isDark: false),
        ReaderTheme(id: "paper", name: "素雅白", backgroundHex: "#FAF9F6", textHex: "#1E1E1E", secondaryTextHex: "#6E6E73", isDark: false),
        ReaderTheme(id: "green", name: "护眼绿", backgroundHex: "#DCEAD6", textHex: "#223322", secondaryTextHex: "#556E55", isDark: false),
        ReaderTheme(id: "warm", name: "暖杏黄", backgroundHex: "#F7E7CE", textHex: "#3B2D1F", secondaryTextHex: "#826C55", isDark: false),
        ReaderTheme(id: "slate", name: "浅青灰", backgroundHex: "#E8ECEF", textHex: "#222A30", secondaryTextHex: "#64727D", isDark: false),
        ReaderTheme(id: "night", name: "深邃夜", backgroundHex: "#1C1C1E", textHex: "#C7C7CC", secondaryTextHex: "#7C7C82", isDark: true),
        ReaderTheme(id: "oled", name: "纯黑护眼", backgroundHex: "#000000", textHex: "#A8A8B0", secondaryTextHex: "#63636B", isDark: true)
    ]

    static func byId(_ id: String) -> ReaderTheme {
        presets.first(where: { $0.id == id }) ?? presets[0]
    }
}

enum PageTurnMode: String, CaseIterable, Identifiable {
    case slide = "slide"
    case cover = "cover"
    case curl = "curl"
    case scroll = "scroll"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .slide: return "左右平滑"
        case .cover: return "覆盖翻页"
        case .curl: return "仿真翻页"
        case .scroll: return "上下滚动"
        }
    }

    var systemImage: String {
        switch self {
        case .slide: return "rectangle.portrait.on.rectangle.portrait"
        case .cover: return "square.stack.fill"
        case .curl: return "book.pages"
        case .scroll: return "scroll"
        }
    }
}

enum BookshelfLayout: String, CaseIterable {
    case grid
    case list
}

enum BookshelfSortOrder: String, CaseIterable, Identifiable {
    case lastRead = "最近阅读"
    case lastUpdate = "最近更新"
    case title = "书名排序"

    var id: String { rawValue }
}

enum ReaderFontFamily: String, CaseIterable, Identifiable {
    case system = "系统默认"
    case songti = "宋体"
    case kaiti = "楷体"
    case heiti = "黑体"
    case pingfang = "苹方"

    var id: String { rawValue }

    func uiFont(size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        switch self {
        case .system:
            return UIFont.systemFont(ofSize: size, weight: weight)
        case .songti:
            return UIFont(name: "STSongti-SC-Regular", size: size)
                ?? UIFont(name: "Songti SC", size: size)
                ?? UIFont.systemFont(ofSize: size, weight: weight)
        case .kaiti:
            return UIFont(name: "STKaitiSC-Regular", size: size)
                ?? UIFont(name: "Kaiti SC", size: size)
                ?? UIFont.systemFont(ofSize: size, weight: weight)
        case .heiti:
            return UIFont(name: "STHeitiSC-Light", size: size)
                ?? UIFont(name: "Heiti SC", size: size)
                ?? UIFont.systemFont(ofSize: size, weight: weight)
        case .pingfang:
            return UIFont(name: "PingFangSC-Regular", size: size)
                ?? UIFont.systemFont(ofSize: size, weight: weight)
        }
    }

    func swiftUIFont(size: CGFloat) -> Font {
        Font(uiFont(size: size))
    }
}

// MARK: - Color Hex 工具扩展

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (245, 239, 224)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: 1)
    }

    func toHex() -> String {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

extension UIColor {
    convenience init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = CGFloat((int >> 16) & 0xFF) / 255.0
        let g = CGFloat((int >> 8) & 0xFF) / 255.0
        let b = CGFloat(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: 1.0)
    }
}
