import Foundation
import SwiftData

/// 轻量章节摘要（不含 cachedContent 正文大文本，确保 5000+ 章目录毫秒级加载与零卡顿滚动）
struct ChapterSummary: Identifiable, Hashable, Sendable {
    var id: Int { index }
    var bookUrl: String
    var url: String
    var title: String
    var index: Int
    var isVolume: Bool
    var baseUrl: String
    var startOffset: Int64
    var endOffset: Int64
    var resourcePath: String?
    var isDownloaded: Bool
    var updateTime: String?
}

/// 书内全文搜索命中结果
struct BookSearchHit: Identifiable, Hashable, Sendable {
    let id = UUID()
    let chapterIndex: Int
    let chapterTitle: String
    let snippet: String
}

/// 后台 SwiftData @ModelActor：负责超大目录读写、单章缓存读写、换源目录替换与后台全文检索
@ModelActor
actor ChapterStoreActor {
    /// 后台加载书籍轻量目录摘要（显式 propertiesToFetch 跳过 cachedContent 大字段，5000+ 章毫秒级加载）
    func fetchChapterSummaries(bookUrl: String) -> [ChapterSummary] {
        var descriptor = FetchDescriptor<BookChapter>(
            predicate: #Predicate<BookChapter> { $0.bookUrl == bookUrl },
            sortBy: [SortDescriptor(\.index)]
        )
        descriptor.propertiesToFetch = [
            \.bookUrl, \.url, \.title, \.index, \.isVolume,
            \.baseUrl, \.startOffset, \.endOffset, \.resourcePath,
            \.isDownloaded, \.updateTime
        ]
        let rows = (try? modelContext.fetch(descriptor)) ?? []
        return rows.map { ch in
            ChapterSummary(
                bookUrl: ch.bookUrl,
                url: ch.url,
                title: ch.title,
                index: ch.index,
                isVolume: ch.isVolume,
                baseUrl: ch.baseUrl,
                startOffset: ch.startOffset,
                endOffset: ch.endOffset,
                resourcePath: ch.resourcePath,
                isDownloaded: ch.isDownloaded,
                updateTime: ch.updateTime
            )
        }
    }

    /// 后台按需读取单章已缓存正文（以 bookUrl + chapterUrl 为主校验键，辅以 chapterTitle 核验并自动判废乱码缓存，彻底杜绝换源/重排串章）
    func fetchCachedContent(
        bookUrl: String,
        chapterIndex: Int,
        expectedUrl: String? = nil,
        expectedTitle: String? = nil
    ) -> String? {
        var matched: BookChapter? = nil

        if let expectedUrl, !expectedUrl.isEmpty {
            let urlDescriptor = FetchDescriptor<BookChapter>(
                predicate: #Predicate<BookChapter> { $0.bookUrl == bookUrl && $0.url == expectedUrl }
            )
            matched = (try? modelContext.fetch(urlDescriptor))?.first
        }

        if matched == nil {
            let idxDescriptor = FetchDescriptor<BookChapter>(
                predicate: #Predicate<BookChapter> { $0.bookUrl == bookUrl && $0.index == chapterIndex }
            )
            if let candidate = (try? modelContext.fetch(idxDescriptor))?.first {
                if let expectedUrl, !expectedUrl.isEmpty, candidate.url != expectedUrl {
                    return nil
                }
                matched = candidate
            }
        }

        guard let ch = matched else { return nil }

        // 核验章节标题一致性（防同一 URL/索引复用指向另一章节时发生串章）
        if let expectedTitle {
            let lhs = ch.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let rhs = expectedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !lhs.isEmpty && !rhs.isEmpty && lhs != rhs {
                return nil
            }
        }

        guard let content = ch.cachedContent, !content.isEmpty else { return nil }
        if CharsetDecoder.looksCorrupted(content) {
            ch.cachedContent = nil
            ch.isDownloaded = false
            do {
                try modelContext.save()
            } catch {
                AppLogger.storage.error("清理受损缓存失败: \(error.localizedDescription, privacy: .public)")
            }
            return nil
        }
        return content
    }

    /// 后台保存单章缓存正文（严格校验 bookUrl + chapterUrl + title 一致且正文非乱码，防止并发竞态写串章）
    func saveCachedContent(
        bookUrl: String,
        chapterIndex: Int,
        chapterUrl: String? = nil,
        chapterTitle: String? = nil,
        content: String
    ) {
        guard !content.isEmpty, !CharsetDecoder.looksCorrupted(content) else { return }

        var target: BookChapter? = nil
        if let chapterUrl, !chapterUrl.isEmpty {
            let urlDescriptor = FetchDescriptor<BookChapter>(
                predicate: #Predicate<BookChapter> { $0.bookUrl == bookUrl && $0.url == chapterUrl }
            )
            target = (try? modelContext.fetch(urlDescriptor))?.first
        }
        if target == nil {
            let idxDescriptor = FetchDescriptor<BookChapter>(
                predicate: #Predicate<BookChapter> { $0.bookUrl == bookUrl && $0.index == chapterIndex }
            )
            if let candidate = (try? modelContext.fetch(idxDescriptor))?.first {
                if let chapterUrl, !chapterUrl.isEmpty, candidate.url != chapterUrl {
                    return
                }
                target = candidate
            }
        }

        guard let ch = target else { return }
        if let chapterTitle {
            let lhs = ch.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let rhs = chapterTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !lhs.isEmpty && !rhs.isEmpty && lhs != rhs {
                return
            }
        }

        ch.cachedContent = content
        ch.isDownloaded = true
        do {
            try modelContext.save()
        } catch {
            AppLogger.storage.error("保存章节缓存失败: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// 后台异步持久化阅读进度（翻页/切章防抖到期后在后台线程落盘，避免主线程同步 SQLite I/O 拖卡翻页动画）
    func persistBookProgress(
        bookUrl: String,
        chapterIndex: Int,
        chapterTitle: String?,
        chapterPos: Int,
        clearUnreadBadge: Bool
    ) {
        let descriptor = FetchDescriptor<Book>(
            predicate: #Predicate<Book> { $0.bookUrl == bookUrl }
        )
        guard let target = (try? modelContext.fetch(descriptor))?.first else { return }
        target.durChapterIndex = chapterIndex
        if let chapterTitle, !chapterTitle.isEmpty {
            target.durChapterTitle = chapterTitle
        }
        target.durChapterPos = chapterPos
        target.durChapterTime = Date()
        if clearUnreadBadge {
            target.lastCheckCount = 0
        }
        do {
            try modelContext.save()
        } catch {
            AppLogger.storage.error("后台保存阅读进度失败: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// 后台分批替换整本书章节目录（保留同 URL 已有缓存，支持 5000+ 章零卡顿）
    func syncChapters(bookUrl: String, parsed: [ParsedChapter], preserveCache: Bool = true) {
        let existing = (try? modelContext.fetch(FetchDescriptor<BookChapter>(
            predicate: #Predicate<BookChapter> { $0.bookUrl == bookUrl }
        ))) ?? []

        var cachedByUrl: [String: String] = [:]
        if preserveCache {
            cachedByUrl.reserveCapacity(existing.count)
            for ch in existing {
                if let content = ch.cachedContent, !content.isEmpty {
                    cachedByUrl[ch.url] = content
                }
            }
        }

        for old in existing {
            modelContext.delete(old)
        }

        let batchSize = 400
        for (i, ch) in parsed.enumerated() {
            let cached = cachedByUrl[ch.url]
            modelContext.insert(BookChapter(
                bookUrl: bookUrl,
                url: ch.url,
                title: ch.title,
                index: ch.index,
                isVolume: ch.isVolume,
                baseUrl: ch.baseUrl,
                startOffset: ch.startOffset,
                endOffset: ch.endOffset,
                resourcePath: ch.resourcePath,
                cachedContent: cached,
                isDownloaded: cached != nil || ch.endOffset > ch.startOffset || ch.resourcePath != nil,
                updateTime: ch.updateTime
            ))
            if (i + 1) % batchSize == 0 {
                try? modelContext.save()
            }
        }
        try? modelContext.save()
    }

    /// 后台删除整本书的所有章节记录
    func deleteChapters(bookUrl: String) {
        let existing = (try? modelContext.fetch(FetchDescriptor<BookChapter>(
            predicate: #Predicate<BookChapter> { $0.bookUrl == bookUrl }
        ))) ?? []
        for ch in existing { modelContext.delete(ch) }
        try? modelContext.save()
    }

    /// 后台统计在线章节离线缓存文本总占用字节数
    func cachedContentSizeBytes() -> Int64 {
        var descriptor = FetchDescriptor<BookChapter>(
            predicate: #Predicate<BookChapter> { $0.isDownloaded }
        )
        descriptor.propertiesToFetch = [\.cachedContent]
        let rows = (try? modelContext.fetch(descriptor)) ?? []
        var total: Int64 = 0
        for row in rows {
            if let content = row.cachedContent {
                total += Int64(content.utf8.count)
            }
        }
        return total
    }

    /// 后台清除单本书或全库在线缓存正文
    func clearCache(bookUrl: String? = nil) -> Int {
        let rows: [BookChapter]
        if let bookUrl {
            rows = (try? modelContext.fetch(FetchDescriptor<BookChapter>(
                predicate: #Predicate<BookChapter> { $0.bookUrl == bookUrl }
            ))) ?? []
        } else {
            rows = (try? modelContext.fetch(FetchDescriptor<BookChapter>())) ?? []
        }
        var cleared = 0
        for ch in rows where ch.cachedContent != nil {
            ch.cachedContent = nil
            ch.isDownloaded = false
            cleared += 1
        }
        try? modelContext.save()
        return cleared
    }

    /// 后台执行书内全文检索（绝不卡死 UI）
    func searchInBook(
        bookUrl: String,
        query: String,
        isLocal: Bool,
        localFileURL: URL?,
        localExt: String,
        charset: String?
    ) -> [BookSearchHit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }

        let descriptor = FetchDescriptor<BookChapter>(
            predicate: #Predicate<BookChapter> { $0.bookUrl == bookUrl },
            sortBy: [SortDescriptor(\.index)]
        )
        let chapters = (try? modelContext.fetch(descriptor)) ?? []
        var hits: [BookSearchHit] = []

        // 对本地 TXT 一次性读取全文，按偏移扫描，避免重复磁盘读取数千次
        let fullTxtNSString: NSString?
        if isLocal && localExt == "txt", let fileURL = localFileURL,
           let (fullText, _) = try? TxtBookParser.readText(from: fileURL, preferredCharset: charset) {
            fullTxtNSString = fullText as NSString
        } else {
            fullTxtNSString = nil
        }

        for ch in chapters {
            if Task.isCancelled { break }
            let body: String?
            if isLocal {
                if let ns = fullTxtNSString {
                    let s = max(0, min(Int(ch.startOffset), ns.length))
                    let e = max(s, min(Int(ch.endOffset), ns.length))
                    body = ns.substring(with: NSRange(location: s, length: e - s))
                } else if localExt == "epub", let rp = ch.resourcePath {
                    body = try? EpubBookParser.readChapterContent(bookId: ch.baseUrl, resourcePath: rp)
                } else if localExt == "pdf", let fileURL = localFileURL {
                    body = try? PdfBookParser.readChapterContent(pdfURL: fileURL, startPage: Int(ch.startOffset), endPage: Int(ch.endOffset))
                } else {
                    body = nil
                }
            } else {
                body = ch.cachedContent
            }

            guard let text = body, let range = text.range(of: q, options: .caseInsensitive) else { continue }
            let start = text.index(range.lowerBound, offsetBy: -22, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(range.upperBound, offsetBy: 42, limitedBy: text.endIndex) ?? text.endIndex
            let snippet = String(text[start..<end]).replacingOccurrences(of: "\n", with: " ")
            hits.append(BookSearchHit(chapterIndex: ch.index, chapterTitle: ch.title, snippet: "…\(snippet)…"))
            if hits.count >= 120 { break }
        }
        return hits
    }
}
