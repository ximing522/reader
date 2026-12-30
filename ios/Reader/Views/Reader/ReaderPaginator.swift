import UIKit

/// 跨线程安全的排版参数快照（供后台线程执行 TextKit 分页，绝不阻塞主线程）
struct ReaderTypographySnapshot: Sendable, Hashable {
    let fontFamilyRaw: String
    let fontWeightLevel: Int
    let fontSize: Double
    let lineSpacing: Double
    let letterSpacing: Double
    let paragraphSpacing: Double
    let horizontalMargin: Double
    let verticalMargin: Double
    let indentParagraph: Bool
    let textJustified: Bool
    let titleAlignment: Int
    let textHex: String

    @MainActor
    init(from settings: AppSettings) {
        self.fontFamilyRaw = settings.fontFamily.rawValue
        self.fontWeightLevel = settings.fontWeightLevel
        self.fontSize = settings.fontSize
        self.lineSpacing = settings.lineSpacing
        self.letterSpacing = settings.letterSpacing
        self.paragraphSpacing = settings.paragraphSpacing
        self.horizontalMargin = settings.horizontalMargin
        self.verticalMargin = settings.verticalMargin
        self.indentParagraph = settings.indentParagraph
        self.textJustified = settings.textJustified
        self.titleAlignment = settings.titleAlignment
        self.textHex = settings.activeTheme.textHex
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
        let horizontalInset = CGFloat(config.horizontalMargin)
        let verticalInset = CGFloat(config.verticalMargin)
        let textWidth = max(120, viewportSize.width - horizontalInset * 2)
        let textHeight = max(160, viewportSize.height - 96 - verticalInset * 2)
        let containerSize = CGSize(width: textWidth, height: textHeight)

        let family = ReaderFontFamily(rawValue: config.fontFamilyRaw) ?? .system
        let textColor = UIColor(hex: config.textHex)
        let titleFont = family.uiFont(size: CGFloat(config.fontSize + 5), weight: .bold)
        let bodyFont = family.uiFont(size: CGFloat(config.fontSize), weightLevel: config.fontWeightLevel)

        let titlePara = NSMutableParagraphStyle()
        titlePara.lineSpacing = 6
        titlePara.paragraphSpacing = CGFloat(config.paragraphSpacing + 14)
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

        let formattedBody = ContentPurifier.formatParagraphs(bodyText, indent: config.indentParagraph)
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
