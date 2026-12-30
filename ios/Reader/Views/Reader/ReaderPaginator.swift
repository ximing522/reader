import UIKit

/// 单个分页数据
struct ReaderPage: Identifiable {
    let id: Int
    let pageIndex: Int
    let totalPages: Int
    let chapterTitle: String
    let attributedText: NSAttributedString
    let charRange: NSRange
}

/// 原生 TextKit 精准排版分页器（完整支持字号、字体族、字重、行距、字距、段距、上下左右页边距、首行缩进、对齐与标题样式）
enum ReaderPaginator {
    static func buildAttributedChapter(
        chapterTitle: String,
        bodyText: String,
        settings: AppSettings
    ) -> NSAttributedString {
        let theme = settings.activeTheme
        let textColor = theme.uiTextColor

        let titleFont = settings.fontFamily.uiFont(size: CGFloat(settings.fontSize + 5), weight: .bold)
        let bodyFont = settings.fontFamily.uiFont(size: CGFloat(settings.fontSize), weightLevel: settings.fontWeightLevel)

        let titlePara = NSMutableParagraphStyle()
        titlePara.lineSpacing = 6
        titlePara.paragraphSpacing = CGFloat(settings.paragraphSpacing + 14)
        titlePara.alignment = settings.titleAlignment == 1 ? .center : .left

        let bodyPara = NSMutableParagraphStyle()
        bodyPara.lineSpacing = CGFloat(settings.lineSpacing)
        bodyPara.paragraphSpacing = CGFloat(settings.paragraphSpacing)
        bodyPara.alignment = settings.textJustified ? .justified : .left
        bodyPara.lineBreakMode = .byWordWrapping

        let fullAttr = NSMutableAttributedString()
        if settings.titleAlignment != 2 && !chapterTitle.isEmpty {
            fullAttr.append(NSAttributedString(
                string: chapterTitle + "\n",
                attributes: [
                    .font: titleFont,
                    .foregroundColor: textColor,
                    .paragraphStyle: titlePara,
                    .kern: CGFloat(settings.letterSpacing * 0.5)
                ]
            ))
        }

        let formattedBody = ContentPurifier.formatParagraphs(bodyText, indent: settings.indentParagraph)
        fullAttr.append(NSAttributedString(
            string: formattedBody.isEmpty ? "本章暂无正文内容" : formattedBody,
            attributes: [
                .font: bodyFont,
                .foregroundColor: textColor,
                .paragraphStyle: bodyPara,
                .kern: CGFloat(settings.letterSpacing)
            ]
        ))
        return fullAttr
    }

    static func paginate(
        chapterTitle: String,
        bodyText: String,
        viewportSize: CGSize,
        settings: AppSettings
    ) -> [ReaderPage] {
        let horizontalInset = CGFloat(settings.horizontalMargin)
        let verticalInset = CGFloat(settings.verticalMargin)
        let textWidth = max(120, viewportSize.width - horizontalInset * 2)
        // 预留顶部眉题、底部页码与上下页边距
        let textHeight = max(160, viewportSize.height - 96 - verticalInset * 2)
        let containerSize = CGSize(width: textWidth, height: textHeight)

        let fullAttr = buildAttributedChapter(chapterTitle: chapterTitle, bodyText: bodyText, settings: settings)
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
                attributes: [
                    .font: settings.fontFamily.uiFont(size: CGFloat(settings.fontSize), weightLevel: settings.fontWeightLevel),
                    .foregroundColor: settings.activeTheme.uiTextColor
                ]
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
