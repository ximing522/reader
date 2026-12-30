import Foundation
import SwiftData

/// 书籍章节模型（兼容在线书源与本地 TXT/EPUB/PDF 章节）
@Model
final class BookChapter {
    var bookUrl: String = ""
    var url: String = ""
    var title: String = ""
    var index: Int = 0
    var isVolume: Bool = false
    var baseUrl: String = ""
    var startOffset: Int64 = 0
    var endOffset: Int64 = 0
    var resourcePath: String?
    var cachedContent: String?
    var isDownloaded: Bool = false
    var updateTime: String?

    init(
        bookUrl: String,
        url: String,
        title: String,
        index: Int,
        isVolume: Bool = false,
        baseUrl: String = "",
        startOffset: Int64 = 0,
        endOffset: Int64 = 0,
        resourcePath: String? = nil,
        cachedContent: String? = nil,
        isDownloaded: Bool = false,
        updateTime: String? = nil
    ) {
        self.bookUrl = bookUrl
        self.url = url
        self.title = title
        self.index = index
        self.isVolume = isVolume
        self.baseUrl = baseUrl
        self.startOffset = startOffset
        self.endOffset = endOffset
        self.resourcePath = resourcePath
        self.cachedContent = cachedContent
        self.isDownloaded = isDownloaded
        self.updateTime = updateTime
    }

    var absoluteURL: String {
        URLResolver.resolve(base: baseUrl, relative: url)
    }
}

/// 轻量章节传输对象（供网络解析引擎在后台线程安全返回，不跨线程传递 SwiftData @Model）
struct ParsedChapter: Sendable, Hashable {
    var url: String
    var title: String
    var index: Int
    var isVolume: Bool = false
    var baseUrl: String = ""
    var startOffset: Int64 = 0
    var endOffset: Int64 = 0
    var resourcePath: String? = nil
    var updateTime: String? = nil
}
