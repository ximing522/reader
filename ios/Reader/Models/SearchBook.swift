import Foundation

/// 单书源搜索结果
struct SearchBookItem: Identifiable, Hashable, Sendable {
    var id: String { "\(origin)|\(bookUrl)" }
    var bookUrl: String
    var origin: String
    var originName: String
    var name: String
    var author: String
    var kind: String?
    var coverUrl: String?
    var intro: String?
    var latestChapterTitle: String?
    var wordCount: String?
    var tocUrl: String?
    var type: Int = BookOriginType.text
    var respondTimeMs: Int = 0

    func toBook() -> Book {
        Book(
            bookUrl: bookUrl,
            tocUrl: tocUrl ?? "",
            origin: origin,
            originName: originName,
            name: name,
            author: author.isEmpty ? "未知作者" : author,
            kind: kind,
            coverUrl: coverUrl,
            intro: intro,
            type: type,
            latestChapterTitle: latestChapterTitle,
            wordCount: wordCount,
            canUpdate: true
        )
    }
}

/// 聚合搜索结果（合并同名同作者的多个书源结果，参考安卓开源阅读聚合搜索）
struct AggregatedSearchBook: Identifiable, Hashable, Sendable {
    var id: String { "\(normalizedName)|\(normalizedAuthor)" }
    var normalizedName: String
    var normalizedAuthor: String
    var primary: SearchBookItem
    var sources: [SearchBookItem]

    var sourceCount: Int { sources.count }

    mutating func merge(_ item: SearchBookItem) {
        guard !sources.contains(where: { $0.origin == item.origin && $0.bookUrl == item.bookUrl }) else {
            return
        }
        sources.append(item)
        // 优先补全封面、简介与最新章节
        if (primary.coverUrl?.isEmpty ?? true), let cover = item.coverUrl, !cover.isEmpty {
            primary.coverUrl = cover
        }
        if (primary.intro?.isEmpty ?? true), let intro = item.intro, !intro.isEmpty {
            primary.intro = intro
        }
        if (primary.latestChapterTitle?.isEmpty ?? true), let latest = item.latestChapterTitle, !latest.isEmpty {
            primary.latestChapterTitle = latest
        }
        if (primary.kind?.isEmpty ?? true), let kind = item.kind, !kind.isEmpty {
            primary.kind = kind
        }
    }
}
