import XCTest
import SwiftData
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

    @MainActor
    func testTTSLegadoHttpTTSImportAndSpeedMapping() {
        let settings = AppSettings.shared
        let prevEnabled = settings.customTTSEnabled
        let prevName = settings.customTTSName
        let prevUrl = settings.customTTSUrlTemplate
        let prevMethod = settings.customTTSMethod
        let prevBody = settings.customTTSBodyTemplate
        let prevHeaders = settings.customTTSHeaders
        defer {
            settings.customTTSEnabled = prevEnabled
            settings.customTTSName = prevName
            settings.customTTSUrlTemplate = prevUrl
            settings.customTTSMethod = prevMethod
            settings.customTTSBodyTemplate = prevBody
            settings.customTTSHeaders = prevHeaders
        }

        XCTAssertEqual(TTSService.systemSpeechRate(for: 0.50), 0.50, accuracy: 0.001)
        XCTAssertLessThan(TTSService.systemSpeechRate(for: 1.00), 0.80)

        let legadoJSON = #"""
        {"name":"测试语音源","url":"https://tts.example.com/v1/audio,{\"method\":\"POST\",\"body\":\"{\\\"text\\\":\\\"{{speakText}}\\\"}\"}"}
        """#
        let imported = TTSService.importLegadoHttpTTS(from: legadoJSON)
        XCTAssertEqual(imported, "测试语音源")
        XCTAssertTrue(settings.customTTSEnabled)
        XCTAssertEqual(settings.customTTSMethod, "POST")
        XCTAssertEqual(settings.customTTSUrlTemplate, "https://tts.example.com/v1/audio")
        XCTAssertTrue(settings.customTTSBodyTemplate.contains("{{speakText}}"))
    }

    @MainActor
    func testBackupZipRoundTripPreservesBookmarksAndDeduplicates() throws {
        let schema = Schema([
            Book.self,
            BookSourceRecord.self,
            ReplaceRuleRecord.self,
            BookmarkRecord.self,
            BookGroupRecord.self
        ])
        let srcConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, groupContainer: .none, cloudKitDatabase: .none)
        let srcContainer = try ModelContainer(for: schema, configurations: [srcConfig])
        let srcCtx = srcContainer.mainContext

        let book = Book(bookUrl: "https://book.example.com/1", origin: "https://src.example.com", originName: "测试源", name: "雪中悍刀行", author: "烽火戏诸侯")
        book.durChapterIndex = 12
        book.durChapterTitle = "第十二章"
        srcCtx.insert(book)
        srcCtx.insert(BookGroupRecord(groupId: 1, name: "追更", sortOrder: 1))
        srcCtx.insert(ReplaceRuleRecord(name: "去广告", groupName: "预置", pattern: "广告文本", replacement: ""))
        srcCtx.insert(BookmarkRecord(bookUrl: book.bookUrl, bookName: book.name, bookAuthor: book.author, chapterIndex: 12, chapterTitle: "第十二章", chapterPos: 45, quoteText: "剑来", note: "名场面"))
        try srcCtx.save()

        let (zipData, _) = try BackupManager.createBackupZIP(modelContext: srcCtx)
        let preview = try BackupManager.previewBackupZIP(data: zipData)
        XCTAssertEqual(preview.booksCount, 1)
        XCTAssertEqual(preview.groupsCount, 1)
        XCTAssertEqual(preview.rulesCount, 1)
        XCTAssertEqual(preview.bookmarksCount, 1)

        let dstConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, groupContainer: .none, cloudKitDatabase: .none)
        let dstContainer = try ModelContainer(for: schema, configurations: [dstConfig])
        let dstCtx = dstContainer.mainContext

        _ = try BackupManager.restoreFromBackupZIP(data: zipData, modelContext: dstCtx)
        _ = try BackupManager.restoreFromBackupZIP(data: zipData, modelContext: dstCtx)

        let restoredBooks = try dstCtx.fetch(FetchDescriptor<Book>())
        let restoredRules = try dstCtx.fetch(FetchDescriptor<ReplaceRuleRecord>())
        let restoredBookmarks = try dstCtx.fetch(FetchDescriptor<BookmarkRecord>())
        XCTAssertEqual(restoredBooks.count, 1)
        XCTAssertEqual(restoredBooks.first?.durChapterIndex, 12)
        XCTAssertEqual(restoredRules.count, 1)
        XCTAssertEqual(restoredBookmarks.count, 1)
        XCTAssertEqual(restoredBookmarks.first?.quoteText, "剑来")
        XCTAssertEqual(restoredBookmarks.first?.bookUrl, book.bookUrl)
    }
}
