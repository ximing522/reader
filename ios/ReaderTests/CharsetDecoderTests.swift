import XCTest
@testable import Reader

final class CharsetDecoderTests: XCTestCase {
    func testUTF8WithMisleadingLatin1Header() {
        let original = "第一章 山雨欲来风满楼，暮色四合，石阶尽头的灯火微微摇曳。"
        let data = Data(original.utf8)
        let decoded = CharsetDecoder.decode(
            data: data,
            charsetHint: nil,
            httpContentType: "text/html; charset=ISO-8859-1"
        )
        XCTAssertEqual(decoded, original)
        XCTAssertFalse(CharsetDecoder.looksCorrupted(decoded))
    }

    func testUTF8BytesWithMismatchedGBKMetaTag() {
        let html = "<html><head><meta charset=\"gbk\"></head><body>这是严格 UTF-8 编码的中文小说正文，绝不能被误解为乱码。</body></html>"
        let data = Data(html.utf8)
        let decoded = CharsetDecoder.decode(data: data)
        XCTAssertTrue(decoded.contains("严格 UTF-8 编码的中文小说正文"))
        XCTAssertFalse(CharsetDecoder.looksCorrupted(decoded))
    }

    func testGB18030Decoding() {
        let original = "第二章 侠客行：十步杀一人，千里不留行。"
        guard let gbkEnc = CharsetDecoder.encoding(named: "gb18030"),
              let gbkData = original.data(using: gbkEnc) else {
            XCTFail("GB18030 encoding unavailable")
            return
        }
        let decoded = CharsetDecoder.decode(data: gbkData)
        XCTAssertEqual(decoded, original)
        XCTAssertFalse(CharsetDecoder.looksCorrupted(decoded))
    }

    func testNumericHTMLEntityUnescape() {
        let raw = "&#x4E2D;&#25991;&ldquo;测试&rdquo;&nbsp;结束"
        let unescaped = HtmlFormatter.unescape(raw)
        XCTAssertEqual(unescaped, "中文“测试” 结束")
    }

    func testCorruptedTextDetection() {
        let garbled = String(repeating: "\u{FFFD}", count: 40) + "正常"
        XCTAssertTrue(CharsetDecoder.looksCorrupted(garbled))
        XCTAssertFalse(CharsetDecoder.looksCorrupted("一段完全正常的中文阅读正文内容。"))
    }
}
