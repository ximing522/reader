import Foundation
import SwiftData
import Observation
import Network

/// 批量章节离线缓存服务（支持仅 Wi-Fi 下载限制 + 全后台限流并发下载 + 后台 ChapterStoreActor 落库 + 实时进度可见）
@Observable
@MainActor
final class BookCacheManager {
    static let shared = BookCacheManager()

    var isDownloading: Bool = false
    var downloadingBookName: String = ""
    var completedCount: Int = 0
    var totalCount: Int = 0
    var isOnWiFi: Bool = true
    private var currentTask: Task<Void, Never>?
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private let monitorQueue = DispatchQueue(label: "com.ximing522.reader.netmonitor")

    private init() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) || !path.isExpensive
            Task { @MainActor [weak self] in
                self?.isOnWiFi = wifi
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    func cancel() {
        currentTask?.cancel()
        currentTask = nil
        isDownloading = false
    }

    @discardableResult
    func downloadChapters(
        bookUrl: String,
        bookName: String,
        chapters: [ChapterSummary],
        source: LegadoBookSource,
        fromIndex: Int,
        count: Int?,
        modelContainer: ModelContainer,
        bypassWiFiCheck: Bool = false
    ) -> Bool {
        if !bypassWiFiCheck && AppSettings.shared.cacheOnlyOnWiFi && !isOnWiFi {
            return false
        }

        cancel()
        let sorted = chapters.sorted { $0.index < $1.index }
        let slice = sorted.filter { ch in
            ch.index >= fromIndex && !ch.isDownloaded && (count == nil || ch.index < fromIndex + count!)
        }
        guard !slice.isEmpty else { return true }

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
                if !bypassWiFiCheck {
                    let allowContinue = await MainActor.run { !AppSettings.shared.cacheOnlyOnWiFi || self.isOnWiFi }
                    if !allowContinue { break }
                }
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
        return true
    }
}
