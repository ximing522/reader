import Foundation
import SwiftData

/// 书源列表轻量摘要（仅包含 UI 渲染与筛选所需字段，绝不把大体积 rawJSON 加载到主线程）
struct BookSourceSummary: Identifiable, Hashable, Sendable {
    var id: String { bookSourceUrl }
    var bookSourceUrl: String
    var bookSourceName: String
    var bookSourceGroup: String
    var enabled: Bool
    var enabledExplore: Bool
    var hasExplore: Bool
    var customOrder: Int

    /// 是否被标记为失效/异常源
    var isMarkedInvalid: Bool {
        bookSourceGroup.contains("失效") || bookSourceGroup.contains("无效")
    }

    /// 排序权重：正常启用源置顶，普通禁用源次之，失效源沉底（避免失效源拖住主列表视野与搜索体验）
    var displayPriority: Int {
        if isMarkedInvalid { return 2 }
        return enabled ? 0 : 1
    }
}

/// 书源统计与分组信息
struct BookSourceStats: Sendable {
    var totalCount: Int
    var enabledCount: Int
    var invalidCount: Int
    var groups: [String]
}

/// 大批量导入结果报告
struct BookSourceImportReport: Sendable {
    var importedCount: Int
    var autoIsolatedCount: Int
    var skippedMalformedCount: Int
}

/// 共享 Actor 注册表：确保全 App 所有页面共用同一个 BookSourceStoreActor 实例，
/// 让内存摘要索引缓存真正跨页面、跨翻页、跨搜索命中，且增删改实时同步失效。
private final class BookSourceActorRegistry: @unchecked Sendable {
    static let shared = BookSourceActorRegistry()
    private let lock = NSLock()
    private var actors: [ObjectIdentifier: BookSourceStoreActor] = [:]

    func actor(for container: ModelContainer) -> BookSourceStoreActor {
        let key = ObjectIdentifier(container)
        lock.lock()
        defer { lock.unlock() }
        if let existing = actors[key] {
            return existing
        }
        let created = BookSourceStoreActor(modelContainer: container)
        actors[key] = created
        return created
    }
}

/// 后台 SwiftData @ModelActor：将大批量 Legado 书源 JSON 解析、分批入库、筛选与导出全部放在后台线程执行，
/// 使用 propertiesToFetch 跳过大体积 rawJSON 字段，并维护轻量内存摘要索引，保证 5000+ 书源下导入后即刻丝滑滚动与毫秒级搜索。
@ModelActor
actor BookSourceStoreActor {
    static func shared(for container: ModelContainer) -> BookSourceStoreActor {
        BookSourceActorRegistry.shared.actor(for: container)
    }

    private var cachedSummaries: [BookSourceSummary]?
    private var cachedStats: BookSourceStats?

    private func invalidateCache() {
        cachedSummaries = nil
        cachedStats = nil
    }

    private func buildCache(from summariesInput: [BookSourceSummary]) -> ([BookSourceSummary], BookSourceStats) {
        var enabledCount = 0
        var invalidCount = 0
        var groupSet = Set<String>()

        for item in summariesInput {
            if item.enabled && !item.isMarkedInvalid { enabledCount += 1 }
            if item.isMarkedInvalid { invalidCount += 1 }
            if !item.bookSourceGroup.isEmpty {
                for part in item.bookSourceGroup.split(whereSeparator: { ",，;；".contains($0) }) {
                    let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty && trimmed != "失效" {
                        groupSet.insert(trimmed)
                    }
                }
            }
        }

        // 有效启用源置顶，禁用源次之，失效源自动沉底，不拖住日常浏览与列表顶部
        let sorted = summariesInput.sorted { lhs, rhs in
            if lhs.displayPriority != rhs.displayPriority {
                return lhs.displayPriority < rhs.displayPriority
            }
            if lhs.customOrder != rhs.customOrder {
                return lhs.customOrder < rhs.customOrder
            }
            return lhs.bookSourceName.localizedStandardCompare(rhs.bookSourceName) == .orderedAscending
        }

        var baseGroups = ["全部", "已启用", "已禁用"]
        if invalidCount > 0 {
            baseGroups.append("失效")
        }
        let stats = BookSourceStats(
            totalCount: sorted.count,
            enabledCount: enabledCount,
            invalidCount: invalidCount,
            groups: baseGroups + groupSet.sorted()
        )
        cachedSummaries = sorted
        cachedStats = stats
        return (sorted, stats)
    }

    private func ensureCacheLoaded() -> ([BookSourceSummary], BookSourceStats) {
        if let summaries = cachedSummaries, let stats = cachedStats {
            return (summaries, stats)
        }
        var descriptor = FetchDescriptor<BookSourceRecord>(
            sortBy: [SortDescriptor(\.customOrder), SortDescriptor(\.bookSourceName)]
        )
        // 关键性能优化：仅拉取摘要列，彻底跳过数 MB 级 rawJSON 大字段的 SQLite 读取与反序列化
        descriptor.propertiesToFetch = [
            \.bookSourceUrl,
            \.bookSourceName,
            \.bookSourceGroup,
            \.enabled,
            \.enabledExplore,
            \.hasExplore,
            \.customOrder
        ]
        let all = (try? modelContext.fetch(descriptor)) ?? []
        var summaries: [BookSourceSummary] = []
        summaries.reserveCapacity(all.count)

        for rec in all {
            summaries.append(BookSourceSummary(
                bookSourceUrl: rec.bookSourceUrl,
                bookSourceName: rec.bookSourceName,
                bookSourceGroup: rec.bookSourceGroup,
                enabled: rec.enabled,
                enabledExplore: rec.enabledExplore,
                hasExplore: rec.hasExplore,
                customOrder: rec.customOrder
            ))
        }
        return buildCache(from: summaries)
    }

    /// 兼容旧签名：返回导入总数
    func importSources(
        from data: Data,
        onProgress: @Sendable @escaping (Int, Int) -> Void
    ) async throws -> Int {
        let report = try await importSourcesDetailed(from: data, onProgress: onProgress)
        return report.importedCount
    }

    /// 后台异步分批导入书源（支持单对象或数千条书源数组）：
    /// - 全程后台执行，每 50 条主动让出调度时间片避免抢占主线程流畅度
    /// - 每 200 条提交一次事务并实时回报进度
    /// - 自动跳过格式残缺 URL，自动隔离无搜索/无发现或已标记失效的源（自动禁用并归入“失效”分组）
    /// - 导入收尾直接预热内存索引缓存，导入完成 0ms 即可滚动搜索，无需再扫库
    func importSourcesDetailed(
        from data: Data,
        onProgress: @Sendable @escaping (Int, Int) -> Void
    ) async throws -> BookSourceImportReport {
        invalidateCache()

        // 1. 使用 JSONSerialization 直接拆分原始条目，避免 Codable 二次编码 rawJSON 带来 10 倍 CPU 开销
        let rawObj = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        let rawItems: [[String: Any]]
        if let arr = rawObj as? [[String: Any]] {
            rawItems = arr
        } else if let dict = rawObj as? [String: Any] {
            rawItems = [dict]
        } else {
            throw NSError(domain: "BookSourceImport", code: 400, userInfo: [NSLocalizedDescriptionKey: "无效的 Legado 书源 JSON 格式"])
        }

        let total = rawItems.count
        guard total > 0 else {
            return BookSourceImportReport(importedCount: 0, autoIsolatedCount: 0, skippedMalformedCount: 0)
        }
        onProgress(0, total)

        // 2. 在后台上下文构建已有书源 URL 索引
        let existingRecords = (try? modelContext.fetch(FetchDescriptor<BookSourceRecord>())) ?? []
        var existingMap: [String: BookSourceRecord] = [:]
        existingMap.reserveCapacity(existingRecords.count + total)
        for rec in existingRecords {
            existingMap[rec.bookSourceUrl] = rec
        }

        // 3. 分批解析并入库（每 200 条保存一次，每 50 条协作让出线程时间片）
        let batchSize = 200
        var importedCount = 0
        var autoIsolatedCount = 0
        var skippedMalformedCount = 0

        for (idx, item) in rawItems.enumerated() {
            if idx % 50 == 0 {
                await Task.yield()
            }

            let url = (item["bookSourceUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard Self.isValidSourceURL(url) else {
                skippedMalformedCount += 1
                if idx == total - 1 {
                    try modelContext.save()
                    onProgress(idx + 1, total)
                }
                continue
            }

            let name = (item["bookSourceName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let safeName = (name?.isEmpty == false) ? name! : "未命名书源"
            var group = (item["bookSourceGroup"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let type = Self.parseInt(item["bookSourceType"], default: 0)
            var enabled = Self.parseBool(item["enabled"], default: true)
            let enabledExplore = Self.parseBool(item["enabledExplore"], default: true)
            let customOrder = Self.parseInt(item["customOrder"], default: 0)
            let weight = Self.parseInt(item["weight"], default: 0)
            let respondTime = Self.parseInt64(item["respondTime"], default: 180000)
            let searchUrl = (item["searchUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let exploreUrl = (item["exploreUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let hasExplore = !exploreUrl.isEmpty

            // 自动识别并隔离明显失效/不可用的书源（无搜索也无发现，或自带“失效/无效”分组），防止拖慢列表与搜索
            let alreadyMarkedInvalid = group.contains("失效") || group.contains("无效")
            let hasNoUsableEntry = searchUrl.isEmpty && exploreUrl.isEmpty
            if alreadyMarkedInvalid || hasNoUsableEntry {
                enabled = false
                if !group.contains("失效") {
                    group = group.isEmpty ? "失效" : "\(group),失效"
                }
                autoIsolatedCount += 1
            }

            let rawJSON: String
            if let itemData = try? JSONSerialization.data(withJSONObject: item, options: []),
               let jsonStr = String(data: itemData, encoding: .utf8) {
                rawJSON = jsonStr
            } else {
                rawJSON = "{}"
            }

            if let existing = existingMap[url] {
                existing.bookSourceName = safeName
                existing.bookSourceGroup = group
                existing.bookSourceType = type
                existing.enabled = enabled
                existing.enabledExplore = enabledExplore
                existing.customOrder = customOrder
                existing.weight = weight
                existing.respondTime = respondTime
                existing.lastUpdateTime = Date()
                existing.hasExplore = hasExplore
                existing.rawJSON = rawJSON
            } else {
                let record = BookSourceRecord(
                    bookSourceUrl: url,
                    bookSourceName: safeName,
                    bookSourceGroup: group,
                    bookSourceType: type,
                    enabled: enabled,
                    enabledExplore: enabledExplore,
                    customOrder: customOrder,
                    weight: weight,
                    respondTime: respondTime,
                    hasExplore: hasExplore,
                    rawJSON: rawJSON
                )
                modelContext.insert(record)
                existingMap[url] = record
            }

            importedCount += 1

            if importedCount % batchSize == 0 || idx == total - 1 {
                try modelContext.save()
                onProgress(idx + 1, total)
            }
        }

        // 4. 直接基于内存中的记录预热轻量摘要索引，导入后立即可滚动与搜索，无需二次扫 SQLite
        var summaries: [BookSourceSummary] = []
        summaries.reserveCapacity(existingMap.count)
        for rec in existingMap.values {
            summaries.append(BookSourceSummary(
                bookSourceUrl: rec.bookSourceUrl,
                bookSourceName: rec.bookSourceName,
                bookSourceGroup: rec.bookSourceGroup,
                enabled: rec.enabled,
                enabledExplore: rec.enabledExplore,
                hasExplore: rec.hasExplore,
                customOrder: rec.customOrder
            ))
        }
        _ = buildCache(from: summaries)

        return BookSourceImportReport(
            importedCount: importedCount,
            autoIsolatedCount: autoIsolatedCount,
            skippedMalformedCount: skippedMalformedCount
        )
    }

    /// 后台分页查询书源摘要与统计信息（命中内存索引缓存，毫秒级响应）
    func fetchPage(
        group: String,
        query: String,
        offset: Int,
        limit: Int
    ) -> (items: [BookSourceSummary], totalMatched: Int, stats: BookSourceStats) {
        let (all, stats) = ensureCacheLoaded()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)

        let matched = all.filter { rec in
            switch group {
            case "已启用":
                if !rec.enabled || rec.isMarkedInvalid { return false }
            case "已禁用":
                if rec.enabled { return false }
            case "失效":
                if !rec.isMarkedInvalid { return false }
            case "全部":
                break
            default:
                if !rec.bookSourceGroup.localizedCaseInsensitiveContains(group) { return false }
            }
            if !q.isEmpty {
                return rec.bookSourceName.localizedCaseInsensitiveContains(q)
                    || rec.bookSourceUrl.localizedCaseInsensitiveContains(q)
                    || rec.bookSourceGroup.localizedCaseInsensitiveContains(q)
            }
            return true
        }

        let start = min(offset, matched.count)
        let end = min(start + limit, matched.count)
        return (Array(matched[start..<end]), matched.count, stats)
    }

    /// 后台查询启用的发现源摘要（命中内存索引，零 JSON 解码与零 SQLite 扫描）
    func fetchExploreSourceSummaries(filter: String = "") -> [BookSourceSummary] {
        let (all, _) = ensureCacheLoaded()
        let q = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return all.filter { rec in
            guard rec.enabled && rec.enabledExplore && rec.hasExplore && !rec.isMarkedInvalid else {
                return false
            }
            if !q.isEmpty {
                return rec.bookSourceName.localizedCaseInsensitiveContains(q)
                    || rec.bookSourceGroup.localizedCaseInsensitiveContains(q)
            }
            return true
        }
    }

    /// 后台按需加载单个书源完整模型
    func fetchFullSource(url: String) -> LegadoBookSource? {
        let descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate<BookSourceRecord> { $0.bookSourceUrl == url }
        )
        return (try? modelContext.fetch(descriptor).first)?.toLegadoSource()
    }

    /// 后台加载全部已启用且未失效书源（按响应耗时与排序优先，避免失效源拖慢搜索与换源）
    func fetchEnabledFullSources() -> [LegadoBookSource] {
        let descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate<BookSourceRecord> { $0.enabled },
            sortBy: [SortDescriptor(\.respondTime), SortDescriptor(\.customOrder)]
        )
        let records = (try? modelContext.fetch(descriptor)) ?? []
        return records.compactMap { rec in
            if rec.bookSourceGroup.contains("失效") || rec.bookSourceGroup.contains("无效") {
                return nil
            }
            return rec.toLegadoSource()
        }
    }

    /// 后台切换单个书源启停状态（同步刷新内存摘要，避免全表重载）
    func setEnabled(url: String, enabled: Bool) {
        let descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate<BookSourceRecord> { $0.bookSourceUrl == url }
        )
        if let rec = try? modelContext.fetch(descriptor).first {
            rec.enabled = enabled
            if enabled && rec.bookSourceGroup.contains("失效") {
                rec.bookSourceGroup = Self.removeInvalidTag(from: rec.bookSourceGroup)
            }
            try? modelContext.save()
        }
        invalidateCache()
    }

    /// 后台删除单个书源
    func deleteSource(url: String) {
        let descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate<BookSourceRecord> { $0.bookSourceUrl == url }
        )
        if let rec = try? modelContext.fetch(descriptor).first {
            modelContext.delete(rec)
            try? modelContext.save()
        }
        invalidateCache()
    }

    /// 后台批量启停或批量设置分组
    func batchUpdate(urls: [String], enabled: Bool? = nil, groupName: String? = nil) {
        guard !urls.isEmpty else { return }
        let urlSet = Set(urls)
        var descriptor = FetchDescriptor<BookSourceRecord>()
        descriptor.propertiesToFetch = [\.bookSourceUrl, \.enabled, \.bookSourceGroup]
        let all = (try? modelContext.fetch(descriptor)) ?? []
        for rec in all where urlSet.contains(rec.bookSourceUrl) {
            if let enabled { rec.enabled = enabled }
            if let groupName { rec.bookSourceGroup = groupName }
        }
        try? modelContext.save()
        invalidateCache()
    }

    /// 后台单次事务批量写回书源健康校验结果（有效源启用并移出失效标签，失效源禁用并打上“失效”标签沉底）
    func batchApplyHealthResults(validUrls: [String], invalidUrls: [String]) {
        guard !validUrls.isEmpty || !invalidUrls.isEmpty else { return }
        let validSet = Set(validUrls)
        let invalidSet = Set(invalidUrls)
        var descriptor = FetchDescriptor<BookSourceRecord>()
        descriptor.propertiesToFetch = [\.bookSourceUrl, \.enabled, \.bookSourceGroup, \.respondTime]
        let all = (try? modelContext.fetch(descriptor)) ?? []
        for rec in all {
            if validSet.contains(rec.bookSourceUrl) {
                rec.enabled = true
                if rec.bookSourceGroup.contains("失效") {
                    rec.bookSourceGroup = Self.removeInvalidTag(from: rec.bookSourceGroup)
                }
            } else if invalidSet.contains(rec.bookSourceUrl) {
                rec.enabled = false
                if !rec.bookSourceGroup.contains("失效") {
                    rec.bookSourceGroup = rec.bookSourceGroup.isEmpty ? "失效" : "\(rec.bookSourceGroup),失效"
                }
            }
        }
        try? modelContext.save()
        invalidateCache()
    }

    /// 后台清理所有禁用书源
    func deleteDisabledSources() -> Int {
        let descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate<BookSourceRecord> { !$0.enabled }
        )
        let disabled = (try? modelContext.fetch(descriptor)) ?? []
        for rec in disabled { modelContext.delete(rec) }
        try? modelContext.save()
        invalidateCache()
        return disabled.count
    }

    /// 后台清理所有已标记“失效”的书源
    func deleteInvalidSources() -> Int {
        let all = (try? modelContext.fetch(FetchDescriptor<BookSourceRecord>())) ?? []
        var removed = 0
        for rec in all where rec.bookSourceGroup.contains("失效") || rec.bookSourceGroup.contains("无效") {
            modelContext.delete(rec)
            removed += 1
        }
        if removed > 0 {
            try? modelContext.save()
            invalidateCache()
        }
        return removed
    }

    /// 后台导出指定书源列表为 Legado 标准 JSON Data
    func exportJSONData(urls: [String]) -> Data? {
        let urlSet = Set(urls)
        let all = (try? modelContext.fetch(FetchDescriptor<BookSourceRecord>())) ?? []
        let filtered = all.filter { urlSet.contains($0.bookSourceUrl) }
        var jsonArray: [Any] = []
        jsonArray.reserveCapacity(filtered.count)
        for rec in filtered {
            if let d = rec.rawJSON.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: d) {
                jsonArray.append(obj)
            }
        }
        return try? JSONSerialization.data(withJSONObject: jsonArray, options: [.prettyPrinted])
    }

    /// 后台更新单个已编辑书源
    func upsertFullSource(_ source: LegadoBookSource) {
        let url = source.bookSourceUrl
        let descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate<BookSourceRecord> { $0.bookSourceUrl == url }
        )
        if let existing = try? modelContext.fetch(descriptor).first {
            existing.update(from: source)
        } else {
            modelContext.insert(BookSourceRecord(from: source))
        }
        try? modelContext.save()
        invalidateCache()
    }

    // MARK: - 容错与校验辅助

    private static func isValidSourceURL(_ urlString: String) -> Bool {
        guard !urlString.isEmpty else { return false }
        let lower = urlString.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return false }
        return URL(string: urlString)?.host?.isEmpty == false
    }

    private static func removeInvalidTag(from group: String) -> String {
        group
            .split(whereSeparator: { ",，;；".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "失效" && $0 != "无效" }
            .joined(separator: ",")
    }

    private static func parseInt(_ value: Any?, default def: Int) -> Int {
        if let i = value as? Int { return i }
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String, let i = Int(s) { return i }
        return def
    }

    private static func parseInt64(_ value: Any?, default def: Int64) -> Int64 {
        if let i = value as? Int64 { return i }
        if let n = value as? NSNumber { return n.int64Value }
        if let s = value as? String, let i = Int64(s) { return i }
        return def
    }

    private static func parseBool(_ value: Any?, default def: Bool) -> Bool {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.intValue != 0 }
        if let s = value as? String { return s.lowercased() == "true" || s == "1" }
        return def
    }
}
