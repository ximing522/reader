import Foundation

/// 高层网络抓书服务（对应安卓阅读 WebBook：并发搜书、发现、详情、多页目录、多页正文、换源、书源调试）
actor WebBookService {
    static let shared = WebBookService()

    // MARK: - 并发多书源搜书（流式实时回调）

    func searchBooks(
        keyword: String,
        sources: [LegadoBookSource],
        maxConcurrent: Int = 8,
        onResult: @Sendable @escaping ([SearchBookItem]) -> Void,
        onProgress: @Sendable @escaping (Int, Int) -> Void
    ) async {
        let validSources = sources.filter {
            $0.enabled && !($0.searchUrl?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        let total = validSources.count
        guard total > 0 else {
            onProgress(0, 0)
            return
        }

        var completed = 0
        await withTaskGroup(of: [SearchBookItem].self) { group in
            var nextIndex = 0

            func enqueueNext() {
                guard nextIndex < validSources.count, !Task.isCancelled else { return }
                let source = validSources[nextIndex]
                nextIndex += 1
                group.addTask {
                    (try? await self.searchSingleSource(keyword: keyword, source: source, page: 1)) ?? []
                }
            }

            for _ in 0..<min(maxConcurrent, validSources.count) {
                enqueueNext()
            }

            for await items in group {
                if Task.isCancelled { break }
                completed += 1
                if !items.isEmpty {
                    onResult(items)
                }
                onProgress(completed, total)
                enqueueNext()
            }
        }
    }

    func searchSingleSource(
        keyword: String,
        source: LegadoBookSource,
        page: Int = 1,
        log: ((String) -> Void)? = nil
    ) async throws -> [SearchBookItem] {
        guard let searchUrl = source.searchUrl, !searchUrl.isEmpty else { return [] }
        let analyzeUrl = AnalyzeUrl(url: searchUrl, key: keyword, page: page, baseUrl: source.bookSourceUrl, source: source)
        let spec = analyzeUrl.buildRequestSpec()
        log?("⇒ 搜索请求: \(spec.method) \(spec.url)")
        let response = try await analyzeUrl.fetch()
        log?("≡ 状态码 \(response.statusCode)，耗时 \(response.elapsedMs)ms，长度 \(response.body.count)")

        guard let ruleSearch = source.ruleSearch else { return [] }
        return parseBookList(
            body: response.body,
            baseUrl: response.url,
            source: source,
            bookListRule: ruleSearch.bookList,
            nameRule: ruleSearch.name,
            authorRule: ruleSearch.author,
            kindRule: ruleSearch.kind,
            coverRule: ruleSearch.coverUrl,
            introRule: ruleSearch.intro,
            lastChapterRule: ruleSearch.lastChapter,
            wordCountRule: ruleSearch.wordCount,
            bookUrlRule: ruleSearch.bookUrl,
            respondTimeMs: response.elapsedMs,
            log: log
        )
    }

    // MARK: - 发现 / 书海频道

    func exploreBooks(source: LegadoBookSource, exploreUrl: String, page: Int = 1) async throws -> [SearchBookItem] {
        let analyzeUrl = AnalyzeUrl(url: exploreUrl, page: page, baseUrl: source.bookSourceUrl, source: source)
        let response = try await analyzeUrl.fetch()
        let rule = source.ruleExplore
        let fallback = source.ruleSearch
        return parseBookList(
            body: response.body,
            baseUrl: response.url,
            source: source,
            bookListRule: rule?.bookList ?? fallback?.bookList,
            nameRule: rule?.name ?? fallback?.name,
            authorRule: rule?.author ?? fallback?.author,
            kindRule: rule?.kind ?? fallback?.kind,
            coverRule: rule?.coverUrl ?? fallback?.coverUrl,
            introRule: rule?.intro ?? fallback?.intro,
            lastChapterRule: rule?.lastChapter ?? fallback?.lastChapter,
            wordCountRule: rule?.wordCount ?? fallback?.wordCount,
            bookUrlRule: rule?.bookUrl ?? fallback?.bookUrl,
            respondTimeMs: response.elapsedMs
        )
    }

    // MARK: - 书籍详情页解析

    struct ParsedBookInfo: Sendable {
        var name: String?
        var author: String?
        var kind: String?
        var coverUrl: String?
        var intro: String?
        var latestChapterTitle: String?
        var wordCount: String?
        var tocUrl: String
    }

    func fetchBookInfo(
        bookUrl: String,
        source: LegadoBookSource,
        log: ((String) -> Void)? = nil
    ) async throws -> ParsedBookInfo {
        let analyzeUrl = AnalyzeUrl(url: bookUrl, baseUrl: source.bookSourceUrl, source: source)
        let spec = analyzeUrl.buildRequestSpec()
        log?("⇒ 详情请求: \(spec.url)")
        let response = try await analyzeUrl.fetch()
        log?("≡ 详情获取成功，耗时 \(response.elapsedMs)ms")

        let analyzer = AnalyzeRule(content: response.body, baseUrl: bookUrl, source: source, logHandler: log)
        analyzer.redirectUrl = response.url

        let infoRule = source.ruleBookInfo
        if let initRule = infoRule?.`init`, !initRule.isEmpty {
            if let initEl = analyzer.getElements(initRule).first {
                analyzer.setContent(initEl, baseUrl: response.url)
            }
        }

        let name = nonEmpty(analyzer.getString(infoRule?.name))
        let author = nonEmpty(cleanAuthor(analyzer.getString(infoRule?.author)))
        let kind = nonEmpty(analyzer.getString(infoRule?.kind))
        let cover = nonEmpty(analyzer.getString(infoRule?.coverUrl, isUrl: true))
        let intro = nonEmpty(HtmlFormatter.formatContent(analyzer.getString(infoRule?.intro)))
        let latest = nonEmpty(analyzer.getString(infoRule?.lastChapter))
        let wordCount = nonEmpty(analyzer.getString(infoRule?.wordCount))
        let parsedToc = analyzer.getString(infoRule?.tocUrl, isUrl: true)
        let tocUrl = parsedToc.isEmpty ? response.url : parsedToc

        log?("└ 书名: \(name ?? "-") | 作者: \(author ?? "-") | 目录页: \(tocUrl)")

        return ParsedBookInfo(
            name: name,
            author: author,
            kind: kind,
            coverUrl: cover,
            intro: intro,
            latestChapterTitle: latest,
            wordCount: wordCount,
            tocUrl: tocUrl
        )
    }

    // MARK: - 章节目录解析（支持反转目录 & 多页 nextTocUrl）

    func fetchChapterList(
        bookUrl: String,
        tocUrl: String,
        source: LegadoBookSource,
        log: ((String) -> Void)? = nil
    ) async throws -> [ParsedChapter] {
        let startUrl = tocUrl.isEmpty ? bookUrl : tocUrl
        guard let tocRule = source.ruleToc else {
            throw NSError(domain: "WebBook", code: 400, userInfo: [NSLocalizedDescriptionKey: "书源缺少目录规则 (ruleToc)"])
        }

        let reverse = (tocRule.chapterList ?? "").trimmingCharacters(in: .whitespaces).hasPrefix("-")
        var allChapters: [ParsedChapter] = []
        var visitedUrls: Set<String> = []
        var nextUrl: String? = startUrl
        let maxPages = 30

        while let currentUrl = nextUrl, !currentUrl.isEmpty, !visitedUrls.contains(currentUrl), visitedUrls.count < maxPages {
            visitedUrls.insert(currentUrl)
            let analyzeUrl = AnalyzeUrl(url: currentUrl, baseUrl: source.bookSourceUrl, source: source)
            log?("⇒ 目录请求[\(visitedUrls.count)]: \(analyzeUrl.buildRequestSpec().url)")
            let response = try await analyzeUrl.fetch()

            let analyzer = AnalyzeRule(content: response.body, baseUrl: currentUrl, source: source, logHandler: log)
            analyzer.redirectUrl = response.url

            let elements = analyzer.getElements(tocRule.chapterList)
            log?("≡ 当前页匹配章节节点: \(elements.count)")

            for el in elements {
                let itemRule = AnalyzeRule(content: el, baseUrl: response.url, source: source, logHandler: log)
                itemRule.redirectUrl = response.url
                let title = itemRule.getString(tocRule.chapterName).trimmingCharacters(in: .whitespacesAndNewlines)
                let chapUrl = itemRule.getString(tocRule.chapterUrl, isUrl: true)
                let isVolStr = itemRule.getString(tocRule.isVolume).lowercased()
                let isVol = isVolStr == "true" || isVolStr == "1"
                let updateTime = nonEmpty(itemRule.getString(tocRule.updateTime))
                guard !title.isEmpty else { continue }
                allChapters.append(ParsedChapter(
                    url: chapUrl.isEmpty ? response.url : chapUrl,
                    title: title,
                    index: allChapters.count,
                    isVolume: isVol,
                    baseUrl: response.url,
                    updateTime: updateTime
                ))
            }

            if let nextRule = tocRule.nextTocUrl, !nextRule.isEmpty {
                let nextCandidates = analyzer.getStringList(nextRule, isUrl: true)
                nextUrl = nextCandidates.first(where: { !visitedUrls.contains($0) })
            } else {
                nextUrl = nil
            }
        }

        if reverse {
            allChapters.reverse()
        }

        // 去重并重排 index
        var seenUrl = Set<String>()
        var deduped: [ParsedChapter] = []
        for var ch in allChapters {
            let key = "\(ch.url)|\(ch.title)"
            if seenUrl.insert(key).inserted {
                ch.index = deduped.count
                deduped.append(ch)
            }
        }
        log?("└ 目录解析完成，共 \(deduped.count) 章")
        return deduped
    }

    // MARK: - 章节正文解析（支持分页 nextContentUrl & 书源内置 replaceRegex）

    func fetchChapterContent(
        chapterUrl: String,
        baseUrl: String,
        source: LegadoBookSource,
        nextChapterUrl: String? = nil,
        log: ((String) -> Void)? = nil
    ) async throws -> String {
        guard let contentRule = source.ruleContent else {
            throw NSError(domain: "WebBook", code: 400, userInfo: [NSLocalizedDescriptionKey: "书源缺少正文规则 (ruleContent)"])
        }

        var parts: [String] = []
        var visited: Set<String> = []
        var currentUrl: String? = URLResolver.resolve(base: baseUrl.isEmpty ? source.bookSourceUrl : baseUrl, relative: chapterUrl)
        let normalizedNextChap = nextChapterUrl.map { URLResolver.resolve(base: baseUrl, relative: $0) }
        let maxSubPages = 15

        while let url = currentUrl, !url.isEmpty, !visited.contains(url), visited.count < maxSubPages {
            if let nextChap = normalizedNextChap, !nextChap.isEmpty, url == nextChap, !visited.isEmpty {
                break
            }
            visited.insert(url)

            let analyzeUrl = AnalyzeUrl(url: url, baseUrl: source.bookSourceUrl, source: source)
            log?("⇒ 正文请求: \(analyzeUrl.buildRequestSpec().url)")
            let response = try await analyzeUrl.fetch()

            let analyzer = AnalyzeRule(content: response.body, baseUrl: url, source: source, logHandler: log)
            analyzer.redirectUrl = response.url

            let rawContent = analyzer.getString(contentRule.content)
            let formatted = HtmlFormatter.formatContent(rawContent)
            if !formatted.isEmpty {
                parts.append(formatted)
            }

            if let nextRule = contentRule.nextContentUrl, !nextRule.isEmpty {
                let nextUrls = analyzer.getStringList(nextRule, isUrl: true)
                currentUrl = nextUrls.first(where: { !visited.contains($0) && $0 != normalizedNextChap })
            } else {
                currentUrl = nil
            }
        }

        var finalText = parts.joined(separator: "\n")

        // 应用书源自带的 replaceRegex
        if let replaceRule = contentRule.replaceRegex, !replaceRule.isEmpty {
            let postAnalyzer = AnalyzeRule(content: finalText, baseUrl: chapterUrl, source: source, logHandler: log)
            let replaced = postAnalyzer.getString(replaceRule)
            if !replaced.isEmpty {
                finalText = replaced
            }
        }

        log?("└ 正文获取成功，共 \(finalText.count) 字")
        return finalText
    }

    // MARK: - 换源并发检索

    func findAlternativeSources(
        bookName: String,
        author: String,
        sources: [LegadoBookSource],
        excludeOrigin: String,
        onMatch: @Sendable @escaping (SearchBookItem) -> Void
    ) async {
        let filtered = sources.filter { $0.enabled && $0.bookSourceUrl != excludeOrigin }
        let targetName = bookName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        await searchBooks(keyword: bookName, sources: filtered, maxConcurrent: 8, onResult: { items in
            let matches = items.filter { item in
                let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return name == targetName || name.contains(targetName) || targetName.contains(name)
            }
            for m in matches {
                onMatch(m)
            }
        }, onProgress: { _, _ in })
    }

    // MARK: - 书源调试器（搜索 -> 详情 -> 目录 -> 首章正文 全流程日志）

    func debugSource(
        source: LegadoBookSource,
        keyword: String,
        onLog: @Sendable @escaping (String) -> Void
    ) async {
        onLog("开始调试书源: \(source.bookSourceName) (\(source.bookSourceUrl))")
        do {
            let books = try await searchSingleSource(keyword: keyword, source: source, page: 1, log: onLog)
            onLog("✓ 搜索完成，共找到 \(books.count) 本书")
            guard let first = books.first else {
                onLog("✗ 未解析到任何书籍，请检查 searchUrl 或 ruleSearch")
                return
            }
            onLog("  首本: 《\(first.name)》 作者: \(first.author) URL: \(first.bookUrl)")

            let info = try await fetchBookInfo(bookUrl: first.bookUrl, source: source, log: onLog)
            let chapters = try await fetchChapterList(bookUrl: first.bookUrl, tocUrl: info.tocUrl, source: source, log: onLog)
            guard let firstChap = chapters.first else {
                onLog("✗ 未解析到任何章节，请检查 ruleToc")
                return
            }
            onLog("  首章: \(firstChap.title) -> \(firstChap.url)")
            let content = try await fetchChapterContent(
                chapterUrl: firstChap.url,
                baseUrl: firstChap.baseUrl,
                source: source,
                nextChapterUrl: chapters.count > 1 ? chapters[1].url : nil,
                log: onLog
            )
            let preview = String(content.prefix(200))
            onLog("✓ 正文预览:\n\(preview)")
        } catch {
            onLog("✗ 调试异常: \(error.localizedDescription)")
        }
    }

    // MARK: - 通用列表解析器

    private func parseBookList(
        body: String,
        baseUrl: String,
        source: LegadoBookSource,
        bookListRule: String?,
        nameRule: String?,
        authorRule: String?,
        kindRule: String?,
        coverRule: String?,
        introRule: String?,
        lastChapterRule: String?,
        wordCountRule: String?,
        bookUrlRule: String?,
        respondTimeMs: Int,
        log: ((String) -> Void)? = nil
    ) -> [SearchBookItem] {
        let analyzer = AnalyzeRule(content: body, baseUrl: baseUrl, source: source, logHandler: log)
        analyzer.redirectUrl = baseUrl

        let elements = analyzer.getElements(bookListRule)
        log?("≡ 列表规则匹配元素数: \(elements.count)")

        var items: [SearchBookItem] = []
        for el in elements {
            let itemRule = AnalyzeRule(content: el, baseUrl: baseUrl, source: source, logHandler: log)
            itemRule.redirectUrl = baseUrl

            let name = itemRule.getString(nameRule).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }

            let bookUrl = itemRule.getString(bookUrlRule, isUrl: true)
            let resolvedBookUrl = bookUrl.isEmpty ? baseUrl : bookUrl

            let item = SearchBookItem(
                bookUrl: resolvedBookUrl,
                origin: source.bookSourceUrl,
                originName: source.bookSourceName,
                name: name,
                author: cleanAuthor(itemRule.getString(authorRule)),
                kind: nonEmpty(itemRule.getString(kindRule)),
                coverUrl: nonEmpty(itemRule.getString(coverRule, isUrl: true)),
                intro: nonEmpty(HtmlFormatter.formatContent(itemRule.getString(introRule))),
                latestChapterTitle: nonEmpty(itemRule.getString(lastChapterRule)),
                wordCount: nonEmpty(itemRule.getString(wordCountRule)),
                tocUrl: nil,
                type: source.bookSourceType,
                respondTimeMs: respondTimeMs
            )
            items.append(item)
        }
        return items
    }

    private func cleanAuthor(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["作者：", "作者:", "著：", "著:", "Author:"] {
            if s.hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return s
    }

    private func nonEmpty(_ str: String?) -> String? {
        guard let t = str?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}
