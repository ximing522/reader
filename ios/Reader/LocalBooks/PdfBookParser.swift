import Foundation
import PDFKit
import UIKit

/// 原生 PDFKit 本地 PDF 解析器（提取元数据、首页封面、目录大纲/分页章节与纯文本）
enum PdfBookParser {
    struct PdfMetadata {
        var title: String
        var author: String
        var coverPath: String?
        var chapters: [ParsedChapter]
    }

    static func parse(pdfURL: URL, bookId: String) throws -> PdfMetadata {
        guard let doc = PDFDocument(url: pdfURL) else {
            throw NSError(domain: "PdfBookParser", code: 400, userInfo: [NSLocalizedDescriptionKey: "无法打开 PDF 文件"])
        }

        let attrs = doc.documentAttributes ?? [:]
        let rawTitle = (attrs[PDFDocumentAttribute.titleAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (rawTitle?.isEmpty == false) ? rawTitle! : pdfURL.deletingPathExtension().lastPathComponent
        let rawAuthor = (attrs[PDFDocumentAttribute.authorAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let author = (rawAuthor?.isEmpty == false) ? rawAuthor! : "PDF 文档"

        // 生成首页封面缩略图
        var coverPath: String? = nil
        if let firstPage = doc.page(at: 0) {
            let thumb = firstPage.thumbnail(of: CGSize(width: 360, height: 500), for: .cropBox)
            if let jpegData = thumb.jpegData(compressionQuality: 0.8) {
                let dest = AppFileManager.coversDirectory.appendingPathComponent("\(bookId)_pdf.jpg")
                try? jpegData.write(to: dest)
                coverPath = dest.path
            }
        }

        let pageCount = doc.pageCount
        var chapters: [ParsedChapter] = []

        // 优先提取 PDF 大纲目录
        if let outlineRoot = doc.outlineRoot, outlineRoot.numberOfChildren > 0 {
            var outlineEntries: [(title: String, pageIndex: Int)] = []
            collectOutline(outlineRoot, in: doc, into: &outlineEntries)
            outlineEntries.sort { $0.pageIndex < $1.pageIndex }

            for (i, entry) in outlineEntries.enumerated() {
                let startPage = entry.pageIndex
                let endPage = (i + 1 < outlineEntries.count)
                    ? max(startPage, outlineEntries[i + 1].pageIndex - 1)
                    : max(startPage, pageCount - 1)
                chapters.append(ParsedChapter(
                    url: "pdf://\(bookId)#\(i)",
                    title: entry.title,
                    index: i,
                    startOffset: Int64(startPage),
                    endOffset: Int64(endPage)
                ))
            }
        }

        // 若无目录大纲，按每 5 页合并为一章
        if chapters.isEmpty {
            let pagesPerChapter = 5
            var pageIdx = 0
            while pageIdx < pageCount {
                let endPage = min(pageIdx + pagesPerChapter - 1, pageCount - 1)
                let label = (pageIdx == endPage) ? "第 \(pageIdx + 1) 页" : "第 \(pageIdx + 1)-\(endPage + 1) 页"
                chapters.append(ParsedChapter(
                    url: "pdf://\(bookId)#\(chapters.count)",
                    title: label,
                    index: chapters.count,
                    startOffset: Int64(pageIdx),
                    endOffset: Int64(endPage)
                ))
                pageIdx = endPage + 1
            }
        }

        return PdfMetadata(title: title, author: author, coverPath: coverPath, chapters: chapters)
    }

    static func readChapterContent(pdfURL: URL, startPage: Int, endPage: Int) throws -> String {
        guard let doc = PDFDocument(url: pdfURL) else { return "" }
        var output: [String] = []
        let upper = min(endPage, doc.pageCount - 1)
        guard startPage <= upper else { return "" }
        for idx in startPage...upper {
            if let page = doc.page(at: idx), let text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                output.append(text)
            }
        }
        return output.joined(separator: "\n\n")
    }

    private static func collectOutline(_ node: PDFOutline, in doc: PDFDocument, into out: inout [(title: String, pageIndex: Int)]) {
        for i in 0..<node.numberOfChildren {
            guard let child = node.child(at: i) else { continue }
            if let label = child.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty,
               let page = child.destination?.page {
                let pageIdx = doc.index(for: page)
                if pageIdx != NSNotFound {
                    out.append((title: label, pageIndex: pageIdx))
                }
            }
            if child.numberOfChildren > 0 {
                collectOutline(child, in: doc, into: &out)
            }
        }
    }
}
