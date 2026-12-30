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

/// 原生 TextKit 精准排版分页器（根据字体、字号、行距、段距、边距与屏幕尺寸精准切分每一页）
enum ReaderPaginator {
    static func paginate(
        chapterTitle: String,
        bodyText: String,
        viewportSize: CGSize,
        settings: AppSettings
    ) -> [ReaderPage] {
        let horizontalInset = CGFloat(settings.horizontalMargin)
        let textWidth = max(120, viewportSize.width - horizontalInset * 2)
        // 预留顶部状态栏标题与底部页码进度条空间
        let textHeight = max(160, viewportSize.height - 96)
        let containerSize = CGSize(width: textWidth, height: textHeight)

        let theme = settings.activeTheme
        let textColor = theme.uiTextColor

        let titleFont = settings.fontFamily.uiFont(size: CGFloat(settings.fontSize + 4), weight: .bold)
        let bodyFont = settings.fontFamily.uiFont(size: CGFloat(settings.fontSize), weight: .regular)

        let titlePara = NSMutableParagraphStyle()
        titlePara.lineSpacing = 6
        titlePara.paragraphSpacing = CGFloat(settings.paragraphSpacing + 10)

        let bodyPara = NSMutableParagraphStyle()
        bodyPara.lineSpacing = CGFloat(settings.lineSpacing)
        bodyPara.paragraphSpacing = CGFloat(settings.paragraphSpacing)
        bodyPara.alignment = .justified
        bodyPara.lineBreakMode = .byWordWrapping

        let fullAttr = NSMutableAttributedString()
        fullAttr.append(NSAttributedString(
            string: chapterTitle + "\n",
            attributes: [
                .font: titleFont,
                .foregroundColor: textColor,
                .paragraphStyle: titlePara
            ]
        ))

        let formattedBody = ContentPurifier.formatParagraphs(bodyText, indent: settings.indentParagraph)
        fullAttr.append(NSAttributedString(
            string: formattedBody.isEmpty ? "本章暂无正文内容" : formattedBody,
            attributes: [
                .font: bodyFont,
                .foregroundColor: textColor,
                .paragraphStyle: bodyPara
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

            // 防止异常超长章节卡死
            if rawPages.count >= 400 { break }
        }

        if rawPages.isEmpty {
            let fallback = NSAttributedString(string: chapterTitle + "\n\n本章暂无正文内容", attributes: [.font: bodyFont, .foregroundColor: textColor])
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
