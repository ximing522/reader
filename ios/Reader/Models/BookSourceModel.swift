import Foundation
import SwiftData

// MARK: - Legado JSON 规则结构体（100% 兼容安卓阅读 3.0 书源格式）

struct SearchRule: Codable, Hashable, Sendable {
    var checkKeyWord: String?
    var bookList: String?
    var name: String?
    var author: String?
    var intro: String?
    var kind: String?
    var lastChapter: String?
    var updateTime: String?
    var bookUrl: String?
    var coverUrl: String?
    var wordCount: String?
}

struct ExploreRule: Codable, Hashable, Sendable {
    var bookList: String?
    var name: String?
    var author: String?
    var intro: String?
    var kind: String?
    var lastChapter: String?
    var updateTime: String?
    var bookUrl: String?
    var coverUrl: String?
    var wordCount: String?
}

struct BookInfoRule: Codable, Hashable, Sendable {
    var `init`: String?
    var name: String?
    var author: String?
    var intro: String?
    var kind: String?
    var lastChapter: String?
    var updateTime: String?
    var coverUrl: String?
    var tocUrl: String?
    var wordCount: String?
    var canReName: String?
}

struct TocRule: Codable, Hashable, Sendable {
    var preUpdateJs: String?
    var chapterList: String?
    var chapterName: String?
    var chapterUrl: String?
    var formatJs: String?
    var isVolume: String?
    var isVip: String?
    var isPay: String?
    var updateTime: String?
    var nextTocUrl: String?
}

struct ContentRule: Codable, Hashable, Sendable {
    var content: String?
    var title: String?
    var nextContentUrl: String?
    var webJs: String?
    var sourceRegex: String?
    var replaceRegex: String?
    var imageStyle: String?
    var payAction: String?
}

struct ExploreKind: Identifiable, Hashable, Sendable {
    var id: String { "\(title)|\(url ?? "")" }
    var title: String
    var url: String?
}

/// 完整 Legado 书源模型（容错解码各种社区书源变体）
struct LegadoBookSource: Codable, Identifiable, Hashable, Sendable {
    var id: String { bookSourceUrl }

    var bookSourceName: String
    var bookSourceGroup: String?
    var bookSourceUrl: String
    var bookSourceType: Int
    var bookUrlPattern: String?
    var customOrder: Int
    var enabled: Bool
    var enabledExplore: Bool
    var concurrentRate: String?
    var header: String?
    var loginUrl: String?
    var loginUi: String?
    var loginCheckJs: String?
    var jsLib: String?
    var lastUpdateTime: Int64
    var weight: Int
    var exploreUrl: String?
    var ruleExplore: ExploreRule?
    var searchUrl: String?
    var ruleSearch: SearchRule?
    var ruleBookInfo: BookInfoRule?
    var ruleToc: TocRule?
    var ruleContent: ContentRule?
    var bookSourceComment: String?
    var respondTime: Int64

    init(
        bookSourceName: String = "",
        bookSourceGroup: String? = nil,
        bookSourceUrl: String = "",
        bookSourceType: Int = 0,
        bookUrlPattern: String? = nil,
        customOrder: Int = 0,
        enabled: Bool = true,
        enabledExplore: Bool = true,
        concurrentRate: String? = nil,
        header: String? = nil,
        loginUrl: String? = nil,
        loginUi: String? = nil,
        loginCheckJs: String? = nil,
        jsLib: String? = nil,
        lastUpdateTime: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        weight: Int = 0,
        exploreUrl: String? = nil,
        ruleExplore: ExploreRule? = nil,
        searchUrl: String? = nil,
        ruleSearch: SearchRule? = nil,
        ruleBookInfo: BookInfoRule? = nil,
        ruleToc: TocRule? = nil,
        ruleContent: ContentRule? = nil,
        bookSourceComment: String? = nil,
        respondTime: Int64 = 180000
    ) {
        self.bookSourceName = bookSourceName
        self.bookSourceGroup = bookSourceGroup
        self.bookSourceUrl = bookSourceUrl
        self.bookSourceType = bookSourceType
        self.bookUrlPattern = bookUrlPattern
        self.customOrder = customOrder
        self.enabled = enabled
        self.enabledExplore = enabledExplore
        self.concurrentRate = concurrentRate
        self.header = header
        self.loginUrl = loginUrl
        self.loginUi = loginUi
        self.loginCheckJs = loginCheckJs
        self.jsLib = jsLib
        self.lastUpdateTime = lastUpdateTime
        self.weight = weight
        self.exploreUrl = exploreUrl
        self.ruleExplore = ruleExplore
        self.searchUrl = searchUrl
        self.ruleSearch = ruleSearch
        self.ruleBookInfo = ruleBookInfo
        self.ruleToc = ruleToc
        self.ruleContent = ruleContent
        self.bookSourceComment = bookSourceComment
        self.respondTime = respondTime
    }

    enum CodingKeys: String, CodingKey {
        case bookSourceName, bookSourceGroup, bookSourceUrl, bookSourceType
        case bookUrlPattern, customOrder, enabled, enabledExplore
        case concurrentRate, header, loginUrl, loginUi, loginCheckJs, jsLib
        case lastUpdateTime, weight, exploreUrl, ruleExplore
        case searchUrl, ruleSearch, ruleBookInfo, ruleToc, ruleContent
        case bookSourceComment, respondTime
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.bookSourceName = (try? c.decode(String.self, forKey: .bookSourceName)) ?? "未命名书源"
        self.bookSourceGroup = try? c.decode(String.self, forKey: .bookSourceGroup)
        self.bookSourceUrl = (try? c.decode(String.self, forKey: .bookSourceUrl)) ?? ""
        self.bookSourceType = Self.decodeInt(c, key: .bookSourceType, default: 0)
        self.bookUrlPattern = try? c.decode(String.self, forKey: .bookUrlPattern)
        self.customOrder = Self.decodeInt(c, key: .customOrder, default: 0)
        self.enabled = Self.decodeBool(c, key: .enabled, default: true)
        self.enabledExplore = Self.decodeBool(c, key: .enabledExplore, default: true)
        self.concurrentRate = Self.decodeFlexibleString(c, key: .concurrentRate)
        self.header = try? c.decode(String.self, forKey: .header)
        self.loginUrl = try? c.decode(String.self, forKey: .loginUrl)
        self.loginUi = try? c.decode(String.self, forKey: .loginUi)
        self.loginCheckJs = try? c.decode(String.self, forKey: .loginCheckJs)
        self.jsLib = try? c.decode(String.self, forKey: .jsLib)
        self.lastUpdateTime = Self.decodeInt64(c, key: .lastUpdateTime, default: Int64(Date().timeIntervalSince1970 * 1000))
        self.weight = Self.decodeInt(c, key: .weight, default: 0)
        self.exploreUrl = try? c.decode(String.self, forKey: .exploreUrl)
        self.ruleExplore = Self.decodeRule(ExploreRule.self, container: c, key: .ruleExplore)
        self.searchUrl = try? c.decode(String.self, forKey: .searchUrl)
        self.ruleSearch = Self.decodeRule(SearchRule.self, container: c, key: .ruleSearch)
        self.ruleBookInfo = Self.decodeRule(BookInfoRule.self, container: c, key: .ruleBookInfo)
        self.ruleToc = Self.decodeRule(TocRule.self, container: c, key: .ruleToc)
        self.ruleContent = Self.decodeRule(ContentRule.self, container: c, key: .ruleContent)
        self.bookSourceComment = try? c.decode(String.self, forKey: .bookSourceComment)
        self.respondTime = Self.decodeInt64(c, key: .respondTime, default: 180000)
    }

    private static func decodeInt(_ c: KeyedDecodingContainer<CodingKeys>, key: CodingKeys, default def: Int) -> Int {
        if let v = try? c.decode(Int.self, forKey: key) { return v }
        if let s = try? c.decode(String.self, forKey: key), let v = Int(s) { return v }
        return def
    }

    private static func decodeInt64(_ c: KeyedDecodingContainer<CodingKeys>, key: CodingKeys, default def: Int64) -> Int64 {
        if let v = try? c.decode(Int64.self, forKey: key) { return v }
        if let v = try? c.decode(Double.self, forKey: key) { return Int64(v) }
        if let s = try? c.decode(String.self, forKey: key), let v = Int64(s) { return v }
        return def
    }

    private static func decodeBool(_ c: KeyedDecodingContainer<CodingKeys>, key: CodingKeys, default def: Bool) -> Bool {
        if let v = try? c.decode(Bool.self, forKey: key) { return v }
        if let i = try? c.decode(Int.self, forKey: key) { return i != 0 }
        if let s = try? c.decode(String.self, forKey: key) {
            return s.lowercased() == "true" || s == "1"
        }
        return def
    }

    private static func decodeFlexibleString(_ c: KeyedDecodingContainer<CodingKeys>, key: CodingKeys) -> String? {
        if let s = try? c.decode(String.self, forKey: key) { return s }
        if let i = try? c.decode(Int.self, forKey: key) { return String(i) }
        return nil
    }

    private static func decodeRule<T: Decodable>(_ type: T.Type, container c: KeyedDecodingContainer<CodingKeys>, key: CodingKeys) -> T? {
        if let obj = try? c.decode(T.self, forKey: key) {
            return obj
        }
        if let str = try? c.decode(String.self, forKey: key),
           let data = str.data(using: .utf8),
           let obj = try? JSONDecoder().decode(T.self, from: data) {
            return obj
        }
        return nil
    }

    /// 解析书源自定义请求头（支持 JSON 字典或简单 key:value）
    func parsedHeaderMap() -> [String: String] {
        guard let raw = header?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return [:]
        }
        var headerText = raw
        if headerText.hasPrefix("@js:") || headerText.hasPrefix("<js>") {
            let evaluated = JSRuntime.evaluateRuleJS(headerText, context: JSExecutionContext(baseUrl: bookSourceUrl, source: self))
            headerText = evaluated ?? ""
        }
        if let data = headerText.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            var res: [String: String] = [:]
            for (k, v) in dict {
                res[k] = "\(v)"
            }
            return res
        }
        return [:]
    }

    /// 解析发现频道列表（同时支持 Legado `名称::URL` 与 JSON 数组格式）
    func parseExploreKinds() -> [ExploreKind] {
        guard var raw = exploreUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return []
        }
        if raw.hasPrefix("@js:") || raw.hasPrefix("<js>") {
            raw = JSRuntime.evaluateRuleJS(raw, context: JSExecutionContext(baseUrl: bookSourceUrl, source: self)) ?? ""
        }
        raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return [] }

        // JSON 数组格式: [{"title":"玄幻","url":"/sort/1/{{page}}.html"}]
        if raw.hasPrefix("["), let data = raw.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            return arr.compactMap { item in
                let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let url = (item["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return nil }
                return ExploreKind(title: title, url: (url?.isEmpty == true) ? nil : url)
            }
        }

        // 传统 Legado 格式: 标题::URL&&标题2::URL2 或按换行分隔
        let normalized = raw.replacingOccurrences(of: "&&", with: "\n")
        return normalized
            .components(separatedBy: .newlines)
            .compactMap { line -> ExploreKind? in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                let parts = trimmed.components(separatedBy: "::")
                let title = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return nil }
                let url = parts.count > 1 ? parts.dropFirst().joined(separator: "::").trimmingCharacters(in: .whitespacesAndNewlines) : nil
                return ExploreKind(title: title, url: (url?.isEmpty == true) ? nil : url)
            }
    }

    static func decodeSources(from data: Data) throws -> [LegadoBookSource] {
        let decoder = JSONDecoder()
        if let list = try? decoder.decode([LegadoBookSource].self, from: data) {
            return list.filter { !$0.bookSourceUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        if let single = try? decoder.decode(LegadoBookSource.self, from: data),
           !single.bookSourceUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return [single]
        }
        throw NSError(domain: "BookSource", code: 400, userInfo: [NSLocalizedDescriptionKey: "无法解析书源 JSON，请检查是否为有效的 Legado 阅读3 书源格式"])
    }
}

/// SwiftData 书源存储记录（保存原始 JSON 保证导出零丢失）
@Model
final class BookSourceRecord {
    var bookSourceUrl: String = ""
    var bookSourceName: String = ""
    var bookSourceGroup: String = ""
    var bookSourceType: Int = 0
    var enabled: Bool = true
    var enabledExplore: Bool = true
    var customOrder: Int = 0
    var weight: Int = 0
    var respondTime: Int64 = 180000
    var lastUpdateTime: Date = Date()
    var hasExplore: Bool = false
    var rawJSON: String = "{}"

    init(
        bookSourceUrl: String,
        bookSourceName: String,
        bookSourceGroup: String,
        bookSourceType: Int,
        enabled: Bool,
        enabledExplore: Bool,
        customOrder: Int,
        weight: Int,
        respondTime: Int64,
        hasExplore: Bool,
        rawJSON: String
    ) {
        self.bookSourceUrl = bookSourceUrl
        self.bookSourceName = bookSourceName
        self.bookSourceGroup = bookSourceGroup
        self.bookSourceType = bookSourceType
        self.enabled = enabled
        self.enabledExplore = enabledExplore
        self.customOrder = customOrder
        self.weight = weight
        self.respondTime = respondTime
        self.lastUpdateTime = Date()
        self.hasExplore = hasExplore
        self.rawJSON = rawJSON
    }

    init(from source: LegadoBookSource) {
        self.bookSourceUrl = source.bookSourceUrl
        self.bookSourceName = source.bookSourceName
        self.bookSourceGroup = source.bookSourceGroup ?? ""
        self.bookSourceType = source.bookSourceType
        self.enabled = source.enabled
        self.enabledExplore = source.enabledExplore
        self.customOrder = source.customOrder
        self.weight = source.weight
        self.respondTime = source.respondTime
        self.lastUpdateTime = Date(timeIntervalSince1970: Double(source.lastUpdateTime) / 1000.0)
        self.hasExplore = !(source.exploreUrl?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(source), let json = String(data: data, encoding: .utf8) {
            self.rawJSON = json
        } else {
            self.rawJSON = "{}"
        }
    }

    func update(from source: LegadoBookSource) {
        self.bookSourceName = source.bookSourceName
        self.bookSourceGroup = source.bookSourceGroup ?? ""
        self.bookSourceType = source.bookSourceType
        self.enabled = source.enabled
        self.enabledExplore = source.enabledExplore
        self.customOrder = source.customOrder
        self.weight = source.weight
        self.respondTime = source.respondTime
        self.lastUpdateTime = Date()
        self.hasExplore = !(source.exploreUrl?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(source), let json = String(data: data, encoding: .utf8) {
            self.rawJSON = json
        }
    }

    func toLegadoSource() -> LegadoBookSource? {
        guard let data = rawJSON.data(using: .utf8),
              var decoded = try? JSONDecoder().decode(LegadoBookSource.self, from: data) else {
            return nil
        }
        decoded.enabled = self.enabled
        decoded.enabledExplore = self.enabledExplore
        decoded.customOrder = self.customOrder
        decoded.weight = self.weight
        decoded.respondTime = self.respondTime
        return decoded
    }
}
