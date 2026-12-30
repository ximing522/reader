import Foundation
import SwiftData

/// 统一本地书籍导入管理器（支持 TXT / EPUB / PDF 及从系统文件/分享导入）
@MainActor
enum LocalBookImporter {
    static func importBook(from sourceURL: URL, modelContext: ModelContext) throws -> Book {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let ext = sourceURL.pathExtension.lowercased()
        guard ["txt", "epub", "pdf"].contains(ext) else {
            throw NSError(domain: "LocalBookImporter", code: 415, userInfo: [NSLocalizedDescriptionKey: "暂不支持 .\(ext) 格式，支持 TXT / EPUB / PDF"])
        }

        let bookId = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)
        let originalFileName = sourceURL.lastPathComponent
        let storedFileName = "\(bookId)_\(originalFileName)"
        let destURL = AppFileManager.localBooksDirectory.appendingPathComponent(storedFileName)

        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destURL)

        let bookUrl = "local://\(bookId)"

        switch ext {
        case "txt":
            let (text, charset) = try TxtBookParser.readText(from: destURL)
            let (parsedName, parsedAuthor) = parseFileNameMetadata(sourceURL.deletingPathExtension().lastPathComponent)
            let chapters = TxtBookParser.parseChapters(bookUrl: bookUrl, text: text)

            let book = Book(
                bookUrl: bookUrl,
                origin: BookOriginType.local,
                originName: "本地 TXT",
                name: parsedName,
                author: parsedAuthor,
                charset: charset,
                latestChapterTitle: chapters.last?.title,
                totalChapterNum: chapters.count,
                wordCount: formatWordCount(text.count),
                canUpdate: false,
                localFileName: storedFileName
            )
            modelContext.insert(book)
            for ch in chapters {
                modelContext.insert(BookChapter(
                    bookUrl: bookUrl,
                    url: ch.url,
                    title: ch.title,
                    index: ch.index,
                    startOffset: ch.startOffset,
                    endOffset: ch.endOffset,
                    isDownloaded: true
                ))
            }
            try modelContext.save()
            return book

        case "epub":
            let meta = try EpubBookParser.parse(epubURL: destURL, bookId: String(bookId))
            let book = Book(
                bookUrl: bookUrl,
                origin: BookOriginType.local,
                originName: "本地 EPUB",
                name: meta.title,
                author: meta.author,
                coverUrl: meta.coverFileName,
                intro: meta.intro,
                latestChapterTitle: meta.chapters.last?.title,
                totalChapterNum: meta.chapters.count,
                canUpdate: false,
                localFileName: storedFileName
            )
            modelContext.insert(book)
            for ch in meta.chapters {
                modelContext.insert(BookChapter(
                    bookUrl: bookUrl,
                    url: ch.url,
                    title: ch.title,
                    index: ch.index,
                    baseUrl: String(bookId),
                    resourcePath: ch.resourcePath,
                    isDownloaded: true
                ))
            }
            try modelContext.save()
            return book

        case "pdf":
            let meta = try PdfBookParser.parse(pdfURL: destURL, bookId: String(bookId))
            let book = Book(
                bookUrl: bookUrl,
                origin: BookOriginType.local,
                originName: "本地 PDF",
                name: meta.title,
                author: meta.author,
                coverUrl: meta.coverPath,
                latestChapterTitle: meta.chapters.last?.title,
                totalChapterNum: meta.chapters.count,
                canUpdate: false,
                localFileName: storedFileName
            )
            modelContext.insert(book)
            for ch in meta.chapters {
                modelContext.insert(BookChapter(
                    bookUrl: bookUrl,
                    url: ch.url,
                    title: ch.title,
                    index: ch.index,
                    startOffset: ch.startOffset,
                    endOffset: ch.endOffset,
                    isDownloaded: true
                ))
            }
            try modelContext.save()
            return book

        default:
            throw NSError(domain: "LocalBookImporter", code: 415, userInfo: [NSLocalizedDescriptionKey: "不支持的文件格式"])
        }
    }

    /// 读取本地书籍任意章节正文
    static func loadLocalChapterContent(book: Book, chapter: BookChapter) throws -> String {
        guard let fileURL = book.localFileURL else {
            throw NSError(domain: "LocalBook", code: 404, userInfo: [NSLocalizedDescriptionKey: "本地书籍文件不存在"])
        }
        if book.isLocalTxt {
            return try TxtBookParser.readChapterContent(
                from: fileURL,
                startOffset: chapter.startOffset,
                endOffset: chapter.endOffset,
                charset: book.charset
            )
        } else if book.isLocalEpub {
            let bookId = chapter.baseUrl
            let path = chapter.resourcePath ?? ""
            return try EpubBookParser.readChapterContent(bookId: bookId, resourcePath: path)
        } else if book.isLocalPdf {
            return try PdfBookParser.readChapterContent(
                pdfURL: fileURL,
                startPage: Int(chapter.startOffset),
                endPage: Int(chapter.endOffset)
            )
        }
        return ""
    }

    /// 从常见文件名如《诡秘之主》作者：爱潜水的乌贼 解析书名和作者
    private static func parseFileNameMetadata(_ fileName: String) -> (String, String) {
        let cleaned = fileName
            .replacingOccurrences(of: "《", with: "")
            .replacingOccurrences(of: "》", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        for sep in [" 作者：", " 作者:", "作者：", "作者:", " - ", "—", "_by_"] {
            if let range = cleaned.range(of: sep) {
                let name = String(cleaned[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let author = String(cleaned[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty {
                    return (name, author.isEmpty ? "本地导入" : author)
                }
            }
        }
        return (cleaned.isEmpty ? "未命名书籍" : cleaned, "本地导入")
    }

    private static func formatWordCount(_ count: Int) -> String {
        if count >= 10000 {
            return String(format: "%.1f万字", Double(count) / 10000.0)
        }
        return "\(count)字"
    }
}
