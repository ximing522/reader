import Foundation
import SwiftData
import Observation

/// 批量章节离线缓存服务（全后台限流并发下载 + 后台 ChapterStoreActor 落库，绝不阻塞主线程滚动与翻页）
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
        bookUrl: String,
        bookName: String,
        chapters: [ChapterSummary],
        source: LegadoBookSource,
        fromIndex: Int,
        count: Int?,
        modelContainer: ModelContainer
    ) {
        cancel()
        let sorted = chapters.sorted { $0.index < $1.index }
        let slice = sorted.filter { ch in
            ch.index >= fromIndex && !ch.isDownloaded && (count == nil || ch.index < fromIndex + count!)
        }
        guard !slice.isEmpty else { return }

        isDownloading = true
        downloadingBookName = bookName
        completedCount = 0
        totalCount = slice.count

        let tasksPayload: [(chapterIndex: Int, url: String, title: String, baseUrl: String, nextUrl: String?)] = slice.map { ch in
            let next = sorted.first(where: { $0.index == ch.index + 1 })?.url
            return (ch.index, ch.url, ch.title, ch.baseUrl, next)
        }

        currentTask = Task.detached(priority: .utility) {
            let store = ChapterStoreActor(modelContainer: modelContainer)
            for item in tasksPayload {
                if Task.isCancelled { break }
                if let content = try? await WebBookService.shared.fetchChapterContent(
                    chapterUrl: item.url,
                    baseUrl: item.baseUrl,
                    source: source,
                    nextChapterUrl: item.nextUrl
                ) {
                    await store.saveCachedContent(
                        bookUrl: bookUrl,
                        chapterIndex: item.chapterIndex,
                        chapterUrl: item.url,
                        chapterTitle: item.title,
                        content: content
                    )
                }
                await MainActor.run {
                    self.completedCount += 1
                }
            }
            await MainActor.run {
                self.isDownloading = false
            }
        }
    }
}
