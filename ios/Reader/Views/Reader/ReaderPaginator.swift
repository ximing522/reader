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
        // 按 Apple Books 紧凑规范：viewport 已位于安全区内部，页眉/页脚仅占单行且贴近安全区边缘，最大化正文占比
        self.headerTopPad = max(0, marginTop * 0.20)
        self.headerBottomGap = max(3, marginTop * 0.50)
        self.noHeaderTopPad = max(2, marginTop * 0.70)
        self.footerTopGap = max(3, marginBottom * 0.50)
        self.footerBottomPad = max(0, marginBottom * 0.20)
        self.noFooterBottomPad = max(2, marginBottom * 0.70)
        self.chromeLineHeight = ceil(max(headerFooterFontSize, 10) * 1.18)
        self.dividerSpacing = 2.5
        self.dividerThickness = 0.5

        let dividerBlock: CGFloat = showDivider ? (dividerSpacing + dividerThickness) : 0
        self.headerReserve = showHeader
            ? (headerTopPad + chromeLineHeight + dividerBlock + headerBottomGap)
            : noHeaderTopPad
        self.footerReserve = showFooter
            ? (footerTopGap + dividerBlock + chromeLineHeight + footerBottomPad)
            : noFooterBottomPad

        self.textWidth = max(120, viewportSize.width - marginLeft - marginRight)
        self.textHeight = max(180, viewportSize.height - headerReserve - footerReserve - 1)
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

/// 单个分页数据（携带每次排版生成的独立 renderToken，确保 UIPageViewController 100% 感知排版变更绝不吞掉新排版）
struct ReaderPage: Identifiable, @unchecked Sendable {
    let id: Int
    let pageIndex: Int
    let totalPages: Int
    let chapterTitle: String
    let attributedText: NSAttributedString
    let charRange: NSRange
    let renderToken: UUID
}

/// 内部行片段结构（用于精准孤行/寡行 Widow & Orphan 分页后处理）
private struct LayoutLineFragment {
    let charRange: NSRange
    let rect: CGRect
    let usedRect: CGRect
    let paragraphId: Int
    let isTitle: Bool
}

/// 原生 TextKit 后台异步精准排版分页器（含出版级孤行/寡行控制与章末平衡）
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
        let metrics = ReaderPageMetrics(viewportSize: viewportSize, config: config)
        let pageMaxHeight = metrics.textHeight

        let family = ReaderFontFamily(rawValue: config.fontFamilyRaw) ?? .system
        let textColor = UIColor(hex: config.textHex)
        let titleFont = family.uiFont(size: CGFloat(config.fontSize + config.titleSizeDelta), weight: .bold)
        let bodyFont = family.uiFont(size: CGFloat(config.fontSize), weightLevel: config.fontWeightLevel)

        let titlePara = NSMutableParagraphStyle()
        titlePara.lineSpacing = 4
        titlePara.paragraphSpacingBefore = CGFloat(config.titleTopSpacing)
        titlePara.paragraphSpacing = CGFloat(config.titleBottomSpacing)
        titlePara.alignment = config.titleAlignment == 1 ? .center : .left

        let bodyPara = NSMutableParagraphStyle()
        bodyPara.lineSpacing = CGFloat(config.lineSpacing)
        bodyPara.paragraphSpacing = CGFloat(config.paragraphSpacing)
        bodyPara.alignment = config.textJustified ? .justified : .left
        bodyPara.lineBreakMode = .byWordWrapping

        let fullAttr = NSMutableAttributedString()
        var titleCharEnd = 0
        if config.titleAlignment != 2 && !chapterTitle.isEmpty {
            let titleStr = chapterTitle + "\n"
            fullAttr.append(NSAttributedString(
                string: titleStr,
                attributes: [
                    .font: titleFont,
                    .foregroundColor: textColor,
                    .paragraphStyle: titlePara,
                    .kern: CGFloat(config.letterSpacing * 0.5)
                ]
            ))
            titleCharEnd = fullAttr.length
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

        // 单容器完整行布局，提取每一可视化行的精确坐标与段落归属
        let measureContainer = NSTextContainer(size: CGSize(width: metrics.textWidth, height: CGFloat.greatestFiniteMagnitude))
        measureContainer.lineFragmentPadding = 0
        layoutManager.addTextContainer(measureContainer)
        layoutManager.ensureLayout(for: measureContainer)

        let totalGlyphs = layoutManager.numberOfGlyphs
        let nsStr = fullAttr.string as NSString
        var lines: [LayoutLineFragment] = []
        lines.reserveCapacity(max(32, nsStr.length / 18))

        if totalGlyphs > 0 {
            var currentParaId = 0
            layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: totalGlyphs)) { rect, usedRect, _, glyphRange, _ in
                let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
                guard charRange.length > 0 else { return }
                let isTitle = titleCharEnd > 0 && charRange.location < titleCharEnd
                lines.append(LayoutLineFragment(
                    charRange: charRange,
                    rect: rect,
                    usedRect: usedRect,
                    paragraphId: currentParaId,
                    isTitle: isTitle
                ))
                let lastIdx = NSMaxRange(charRange) - 1
                if lastIdx >= 0 && lastIdx < nsStr.length && nsStr.character(at: lastIdx) == 0x0A {
                    currentParaId += 1
                }
            }
        }

        // 计算行区间 [start ..< end] 在 UITextView 中的实际渲染高度（不含页尾多余段距）
        func sliceHeight(_ start: Int, _ end: Int) -> CGFloat {
            guard end > start else { return 0 }
            let originY: CGFloat = (start == 0) ? 0 : lines[start].rect.minY
            let last = lines[end - 1]
            let visualBottom = last.rect.minY + max(last.usedRect.maxY - last.rect.minY, last.usedRect.height)
            return max(0, visualBottom - originY)
        }

        // 统计同一段落连续行数
        func paraLinesBefore(_ split: Int, downTo lowerBound: Int) -> Int {
            guard split > lowerBound else { return 0 }
            let pid = lines[split - 1].paragraphId
            var count = 0
            var i = split - 1
            while i >= lowerBound && lines[i].paragraphId == pid {
                count += 1
                i -= 1
            }
            return count
        }

        func paraLinesFrom(_ split: Int) -> Int {
            guard split < lines.count else { return 0 }
            let pid = lines[split].paragraphId
            var count = 0
            var i = split
            while i < lines.count && lines[i].paragraphId == pid {
                count += 1
                i += 1
            }
            return count
        }

        // 逐页切片 + 孤行/寡行（Widow & Orphan）后处理：
        // 段落跨页时，页首与页尾均至少保留 2 行，杜绝“页首只剩段尾一行（如‘沉沉睡去。’）”与“页尾只剩段首一行”
        var pageLineRanges: [Range<Int>] = []
        var cursor = 0
        let totalLines = lines.count

        while cursor < totalLines && pageLineRanges.count < 400 {
            var end = cursor + 1
            while end < totalLines && sliceHeight(cursor, end + 1) <= pageMaxHeight {
                end += 1
            }

            if end < totalLines {
                let prevLine = lines[end - 1]
                let nextLine = lines[end]

                // 避免章节标题孤悬在页底
                if prevLine.isTitle && !nextLine.isTitle && (end - cursor) >= 2 {
                    var titleStart = end - 1
                    while titleStart > cursor && lines[titleStart - 1].isTitle {
                        titleStart -= 1
                    }
                    if titleStart > cursor {
                        end = titleStart
                    }
                } else if prevLine.paragraphId == nextLine.paragraphId {
                    let prevParaCount = paraLinesBefore(end, downTo: cursor)
                    let nextParaCount = paraLinesFrom(end)

                    if prevParaCount == 1 && (end - cursor) >= 2 {
                        // 页尾孤行（Orphan）：将段首孤行下移至下一页，使段落从下一页完整起排
                        end -= 1
                    } else if nextParaCount == 1 {
                        // 页首孤行（Widow，如段末“沉沉睡去。”独自落到下一页首行）
                        if prevParaCount >= 3 && (end - cursor) >= 2 {
                            // 从当前页末下移 1 行至下一页：本页保留 >=2 行，下一页页首 >=2 行
                            end -= 1
                        } else if prevParaCount == 2 && (end - cursor) >= 4 {
                            // 3 行短段落（2+1）：整段下移至下一页（0+3），双向零孤行
                            end -= 2
                        }
                    }
                }
            }

            if end <= cursor { end = cursor + 1 }
            pageLineRanges.append(cursor..<end)
            cursor = end
        }

        // 章末稀疏尾页均衡：若末页仅剩 1~2 行（且高度不足满页 14%），在满足不制造新孤行的前提下从倒数第二页匀下 1~2 行，避免章末留大片空白
        if pageLineRanges.count >= 2 {
            let lastIdx = pageLineRanges.count - 1
            let prevRange = pageLineRanges[lastIdx - 1]
            let lastRange = pageLineRanges[lastIdx]
            let lastLineCount = lastRange.count
            let lastHeight = sliceHeight(lastRange.lowerBound, lastRange.upperBound)

            if lastLineCount <= 2 && lastHeight < pageMaxHeight * 0.14 && prevRange.count >= 6 {
                let split = prevRange.upperBound
                let tailParaCount = paraLinesBefore(split, downTo: prevRange.lowerBound)
                var shift = 0
                if lines[split - 1].paragraphId == lines[split].paragraphId {
                    if tailParaCount >= 4 {
                        shift = 2
                    } else if tailParaCount == 3 {
                        shift = 1
                    }
                } else {
                    if tailParaCount == 1 || tailParaCount == 2 {
                        shift = tailParaCount
                    } else if tailParaCount >= 4 {
                        shift = 2
                    }
                }
                if shift > 0 && prevRange.count - shift >= 4 {
                    let newSplit = split - shift
                    if sliceHeight(newSplit, lastRange.upperBound) <= pageMaxHeight {
                        pageLineRanges[lastIdx - 1] = prevRange.lowerBound..<newSplit
                        pageLineRanges[lastIdx] = newSplit..<lastRange.upperBound
                    }
                }
            }
        }

        var rawPages: [(NSAttributedString, NSRange)] = []
        rawPages.reserveCapacity(pageLineRanges.count)
        for lineRange in pageLineRanges {
            let startChar = lines[lineRange.lowerBound].charRange.location
            let endChar = NSMaxRange(lines[lineRange.upperBound - 1].charRange)
            let fullRange = NSRange(location: startChar, length: max(0, endChar - startChar))
            guard fullRange.length > 0 else { continue }

            // 裁去页末多余的单个换行符，防止 UITextView 在末行下方多留一行空白；charRange 仍完整覆盖全部字符偏移
            var displayLength = fullRange.length
            if displayLength > 1 && nsStr.character(at: startChar + displayLength - 1) == 0x0A {
                displayLength -= 1
            }
            let displayRange = NSRange(location: startChar, length: displayLength)
            let subAttr = fullAttr.attributedSubstring(from: displayRange)
            rawPages.append((subAttr, fullRange))
        }

        if rawPages.isEmpty {
            let fallback = NSAttributedString(
                string: chapterTitle + "\n\n本章暂无正文内容",
                attributes: [.font: bodyFont, .foregroundColor: textColor]
            )
            rawPages.append((fallback, NSRange(location: 0, length: fallback.length)))
        }

        let renderToken = UUID()
        let total = rawPages.count
        return rawPages.enumerated().map { idx, item in
            ReaderPage(
                id: idx,
                pageIndex: idx,
                totalPages: total,
                chapterTitle: chapterTitle,
                attributedText: item.0,
                charRange: item.1,
                renderToken: renderToken
            )
        }
    }
}
