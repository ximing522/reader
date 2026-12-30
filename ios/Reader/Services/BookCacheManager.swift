import Foundation
import SwiftData
import Observation

/// 批量章节离线缓存服务（支持后台限流并发下载、进度追踪与取消）
@Observable
@MainActor
final class BookCacheManager {
    static let shared = BookCacheManager()

    var isDownloading: Bool = false
    var downloadingBookName: String = ""
    var completedCount: Int = 0
    var totalCount: Int = 0
    private var currentTask: Task<Void, Never>?

    private init() {}

    func cancel() {
        currentTask?.cancel()
        currentTask = nil
        isDownloading = false
    }

    func downloadChapters(
        book: Book,
        chapters: [BookChapter],
        source: LegadoBookSource,
        fromIndex: Int,
        count: Int?,
        modelContext: ModelContext
    ) {
        cancel()
        let sorted = chapters.sorted { $0.index < $1.index }
        let slice = sorted.filter { ch in
            ch.index >= fromIndex && !ch.isDownloaded && (count == nil || ch.index < fromIndex + count!)
        }
        guard !slice.isEmpty else { return }

        isDownloading = true
        downloadingBookName = book.name
        completedCount = 0
        totalCount = slice.count

        let tasksPayload: [(chapterIndex: Int, url: String, baseUrl: String, nextUrl: String?)] = slice.map { ch in
            let next = sorted.first(where: { $0.index == ch.index + 1 })?.url
            return (ch.index, ch.url, ch.baseUrl, next)
        }

        currentTask = Task {
            for item in tasksPayload {
                if Task.isCancelled { break }
                do {
                    let content = try await WebBookService.shared.fetchChapterContent(
                        chapterUrl: item.url,
                        baseUrl: item.baseUrl,
                        source: source,
                        nextChapterUrl: item.nextUrl
                    )
                    if let target = slice.first(where: { $0.index == item.chapterIndex }) {
                        target.cachedContent = content
                        target.isDownloaded = true
                    }
                    completedCount += 1
                    if completedCount % 5 == 0 {
                        try? modelContext.save()
                    }
                } catch {
                    completedCount += 1
                }
            }
            try? modelContext.save()
            isDownloading = false
        }
    }
}
