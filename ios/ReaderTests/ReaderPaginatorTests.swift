import XCTest
import CoreGraphics
@testable import Reader

final class ReaderPaginatorTests: XCTestCase {
    private func makeConfig(fontSize: Double = 18.0, marginLeft: Double = 20.0, indentCount: Int = 2, titleAlignment: Int = 0) -> ReaderTypographySnapshot {
        ReaderTypographySnapshot(
            fontFamilyRaw: ReaderFontFamily.system.rawValue,
            fontWeightLevel: 0,
            fontSize: fontSize,
            lineSpacing: 8.0,
            letterSpacing: 0.0,
            paragraphSpacing: 12.0,
            marginLeft: marginLeft,
            marginRight: marginLeft,
            marginTop: 16.0,
            marginBottom: 16.0,
            paragraphIndentCount: indentCount,
            textJustified: true,
            titleAlignment: titleAlignment,
            titleSizeDelta: 5.0,
            titleTopSpacing: 8.0,
            titleBottomSpacing: 18.0,
            showHeader: true,
            showFooter: true,
            headerFooterFontSize: 11.0,
            textHex: "#1D1D1F"
        )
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
    }
}
