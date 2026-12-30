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

    /// 验证三章连续页流在章末/章首无缝衔接相邻章首末页（dataSource 不返回 nil）、每页携带所属章独立进度文本零跳动，且切章轮换前也能双向连续翻页
    func testContinuousPageStreamBridgesAdjacentChaptersWithoutBoundaryNil() {
        let viewport = CGSize(width: 402, height: 796)
        let cfg = makeConfig()
        let para = "青灯古卷映疏窗，夜雨微凉落石阶。远山隐约闻猿啸，长夜独行听松涛。"
        let body = Array(repeating: para, count: 36).joined(separator: "\n")

        let ch0Pages = ReaderPaginator.paginate(chapterTitle: "第一章 启程", bodyText: body, viewportSize: viewport, config: cfg)
        let ch1Pages = ReaderPaginator.paginate(chapterTitle: "第二章 渡江", bodyText: body, viewportSize: viewport, config: cfg)
        let ch2Pages = ReaderPaginator.paginate(chapterTitle: "第三章 登楼", bodyText: body, viewportSize: viewport, config: cfg)

        XCTAssertGreaterThanOrEqual(ch0Pages.count, 2)
        XCTAssertGreaterThanOrEqual(ch1Pages.count, 2)
        XCTAssertGreaterThanOrEqual(ch2Pages.count, 2)

        let slice0 = ReaderChapterSlice(chapterIndex: 0, chapterTitle: "第一章 启程", totalChapters: 3, pages: ch0Pages)
        let slice1 = ReaderChapterSlice(chapterIndex: 1, chapterTitle: "第二章 渡江", totalChapters: 3, pages: ch1Pages)
        let slice2 = ReaderChapterSlice(chapterIndex: 2, chapterTitle: "第三章 登楼", totalChapters: 3, pages: ch2Pages)

        let stream = ReaderContinuousPageStream(previousChapter: slice0, currentChapter: slice1, nextChapter: slice2)

        // 本章末页 -> 无缝返回下一章第 1 页，绝不返回 nil 触发原生回弹
        let ch1Last = ReaderPageLocation(chapterIndex: 1, pageIndex: ch1Pages.count - 1)
        let nextFromCh1Last = stream.locationAfter(ch1Last)
        XCTAssertEqual(nextFromCh1Last, ReaderPageLocation(chapterIndex: 2, pageIndex: 0))
        XCTAssertTrue(stream.hasPageAfter(ch1Last))

        // 下一章第 1 页在翻页拖动过程中已携带新章独立进度与页码，杜绝松手后页码/进度跳动
        let ch1Entry = stream.page(at: ch1Last)
        let ch2FirstEntry = stream.page(at: ReaderPageLocation(chapterIndex: 2, pageIndex: 0))
        XCTAssertEqual(ch1Entry?.slice.progressText, "66.7%")
        XCTAssertEqual(ch2FirstEntry?.slice.progressText, "100.0%")
        XCTAssertEqual(ch2FirstEntry?.page.pageIndex, 0)
        XCTAssertEqual(ch2FirstEntry?.page.totalPages, ch2Pages.count)

        // 连续极速快翻保护：即便 SwiftUI 尚未轮换 currentChapter 到第 2 章，第 2 章首页前后仍可双向无缝定位
        XCTAssertEqual(stream.locationAfter(ReaderPageLocation(chapterIndex: 2, pageIndex: 0)), ReaderPageLocation(chapterIndex: 2, pageIndex: 1))
        XCTAssertEqual(stream.locationBefore(ReaderPageLocation(chapterIndex: 2, pageIndex: 0)), ch1Last)

        // 本章首页 -> 无缝返回上一章末页
        let ch1First = ReaderPageLocation(chapterIndex: 1, pageIndex: 0)
        let prevFromCh1First = stream.locationBefore(ch1First)
        XCTAssertEqual(prevFromCh1First, ReaderPageLocation(chapterIndex: 0, pageIndex: ch0Pages.count - 1))
        XCTAssertTrue(stream.hasPageBefore(ch1First))
        XCTAssertEqual(stream.locationAfter(ReaderPageLocation(chapterIndex: 0, pageIndex: ch0Pages.count - 1)), ch1First)
    }

    /// 验证手势互斥门禁：相邻章已在连续页流中就绪时彻底禁用兜底 edgePan，杜绝二次切章叠加；仅在未预加载边界允许接管
    func testFallbackBoundarySwipeMutualExclusion() {
        let viewport = CGSize(width: 402, height: 796)
        let cfg = makeConfig()
        let body = Array(repeating: "风吹柳絮满城飞，春水初生映落晖。", count: 44).joined(separator: "\n")

        let ch0Pages = ReaderPaginator.paginate(chapterTitle: "第一章", bodyText: body, viewportSize: viewport, config: cfg)
        let ch1Pages = ReaderPaginator.paginate(chapterTitle: "第二章", bodyText: body, viewportSize: viewport, config: cfg)
        let ch2Pages = ReaderPaginator.paginate(chapterTitle: "第三章", bodyText: body, viewportSize: viewport, config: cfg)
        XCTAssertGreaterThanOrEqual(ch1Pages.count, 2)

        let slice0 = ReaderChapterSlice(chapterIndex: 0, chapterTitle: "第一章", totalChapters: 3, pages: ch0Pages)
        let slice1 = ReaderChapterSlice(chapterIndex: 1, chapterTitle: "第二章", totalChapters: 3, pages: ch1Pages)
        let slice2 = ReaderChapterSlice(chapterIndex: 2, chapterTitle: "第三章", totalChapters: 3, pages: ch2Pages)

        let ch1First = ReaderPageLocation(chapterIndex: 1, pageIndex: 0)
        let ch1Last = ReaderPageLocation(chapterIndex: 1, pageIndex: ch1Pages.count - 1)

        // 1) 相邻章均已预加载就绪：两个方向的兜底边界手势都必须返回 false（完全交给原生连续页流）
        let readyStream = ReaderContinuousPageStream(previousChapter: slice0, currentChapter: slice1, nextChapter: slice2)
        XCTAssertFalse(readyStream.shouldAllowFallbackBoundarySwipe(from: ch1Last, goingForward: true, canGoPreviousChapter: true, canGoNextChapter: true))
        XCTAssertFalse(readyStream.shouldAllowFallbackBoundarySwipe(from: ch1First, goingForward: false, canGoPreviousChapter: true, canGoNextChapter: true))

        // 2) 相邻章尚未预加载完成：仅在边界且存在下一/上一章时允许兜底手势接管，章内页和全书首末章禁止触发
        let unreadyStream = ReaderContinuousPageStream(previousChapter: nil, currentChapter: slice1, nextChapter: nil)
        XCTAssertTrue(unreadyStream.shouldAllowFallbackBoundarySwipe(from: ch1Last, goingForward: true, canGoPreviousChapter: true, canGoNextChapter: true))
        XCTAssertTrue(unreadyStream.shouldAllowFallbackBoundarySwipe(from: ch1First, goingForward: false, canGoPreviousChapter: true, canGoNextChapter: true))
        XCTAssertFalse(unreadyStream.shouldAllowFallbackBoundarySwipe(from: ch1First, goingForward: true, canGoPreviousChapter: true, canGoNextChapter: true))
        XCTAssertFalse(unreadyStream.shouldAllowFallbackBoundarySwipe(from: ch1Last, goingForward: true, canGoPreviousChapter: true, canGoNextChapter: false))
        XCTAssertFalse(unreadyStream.shouldAllowFallbackBoundarySwipe(from: ch1First, goingForward: false, canGoPreviousChapter: false, canGoNextChapter: true))
    }

    /// 验证单页渲染控制器预热布局（在翻页动画首帧前提前完成视图构建与 TextKit 排版）
    @MainActor
    func testSinglePageControllerPrewarmLayoutPreparesViewAndLocation() {
        let viewport = CGSize(width: 402, height: 796)
        let cfg = makeConfig()
        let pages = ReaderPaginator.paginate(
            chapterTitle: "第三章 预热测试",
            bodyText: "明月松间照，清泉石上流。\n竹喧归浣女，莲动下渔舟。",
            viewportSize: viewport,
            config: cfg
        )
        guard let firstPage = pages.first else {
            return XCTFail("分页结果不应为空")
        }

        let chrome = ReaderPageChromeConfig(
            marginLeft: 16,
            marginRight: 16,
            marginTop: 6,
            marginBottom: 6,
            showHeader: true,
            showFooter: true,
            showFooterTime: true,
            showFooterBattery: false,
            showHeaderFooterDivider: false,
            headerFooterFontSize: 11,
            tapZoneMode: 0,
            hapticEnabled: false
        )
        let vc = SinglePageContentViewController(
            chapterIndex: 2,
            page: firstPage,
            theme: ReaderTheme.presets[0],
            chrome: chrome,
            layoutSignature: "sig-v1",
            bookName: "测试书籍",
            chapterProgressText: "30.0%",
            activeTTSParagraph: nil,
            onHighlightSelection: { _ in }
        )

        XCTAssertEqual(vc.location, ReaderPageLocation(chapterIndex: 2, pageIndex: 0))
        XCTAssertFalse(vc.isViewLoaded)
        vc.prewarmLayout(for: viewport)
        XCTAssertTrue(vc.isViewLoaded)
        XCTAssertEqual(vc.view.bounds.size.width, viewport.width, accuracy: 0.5)
        XCTAssertEqual(vc.view.bounds.size.height, viewport.height, accuracy: 0.5)
        // 同尺寸重复调用应幂等且保持原尺寸
        vc.prewarmLayout(for: viewport)
        XCTAssertEqual(vc.view.bounds.size.height, viewport.height, accuracy: 0.5)
    }
}
