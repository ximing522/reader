import XCTest
import SwiftData
@testable import Reader

final class BookSourceImporterTests: XCTestCase {
    func testStreamingSplitterHandlesNestedObjectsAndEscapedQuotes() throws {
        let json = """
        [
          {
            "bookSourceUrl": "https://a.example.com",
            "bookSourceName": "测试源\\"A\\"",
            "searchUrl": "https://a.example.com/s?q={{key}}",
            "ruleSearch": {"name": "a.title@text", "bookList": "div.item"}
          },
          {
            "bookSourceUrl": "https://b.example.com",
            "bookSourceName": "测试源B",
            "exploreUrl": "推荐::/top"
          }
        ]
        """
        let data = Data(json.utf8)
        let ranges = try StreamingJSONArraySplitter.splitTopLevelObjectRanges(in: data)
        XCTAssertEqual(ranges.count, 2)
        let firstStr = String(data: data.subdata(in: ranges[0]), encoding: .utf8) ?? ""
        XCTAssertTrue(firstStr.contains("https://a.example.com"))
        XCTAssertTrue(firstStr.contains("ruleSearch"))
    }

    func testActorImportIsolatesInvalidAndSkipsMalformed() async throws {
        let schema = Schema([BookSourceRecord.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, groupContainer: .none, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])
        let actor = BookSourceStoreActor(modelContainer: container)

        let json = """
        [
          {"bookSourceUrl": "https://valid.example.com", "bookSourceName": "有效书源", "searchUrl": "https://valid.example.com/s?k={{key}}", "enabled": true},
          {"bookSourceUrl": "https://dead.example.com", "bookSourceName": "空规则源", "enabled": true},
          {"bookSourceUrl": "not-a-url", "bookSourceName": "非法网址"}
        ]
        """
        let report = try await actor.importSourcesDetailed(from: Data(json.utf8)) { _, _ in }
        XCTAssertEqual(report.importedCount, 2)
        XCTAssertEqual(report.autoIsolatedCount, 1)
        XCTAssertEqual(report.skippedMalformedCount, 1)

        let page = await actor.fetchPage(group: "全部", query: "", offset: 0, limit: 20)
        XCTAssertEqual(page.totalMatched, 2)
        XCTAssertEqual(page.stats.enabledCount, 1)
        XCTAssertEqual(page.stats.invalidCount, 1)
        // 有效启用源置顶，失效源沉底
        XCTAssertEqual(page.items.first?.bookSourceUrl, "https://valid.example.com")
        XCTAssertEqual(page.items.last?.isMarkedInvalid, true)
    }
}
