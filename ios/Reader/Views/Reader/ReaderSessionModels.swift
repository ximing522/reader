import Foundation

/// 切章并发竞态门禁（单调递增代次令牌 + 目标章节索引/URL 双重校验，供 ReaderView 与单元测试复用）
struct ChapterLoadGate: Sendable {
    private(set) var currentGeneration: Int = 0
    private(set) var activeChapterIndex: Int = -1
    private(set) var activeChapterUrl: String = ""

    struct Token: Sendable, Equatable {
        let generation: Int
        let chapterIndex: Int
        let chapterUrl: String
    }

    mutating func beginLoad(chapterIndex: Int, chapterUrl: String) -> Token {
        currentGeneration &+= 1
        activeChapterIndex = chapterIndex
        activeChapterUrl = chapterUrl
        return Token(generation: currentGeneration, chapterIndex: chapterIndex, chapterUrl: chapterUrl)
    }

    /// 校验异步返回结果是否仍属于最新一次切章请求
    func isValid(_ token: Token) -> Bool {
        token.generation == currentGeneration
            && token.chapterIndex == activeChapterIndex
            && token.chapterUrl == activeChapterUrl
    }
}

/// 预排版缓存复合键（按 书URL + 章URL + 章标题 + 排版签名 唯一标识，彻底隔离跨书/换源/改排版缓存）
struct ChapterPrefetchKey: Hashable, Sendable {
    let bookUrl: String
    let chapterUrl: String
    let chapterTitle: String
    let layoutSignature: String
}

/// 通用内存 LRU 缓存（访问即置新，超容仅淘汰最久未使用的条目，避免全清造成重复排版）
struct LRUCache<Key: Hashable, Value> {
    let capacity: Int
    private var storage: [Key: Value] = [:]
    private var order: [Key] = [] // 头部为最久未使用，尾部为最近使用

    init(capacity: Int = 8) {
        self.capacity = max(1, capacity)
    }

    var count: Int { storage.count }

    mutating func get(_ key: Key) -> Value? {
        guard let value = storage[key] else { return nil }
        touch(key)
        return value
    }

    mutating func set(_ value: Value, forKey key: Key) {
        if storage[key] != nil {
            storage[key] = value
            touch(key)
            return
        }
        storage[key] = value
        order.append(key)
        if order.count > capacity, let evicted = order.first {
            order.removeFirst()
            storage.removeValue(forKey: evicted)
        }
    }

    mutating func removeAll() {
        storage.removeAll(keepingCapacity: true)
        order.removeAll(keepingCapacity: true)
    }

    private mutating func touch(_ key: Key) {
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
        }
        order.append(key)
    }
}

/// 预排版章节缓存值
struct PrefetchedChapterEntry: Sendable {
    let raw: String
    let purified: String
    let pages: [ReaderPage]
}

/// 跨章连续页流中的单页坐标（唯一标识任意章节的任意页面）
struct ReaderPageLocation: Hashable, Sendable {
    let chapterIndex: Int
    let pageIndex: Int
}

/// 单章已就绪分页切片（携带该章独立的进度文案，确保卷页/滑动揭开相邻章时页码与进度零跳动）
struct ReaderChapterSlice: Sendable {
    let chapterIndex: Int
    let chapterTitle: String
    let totalChapters: Int
    let pages: [ReaderPage]

    var progressText: String {
        guard totalChapters > 0 else { return "0%" }
        let pct = Double(chapterIndex + 1) / Double(totalChapters) * 100.0
        return String(format: "%.1f%%", pct)
    }
}

/// 三章连续页流（上一章末页 ⇄ 本章全部页 ⇄ 下一章首页），供 UIPageViewController / Cover / Instant 统一驱动
struct ReaderContinuousPageStream: Sendable {
    let previousChapter: ReaderChapterSlice?
    let currentChapter: ReaderChapterSlice?
    let nextChapter: ReaderChapterSlice?

    func slice(for chapterIndex: Int) -> ReaderChapterSlice? {
        if let currentChapter, currentChapter.chapterIndex == chapterIndex { return currentChapter }
        if let previousChapter, previousChapter.chapterIndex == chapterIndex { return previousChapter }
        if let nextChapter, nextChapter.chapterIndex == chapterIndex { return nextChapter }
        return nil
    }

    func page(at location: ReaderPageLocation) -> (slice: ReaderChapterSlice, page: ReaderPage)? {
        guard let targetSlice = slice(for: location.chapterIndex),
              targetSlice.pages.indices.contains(location.pageIndex) else {
            return nil
        }
        return (targetSlice, targetSlice.pages[location.pageIndex])
    }

    /// 获取前一页坐标：章内 pageIndex - 1；章首页无缝衔接上一章末页（即便 SwiftUI 尚未完成章轮换也能按 chapterIndex - 1 精准回溯）
    func locationBefore(_ location: ReaderPageLocation) -> ReaderPageLocation? {
        guard slice(for: location.chapterIndex) != nil else { return nil }
        if location.pageIndex > 0 {
            return ReaderPageLocation(chapterIndex: location.chapterIndex, pageIndex: location.pageIndex - 1)
        }
        if let prevSlice = slice(for: location.chapterIndex - 1), !prevSlice.pages.isEmpty {
            return ReaderPageLocation(chapterIndex: prevSlice.chapterIndex, pageIndex: prevSlice.pages.count - 1)
        }
        return nil
    }

    /// 获取下一页坐标：章内 pageIndex + 1；章末页无缝衔接下一章首页
    func locationAfter(_ location: ReaderPageLocation) -> ReaderPageLocation? {
        guard let curSlice = slice(for: location.chapterIndex) else { return nil }
        if location.pageIndex + 1 < curSlice.pages.count {
            return ReaderPageLocation(chapterIndex: location.chapterIndex, pageIndex: location.pageIndex + 1)
        }
        if let nextSlice = slice(for: location.chapterIndex + 1), !nextSlice.pages.isEmpty {
            return ReaderPageLocation(chapterIndex: nextSlice.chapterIndex, pageIndex: 0)
        }
        return nil
    }

    func hasPageBefore(_ location: ReaderPageLocation) -> Bool {
        locationBefore(location) != nil
    }

    func hasPageAfter(_ location: ReaderPageLocation) -> Bool {
        locationAfter(location) != nil
    }

    /// 判断从 from 翻到 to 的方向（true 表示前进，false 表示后退）
    static func isForward(from: ReaderPageLocation, to: ReaderPageLocation) -> Bool {
        if to.chapterIndex != from.chapterIndex {
            return to.chapterIndex > from.chapterIndex
        }
        return to.pageIndex >= from.pageIndex
    }

    /// 兜底手势门禁：仅当目标方向在连续页流中确实无就绪页面（未预加载完成）且存在相邻章时，才允许兜底手势接管
    func shouldAllowFallbackBoundarySwipe(
        from location: ReaderPageLocation,
        goingForward: Bool,
        canGoPreviousChapter: Bool,
        canGoNextChapter: Bool
    ) -> Bool {
        if goingForward {
            return !hasPageAfter(location) && canGoNextChapter
        } else {
            return !hasPageBefore(location) && canGoPreviousChapter
        }
    }
}
