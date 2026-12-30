import Foundation
import SwiftSoup
import ZIPFoundation

/// 纯 Swift 原生 EPUB 解析器（基于 ZIPFoundation + SwiftSoup，支持 EPUB2 NCX 与 EPUB3 Nav、封面提取与按章阅读）
enum EpubBookParser {
    struct EpubMetadata {
        var title: String
        var author: String
        var intro: String?
        var coverFileName: String?
        var chapters: [ParsedChapter]
    }

    static func parse(epubURL: URL, bookId: String) throws -> EpubMetadata {
        let extractDir = AppFileManager.epubCacheDirectory.appendingPathComponent(bookId, isDirectory: true)
        if FileManager.default.fileExists(atPath: extractDir.path) {
            try? FileManager.default.removeItem(at: extractDir)
        }
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
        try FileManager.default.unzipItem(at: epubURL, to: extractDir)

        // 1. 解析 META-INF/container.xml 找到 OPF 路径
        let containerURL = extractDir.appendingPathComponent("META-INF/container.xml")
        var opfRelPath = "OEBPS/content.opf"
        if let containerXML = try? String(contentsOf: containerURL, encoding: .utf8),
           let doc = try? SwiftSoup.parse(containerXML, "", Parser.xmlParser()),
           let rootfile = try? doc.select("rootfile").first(),
           let path = try? rootfile.attr("full-path"), !path.isEmpty {
            opfRelPath = path
        }

        let opfURL = extractDir.appendingPathComponent(opfRelPath)
        let opfDir = opfURL.deletingLastPathComponent()
        let opfXML = (try? String(contentsOf: opfURL, encoding: .utf8)) ?? ""
        let opfDoc = try SwiftSoup.parse(opfXML, "", Parser.xmlParser())

        // 2. 元数据提取
        let fallbackTitle = epubURL.deletingPathExtension().lastPathComponent
        let title = ((try? opfDoc.select("title, dc|title").first()?.text())?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackTitle
        let author = ((try? opfDoc.select("creator, dc|creator").first()?.text())?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "未知作者"
        let intro = (try? opfDoc.select("description, dc|description").first()?.text())?.trimmingCharacters(in: .whitespacesAndNewlines)

        // 3. Manifest 映射表 (id -> href, media-type)
        var manifestHref: [String: String] = [:]
        var manifestType: [String: String] = [:]
        var coverItemId: String? = nil
        var navHref: String? = nil
        var ncxHref: String? = nil

        if let metaCover = try? opfDoc.select("meta[name=cover]").first() {
            coverItemId = try? metaCover.attr("content")
        }

        if let items = try? opfDoc.select("manifest item").array() {
            for item in items {
                let id = (try? item.attr("id")) ?? ""
                let href = (try? item.attr("href")) ?? ""
                let mediaType = (try? item.attr("media-type")) ?? ""
                let props = (try? item.attr("properties")) ?? ""
                if !id.isEmpty && !href.isEmpty {
                    manifestHref[id] = href
                    manifestType[id] = mediaType
                }
                if props.contains("cover-image") { coverItemId = id }
                if props.contains("nav") { navHref = href }
                if mediaType.contains("dtbncx") || href.lowercased().hasSuffix(".ncx") { ncxHref = href }
            }
        }

        // 4. 提取封面图到本地 Covers 目录
        var savedCoverName: String? = nil
        let coverHref = coverItemId.flatMap { manifestHref[$0] }
            ?? manifestHref.first(where: { $0.key.lowercased().contains("cover") && (manifestType[$0.key]?.hasPrefix("image/") ?? false) })?.value
        if let coverHref {
            let decodedHref = coverHref.removingPercentEncoding ?? coverHref
            let srcCover = opfDir.appendingPathComponent(decodedHref)
            if FileManager.default.fileExists(atPath: srcCover.path) {
                let ext = srcCover.pathExtension.isEmpty ? "jpg" : srcCover.pathExtension
                let destName = "\(bookId)_cover.\(ext)"
                let destURL = AppFileManager.coversDirectory.appendingPathComponent(destName)
                try? FileManager.default.removeItem(at: destURL)
                try? FileManager.default.copyItem(at: srcCover, to: destURL)
                savedCoverName = destURL.path
            }
        }

        // 5. 解析 NCX / Nav 目录标题映射 (href -> title)
        var titleByHref: [String: String] = [:]
        if let ncxHref {
            let ncxURL = opfDir.appendingPathComponent(ncxHref.removingPercentEncoding ?? ncxHref)
            if let ncxXML = try? String(contentsOf: ncxURL, encoding: .utf8),
               let ncxDoc = try? SwiftSoup.parse(ncxXML, "", Parser.xmlParser()),
               let navPoints = try? ncxDoc.select("navPoint").array() {
                for np in navPoints {
                    let label = (try? np.select("navLabel text").first()?.text())?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let src = (try? np.select("content").first()?.attr("src")) ?? ""
                    let cleanSrc = src.components(separatedBy: "#").first ?? src
                    if !label.isEmpty && !cleanSrc.isEmpty && titleByHref[cleanSrc] == nil {
                        titleByHref[cleanSrc] = label
                    }
                }
            }
        } else if let navHref {
            let navURL = opfDir.appendingPathComponent(navHref.removingPercentEncoding ?? navHref)
            if let navHTML = try? String(contentsOf: navURL, encoding: .utf8),
               let navDoc = try? SwiftSoup.parse(navHTML),
               let links = try? navDoc.select("nav a").array() {
                for a in links {
                    let label = (try? a.text())?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let href = (try? a.attr("href")) ?? ""
                    let cleanHref = href.components(separatedBy: "#").first ?? href
                    if !label.isEmpty && !cleanHref.isEmpty && titleByHref[cleanHref] == nil {
                        titleByHref[cleanHref] = label
                    }
                }
            }
        }

        // 6. 按 spine 阅读顺序生成章节列表
        var chapters: [ParsedChapter] = []
        if let itemrefs = try? opfDoc.select("spine itemref").array() {
            for ref in itemrefs {
                let idref = (try? ref.attr("idref")) ?? ""
                guard let href = manifestHref[idref] else { continue }
                let decodedHref = href.removingPercentEncoding ?? href
                let chapFileURL = opfDir.appendingPathComponent(decodedHref)
                guard FileManager.default.fileExists(atPath: chapFileURL.path) else { continue }

                var chapTitle = titleByHref[href] ?? titleByHref[decodedHref]
                if chapTitle == nil {
                    // 尝试从章节 HTML 的 h1/h2/title 读取标题
                    if let html = try? String(contentsOf: chapFileURL, encoding: .utf8),
                       let doc = try? SwiftSoup.parse(html) {
                        chapTitle = (try? doc.select("h1, h2, h3, title").first()?.text())?.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                let finalTitle = (chapTitle?.isEmpty == false) ? chapTitle! : "第 \(chapters.count + 1) 章"
                let relativeFromExtract = chapFileURL.path.replacingOccurrences(of: extractDir.path + "/", with: "")

                chapters.append(ParsedChapter(
                    url: "epub://\(bookId)/\(chapters.count)",
                    title: finalTitle,
                    index: chapters.count,
                    baseUrl: bookId,
                    resourcePath: relativeFromExtract
                ))
            }
        }

        return EpubMetadata(
            title: title,
            author: author,
            intro: intro,
            coverFileName: savedCoverName,
            chapters: chapters
        )
    }

    /// 读取 EPUB 单个章节纯文本
    static func readChapterContent(bookId: String, resourcePath: String) throws -> String {
        let extractDir = AppFileManager.epubCacheDirectory.appendingPathComponent(bookId, isDirectory: true)
        let fileURL = extractDir.appendingPathComponent(resourcePath)
        let data = try Data(contentsOf: fileURL)
        let html = CharsetDecoder.decode(data: data)
        if let doc = try? SwiftSoup.parse(html), let body = doc.body() {
            _ = try? body.select("script, style").remove()
            let innerHtml = (try? body.html()) ?? html
            return HtmlFormatter.formatContent(innerHtml)
        }
        return HtmlFormatter.formatContent(html)
    }
}
