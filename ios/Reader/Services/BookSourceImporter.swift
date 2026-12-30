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
}

/// 书源统计与分组信息
struct BookSourceStats: Sendable {
    var totalCount: Int
    var enabledCount: Int
    var groups: [String]
}

/// 后台 SwiftData @ModelActor：将大批量 Legado 书源 JSON 解析、分批入库、筛选与导出全部放在后台线程执行，
/// 同时维护轻量摘要内存索引缓存，保证 5000+ 书源下分组切换与搜索毫秒级响应。
@ModelActor
actor BookSourceStoreActor {
    private var cachedSummaries: [BookSourceSummary]?
    private var cachedStats: BookSourceStats?

    private func invalidateCache() {
        cachedSummaries = nil
        cachedStats = nil
    }

    private func ensureCacheLoaded() -> ([BookSourceSummary], BookSourceStats) {
        if let summaries = cachedSummaries, let stats = cachedStats {
            return (summaries, stats)
        }
        let descriptor = FetchDescriptor<BookSourceRecord>(
            sortBy: [SortDescriptor(\.customOrder), SortDescriptor(\.bookSourceName)]
        )
        let all = (try? modelContext.fetch(descriptor)) ?? []
        var enabledCount = 0
        var groupSet = Set<String>()
        var summaries: [BookSourceSummary] = []
        summaries.reserveCapacity(all.count)

        for rec in all {
            if rec.enabled { enabledCount += 1 }
            if !rec.bookSourceGroup.isEmpty {
                for part in rec.bookSourceGroup.split(whereSeparator: { ",，;；".contains($0) }) {
                    let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { groupSet.insert(trimmed) }
                }
            }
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
        let stats = BookSourceStats(
            totalCount: all.count,
            enabledCount: enabledCount,
            groups: ["全部", "已启用", "已禁用"] + groupSet.sorted()
        )
        cachedSummaries = summaries
        cachedStats = stats
        return (summaries, stats)
    }

    /// 后台异步分批导入书源（支持单对象或数千条书源数组，每 200 条提交一次事务并汇报进度）
    func importSources(
        from data: Data,
        onProgress: @Sendable @escaping (Int, Int) -> Void
    ) throws -> Int {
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
        guard total > 0 else { return 0 }
        onProgress(0, total)

        // 2. 在后台上下文构建已有书源 URL 索引
        let existingRecords = (try? modelContext.fetch(FetchDescriptor<BookSourceRecord>())) ?? []
        var existingMap: [String: BookSourceRecord] = [:]
        existingMap.reserveCapacity(existingRecords.count)
        for rec in existingRecords {
            existingMap[rec.bookSourceUrl] = rec
        }

        // 3. 分批解析并入库（每 200 条保存一次，保持极低内存占用与丝滑进度反馈）
        let batchSize = 200
        var importedCount = 0

        for (idx, item) in rawItems.enumerated() {
            let url = (item["bookSourceUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !url.isEmpty else { continue }

            let name = (item["bookSourceName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let safeName = (name?.isEmpty == false) ? name! : "未命名书源"
            let group = (item["bookSourceGroup"] as? String) ?? ""
            let type = Self.parseInt(item["bookSourceType"], default: 0)
            let enabled = Self.parseBool(item["enabled"], default: true)
            let enabledExplore = Self.parseBool(item["enabledExplore"], default: true)
            let customOrder = Self.parseInt(item["customOrder"], default: 0)
            let weight = Self.parseInt(item["weight"], default: 0)
            let respondTime = Self.parseInt64(item["respondTime"], default: 180000)
            let exploreUrl = (item["exploreUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let hasExplore = !exploreUrl.isEmpty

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

        return importedCount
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
            if group == "已启用" && !rec.enabled { return false }
            if group == "已禁用" && rec.enabled { return false }
            if group != "全部" && group != "已启用" && group != "已禁用" {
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

    /// 后台查询启用的发现源摘要（零 JSON 解码开销）
    func fetchExploreSourceSummaries(filter: String = "") -> [BookSourceSummary] {
        let descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate<BookSourceRecord> { $0.enabled && $0.enabledExplore && $0.hasExplore },
            sortBy: [SortDescriptor(\.customOrder), SortDescriptor(\.bookSourceName)]
        )
        let records = (try? modelContext.fetch(descriptor)) ?? []
        let q = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return records.compactMap { rec in
            if !q.isEmpty && !rec.bookSourceName.localizedCaseInsensitiveContains(q) && !rec.bookSourceGroup.localizedCaseInsensitiveContains(q) {
                return nil
            }
            return BookSourceSummary(
                bookSourceUrl: rec.bookSourceUrl,
                bookSourceName: rec.bookSourceName,
                bookSourceGroup: rec.bookSourceGroup,
                enabled: rec.enabled,
                enabledExplore: rec.enabledExplore,
                hasExplore: rec.hasExplore,
                customOrder: rec.customOrder
            )
        }
    }

    /// 后台按需加载单个书源完整模型
    func fetchFullSource(url: String) -> LegadoBookSource? {
        let descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate<BookSourceRecord> { $0.bookSourceUrl == url }
        )
        return (try? modelContext.fetch(descriptor).first)?.toLegadoSource()
    }

    /// 后台加载全部已启用书源（用于并发搜书与换源，避免阻塞主线程）
    func fetchEnabledFullSources() -> [LegadoBookSource] {
        let descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate<BookSourceRecord> { $0.enabled },
            sortBy: [SortDescriptor(\.customOrder)]
        )
        let records = (try? modelContext.fetch(descriptor)) ?? []
        return records.compactMap { $0.toLegadoSource() }
    }

    /// 后台切换单个书源启停状态
    func setEnabled(url: String, enabled: Bool) {
        invalidateCache()
        let descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate<BookSourceRecord> { $0.bookSourceUrl == url }
        )
        if let rec = try? modelContext.fetch(descriptor).first {
            rec.enabled = enabled
            try? modelContext.save()
        }
    }

    /// 后台删除单个书源
    func deleteSource(url: String) {
        invalidateCache()
        let descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate<BookSourceRecord> { $0.bookSourceUrl == url }
        )
        if let rec = try? modelContext.fetch(descriptor).first {
            modelContext.delete(rec)
            try? modelContext.save()
        }
    }

    /// 后台批量启停或批量设置分组
    func batchUpdate(urls: [String], enabled: Bool? = nil, groupName: String? = nil) {
        invalidateCache()
        let urlSet = Set(urls)
        let all = (try? modelContext.fetch(FetchDescriptor<BookSourceRecord>())) ?? []
        for rec in all where urlSet.contains(rec.bookSourceUrl) {
            if let enabled { rec.enabled = enabled }
            if let groupName { rec.bookSourceGroup = groupName }
        }
        try? modelContext.save()
    }

    /// 后台清理所有禁用书源
    func deleteDisabledSources() -> Int {
        invalidateCache()
        let descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate<BookSourceRecord> { !$0.enabled }
        )
        let disabled = (try? modelContext.fetch(descriptor)) ?? []
        for rec in disabled { modelContext.delete(rec) }
        try? modelContext.save()
        return disabled.count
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
        invalidateCache()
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
    }

    // MARK: - 容错字段解析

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
