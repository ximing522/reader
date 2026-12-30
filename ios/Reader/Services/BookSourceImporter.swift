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

/// 零重序列化流式 JSON 对象分片器：
/// 直接在 UTF-8 原始字节流上切分顶层数组 `[ {...}, {...} ]` 或单个对象 `{...}` 的精确字节区间，
/// 避免将数千条书源一次性反序列化成庞大的 Objective-C `[[String: Any]]` 对象图，也无需逐条重序列化 `rawJSON`，内存峰值降低一个数量级。
enum StreamingJSONArraySplitter {
    static func splitTopLevelObjectRanges(in data: Data) throws -> [Range<Data.Index>] {
        let bytes = data
        var idx = bytes.startIndex

        // 跳过 UTF-8 BOM
        if bytes.count >= 3,
           bytes[idx] == 0xEF,
           bytes[bytes.index(idx, offsetBy: 1)] == 0xBB,
           bytes[bytes.index(idx, offsetBy: 2)] == 0xBF {
            idx = bytes.index(idx, offsetBy: 3)
        }

        func skipWhitespace(_ i: inout Data.Index) {
            while i < bytes.endIndex {
                let b = bytes[i]
                if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D {
                    i = bytes.index(after: i)
                } else {
                    break
                }
            }
        }

        skipWhitespace(&idx)
        guard idx < bytes.endIndex else {
            throw NSError(domain: "BookSourceImport", code: 400, userInfo: [NSLocalizedDescriptionKey: "书源 JSON 内容为空"])
        }

        let firstByte = bytes[idx]
        if firstByte == 0x7B { // '{' 单个书源对象
            var end = bytes.endIndex
            while end > idx {
                let prev = bytes.index(before: end)
                let b = bytes[prev]
                if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D {
                    end = prev
                } else {
                    break
                }
            }
            guard end > idx, bytes[bytes.index(before: end)] == 0x7D else {
                throw NSError(domain: "BookSourceImport", code: 400, userInfo: [NSLocalizedDescriptionKey: "无效的单条书源 JSON 对象"])
            }
            return [idx..<end]
        }

        guard firstByte == 0x5B else { // '['
            throw NSError(domain: "BookSourceImport", code: 400, userInfo: [NSLocalizedDescriptionKey: "无效的 Legado 书源 JSON 格式（需为 JSON 数组或对象）"])
        }

        idx = bytes.index(after: idx)
        var ranges: [Range<Data.Index>] = []
        var depth = 0
        var inString = false
        var escaped = false
        var objectStart: Data.Index? = nil

        while idx < bytes.endIndex {
            let b = bytes[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if b == 0x5C { // '\'
                    escaped = true
                } else if b == 0x22 { // '"'
                    inString = false
                }
            } else {
                if b == 0x22 { // '"'
                    inString = true
                } else if b == 0x7B { // '{'
                    if depth == 0 {
                        objectStart = idx
                    }
                    depth += 1
                } else if b == 0x7D { // '}'
                    depth -= 1
                    if depth == 0, let start = objectStart {
                        let end = bytes.index(after: idx)
                        ranges.append(start..<end)
                        objectStart = nil
                    } else if depth < 0 {
                        throw NSError(domain: "BookSourceImport", code: 400, userInfo: [NSLocalizedDescriptionKey: "书源 JSON 括号不匹配"])
                    }
                } else if b == 0x5D && depth == 0 { // 顶层 ']'
                    break
                }
            }
            idx = bytes.index(after: idx)
        }

        return ranges
    }
}

/// 轻量级书源导入元数据解码结构（仅提取列表/入库索引字段，跳过其余规则字典解析）
private struct BookSourceImportMetadata: Decodable {
    let bookSourceUrl: String?
    let bookSourceName: String?
    let bookSourceGroup: String?
    let bookSourceType: FlexibleInt?
    let enabled: FlexibleBool?
    let enabledExplore: FlexibleBool?
    let customOrder: FlexibleInt?
    let weight: FlexibleInt?
    let respondTime: FlexibleInt64?
    let searchUrl: String?
    let exploreUrl: String?
}

private struct FlexibleInt: Decodable {
    let value: Int
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int.self) { value = i }
        else if let d = try? c.decode(Double.self) { value = Int(d) }
        else if let s = try? c.decode(String.self), let i = Int(s) { value = i }
        else { value = 0 }
    }
}

private struct FlexibleInt64: Decodable {
    let value: Int64
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int64.self) { value = i }
        else if let d = try? c.decode(Double.self) { value = Int64(d) }
        else if let s = try? c.decode(String.self), let i = Int64(s) { value = i }
        else { value = 180000 }
    }
}

private struct FlexibleBool: Decodable {
    let value: Bool
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { value = b }
        else if let i = try? c.decode(Int.self) { value = i != 0 }
        else if let s = try? c.decode(String.self) { value = s.lowercased() == "true" || s == "1" }
        else { value = true }
    }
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

/// 后台 SwiftData @ModelActor：流式分片解析 + 只拉 URL 建索引 + 零重序列化 rawJSON + 节流进度回调，
/// 保证 5000+ 书源低内存峰值导入，导入完成即刻丝滑滚动与毫秒级检索。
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

    /// 供备份恢复等外部批量写入后立即失效内存书源索引缓存
    func invalidateExternalCache() {
        invalidateCache()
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

    /// 流式分片后台异步导入书源：
    /// 1. 原始 UTF-8 字节流切分对象区间，直接复用原始切片作为 rawJSON（零重序列化、极低内存峰值）
    /// 2. 仅拉取已有书源的 `bookSourceUrl` 字段建 Set 索引（绝不把旧 rawJSON 全部加载进内存）
    /// 3. 每 200 条提交一次事务，进度回调按 120ms 节流避免主线程刷新风暴
    /// 4. 导入完毕直接预热轻量摘要索引，立即可滚动可搜索
    func importSourcesDetailed(
        from data: Data,
        onProgress: @Sendable @escaping (Int, Int) -> Void
    ) async throws -> BookSourceImportReport {
        invalidateCache()

        let objectRanges = try StreamingJSONArraySplitter.splitTopLevelObjectRanges(in: data)
        let total = objectRanges.count
        guard total > 0 else {
            return BookSourceImportReport(importedCount: 0, autoIsolatedCount: 0, skippedMalformedCount: 0)
        }
        onProgress(0, total)

        // 仅拉取 URL 索引列，跳过数 MB 的 rawJSON 字段
        var urlOnlyDescriptor = FetchDescriptor<BookSourceRecord>()
        urlOnlyDescriptor.propertiesToFetch = [\.bookSourceUrl]
        let existingUrlRows = (try? modelContext.fetch(urlOnlyDescriptor)) ?? []
        var existingUrlSet = Set<String>(minimumCapacity: existingUrlRows.count + total)
        for row in existingUrlRows {
            existingUrlSet.insert(row.bookSourceUrl)
        }

        let decoder = JSONDecoder()
        let batchSize = 200
        var importedCount = 0
        var autoIsolatedCount = 0
        var skippedMalformedCount = 0
        var pendingBatch = 0
        var lastProgressEmit = Date.distantPast

        for (idx, range) in objectRanges.enumerated() {
            if idx % 50 == 0 {
                await Task.yield()
            }

            let slice = data.subdata(in: range)
            guard let meta = try? decoder.decode(BookSourceImportMetadata.self, from: slice) else {
                skippedMalformedCount += 1
                continue
            }

            let url = (meta.bookSourceUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.isValidSourceURL(url) else {
                skippedMalformedCount += 1
                continue
            }

            let trimmedName = (meta.bookSourceName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let safeName = trimmedName.isEmpty ? "未命名书源" : trimmedName
            var group = (meta.bookSourceGroup ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let type = meta.bookSourceType?.value ?? 0
            var enabled = meta.enabled?.value ?? true
            let enabledExplore = meta.enabledExplore?.value ?? true
            let customOrder = meta.customOrder?.value ?? 0
            let weight = meta.weight?.value ?? 0
            let respondTime = meta.respondTime?.value ?? 180000
            let searchUrl = (meta.searchUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let exploreUrl = (meta.exploreUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let hasExplore = !exploreUrl.isEmpty

            let alreadyMarkedInvalid = group.contains("失效") || group.contains("无效")
            let hasNoUsableEntry = searchUrl.isEmpty && exploreUrl.isEmpty
            if alreadyMarkedInvalid || hasNoUsableEntry {
                enabled = false
                if !group.contains("失效") {
                    group = group.isEmpty ? "失效" : "\(group),失效"
                }
                autoIsolatedCount += 1
            }

            // 直接复用原始 JSON 字节切片作为 rawJSON（零重序列化开销）
            let rawJSON = String(data: slice, encoding: .utf8) ?? "{}"

            if existingUrlSet.contains(url) {
                let targetDesc = FetchDescriptor<BookSourceRecord>(
                    predicate: #Predicate<BookSourceRecord> { $0.bookSourceUrl == url }
                )
                if let existing = try? modelContext.fetch(targetDesc).first {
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
                }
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
                existingUrlSet.insert(url)
            }

            importedCount += 1
            pendingBatch += 1

            if pendingBatch >= batchSize || idx == total - 1 {
                try modelContext.save()
                pendingBatch = 0
            }

            let now = Date()
            if idx == total - 1 || now.timeIntervalSince(lastProgressEmit) >= 0.12 {
                lastProgressEmit = now
                onProgress(idx + 1, total)
            }
        }

        if pendingBatch > 0 {
            try modelContext.save()
        }
        onProgress(total, total)

        // 仅用轻量摘要列刷新缓存（跳过 rawJSON），导入结束即刻零卡顿渲染
        _ = ensureCacheLoaded()

        AppLogger.sourceImport.info("书源流式导入完成: 成功 \(importedCount), 隔离失效 \(autoIsolatedCount), 跳过非法 \(skippedMalformedCount)")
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

    /// 后台切换单个书源启停状态
    func setEnabled(url: String, enabled: Bool) {
        let descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate<BookSourceRecord> { $0.bookSourceUrl == url }
        )
        if let rec = try? modelContext.fetch(descriptor).first {
            rec.enabled = enabled
            if enabled && rec.bookSourceGroup.contains("失效") {
                rec.bookSourceGroup = Self.removeInvalidTag(from: rec.bookSourceGroup)
            }
            do {
                try modelContext.save()
            } catch {
                AppLogger.storage.error("更新书源启停状态失败: \(error.localizedDescription, privacy: .public)")
            }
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
            do {
                try modelContext.save()
            } catch {
                AppLogger.storage.error("删除书源失败: \(error.localizedDescription, privacy: .public)")
            }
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
        do {
            try modelContext.save()
        } catch {
            AppLogger.storage.error("批量更新书源失败: \(error.localizedDescription, privacy: .public)")
        }
        invalidateCache()
    }

    /// 后台单次事务批量写回书源健康校验结果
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
        do {
            try modelContext.save()
        } catch {
            AppLogger.storage.error("保存书源校验结果失败: \(error.localizedDescription, privacy: .public)")
        }
        invalidateCache()
    }

    /// 后台清理所有禁用书源
    func deleteDisabledSources() -> Int {
        let descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate<BookSourceRecord> { !$0.enabled }
        )
        let disabled = (try? modelContext.fetch(descriptor)) ?? []
        for rec in disabled { modelContext.delete(rec) }
        do {
            try modelContext.save()
        } catch {
            AppLogger.storage.error("清理禁用书源失败: \(error.localizedDescription, privacy: .public)")
        }
        invalidateCache()
        return disabled.count
    }

    /// 后台清理所有已标记“失效”的书源
    func deleteInvalidSources() -> Int {
        var descriptor = FetchDescriptor<BookSourceRecord>()
        descriptor.propertiesToFetch = [\.bookSourceGroup]
        let all = (try? modelContext.fetch(descriptor)) ?? []
        var removed = 0
        for rec in all where rec.bookSourceGroup.contains("失效") || rec.bookSourceGroup.contains("无效") {
            modelContext.delete(rec)
            removed += 1
        }
        if removed > 0 {
            do {
                try modelContext.save()
            } catch {
                AppLogger.storage.error("清理失效书源失败: \(error.localizedDescription, privacy: .public)")
            }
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
        do {
            try modelContext.save()
        } catch {
            AppLogger.storage.error("保存编辑书源失败: \(error.localizedDescription, privacy: .public)")
        }
        invalidateCache()
    }

    // MARK: - 容错与校验辅助

    static func isValidSourceURL(_ urlString: String) -> Bool {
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
}
