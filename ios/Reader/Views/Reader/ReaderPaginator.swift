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

/// 跨分页器与渲染器共享的单页精确几何度量（杜绝 TextKit 分页高度与 UIKit/SwiftUI 渲染高度不一致导致末尾裁切或底部留白过大）
struct ReaderPageMetrics: Sendable, Equatable {
    let marginLeft: CGFloat
    let marginRight: CGFloat
    let headerTopPad: CGFloat
    let headerBottomGap: CGFloat
    let noHeaderTopPad: CGFloat
    let footerTopGap: CGFloat
    let footerBottomPad: CGFloat
    let noFooterBottomPad: CGFloat
    let chromeLineHeight: CGFloat
    let dividerSpacing: CGFloat
    let dividerThickness: CGFloat
    let headerReserve: CGFloat
    let footerReserve: CGFloat
    let textWidth: CGFloat
    let textHeight: CGFloat

    init(
        viewportSize: CGSize,
        marginLeft: CGFloat,
        marginRight: CGFloat,
        marginTop: CGFloat,
        marginBottom: CGFloat,
        showHeader: Bool,
        showFooter: Bool,
        showDivider: Bool,
        headerFooterFontSize: CGFloat
    ) {
        self.marginLeft = marginLeft
        self.marginRight = marginRight
        self.headerTopPad = max(2, marginTop * 0.25)
        self.headerBottomGap = max(4, marginTop * 0.35)
        self.noHeaderTopPad = max(4, marginTop * 0.60)
        self.footerTopGap = max(4, marginBottom * 0.35)
        self.footerBottomPad = max(2, marginBottom * 0.25)
        self.noFooterBottomPad = max(4, marginBottom * 0.60)
        self.chromeLineHeight = ceil(max(headerFooterFontSize, 10) * 1.32)
        self.dividerSpacing = 3
        self.dividerThickness = 0.5

        let dividerBlock: CGFloat = showDivider ? (dividerSpacing + dividerThickness) : 0
        self.headerReserve = showHeader
            ? (headerTopPad + chromeLineHeight + dividerBlock + headerBottomGap)
            : noHeaderTopPad
        self.footerReserve = showFooter
            ? (footerTopGap + dividerBlock + chromeLineHeight + footerBottomPad)
            : noFooterBottomPad

        self.textWidth = max(120, viewportSize.width - marginLeft - marginRight)
        self.textHeight = max(180, viewportSize.height - headerReserve - footerReserve - 2)
    }

    init(viewportSize: CGSize, config: ReaderTypographySnapshot) {
        self.init(
            viewportSize: viewportSize,
            marginLeft: CGFloat(config.marginLeft),
            marginRight: CGFloat(config.marginRight),
            marginTop: CGFloat(config.marginTop),
            marginBottom: CGFloat(config.marginBottom),
            showHeader: config.showHeader,
            showFooter: config.showFooter,
            showDivider: config.showHeaderFooterDivider,
            headerFooterFontSize: CGFloat(config.headerFooterFontSize)
        )
    }

    init(viewportSize: CGSize, chrome: ReaderPageChromeConfig) {
        self.init(
            viewportSize: viewportSize,
            marginLeft: chrome.marginLeft,
            marginRight: chrome.marginRight,
            marginTop: chrome.marginTop,
            marginBottom: chrome.marginBottom,
            showHeader: chrome.showHeader,
            showFooter: chrome.showFooter,
            showDivider: chrome.showHeaderFooterDivider,
            headerFooterFontSize: chrome.headerFooterFontSize
        )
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
    let showHeaderFooterDivider: Bool
    let headerFooterFontSize: Double
    let textHex: String

    init(
        fontFamilyRaw: String,
        fontWeightLevel: Int,
        fontSize: Double,
        lineSpacing: Double,
        letterSpacing: Double,
        paragraphSpacing: Double,
        marginLeft: Double,
        marginRight: Double,
        marginTop: Double,
        marginBottom: Double,
        paragraphIndentCount: Int,
        textJustified: Bool,
        titleAlignment: Int,
        titleSizeDelta: Double,
        titleTopSpacing: Double,
        titleBottomSpacing: Double,
        showHeader: Bool,
        showFooter: Bool,
        showHeaderFooterDivider: Bool = false,
        headerFooterFontSize: Double,
        textHex: String
    ) {
        self.fontFamilyRaw = fontFamilyRaw
        self.fontWeightLevel = fontWeightLevel
        self.fontSize = fontSize
        self.lineSpacing = lineSpacing
        self.letterSpacing = letterSpacing
        self.paragraphSpacing = paragraphSpacing
        self.marginLeft = marginLeft
        self.marginRight = marginRight
        self.marginTop = marginTop
        self.marginBottom = marginBottom
        self.paragraphIndentCount = paragraphIndentCount
        self.textJustified = textJustified
        self.titleAlignment = titleAlignment
        self.titleSizeDelta = titleSizeDelta
        self.titleTopSpacing = titleTopSpacing
        self.titleBottomSpacing = titleBottomSpacing
        self.showHeader = showHeader
        self.showFooter = showFooter
        self.showHeaderFooterDivider = showHeaderFooterDivider
        self.headerFooterFontSize = headerFooterFontSize
        self.textHex = textHex
    }
}

extension ReaderTypographySnapshot {
    @MainActor
    init(from settings: AppSettings, resolvedTheme: ReaderTheme? = nil) {
        self.init(
            fontFamilyRaw: settings.fontFamily.rawValue,
            fontWeightLevel: settings.fontWeightLevel,
            fontSize: settings.fontSize,
            lineSpacing: settings.lineSpacing,
            letterSpacing: settings.letterSpacing,
            paragraphSpacing: settings.paragraphSpacing,
            marginLeft: settings.marginLeft,
            marginRight: settings.marginRight,
            marginTop: settings.marginTop,
            marginBottom: settings.marginBottom,
            paragraphIndentCount: settings.paragraphIndentCount,
            textJustified: settings.textJustified,
            titleAlignment: settings.titleAlignment,
            titleSizeDelta: settings.titleSizeDelta,
            titleTopSpacing: settings.titleTopSpacing,
            titleBottomSpacing: settings.titleBottomSpacing,
            showHeader: settings.showHeader,
            showFooter: settings.showFooter,
            showHeaderFooterDivider: settings.showHeaderFooterDivider,
            headerFooterFontSize: settings.headerFooterFontSize,
            textHex: (resolvedTheme ?? settings.activeTheme).textHex
        )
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
        // 适配全尺寸 iPhone（含 iPhone 17 动态岛安全区）：viewportSize 已是安全区内部尺寸，
        // 与渲染层共享同一套 ReaderPageMetrics，确保不同页边距/分割线组合下绝不裁切末行、也不产生多余留白
        let metrics = ReaderPageMetrics(viewportSize: viewportSize, config: config)
        let containerSize = CGSize(width: metrics.textWidth, height: metrics.textHeight)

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
