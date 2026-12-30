import Foundation
import SwiftData

/// 后台解析后的本地书籍数据包（跨线程安全传输）
struct ParsedLocalBookPayload: Sendable {
    var bookUrl: String
    var originName: String
    var name: String
    var author: String
    var coverPath: String?
    var intro: String?
    var charset: String?
    var wordCount: String?
    var storedFileName: String
    var chapters: [ParsedChapter]
}

/// 统一本地书籍异步导入管理器（文件拷贝、编码识别、TXT 正则分章、EPUB 解压与 PDF 解析全部在后台线程执行）
enum LocalBookImporter {
    static func importBookAsync(from sourceURL: URL, modelContainer: ModelContainer, mainContext: ModelContext) async throws -> Book {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        let ext = sourceURL.pathExtension.lowercased()
        guard ["txt", "epub", "pdf"].contains(ext) else {
            if accessed { sourceURL.stopAccessingSecurityScopedResource() }
            throw NSError(domain: "LocalBookImporter", code: 415, userInfo: [NSLocalizedDescriptionKey: "暂不支持 .\(ext) 格式，支持 TXT / EPUB / PDF"])
        }

        // 先将文件拷贝到 App 沙盒，立即释放安全作用域权限，随后完全在后台解析
        let bookId = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12))
        let originalFileName = sourceURL.lastPathComponent
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let storedFileName = "\(bookId)_\(originalFileName)"
        let destURL = AppFileManager.localBooksDirectory.appendingPathComponent(storedFileName)

        do {
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.copyItem(at: sourceURL, to: destURL)
            if accessed { sourceURL.stopAccessingSecurityScopedResource() }
        } catch {
            if accessed { sourceURL.stopAccessingSecurityScopedResource() }
            throw error
        }

        // 后台线程完成重型解析（编码检测、TXT 正则分章、EPUB ZIP 解压、PDF 封面与大纲提取）
        let payload: ParsedLocalBookPayload = try await Task.detached(priority: .userInitiated) {
            let bookUrl = "local://\(bookId)"
            switch ext {
            case "txt":
                let (text, charset) = try TxtBookParser.readText(from: destURL)
                let (parsedName, parsedAuthor) = parseFileNameMetadata(baseName)
                let chapters = TxtBookParser.parseChapters(bookUrl: bookUrl, text: text)
                return ParsedLocalBookPayload(
                    bookUrl: bookUrl,
                    originName: "本地 TXT",
                    name: parsedName,
                    author: parsedAuthor,
                    coverPath: nil,
                    intro: nil,
                    charset: charset,
                    wordCount: formatWordCount(text.count),
                    storedFileName: storedFileName,
                    chapters: chapters
                )
            case "epub":
                let meta = try EpubBookParser.parse(epubURL: destURL, bookId: bookId)
                return ParsedLocalBookPayload(
                    bookUrl: bookUrl,
                    originName: "本地 EPUB",
                    name: meta.title,
                    author: meta.author,
                    coverPath: meta.coverFileName,
                    intro: meta.intro,
                    charset: nil,
                    wordCount: nil,
                    storedFileName: storedFileName,
                    chapters: meta.chapters
                )
            case "pdf":
                let meta = try PdfBookParser.parse(pdfURL: destURL, bookId: bookId)
                return ParsedLocalBookPayload(
                    bookUrl: bookUrl,
                    originName: "本地 PDF",
                    name: meta.title,
                    author: meta.author,
                    coverPath: meta.coverPath,
                    intro: nil,
                    charset: nil,
                    wordCount: nil,
                    storedFileName: storedFileName,
                    chapters: meta.chapters
                )
            default:
                throw NSError(domain: "LocalBookImporter", code: 415, userInfo: [NSLocalizedDescriptionKey: "不支持的文件格式"])
            }
        }.value

        // 后台分批写入全部章节目录
        let chapterActor = ChapterStoreActor(modelContainer: modelContainer)
        await chapterActor.syncChapters(bookUrl: payload.bookUrl, parsed: payload.chapters, preserveCache: false)

        // 主线程仅插入 1 条 Book 元数据记录（耗时 < 1ms）
        return try await MainActor.run {
            let book = Book(
                bookUrl: payload.bookUrl,
                origin: BookOriginType.local,
                originName: payload.originName,
                name: payload.name,
                author: payload.author,
                coverUrl: payload.coverPath,
                intro: payload.intro,
                charset: payload.charset,
                latestChapterTitle: payload.chapters.last?.title,
                totalChapterNum: payload.chapters.count,
                wordCount: payload.wordCount,
                canUpdate: false,
                localFileName: payload.storedFileName
            )
            mainContext.insert(book)
            try mainContext.save()
            return book
        }
    }

    /// 后台读取本地书籍任意章节正文（支持 ChapterSummary，完全线程安全）
    static func loadLocalChapterContent(
        localFileURL: URL?,
        localExtension: String,
        charset: String?,
        chapter: ChapterSummary
    ) throws -> String {
        guard let fileURL = localFileURL else {
            throw NSError(domain: "LocalBook", code: 404, userInfo: [NSLocalizedDescriptionKey: "本地书籍文件不存在"])
        }
        if localExtension == "txt" {
            return try TxtBookParser.readChapterContent(
                from: fileURL,
                startOffset: chapter.startOffset,
                endOffset: chapter.endOffset,
                charset: charset
            )
        } else if localExtension == "epub" {
            return try EpubBookParser.readChapterContent(bookId: chapter.baseUrl, resourcePath: chapter.resourcePath ?? "")
        } else if localExtension == "pdf" {
            return try PdfBookParser.readChapterContent(
                pdfURL: fileURL,
                startPage: Int(chapter.startOffset),
                endPage: Int(chapter.endOffset)
            )
        }
        return ""
    }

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
