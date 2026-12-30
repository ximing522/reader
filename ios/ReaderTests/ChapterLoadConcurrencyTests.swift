import XCTest
@testable import Reader

final class ChapterLoadConcurrencyTests: XCTestCase {
    func testChapterLoadGateRejectsStaleTokenOnFastSwitch() {
        var gate = ChapterLoadGate()
        let tokenChap1 = gate.beginLoad(chapterIndex: 0, chapterUrl: "https://site.com/ch1")
        XCTAssertTrue(gate.isValid(tokenChap1))

        // 快速切到第 2 章后，第 1 章的旧异步回调令牌必须立即失效
        let tokenChap2 = gate.beginLoad(chapterIndex: 1, chapterUrl: "https://site.com/ch2")
        XCTAssertFalse(gate.isValid(tokenChap1))
        XCTAssertTrue(gate.isValid(tokenChap2))

        // 即使回到同一索引但换了书源 URL，旧令牌仍保持失效
        let tokenChap2NewSource = gate.beginLoad(chapterIndex: 1, chapterUrl: "https://other.com/ch2")
        XCTAssertFalse(gate.isValid(tokenChap2))
        XCTAssertTrue(gate.isValid(tokenChap2NewSource))
    }

    func testLRUCacheEvictsLeastRecentlyUsedAndIsolatesKeys() {
        var cache = LRUCache<ChapterPrefetchKey, String>(capacity: 2)
        let k1 = ChapterPrefetchKey(bookUrl: "b1", chapterUrl: "c1", chapterTitle: "第一章", layoutSignature: "sigA")
        let k2 = ChapterPrefetchKey(bookUrl: "b1", chapterUrl: "c2", chapterTitle: "第二章", layoutSignature: "sigA")
        let k3 = ChapterPrefetchKey(bookUrl: "b1", chapterUrl: "c3", chapterTitle: "第三章", layoutSignature: "sigA")
        let k1OtherSig = ChapterPrefetchKey(bookUrl: "b1", chapterUrl: "c1", chapterTitle: "第一章", layoutSignature: "sigB")

        cache.set("正文1", forKey: k1)
        cache.set("正文2", forKey: k2)
        // 访问 k1 使其成为最近使用，接下来插入 k3 应淘汰 k2 而保留 k1
        XCTAssertEqual(cache.get(k1), "正文1")
        cache.set("正文3", forKey: k3)

        XCTAssertEqual(cache.count, 2)
        XCTAssertEqual(cache.get(k1), "正文1")
        XCTAssertNil(cache.get(k2))
        XCTAssertEqual(cache.get(k3), "正文3")
        // 不同排版签名键完全隔离，不串缓存
        XCTAssertNil(cache.get(k1OtherSig))
    }

    func testCustomTTSRequestTemplateSubstitution() throws {
        let settings = AppSettings.shared
        let prevUrl = settings.customTTSUrlTemplate
        let prevMethod = settings.customTTSMethod
        let prevBody = settings.customTTSBodyTemplate
        defer {
            settings.customTTSUrlTemplate = prevUrl
            settings.customTTSMethod = prevMethod
            settings.customTTSBodyTemplate = prevBody
        }

        settings.customTTSMethod = "POST"
        settings.customTTSUrlTemplate = "https://tts.example.com/speak?speed={{speakSpeed}}"
        settings.customTTSBodyTemplate = "{\"text\":\"{{speakText}}\"}"

        let req = try TTSService.shared.buildCustomTTSRequest(for: "你好阅读")
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertTrue(req.url?.absoluteString.contains("speed=") == true)
        let bodyStr = req.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        XCTAssertTrue(bodyStr.contains("你好阅读"))
    }
}
