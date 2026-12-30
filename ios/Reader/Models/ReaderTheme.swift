import SwiftUI
import UIKit

/// 阅读主题配色预设（参考 Apple 图书 Apple Books 纸感主题体系 + 护眼/夜间）
struct ReaderTheme: Identifiable, Hashable {
    let id: String
    let name: String
    let subtitle: String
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
        ReaderTheme(id: "paper", name: "纸张", subtitle: "Apple Books 经典暖纸", backgroundHex: "#F7F3E9", textHex: "#26231F", secondaryTextHex: "#7A7368", isDark: false),
        ReaderTheme(id: "original", name: "原色白", subtitle: "纯净清晰纸白", backgroundHex: "#FFFFFF", textHex: "#1D1D1F", secondaryTextHex: "#6E6E73", isDark: false),
        ReaderTheme(id: "calm", name: "羊皮纸", subtitle: "柔和暖杏色", backgroundHex: "#EFE6D5", textHex: "#332B22", secondaryTextHex: "#7E7060", isDark: false),
        ReaderTheme(id: "focus", name: "护眼绿", subtitle: "柔和豆沙纸", backgroundHex: "#DDE8D8", textHex: "#223022", secondaryTextHex: "#556855", isDark: false),
        ReaderTheme(id: "quiet", name: "静谧灰", subtitle: "低对比暗灰", backgroundHex: "#464649", textHex: "#E5E5EA", secondaryTextHex: "#AEAEB2", isDark: true),
        ReaderTheme(id: "night", name: "深夜墨", subtitle: "舒适夜间阅读", backgroundHex: "#1C1C1E", textHex: "#C7C7CC", secondaryTextHex: "#8E8E93", isDark: true),
        ReaderTheme(id: "oled", name: "纯黑", subtitle: "OLED 极致护眼", backgroundHex: "#000000", textHex: "#B0B0B8", secondaryTextHex: "#6E6E73", isDark: true)
    ]

    static func byId(_ id: String) -> ReaderTheme {
        if id == "parchment" { return presets[0] }
        return presets.first(where: { $0.id == id }) ?? presets[0]
    }
}

enum PageTurnMode: String, CaseIterable, Identifiable {
    case curl = "curl"
    case cover = "cover"
    case slide = "slide"
    case scroll = "scroll"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .curl: return "仿真翻页"
        case .cover: return "覆盖翻页"
        case .slide: return "左右平滑"
        case .scroll: return "上下滚动"
        }
    }

    var systemImage: String {
        switch self {
        case .curl: return "book.pages"
        case .cover: return "square.stack.fill"
        case .slide: return "rectangle.portrait.on.rectangle.portrait"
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
    case yuanti = "圆体"
    case heiti = "黑体"

    var id: String { rawValue }

    func uiFont(size: CGFloat, weightLevel: Int = 0) -> UIFont {
        let weight: UIFont.Weight = weightLevel == 2 ? .semibold : (weightLevel == 1 ? .medium : .regular)
        switch self {
        case .system:
            return UIFont.systemFont(ofSize: size, weight: weight)
        case .songti:
            let name = weightLevel >= 2 ? "STSongti-SC-Bold" : "STSongti-SC-Regular"
            return UIFont(name: name, size: size)
                ?? UIFont(name: "Songti SC", size: size)
                ?? UIFont.systemFont(ofSize: size, weight: weight)
        case .kaiti:
            let name = weightLevel >= 2 ? "STKaitiSC-Bold" : "STKaitiSC-Regular"
            return UIFont(name: name, size: size)
                ?? UIFont(name: "Kaiti SC", size: size)
                ?? UIFont.systemFont(ofSize: size, weight: weight)
        case .yuanti:
            let name = weightLevel >= 2 ? "STYuanti-SC-Bold" : "STYuanti-SC-Regular"
            return UIFont(name: name, size: size)
                ?? UIFont(name: "Yuanti SC", size: size)
                ?? UIFont.systemFont(ofSize: size, weight: weight)
        case .heiti:
            let name = weightLevel >= 2 ? "PingFangSC-Semibold" : (weightLevel == 1 ? "PingFangSC-Medium" : "PingFangSC-Regular")
            return UIFont(name: name, size: size)
                ?? UIFont.systemFont(ofSize: size, weight: weight)
        }
    }

    func uiFont(size: CGFloat, weight: UIFont.Weight) -> UIFont {
        let lvl = weight == .bold || weight == .semibold ? 2 : (weight == .medium ? 1 : 0)
        return uiFont(size: size, weightLevel: lvl)
    }

    func swiftUIFont(size: CGFloat, weightLevel: Int = 0) -> Font {
        Font(uiFont(size: size, weightLevel: weightLevel))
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
            (r, g, b) = (247, 243, 233)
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
