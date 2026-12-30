import Foundation
import SwiftData

/// RSS 订阅源 SwiftData 模型（对齐安卓开源阅读 RSS 订阅模块）
@Model
final class RssSourceRecord {
    var sourceUrl: String = ""
    var sourceName: String = ""
    var sourceGroup: String = "默认"
    var sourceIcon: String?
    var enabled: Bool = true
    var lastUpdateTime: Date = Date()

    init(
        sourceUrl: String,
        sourceName: String,
        sourceGroup: String = "默认",
        sourceIcon: String? = nil,
        enabled: Bool = true
    ) {
        self.sourceUrl = sourceUrl
        self.sourceName = sourceName
        self.sourceGroup = sourceGroup
        self.sourceIcon = sourceIcon
        self.enabled = enabled
        self.lastUpdateTime = Date()
    }
}

/// 解析后的 RSS / Atom 文章条目
struct RssArticleItem: Identifiable, Hashable, Sendable {
    var id: String { link.isEmpty ? "\(title)|\(pubDate)" : link }
    var title: String
    var link: String
    var summary: String
    var pubDate: String
    var sourceName: String
}

/// 原生 XMLParser 实现的标准 RSS 2.0 / Atom 订阅解析器
final class RssFeedParser: NSObject, XMLParserDelegate {
    private var articles: [RssArticleItem] = []
    private let sourceName: String

    private var insideItem = false
    private var currentElement = ""
    private var curTitle = ""
    private var curLink = ""
    private var curDesc = ""
    private var curDate = ""

    private init(sourceName: String) {
        self.sourceName = sourceName
    }

    static func fetchArticles(from sourceUrl: String, sourceName: String) async throws -> [RssArticleItem] {
        let resp = try await NetworkClient.shared.request(urlString: sourceUrl)
        guard let data = resp.body.data(using: .utf8) else { return [] }
        let parserObj = RssFeedParser(sourceName: sourceName)
        let xmlParser = XMLParser(data: data)
        xmlParser.delegate = parserObj
        xmlParser.parse()
        return parserObj.articles
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let lower = elementName.lowercased()
        currentElement = lower
        if lower == "item" || lower == "entry" {
            insideItem = true
            curTitle = ""
            curLink = ""
            curDesc = ""
            curDate = ""
        } else if insideItem && lower == "link", let href = attributeDict["href"], !href.isEmpty {
            curLink = href
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard insideItem else { return }
        switch currentElement {
        case "title": curTitle += string
        case "link": curLink += string
        case "description", "summary", "content", "content:encoded": curDesc += string
        case "pubdate", "updated", "published", "dc:date": curDate += string
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let lower = elementName.lowercased()
        if lower == "item" || lower == "entry" {
            insideItem = false
            let title = HtmlFormatter.unescape(curTitle).trimmingCharacters(in: .whitespacesAndNewlines)
            let link = curLink.trimmingCharacters(in: .whitespacesAndNewlines)
            let summary = HtmlFormatter.formatContent(curDesc)
            let date = curDate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                articles.append(RssArticleItem(
                    title: title,
                    link: link,
                    summary: summary,
                    pubDate: date,
                    sourceName: sourceName
                ))
            }
        }
        currentElement = ""
    }
}
