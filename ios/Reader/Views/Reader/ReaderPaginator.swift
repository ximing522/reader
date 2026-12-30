import SwiftUI
import UIKit

/// 页眉、页脚与四边页边距渲染配置（跨翻页模式复用，对齐 Legado TipConfig + 四边独立边距 + 点击区域模式）
struct ReaderPageChromeConfig: Sendable, Equatable {
    let marginLeft: CGFloat
    let marginRight: CGFloat
    let marginTop: CGFloat
    let marginBottom: CGFloat
    let showHeader: Bool
    let showFooter: Bool
    let showFooterTime: Bool
    let showFooterBattery: Bool
    let showHeaderFooterDivider: Bool
    let headerFooterFontSize: CGFloat
    let tapZoneMode: Int
    let hapticEnabled: Bool
}

extension ReaderPageChromeConfig {
    @MainActor
    init(from settings: AppSettings) {
        self.marginLeft = CGFloat(settings.marginLeft)
        self.marginRight = CGFloat(settings.marginRight)
        self.marginTop = CGFloat(settings.marginTop)
        self.marginBottom = CGFloat(settings.marginBottom)
        self.showHeader = settings.showHeader
        self.showFooter = settings.showFooter
        self.showFooterTime = settings.showFooterTime
        self.showFooterBattery = settings.showFooterBattery
        self.showHeaderFooterDivider = settings.showHeaderFooterDivider
        self.headerFooterFontSize = CGFloat(settings.headerFooterFontSize)
        self.tapZoneMode = settings.tapZoneMode
        self.hapticEnabled = settings.pageTurnHapticEnabled
    }
}

/// 跨线程安全的排版参数快照（供后台线程执行 TextKit 分页，绝不阻塞主线程）
struct ReaderTypographySnapshot: Sendable, Hashable {
    let fontFamilyRaw: String
    let fontWeightLevel: Int
    let fontSize: Double
    let lineSpacing: Double
    let letterSpacing: Double
    let paragraphSpacing: Double
    let marginLeft: Double
    let marginRight: Double
    let marginTop: Double
    let marginBottom: Double
    let paragraphIndentCount: Int
    let textJustified: Bool
    let titleAlignment: Int
    let titleSizeDelta: Double
    let titleTopSpacing: Double
    let titleBottomSpacing: Double
    let showHeader: Bool
    let showFooter: Bool
    let headerFooterFontSize: Double
    let textHex: String
}

extension ReaderTypographySnapshot {
    @MainActor
    init(from settings: AppSettings, resolvedTheme: ReaderTheme? = nil) {
        self.fontFamilyRaw = settings.fontFamily.rawValue
        self.fontWeightLevel = settings.fontWeightLevel
        self.fontSize = settings.fontSize
        self.lineSpacing = settings.lineSpacing
        self.letterSpacing = settings.letterSpacing
        self.paragraphSpacing = settings.paragraphSpacing
        self.marginLeft = settings.marginLeft
        self.marginRight = settings.marginRight
        self.marginTop = settings.marginTop
        self.marginBottom = settings.marginBottom
        self.paragraphIndentCount = settings.paragraphIndentCount
        self.textJustified = settings.textJustified
        self.titleAlignment = settings.titleAlignment
        self.titleSizeDelta = settings.titleSizeDelta
        self.titleTopSpacing = settings.titleTopSpacing
        self.titleBottomSpacing = settings.titleBottomSpacing
        self.showHeader = settings.showHeader
        self.showFooter = settings.showFooter
        self.headerFooterFontSize = settings.headerFooterFontSize
        self.textHex = (resolvedTheme ?? settings.activeTheme).textHex
    }
}

/// 单个分页数据
struct ReaderPage: Identifiable, @unchecked Sendable {
    let id: Int
    let pageIndex: Int
    let totalPages: Int
    let chapterTitle: String
    let attributedText: NSAttributedString
    let charRange: NSRange
}

/// 原生 TextKit 后台异步精准排版分页器
enum ReaderPaginator {
    /// 在后台线程执行章节正文排版与分页，彻底消除打开长章节、切章与拖动字号滑块时的主线程掉帧
    static func paginateAsync(
        chapterTitle: String,
        bodyText: String,
        viewportSize: CGSize,
        config: ReaderTypographySnapshot
    ) async -> [ReaderPage] {
        await Task.detached(priority: .userInitiated) {
            paginate(chapterTitle: chapterTitle, bodyText: bodyText, viewportSize: viewportSize, config: config)
        }.value
    }

    static func paginate(
        chapterTitle: String,
        bodyText: String,
        viewportSize: CGSize,
        config: ReaderTypographySnapshot
    ) -> [ReaderPage] {
        let leftInset = CGFloat(config.marginLeft)
        let rightInset = CGFloat(config.marginRight)
        let topInset = CGFloat(config.marginTop)
        let bottomInset = CGFloat(config.marginBottom)

        // 适配全尺寸 iPhone（含 iPhone 17 动态岛安全区）：viewportSize 已是安全区内部高度，
        // 严禁重复扣减安全区，按实际页眉/页脚与边距精确计算正文排版容器高度，使正文占比对齐 Apple Books（约 88~90%）
        let chromeLineH = CGFloat(max(config.headerFooterFontSize, 10)) + 6
        let headerReserve: CGFloat = config.showHeader ? (chromeLineH + max(4, topInset * 0.45)) : max(4, topInset * 0.6)
        let footerReserve: CGFloat = config.showFooter ? (chromeLineH + max(4, bottomInset * 0.45)) : max(4, bottomInset * 0.6)
        let textWidth = max(120, viewportSize.width - leftInset - rightInset)
        let textHeight = max(200, viewportSize.height - headerReserve - footerReserve - 6)
        let containerSize = CGSize(width: textWidth, height: textHeight)

        let family = ReaderFontFamily(rawValue: config.fontFamilyRaw) ?? .system
        let textColor = UIColor(hex: config.textHex)
        let titleFont = family.uiFont(size: CGFloat(config.fontSize + config.titleSizeDelta), weight: .bold)
        let bodyFont = family.uiFont(size: CGFloat(config.fontSize), weightLevel: config.fontWeightLevel)

        let titlePara = NSMutableParagraphStyle()
        titlePara.lineSpacing = 6
        titlePara.paragraphSpacingBefore = CGFloat(config.titleTopSpacing)
        titlePara.paragraphSpacing = CGFloat(config.titleBottomSpacing)
        titlePara.alignment = config.titleAlignment == 1 ? .center : .left

        let bodyPara = NSMutableParagraphStyle()
        bodyPara.lineSpacing = CGFloat(config.lineSpacing)
        bodyPara.paragraphSpacing = CGFloat(config.paragraphSpacing)
        bodyPara.alignment = config.textJustified ? .justified : .left
        bodyPara.lineBreakMode = .byWordWrapping

        let fullAttr = NSMutableAttributedString()
        if config.titleAlignment != 2 && !chapterTitle.isEmpty {
            fullAttr.append(NSAttributedString(
                string: chapterTitle + "\n",
                attributes: [
                    .font: titleFont,
                    .foregroundColor: textColor,
                    .paragraphStyle: titlePara,
                    .kern: CGFloat(config.letterSpacing * 0.5)
                ]
            ))
        }

        let formattedBody = ContentPurifier.formatParagraphs(bodyText, indentCount: config.paragraphIndentCount)
        fullAttr.append(NSAttributedString(
            string: formattedBody.isEmpty ? "本章暂无正文内容" : formattedBody,
            attributes: [
                .font: bodyFont,
                .foregroundColor: textColor,
                .paragraphStyle: bodyPara,
                .kern: CGFloat(config.letterSpacing)
            ]
        ))

        let textStorage = NSTextStorage(attributedString: fullAttr)
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        var rawPages: [(NSAttributedString, NSRange)] = []
        var glyphIndex = 0
        let totalGlyphs = layoutManager.numberOfGlyphs

        while glyphIndex < totalGlyphs {
            let container = NSTextContainer(size: containerSize)
            container.lineFragmentPadding = 0
            layoutManager.addTextContainer(container)

            let glyphRange = layoutManager.glyphRange(for: container)
            guard glyphRange.length > 0 else { break }

            let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            let subAttr = fullAttr.attributedSubstring(from: charRange)
            rawPages.append((subAttr, charRange))
            glyphIndex = NSMaxRange(glyphRange)

            if rawPages.count >= 400 { break }
        }

        if rawPages.isEmpty {
            let fallback = NSAttributedString(
                string: chapterTitle + "\n\n本章暂无正文内容",
                attributes: [.font: bodyFont, .foregroundColor: textColor]
            )
            rawPages.append((fallback, NSRange(location: 0, length: fallback.length)))
        }

        let total = rawPages.count
        return rawPages.enumerated().map { idx, item in
            ReaderPage(
                id: idx,
                pageIndex: idx,
                totalPages: total,
                chapterTitle: chapterTitle,
                attributedText: item.0,
                charRange: item.1
            )
        }
    }
}
