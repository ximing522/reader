import Foundation
import SwiftData

/// 书籍类型常量，兼容安卓开源阅读 (Legado)
enum BookOriginType {
    static let local = "loc_book"
    static let text = 0
    static let audio = 1
    static let image = 2
}

/// 书架书籍 SwiftData 模型（兼容 Legado Book 字段结构）
@Model
final class Book {
    var bookUrl: String = ""
    var tocUrl: String = ""
    var origin: String = BookOriginType.local
    var originName: String = "本地书籍"
    var name: String = ""
    var author: String = "未知作者"
    var kind: String?
    var coverUrl: String?
    var customCoverUrl: String?
    var intro: String?
    var customIntro: String?
    var charset: String?
    var type: Int = 0
    var groupId: Int = 0
    var latestChapterTitle: String?
    var latestChapterTime: Date = Date()
    var lastCheckTime: Date = Date()
    var lastCheckCount: Int = 0
    var totalChapterNum: Int = 0
    var durChapterTitle: String?
    var durChapterIndex: Int = 0
    var durChapterPos: Int = 0
    var durChapterTime: Date = Date()
    var wordCount: String?
    var canUpdate: Bool = true
    var sortOrder: Int = 0
    var isPinned: Bool = false
    var useReplaceRule: Bool = true
    var reverseToc: Bool = false
    var variableJSON: String?
    var localFileName: String?

    init(
        bookUrl: String,
        tocUrl: String = "",
        origin: String = BookOriginType.local,
        originName: String = "本地书籍",
        name: String,
        author: String = "未知作者",
        kind: String? = nil,
        coverUrl: String? = nil,
        intro: String? = nil,
        charset: String? = nil,
        type: Int = BookOriginType.text,
        groupId: Int = 0,
        latestChapterTitle: String? = nil,
        totalChapterNum: Int = 0,
        wordCount: String? = nil,
        canUpdate: Bool = true,
        localFileName: String? = nil
    ) {
        self.bookUrl = bookUrl
        self.tocUrl = tocUrl
        self.origin = origin
        self.originName = originName
        self.name = name
        self.author = author
        self.kind = kind
        self.coverUrl = coverUrl
        self.customCoverUrl = nil
        self.intro = intro
        self.customIntro = nil
        self.charset = charset
        self.type = type
        self.groupId = groupId
        self.latestChapterTitle = latestChapterTitle
        self.latestChapterTime = Date()
        self.lastCheckTime = Date()
        self.lastCheckCount = 0
        self.totalChapterNum = totalChapterNum
        self.durChapterTitle = nil
        self.durChapterIndex = 0
        self.durChapterPos = 0
        self.durChapterTime = Date()
        self.wordCount = wordCount
        self.canUpdate = canUpdate
        self.sortOrder = 0
        self.isPinned = false
        self.useReplaceRule = true
        self.reverseToc = false
        self.variableJSON = nil
        self.localFileName = localFileName
    }

    var isLocal: Bool {
        origin == BookOriginType.local
    }

    var localExtension: String {
        let path = localFileName ?? originName
        return (path as NSString).pathExtension.lowercased()
    }

    var isLocalTxt: Bool { isLocal && localExtension == "txt" }
    var isLocalEpub: Bool { isLocal && localExtension == "epub" }
    var isLocalPdf: Bool { isLocal && localExtension == "pdf" }

    var displayCover: String? {
        if let custom = customCoverUrl, !custom.isEmpty { return custom }
        return coverUrl
    }

    var displayIntro: String {
        if let custom = customIntro, !custom.isEmpty { return custom }
        return intro?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "暂无简介"
    }

    var unreadChapterCount: Int {
        max(totalChapterNum - durChapterIndex - 1, 0)
    }

    var readingProgress: Double {
        guard totalChapterNum > 0 else { return 0 }
        return min(max(Double(durChapterIndex + 1) / Double(totalChapterNum), 0), 1)
    }

    var variableMap: [String: String] {
        get {
            guard let json = variableJSON,
                  let data = json.data(using: .utf8),
                  let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
                return [:]
            }
            return dict
        }
        set {
            if let data = try? JSONEncoder().encode(newValue),
               let str = String(data: data, encoding: .utf8) {
                variableJSON = str
            }
        }
    }

    func putVariable(_ key: String, value: String?) {
        var map = variableMap
        if let value {
            map[key] = value
        } else {
            map.removeValue(forKey: key)
        }
        variableMap = map
    }

    var localFileURL: URL? {
        guard isLocal else { return nil }
        let fileName = localFileName ?? bookUrl
        return AppFileManager.localBooksDirectory.appendingPathComponent(fileName)
    }
}

/// Legado 备份兼容 DTO（用于 WebDAV / JSON 导入导出）
struct LegadoBookDTO: Codable {
    var bookUrl: String
    var tocUrl: String?
    var origin: String?
    var originName: String?
    var name: String
    var author: String?
    var kind: String?
    var coverUrl: String?
    var intro: String?
    var type: Int?
    var group: Int?
    var latestChapterTitle: String?
    var totalChapterNum: Int?
    var durChapterTitle: String?
    var durChapterIndex: Int?
    var durChapterPos: Int?
    var durChapterTime: Int64?
    var wordCount: String?
    var canUpdate: Bool?
    var useReplaceRule: Bool?

    init(from book: Book) {
        self.bookUrl = book.bookUrl
        self.tocUrl = book.tocUrl
        self.origin = book.origin
        self.originName = book.originName
        self.name = book.name
        self.author = book.author
        self.kind = book.kind
        self.coverUrl = book.coverUrl
        self.intro = book.intro
        self.type = book.type
        self.group = book.groupId
        self.latestChapterTitle = book.latestChapterTitle
        self.totalChapterNum = book.totalChapterNum
        self.durChapterTitle = book.durChapterTitle
        self.durChapterIndex = book.durChapterIndex
        self.durChapterPos = book.durChapterPos
        self.durChapterTime = Int64(book.durChapterTime.timeIntervalSince1970 * 1000)
        self.wordCount = book.wordCount
        self.canUpdate = book.canUpdate
        self.useReplaceRule = book.useReplaceRule
    }
}
