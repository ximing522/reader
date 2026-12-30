import Foundation
import SwiftData
import ZIPFoundation

/// WebDAV 备份与恢复服务（完全兼容安卓开源阅读 Legado 备份 ZIP 目录结构）
actor WebDAVService {
    static let shared = WebDAVService()

    struct RemoteBackupItem: Identifiable, Hashable, Sendable {
        var id: String { href }
        var name: String
        var href: String
    }

    private func authHeader(username: String, password: String) -> String {
        let token = Data("\(username):\(password)".utf8).base64EncodedString()
        return "Basic \(token)"
    }

    private func normalizedBaseURL(_ serverUrl: String, subDir: String) -> String {
        var base = serverUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !base.hasSuffix("/") { base += "/" }
        let sub = subDir.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        if !sub.isEmpty {
            base += sub + "/"
        }
        return base
    }

    func testConnection(serverUrl: String, username: String, password: String, subDir: String) async throws -> String {
        let dirUrlStr = normalizedBaseURL(serverUrl, subDir: subDir)
        guard let url = URL(string: dirUrlStr) else {
            throw NSError(domain: "WebDAV", code: 400, userInfo: [NSLocalizedDescriptionKey: "WebDAV 地址格式无效"])
        }
        var req = URLRequest(url: url)
        req.httpMethod = "PROPFIND"
        req.setValue("0", forHTTPHeaderField: "Depth")
        req.setValue(authHeader(username: username, password: password), forHTTPHeaderField: "Authorization")

        let (_, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0

        if code == 404 {
            var mkReq = URLRequest(url: url)
            mkReq.httpMethod = "MKCOL"
            mkReq.setValue(authHeader(username: username, password: password), forHTTPHeaderField: "Authorization")
            let (_, mkResp) = try await URLSession.shared.data(for: mkReq)
            let mkCode = (mkResp as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(mkCode) {
                return "连接成功，已自动创建目录 \(subDir)"
            }
            throw NSError(domain: "WebDAV", code: mkCode, userInfo: [NSLocalizedDescriptionKey: "无法创建目录（HTTP \(mkCode)）"])
        }
        if (200...299).contains(code) || code == 207 {
            return "连接成功（HTTP \(code)）"
        }
        throw NSError(domain: "WebDAV", code: code, userInfo: [NSLocalizedDescriptionKey: "鉴权或连接失败（HTTP \(code)）"])
    }

    func listBackups(serverUrl: String, username: String, password: String, subDir: String) async throws -> [RemoteBackupItem] {
        let dirUrlStr = normalizedBaseURL(serverUrl, subDir: subDir)
        guard let url = URL(string: dirUrlStr) else { return [] }
        var req = URLRequest(url: url)
        req.httpMethod = "PROPFIND"
        req.setValue("1", forHTTPHeaderField: "Depth")
        req.setValue(authHeader(username: username, password: password), forHTTPHeaderField: "Authorization")

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) || code == 207 else {
            throw NSError(domain: "WebDAV", code: code, userInfo: [NSLocalizedDescriptionKey: "获取备份列表失败（HTTP \(code)）"])
        }

        let xml = String(data: data, encoding: .utf8) ?? ""
        guard let regex = try? NSRegularExpression(pattern: #"<[^:>]*:?href[^>]*>([^<]+)</[^:>]*:?href>"#, options: .caseInsensitive) else {
            return []
        }
        let ns = xml as NSString
        let matches = regex.matches(in: xml, range: NSRange(location: 0, length: ns.length))
        var items: [RemoteBackupItem] = []

        for m in matches {
            let rawHref = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let decoded = rawHref.removingPercentEncoding ?? rawHref
            let fileName = (decoded as NSString).lastPathComponent
            if fileName.lowercased().hasSuffix(".zip") {
                items.append(RemoteBackupItem(name: fileName, href: dirUrlStr + fileName))
            }
        }
        return items.sorted { $0.name > $1.name }
    }

    func uploadBackup(zipData: Data, fileName: String, serverUrl: String, username: String, password: String, subDir: String) async throws {
        _ = try? await testConnection(serverUrl: serverUrl, username: username, password: password, subDir: subDir)
        let targetUrlStr = normalizedBaseURL(serverUrl, subDir: subDir) + fileName
        guard let url = URL(string: targetUrlStr) else {
            throw NSError(domain: "WebDAV", code: 400, userInfo: [NSLocalizedDescriptionKey: "目标路径无效"])
        }
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.setValue(authHeader(username: username, password: password), forHTTPHeaderField: "Authorization")
        req.setValue("application/zip", forHTTPHeaderField: "Content-Type")
        req.httpBody = zipData

        let (_, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            throw NSError(domain: "WebDAV", code: code, userInfo: [NSLocalizedDescriptionKey: "上传失败（HTTP \(code)）"])
        }
    }

    func downloadBackup(from fileUrlStr: String, username: String, password: String) async throws -> Data {
        guard let url = URL(string: fileUrlStr) else {
            throw NSError(domain: "WebDAV", code: 400, userInfo: [NSLocalizedDescriptionKey: "下载链接无效"])
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(authHeader(username: username, password: password), forHTTPHeaderField: "Authorization")

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            throw NSError(domain: "WebDAV", code: code, userInfo: [NSLocalizedDescriptionKey: "下载失败（HTTP \(code)）"])
        }
        return data
    }
}

struct LegadoBookGroupDTO: Codable {
    var groupId: Int
    var groupName: String
    var order: Int?
    var show: Bool?
}

/// 备份恢复前预览统计（避免盲目覆盖本地书架/书源/书签数据）
struct BackupPreviewSummary: Sendable {
    var booksCount: Int
    var sourcesCount: Int
    var rulesCount: Int
    var bookmarksCount: Int
    var groupsCount: Int

    var descriptionText: String {
        "将合并恢复：书架 \(booksCount) 本、书源 \(sourcesCount) 个、净化规则 \(rulesCount) 条、书签 \(bookmarksCount) 条、分组 \(groupsCount) 个。已存在书架书籍将保留并同步最新阅读进度。"
    }
}

/// 兼容安卓 Legado 备份包（bookshelf.json / bookSource.json / replaceRule.json / bookmark.json / bookGroup.json）的本地与云端打包恢复工具
@MainActor
enum BackupManager {
    /// 恢复前解压并预览备份包内容统计，不修改任何数据库记录
    static func previewBackupZIP(data: Data) throws -> BackupPreviewSummary {
        let zipURL = FileManager.default.temporaryDirectory.appendingPathComponent("preview_\(UUID().uuidString).zip")
        let extractDir = FileManager.default.temporaryDirectory.appendingPathComponent("preview_dir_\(UUID().uuidString)", isDirectory: true)
        try data.write(to: zipURL)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: zipURL)
            try? FileManager.default.removeItem(at: extractDir)
        }
        try FileManager.default.unzipItem(at: zipURL, to: extractDir)

        var summary = BackupPreviewSummary(booksCount: 0, sourcesCount: 0, rulesCount: 0, bookmarksCount: 0, groupsCount: 0)
        if let d = try? Data(contentsOf: extractDir.appendingPathComponent("bookshelf.json")),
           let arr = try? JSONDecoder().decode([LegadoBookDTO].self, from: d) {
            summary.booksCount = arr.count
        }
        if let d = try? Data(contentsOf: extractDir.appendingPathComponent("bookSource.json")),
           let ranges = try? StreamingJSONArraySplitter.splitTopLevelObjectRanges(in: d) {
            summary.sourcesCount = ranges.count
        }
        if let d = try? Data(contentsOf: extractDir.appendingPathComponent("replaceRule.json")),
           let arr = try? JSONDecoder().decode([LegadoReplaceRuleDTO].self, from: d) {
            summary.rulesCount = arr.count
        }
        if let d = try? Data(contentsOf: extractDir.appendingPathComponent("bookmark.json")),
           let arr = try? JSONDecoder().decode([LegadoBookmarkDTO].self, from: d) {
            summary.bookmarksCount = arr.count
        }
        if let d = try? Data(contentsOf: extractDir.appendingPathComponent("bookGroup.json")),
           let arr = try? JSONDecoder().decode([LegadoBookGroupDTO].self, from: d) {
            summary.groupsCount = arr.count
        }
        return summary
    }

    /// 自动静默 WebDAV 备份（若已开启自动备份且距上次备份超过 6 小时）
    static func triggerAutoBackupIfNeeded(modelContext: ModelContext) {
        let settings = AppSettings.shared
        guard settings.webdavAutoBackup,
              !settings.webdavURL.isEmpty,
              !settings.webdavUsername.isEmpty,
              !settings.webdavPassword.isEmpty else { return }

        let now = Date().timeIntervalSince1970
        guard now - settings.lastAutoBackupTimestamp >= 6 * 3600 else { return }

        guard let (zipData, fileName) = try? createBackupZIP(modelContext: modelContext) else { return }
        let serverUrl = settings.webdavURL
        let user = settings.webdavUsername
        let pass = settings.webdavPassword
        let subDir = settings.webdavSubDir

        Task.detached(priority: .background) {
            do {
                try await WebDAVService.shared.uploadBackup(
                    zipData: zipData,
                    fileName: fileName,
                    serverUrl: serverUrl,
                    username: user,
                    password: pass,
                    subDir: subDir
                )
                await MainActor.run {
                    AppSettings.shared.lastAutoBackupTimestamp = Date().timeIntervalSince1970
                }
                AppLogger.backup.info("WebDAV 自动备份成功: \(fileName, privacy: .public)")
            } catch {
                AppLogger.backup.error("WebDAV 自动备份失败: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    static func createBackupFileURL(modelContext: ModelContext) throws -> URL {
        let (data, fileName) = try createBackupZIP(modelContext: modelContext)
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: outURL)
        try data.write(to: outURL)
        return outURL
    }

    static func createBackupZIP(modelContext: ModelContext) throws -> (data: Data, fileName: String) {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("legado_backup_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]

        // 1. 书架
        let books = (try? modelContext.fetch(FetchDescriptor<Book>())) ?? []
        let bookDTOs = books.map { LegadoBookDTO(from: $0) }
        try encoder.encode(bookDTOs).write(to: tempDir.appendingPathComponent("bookshelf.json"))

        // 2. 书源
        let sourceRecords = (try? modelContext.fetch(FetchDescriptor<BookSourceRecord>())) ?? []
        let sources = sourceRecords.compactMap { $0.toLegadoSource() }
        try encoder.encode(sources).write(to: tempDir.appendingPathComponent("bookSource.json"))

        // 3. 替换规则
        let rules = (try? modelContext.fetch(FetchDescriptor<ReplaceRuleRecord>())) ?? []
        let ruleDTOs = rules.map { LegadoReplaceRuleDTO(from: $0) }
        try encoder.encode(ruleDTOs).write(to: tempDir.appendingPathComponent("replaceRule.json"))

        // 4. 书签
        let bookmarks = (try? modelContext.fetch(FetchDescriptor<BookmarkRecord>())) ?? []
        let bmDTOs = bookmarks.map { LegadoBookmarkDTO(from: $0) }
        try encoder.encode(bmDTOs).write(to: tempDir.appendingPathComponent("bookmark.json"))

        // 5. 书籍分组
        let groups = (try? modelContext.fetch(FetchDescriptor<BookGroupRecord>())) ?? []
        let groupDTOs = groups.map { LegadoBookGroupDTO(groupId: $0.groupId, groupName: $0.name, order: $0.sortOrder, show: $0.isVisible) }
        try encoder.encode(groupDTOs).write(to: tempDir.appendingPathComponent("bookGroup.json"))

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HHmmss"
        let fileName = "backup_\(df.string(from: Date())).zip"
        let zipURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: zipURL)
        try FileManager.default.zipItem(at: tempDir, to: zipURL, shouldKeepParent: false)
        defer { try? FileManager.default.removeItem(at: zipURL) }

        let zipData = try Data(contentsOf: zipURL)
        return (zipData, fileName)
    }

    static func restoreFromBackupZIP(data: Data, modelContext: ModelContext) throws -> String {
        let zipURL = FileManager.default.temporaryDirectory.appendingPathComponent("restore_\(UUID().uuidString).zip")
        let extractDir = FileManager.default.temporaryDirectory.appendingPathComponent("restore_dir_\(UUID().uuidString)", isDirectory: true)
        try data.write(to: zipURL)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: zipURL)
            try? FileManager.default.removeItem(at: extractDir)
        }

        try FileManager.default.unzipItem(at: zipURL, to: extractDir)

        var importedBooks = 0
        var importedSources = 0
        var importedRules = 0
        var importedBookmarks = 0
        var importedGroups = 0

        // 恢复书源
        let sourceFile = extractDir.appendingPathComponent("bookSource.json")
        if let sData = try? Data(contentsOf: sourceFile),
           let sources = try? LegadoBookSource.decodeSources(from: sData) {
            let existing = (try? modelContext.fetch(FetchDescriptor<BookSourceRecord>())) ?? []
            let existingMap = Dictionary(uniqueKeysWithValues: existing.map { ($0.bookSourceUrl, $0) })
            for s in sources {
                if let rec = existingMap[s.bookSourceUrl] {
                    rec.update(from: s)
                } else {
                    modelContext.insert(BookSourceRecord(from: s))
                }
                importedSources += 1
            }
        }

        // 恢复分组
        let groupFile = extractDir.appendingPathComponent("bookGroup.json")
        if let gData = try? Data(contentsOf: groupFile),
           let dtos = try? JSONDecoder().decode([LegadoBookGroupDTO].self, from: gData) {
            let existing = (try? modelContext.fetch(FetchDescriptor<BookGroupRecord>())) ?? []
            let existingIds = Set(existing.map(\.groupId))
            for dto in dtos where dto.groupId > 0 && !existingIds.contains(dto.groupId) {
                modelContext.insert(BookGroupRecord(
                    groupId: dto.groupId,
                    name: dto.groupName,
                    sortOrder: dto.order ?? dto.groupId,
                    isVisible: dto.show ?? true
                ))
                importedGroups += 1
            }
        }

        // 恢复书架
        let bookFile = extractDir.appendingPathComponent("bookshelf.json")
        if let bData = try? Data(contentsOf: bookFile),
           let dtos = try? JSONDecoder().decode([LegadoBookDTO].self, from: bData) {
            let existing = (try? modelContext.fetch(FetchDescriptor<Book>())) ?? []
            let existingMap = Dictionary(uniqueKeysWithValues: existing.map { ($0.bookUrl, $0) })
            for dto in dtos {
                if let book = existingMap[dto.bookUrl] {
                    if let idx = dto.durChapterIndex { book.durChapterIndex = idx }
                    if let title = dto.durChapterTitle { book.durChapterTitle = title }
                    if let pos = dto.durChapterPos { book.durChapterPos = pos }
                    if let ts = dto.durChapterTime, ts > 0 {
                        book.durChapterTime = Date(timeIntervalSince1970: Double(ts) / 1000.0)
                    }
                    if let latest = dto.latestChapterTitle, !latest.isEmpty { book.latestChapterTitle = latest }
                    if let total = dto.totalChapterNum, total > 0 { book.totalChapterNum = total }
                    if let cover = dto.coverUrl, !cover.isEmpty, (book.coverUrl?.isEmpty ?? true) { book.coverUrl = cover }
                    if let g = dto.group { book.groupId = g }
                    if let useRep = dto.useReplaceRule { book.useReplaceRule = useRep }
                } else {
                    let book = Book(
                        bookUrl: dto.bookUrl,
                        tocUrl: dto.tocUrl ?? "",
                        origin: dto.origin ?? BookOriginType.local,
                        originName: dto.originName ?? "",
                        name: dto.name,
                        author: dto.author ?? "未知作者",
                        kind: dto.kind,
                        coverUrl: dto.coverUrl,
                        intro: dto.intro,
                        type: dto.type ?? 0,
                        groupId: dto.group ?? 0,
                        latestChapterTitle: dto.latestChapterTitle,
                        totalChapterNum: dto.totalChapterNum ?? 0,
                        wordCount: dto.wordCount,
                        canUpdate: dto.canUpdate ?? true
                    )
                    book.durChapterIndex = dto.durChapterIndex ?? 0
                    book.durChapterTitle = dto.durChapterTitle
                    book.durChapterPos = dto.durChapterPos ?? 0
                    if let ts = dto.durChapterTime, ts > 0 {
                        book.durChapterTime = Date(timeIntervalSince1970: Double(ts) / 1000.0)
                    }
                    if let useRep = dto.useReplaceRule { book.useReplaceRule = useRep }
                    modelContext.insert(book)
                }
                importedBooks += 1
            }
        }

        // 恢复替换规则（按名称 + 表达式去重，避免多次恢复产生重复规则）
        let ruleFile = extractDir.appendingPathComponent("replaceRule.json")
        if let rData = try? Data(contentsOf: ruleFile),
           let dtos = try? JSONDecoder().decode([LegadoReplaceRuleDTO].self, from: rData) {
            let existingRules = (try? modelContext.fetch(FetchDescriptor<ReplaceRuleRecord>())) ?? []
            var existingRuleKeys = Set(existingRules.map { "\($0.name)|\($0.pattern)" })
            for dto in dtos {
                let key = "\(dto.name)|\(dto.pattern)"
                if existingRuleKeys.insert(key).inserted {
                    modelContext.insert(dto.toRecord())
                    importedRules += 1
                }
            }
        }

        // 恢复书签与划线笔记（兼容安卓 Legado bookmark.json，按书名+章节+位置+引文去重）
        let bookmarkFile = extractDir.appendingPathComponent("bookmark.json")
        if let bmData = try? Data(contentsOf: bookmarkFile),
           let dtos = try? JSONDecoder().decode([LegadoBookmarkDTO].self, from: bmData) {
            let allBooksNow = (try? modelContext.fetch(FetchDescriptor<Book>())) ?? []
            let bookUrlByKey = Dictionary(
                allBooksNow.map { ("\($0.name)|\($0.author)", $0.bookUrl) },
                uniquingKeysWith: { first, _ in first }
            )
            let existingBookmarks = (try? modelContext.fetch(FetchDescriptor<BookmarkRecord>())) ?? []
            var existingBmKeys = Set(existingBookmarks.map { "\($0.bookName)|\($0.chapterIndex)|\($0.chapterPos)|\($0.quoteText)" })
            for dto in dtos {
                let quote = dto.bookText ?? ""
                let pos = dto.chapterPos ?? 0
                let dedupKey = "\(dto.bookName)|\(dto.chapterIndex)|\(pos)|\(quote)"
                guard existingBmKeys.insert(dedupKey).inserted else { continue }
                let resolvedBookUrl = dto.bookUrl
                    ?? bookUrlByKey["\(dto.bookName)|\(dto.bookAuthor)"]
                    ?? ""
                let createdAt: Date = {
                    if let ts = dto.time, ts > 0 {
                        return Date(timeIntervalSince1970: Double(ts) / 1000.0)
                    }
                    return Date()
                }()
                modelContext.insert(BookmarkRecord(
                    bookUrl: resolvedBookUrl,
                    bookName: dto.bookName,
                    bookAuthor: dto.bookAuthor,
                    chapterIndex: dto.chapterIndex,
                    chapterTitle: dto.chapterName,
                    chapterPos: pos,
                    quoteText: quote,
                    note: dto.content ?? "",
                    createdAt: createdAt
                ))
                importedBookmarks += 1
            }
        }

        try modelContext.save()
        let container = modelContext.container
        Task {
            await BookSourceStoreActor.shared(for: container).invalidateExternalCache()
        }
        return "恢复完成：书架 \(importedBooks) 本、书源 \(importedSources) 个、分组 \(importedGroups) 个、替换规则 \(importedRules) 条、书签 \(importedBookmarks) 条"
    }
}
