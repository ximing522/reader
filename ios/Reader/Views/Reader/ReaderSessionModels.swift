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
