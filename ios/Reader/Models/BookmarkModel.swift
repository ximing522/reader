import Foundation
import SwiftData

/// 书签模型（兼容 Legado Bookmark）
@Model
final class BookmarkRecord {
    var bookUrl: String = ""
    var bookName: String = ""
    var bookAuthor: String = ""
    var chapterIndex: Int = 0
    var chapterTitle: String = ""
    var chapterPos: Int = 0
    var quoteText: String = ""
    var note: String = ""
    var createdAt: Date = Date()

    init(
        bookUrl: String,
        bookName: String,
        bookAuthor: String,
        chapterIndex: Int,
        chapterTitle: String,
        chapterPos: Int = 0,
        quoteText: String = "",
        note: String = "",
        createdAt: Date = Date()
    ) {
        self.bookUrl = bookUrl
        self.bookName = bookName
        self.bookAuthor = bookAuthor
        self.chapterIndex = chapterIndex
        self.chapterTitle = chapterTitle
        self.chapterPos = chapterPos
        self.quoteText = quoteText
        self.note = note
        self.createdAt = createdAt
    }
}

struct LegadoBookmarkDTO: Codable {
    var time: Int64?
    var bookUrl: String?
    var bookName: String
    var bookAuthor: String
    var chapterIndex: Int
    var chapterPos: Int?
    var chapterName: String
    var bookText: String?
    var content: String?

    init(from record: BookmarkRecord) {
        self.time = Int64(record.createdAt.timeIntervalSince1970 * 1000)
        self.bookUrl = record.bookUrl.isEmpty ? nil : record.bookUrl
        self.bookName = record.bookName
        self.bookAuthor = record.bookAuthor
        self.chapterIndex = record.chapterIndex
        self.chapterPos = record.chapterPos
        self.chapterName = record.chapterTitle
        self.bookText = record.quoteText
        self.content = record.note
    }
}
