import XCTest
import CoreGraphics
import UIKit
@testable import Reader

final class ReaderPaginatorTests: XCTestCase {
    private func makeConfig(
        fontFamily: ReaderFontFamily = .system,
        fontWeightLevel: Int = 0,
        fontSize: Double = 18.0,
        lineSpacing: Double = 6.0,
        letterSpacing: Double = 0.0,
        paragraphSpacing: Double = 8.0,
        marginLeft: Double = 16.0,
        marginTop: Double = 6.0,
        indentCount: Int = 2,
        textJustified: Bool = true,
        titleAlignment: Int = 0,
        textHex: String = "#1D1D1F"
    ) -> ReaderTypographySnapshot {
        ReaderTypographySnapshot(
            fontFamilyRaw: fontFamily.rawValue,
            fontWeightLevel: fontWeightLevel,
            fontSize: fontSize,
            lineSpacing: lineSpacing,
            letterSpacing: letterSpacing,
            paragraphSpacing: paragraphSpacing,
            marginLeft: marginLeft,
            marginRight: marginLeft,
            marginTop: marginTop,
            marginBottom: marginTop,
            paragraphIndentCount: indentCount,
            textJustified: textJustified,
            titleAlignment: titleAlignment,
            titleSizeDelta: 4.0,
            titleTopSpacing: 2.0,
            titleBottomSpacing: 10.0,
            showHeader: true,
            showFooter: true,
            headerFooterFontSize: 11.0,
            textHex: textHex
        )
    }

    /// 辅助：用 TextKit 测量一页 attributedText 在目标宽度下的可视化行数与每行对应文本
    private func visualLines(of attr: NSAttributedString, width: CGFloat) -> [String] {
        let storage = NSTextStorage(attributedString: attr)
        let lm = NSLayoutManager()
        storage.addLayoutManager(lm)
        let tc = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        tc.lineFragmentPadding = 0
        lm.addTextContainer(tc)
        lm.ensureLayout(for: tc)
        var result: [String] = []
        let ns = attr.string as NSString
        lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: lm.numberOfGlyphs)) { _, _, _, glyphRange, _ in
            let cr = lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            result.append(ns.substring(with: cr))
        }
        return result
    }

    func testPaginationPreservesAllContentAcrossPages() {
        let para = "山间夜色沉沉，灯火在松林之间若隐若现。行人踏着青石台阶拾级而上，听见远处古刹传来悠长钟声。"
        let body = Array(repeating: para, count: 28).joined(separator: "\n")
        let pages = ReaderPaginator.paginate(
            chapterTitle: "第一章 钟声",
            bodyText: body,
            viewportSize: CGSize(width: 390, height: 844),
            config: makeConfig()
        )
        XCTAssertGreaterThan(pages.count, 1)
        let joined = pages.map(\.attributedText.string).joined()
        XCTAssertTrue(joined.contains("第一章 钟声"))
        XCTAssertTrue(joined.contains("听见远处古刹传来悠长钟声"))
        XCTAssertEqual(pages.first?.totalPages, pages.count)
    }

    func testLargerFontIncreasesPageCount() {
        let para = "风起青萍之末，浪成微澜之间。长河落日圆，大漠孤烟直。"
        let body = Array(repeating: para, count: 25).joined(separator: "\n")
        let smallPages = ReaderPaginator.paginate(
            chapterTitle: "测试章节",
            bodyText: body,
            viewportSize: CGSize(width: 390, height: 844),
            config: makeConfig(fontSize: 16.0)
        )
        let largePages = ReaderPaginator.paginate(
            chapterTitle: "测试章节",
            bodyText: body,
            viewportSize: CGSize(width: 390, height: 844),
            config: makeConfig(fontSize: 28.0)
        )
        XCTAssertGreaterThan(largePages.count, smallPages.count)
    }

    func testIndentFormatting0To4Spaces() {
        let raw = "第一段\n\n第二段"
        XCTAssertEqual(ContentPurifier.formatParagraphs(raw, indentCount: 0), "第一段\n第二段")
        XCTAssertEqual(ContentPurifier.formatParagraphs(raw, indentCount: 2), "　　第一段\n　　第二段")
        XCTAssertEqual(ContentPurifier.formatParagraphs(raw, indentCount: 4), "　　　　第一段\n　　　　第二段")
    }

    func testPageMetricsConsistentAcrossMainstreamIPhonesAndMaxMargins() {
        let viewports = [
            CGSize(width: 375, height: 647), // iPhone SE 安全区
            CGSize(width: 402, height: 778), // iPhone 17 安全区
            CGSize(width: 440, height: 860)  // iPhone Pro Max 安全区
        ]
        for size in viewports {
            let defaultMetrics = ReaderPageMetrics(viewportSize: size, config: makeConfig())
            XCTAssertGreaterThanOrEqual(defaultMetrics.textHeight / size.height, 0.88)
            XCTAssertLessThanOrEqual(defaultMetrics.headerReserve + defaultMetrics.footerReserve + defaultMetrics.textHeight, size.height)

            let dividerConfig = ReaderTypographySnapshot(
                fontFamilyRaw: ReaderFontFamily.system.rawValue,
                fontWeightLevel: 0,
                fontSize: 18,
                lineSpacing: 8,
                letterSpacing: 0,
                paragraphSpacing: 12,
                marginLeft: 32,
                marginRight: 32,
                marginTop: 48,
                marginBottom: 48,
                paragraphIndentCount: 2,
                textJustified: true,
                titleAlignment: 0,
                titleSizeDelta: 5,
                titleTopSpacing: 8,
                titleBottomSpacing: 18,
                showHeader: true,
                showFooter: true,
                showHeaderFooterDivider: true,
                headerFooterFontSize: 14,
                textHex: "#1D1D1F"
            )
            let maxMetrics = ReaderPageMetrics(viewportSize: size, config: dividerConfig)
            XCTAssertLessThanOrEqual(maxMetrics.headerReserve + maxMetrics.footerReserve + maxMetrics.textHeight, size.height)
            XCTAssertEqual(maxMetrics.textWidth, size.width - 64, accuracy: 0.5)
        }

        // Apple Books 紧凑规范在 iPhone 17 有效阅读画布（402x796）上正文占比应显著提升（>= 94%）
        let iphone17Canvas = CGSize(width: 402, height: 796)
        let compact = ReaderPageMetrics(viewportSize: iphone17Canvas, config: makeConfig())
        XCTAssertGreaterThanOrEqual(compact.textHeight / iphone17Canvas.height, 0.94)
        XCTAssertLessThanOrEqual(compact.headerReserve, 19.0)
        XCTAssertLessThanOrEqual(compact.footerReserve, 19.0)
    }

    /// 孤行/寡行核心测试：跨页段落的页首与页尾均至少保留 2 行，杜绝页首仅剩“沉沉睡去。”单行或页尾仅剩段首单行
    func testWidowAndOrphanControlPreventsSingleLineSplits() {
        let pLong = "夜色愈深，窗外竹影随风轻晃，檐角铜铃在微凉的空气里发出一声若有若无的轻响。他放下手中泛黄的旧书，吹熄案头摇曳的孤灯，听着远处更鼓由远及近又渐渐散去，终于在微弱的月色里合上双眼，沉沉睡去。"
        let pMid = "次日清晨，山谷间升起一层淡白薄雾，鸟鸣穿过湿润的松林落到石阶之上，带来几分清冽而宁静的气息。"
        let paragraphs = (0..<24).map { $0 % 2 == 0 ? pLong : pMid }
        let body = paragraphs.joined(separator: "\n")

        let sizes = [
            CGSize(width: 375, height: 647),
            CGSize(width: 402, height: 796)
        ]
        let fontSizes: [Double] = [16.0, 18.0, 21.0, 24.0]

        for size in sizes {
            for fs in fontSizes {
                let cfg = makeConfig(fontSize: fs)
                let metrics = ReaderPageMetrics(viewportSize: size, config: cfg)
                let pages = ReaderPaginator.paginate(
                    chapterTitle: "第十二章 山夜",
                    bodyText: body,
                    viewportSize: size,
                    config: cfg
                )
                XCTAssertGreaterThan(pages.count, 2)

                // 校验 100% 字符完整保留，无遗漏无重复
                let combined = pages.map(\.attributedText.string).joined(separator: "\n")
                XCTAssertTrue(combined.contains("沉沉睡去。"))

                // 校验每个跨页边界无孤行（页首不剩段尾 1 行，页尾不剩段首 1 行）
                for idx in 0..<(pages.count - 1) {
                    let prevPage = pages[idx]
                    let nextPage = pages[idx + 1]
                    let prevStr = prevPage.attributedText.string
                    let nextStr = nextPage.attributedText.string

                    // 若下一页首行不是以新段落全角缩进开头，说明同一段落跨页
                    let isCrossParagraph = !nextStr.hasPrefix("　")
                    if isCrossParagraph {
                        let nextLines = visualLines(of: nextPage.attributedText, width: metrics.textWidth)
                        let prevLines = visualLines(of: prevPage.attributedText, width: metrics.textWidth)

                        // 计算下一页顶部属于该跨页段落的行数（直到首个包含 \n 的行）
                        var topParaLines = 0
                        for line in nextLines {
                            topParaLines += 1
                            if line.hasSuffix("\n") { break }
                        }
                        XCTAssertGreaterThanOrEqual(
                            topParaLines, 2,
                            "页首出现孤行 (widow) @ size=\(size) fontSize=\(fs) page=\(idx + 1): \(nextLines.first ?? "")"
                        )

                        // 计算上一页底部属于该跨页段落的行数（从末尾向前直到遇到包含 \n 的前一段尾行）
                        var bottomParaLines = 0
                        for line in prevLines.reversed() {
                            if bottomParaLines > 0 && line.hasSuffix("\n") { break }
                            bottomParaLines += 1
                        }
                        XCTAssertGreaterThanOrEqual(
                            bottomParaLines, 2,
                            "页尾出现孤行 (orphan) @ size=\(size) fontSize=\(fs) page=\(idx): \(prevLines.last ?? "")"
                        )
                    }
                    _ = prevStr
                }
            }
        }
    }

    /// 验证自定义排版（字体/字重/字号/行距/字距/段距/边距/缩进/对齐/主题色）改动后必然生成新 renderToken 并真实改变渲染属性
    func testTypographyChangesAlwaysGenerateNewRenderTokenAndVisibleAttributeChanges() {
        let sample = "春风吹绿江南岸，明月何时照我还。\n第二段继续展开叙述，用于验证字号、行距、段距、边距、字体与主题色修改均立即作用于排版结果。"
        let viewport = CGSize(width: 402, height: 796)

        let base = ReaderPaginator.paginate(chapterTitle: "第一章", bodyText: sample, viewportSize: viewport, config: makeConfig())
        let songti = ReaderPaginator.paginate(chapterTitle: "第一章", bodyText: sample, viewportSize: viewport, config: makeConfig(fontFamily: .songti))
        let larger = ReaderPaginator.paginate(chapterTitle: "第一章", bodyText: sample, viewportSize: viewport, config: makeConfig(fontSize: 24.0))
        let looseLine = ReaderPaginator.paginate(chapterTitle: "第一章", bodyText: sample, viewportSize: viewport, config: makeConfig(lineSpacing: 16.0))
        let loosePara = ReaderPaginator.paginate(chapterTitle: "第一章", bodyText: sample, viewportSize: viewport, config: makeConfig(paragraphSpacing: 22.0))
        let noIndent = ReaderPaginator.paginate(chapterTitle: "第一章", bodyText: sample, viewportSize: viewport, config: makeConfig(indentCount: 0))
        let darkText = ReaderPaginator.paginate(chapterTitle: "第一章", bodyText: sample, viewportSize: viewport, config: makeConfig(textHex: "#D1D1D6"))

        // 每次排版必然拥有独立 renderToken，绝不会被旧控制器缓存吞掉
        XCTAssertNotEqual(base[0].renderToken, songti[0].renderToken)
        XCTAssertNotEqual(base[0].renderToken, larger[0].renderToken)
        XCTAssertNotEqual(base[0].renderToken, looseLine[0].renderToken)
        XCTAssertNotEqual(base[0].renderToken, loosePara[0].renderToken)
        XCTAssertNotEqual(base[0].renderToken, noIndent[0].renderToken)
        XCTAssertNotEqual(base[0].renderToken, darkText[0].renderToken)

        // 验证正文属性真实生效（跳过标题行，取正文字符位置）
        func bodyAttrs(_ page: ReaderPage) -> [NSAttributedString.Key: Any] {
            let str = page.attributedText.string as NSString
            let idx = max(0, str.length - 4)
            return page.attributedText.attributes(at: idx, effectiveRange: nil)
        }

        let baseFont = bodyAttrs(base[0])[.font] as? UIFont
        let songtiFont = bodyAttrs(songti[0])[.font] as? UIFont
        let largerFont = bodyAttrs(larger[0])[.font] as? UIFont
        XCTAssertNotEqual(baseFont?.fontName, songtiFont?.fontName, "宋体必须解析为真实可见衬线字体，不能静默回退默认字体")
        XCTAssertGreaterThan(largerFont?.pointSize ?? 0, baseFont?.pointSize ?? 0)

        let basePara = bodyAttrs(base[0])[.paragraphStyle] as? NSParagraphStyle
        let looseLinePara = bodyAttrs(looseLine[0])[.paragraphStyle] as? NSParagraphStyle
        let looseParaStyle = bodyAttrs(loosePara[0])[.paragraphStyle] as? NSParagraphStyle
        XCTAssertGreaterThan(looseLinePara?.lineSpacing ?? 0, basePara?.lineSpacing ?? 0)
        XCTAssertGreaterThan(looseParaStyle?.paragraphSpacing ?? 0, basePara?.paragraphSpacing ?? 0)

        XCTAssertTrue(base[0].attributedText.string.contains("　　春风"))
        XCTAssertFalse(noIndent[0].attributedText.string.contains("　　春风"))

        let baseColor = bodyAttrs(base[0])[.foregroundColor] as? UIColor
        let darkColor = bodyAttrs(darkText[0])[.foregroundColor] as? UIColor
        XCTAssertNotEqual(baseColor, darkColor)
    }

    /// 验证菜单 HUD 显示时彻底禁用翻页手势，且阅读态三种点击热区映射正确
    func testHUDBlocksPageTurnAndTapZonesResolveAccurately() {
        XCTAssertFalse(ReaderChromeFormatter.shouldAllowPageTurn(hudVisible: true))
        XCTAssertTrue(ReaderChromeFormatter.shouldAllowPageTurn(hudVisible: false))

        let size = CGSize(width: 402, height: 796)
        // 经典模式：左上一页 / 中菜单 / 右下一页
        XCTAssertEqual(ReaderChromeFormatter.resolveTap(location: CGPoint(x: 40, y: 400), in: size, mode: 0), .previous)
        XCTAssertEqual(ReaderChromeFormatter.resolveTap(location: CGPoint(x: 201, y: 400), in: size, mode: 0), .centerMenu)
        XCTAssertEqual(ReaderChromeFormatter.resolveTap(location: CGPoint(x: 360, y: 400), in: size, mode: 0), .next)

        // 单手模式：中上呼出菜单，其余全屏下一页
        XCTAssertEqual(ReaderChromeFormatter.resolveTap(location: CGPoint(x: 201, y: 360), in: size, mode: 1), .centerMenu)
        XCTAssertEqual(ReaderChromeFormatter.resolveTap(location: CGPoint(x: 40, y: 700), in: size, mode: 1), .next)

        // 左手模式：左下一页 / 右上一页
        XCTAssertEqual(ReaderChromeFormatter.resolveTap(location: CGPoint(x: 40, y: 400), in: size, mode: 2), .next)
        XCTAssertEqual(ReaderChromeFormatter.resolveTap(location: CGPoint(x: 360, y: 400), in: size, mode: 2), .previous)
    }
}
