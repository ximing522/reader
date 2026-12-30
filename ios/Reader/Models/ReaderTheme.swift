import SwiftUI
import UIKit
import CoreText

/// 阅读主题配色预设（默认遵循 Apple Books 纸感配色体系，完整兼顾护眼与夜间模式）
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
        ReaderTheme(id: "paper", name: "纸张", subtitle: "Apple Books 经典暖纸", backgroundHex: "#FAF7F0", textHex: "#24211D", secondaryTextHex: "#787166", isDark: false),
        ReaderTheme(id: "original", name: "原色白", subtitle: "Apple Books 纯净纸白", backgroundHex: "#FFFFFF", textHex: "#1D1D1F", secondaryTextHex: "#6E6E73", isDark: false),
        ReaderTheme(id: "calm", name: "羊皮纸", subtitle: "柔和暖杏色", backgroundHex: "#EFE6D5", textHex: "#332B22", secondaryTextHex: "#7E7060", isDark: false),
        ReaderTheme(id: "focus", name: "护眼绿", subtitle: "柔和豆沙纸", backgroundHex: "#DDE8D8", textHex: "#223022", secondaryTextHex: "#556855", isDark: false),
        ReaderTheme(id: "quiet", name: "静谧灰", subtitle: "低对比暗灰", backgroundHex: "#464649", textHex: "#E5E5EA", secondaryTextHex: "#AEAEB2", isDark: true),
        ReaderTheme(id: "night", name: "深夜墨", subtitle: "Apple Books 深色阅读", backgroundHex: "#1C1C1E", textHex: "#D1D1D6", secondaryTextHex: "#8E8E93", isDark: true),
        ReaderTheme(id: "oled", name: "纯黑", subtitle: "OLED 极致护眼", backgroundHex: "#000000", textHex: "#B0B0B8", secondaryTextHex: "#6E6E73", isDark: true)
    ]

    static func byId(_ id: String) -> ReaderTheme {
        if id == "parchment" { return presets[0] }
        return presets.first(where: { $0.id == id }) ?? presets[0]
    }
}

/// 5 种阅读翻页模式（完整对齐安卓开源阅读 Legado pageAnim 0~4）
enum PageTurnMode: String, CaseIterable, Identifiable {
    case curl = "curl"
    case cover = "cover"
    case slide = "slide"
    case scroll = "scroll"
    case none = "none"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .curl: return "仿真"
        case .cover: return "覆盖"
        case .slide: return "平移"
        case .scroll: return "滚动"
        case .none: return "无动画"
        }
    }

    var systemImage: String {
        switch self {
        case .curl: return "book.pages"
        case .cover: return "square.stack.fill"
        case .slide: return "rectangle.portrait.on.rectangle.portrait"
        case .scroll: return "scroll"
        case .none: return "bolt.fill"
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
    case serif = "书卷衬线"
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
        case .serif:
            // iOS 原生 `.withDesign(.serif)` 仅对英文生效、中文会回退苹方无衬线；
            // 显式优先使用系统内置 Hiragino Mincho（真衬线宋体字形），保障中英文均为书卷衬线
            let minchoName = weightLevel >= 2 ? "HiraMinProN-W6" : "HiraMinProN-W3"
            if let f = UIFont(name: minchoName, size: size) {
                return f
            }
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            if let desc = base.fontDescriptor.withDesign(.serif) {
                return UIFont(descriptor: desc, size: size)
            }
            return base
        case .songti:
            let preferred = weightLevel >= 2 ? "STSongti-SC-Bold" : "STSongti-SC-Regular"
            if let f = UIFont(name: preferred, size: size) ?? UIFont(name: "Songti SC", size: size) {
                return f
            }
            Self.requestSystemFontAssetIfNeeded(preferred)
            // 立即回退 iOS 100% 内置真宋体字形 Hiragino Mincho，切字体即刻可见变化
            let fallbackName = weightLevel >= 2 ? "HiraMinProN-W6" : "HiraMinProN-W3"
            return UIFont(name: fallbackName, size: size)
                ?? UIFont.systemFont(ofSize: size, weight: weight)
        case .kaiti:
            let preferred = weightLevel >= 2 ? "STKaitiSC-Bold" : "STKaitiSC-Regular"
            if let f = UIFont(name: preferred, size: size)
                ?? UIFont(name: "Kaiti SC", size: size)
                ?? UIFont(name: "BiauKai", size: size) {
                return f
            }
            Self.requestSystemFontAssetIfNeeded(preferred)
            // 未下载楷体资产包时，用内置 Hiragino Mincho 叠轻度手写斜体矩阵，保持可辨识书卷手写感
            let baseName = weightLevel >= 2 ? "HiraMinProN-W6" : "HiraMinProN-W3"
            let base = UIFont(name: baseName, size: size) ?? UIFont.systemFont(ofSize: size, weight: weight)
            let oblique = CGAffineTransform(a: 1, b: 0, c: 0.14, d: 1, tx: 0, ty: 0)
            let desc = base.fontDescriptor.withMatrix(oblique)
            return UIFont(descriptor: desc, size: size)
        case .yuanti:
            let preferred = weightLevel >= 2 ? "STYuanti-SC-Bold" : "STYuanti-SC-Regular"
            if let f = UIFont(name: preferred, size: size) ?? UIFont(name: "Yuanti SC", size: size) {
                return f
            }
            Self.requestSystemFontAssetIfNeeded(preferred)
            // 立即回退 iOS 100% 内置圆体字形 Hiragino Maru Gothic（并叠加 SF Rounded）
            if let maru = UIFont(name: "HiraMaruProN-W4", size: size) {
                return maru
            }
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            if let desc = base.fontDescriptor.withDesign(.rounded) {
                return UIFont(descriptor: desc, size: size)
            }
            return base
        case .heiti:
            let name = weightLevel >= 2 ? "PingFangSC-Semibold" : (weightLevel == 1 ? "PingFangSC-Medium" : "PingFangSC-Regular")
            return UIFont(name: name, size: size)
                ?? UIFont.systemFont(ofSize: size, weight: weight)
        }
    }

    private static let requestedLock = NSLock()
    private static var requestedAssets = Set<String>()

    private static func requestSystemFontAssetIfNeeded(_ postScriptName: String) {
        requestedLock.lock()
        let shouldRequest = requestedAssets.insert(postScriptName).inserted
        requestedLock.unlock()
        guard shouldRequest else { return }
        let desc = CTFontDescriptorCreateWithNameAndSize(postScriptName as CFString, 0)
        CTFontDescriptorMatchFontDescriptorsWithProgressHandler([desc] as CFArray, nil) { _, _ in true }
    }

    func uiFont(size: CGFloat, weight: UIFont.Weight) -> UIFont {
        let lvl = weight == .bold || weight == .semibold ? 2 : (weight == .medium ? 1 : 0)
        return uiFont(size: size, weightLevel: lvl)
    }

    func swiftUIFont(size: CGFloat, weightLevel: Int = 0) -> Font {
        Font(uiFont(size: size, weightLevel: weightLevel))
    }
}

/// Legado ReadBookConfig 风格槽位（允许用户保存/一键切换多套排版+配色方案）
struct SavedReaderStylePreset: Codable, Identifiable, Equatable {
    var id: Int // 0...4
    var name: String
    var fontFamilyRaw: String
    var fontWeightLevel: Int
    var fontSize: Double
    var lineSpacing: Double
    var letterSpacing: Double
    var paragraphSpacing: Double
    var marginLeft: Double
    var marginRight: Double
    var marginTop: Double
    var marginBottom: Double
    var paragraphIndentCount: Int
    var textJustified: Bool
    var titleAlignment: Int
    var titleSizeDelta: Double
    var titleTopSpacing: Double
    var titleBottomSpacing: Double
    var themeId: String
    var useCustomColors: Bool
    var customBgHex: String
    var customTextHex: String
    var followSystemAppearance: Bool
    var showHeader: Bool
    var showFooter: Bool
    var showFooterTime: Bool
    var showFooterBattery: Bool
    var showHeaderFooterDivider: Bool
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
            (r, g, b) = (250, 247, 240)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: 1)
    }

    func toHex() -> String {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if !ui.getRed(&r, green: &g, blue: &b, alpha: &a) {
            var white: CGFloat = 0
            if ui.getWhite(&white, alpha: &a) {
                r = white; g = white; b = white
            }
        }
        let cr = Int(round(min(max(r, 0), 1) * 255))
        let cg = Int(round(min(max(g, 0), 1) * 255))
        let cb = Int(round(min(max(b, 0), 1) * 255))
        return String(format: "#%02X%02X%02X", cr, cg, cb)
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
