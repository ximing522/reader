import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// 书架主页（支持自定义分组、网格/列表切换、并发刷新章节与未读角标、本地 TXT/EPUB/PDF 导入、网址添加、长按菜单）
struct BookshelfView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Book.durChapterTime, order: .reverse) private var allBooks: [Book]
    @Query(sort: \BookGroupRecord.sortOrder) private var groups: [BookGroupRecord]
    @Query private var sourceRecords: [BookSourceRecord]

    @State private var settings = AppSettings.shared
    @State private var selectedGroupId: Int = -1 // -1 表示全部
    @State private var searchText: String = ""
    @State private var isRefreshing: Bool = false
    @State private var refreshProgress: String = ""

    @State private var showFileImporter: Bool = false
    @State private var showGroupManager: Bool = false
    @State private var showAddByURL: Bool = false
    @State private var addURLText: String = ""

    @State private var readingBook: Book? = nil
    @State private var detailBook: Book? = nil
    @State private var changeSourceBook: Book? = nil
    @State private var assignGroupBook: Book? = nil
    @State private var alertMessage: String? = nil

    private var filteredBooks: [Book] {
        var list = allBooks
        if selectedGroupId >= 0 {
            list = list.filter { $0.groupId == selectedGroupId }
        }
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            list = list.filter {
                $0.name.localizedCaseInsensitiveContains(q) || $0.author.localizedCaseInsensitiveContains(q)
            }
        }
        return list.sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned }
            switch settings.bookshelfSort {
            case .lastRead:
                return a.durChapterTime > b.durChapterTime
            case .lastUpdate:
                return a.latestChapterTime > b.latestChapterTime
            case .title:
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }

    var body: some View {
        ZStack {
            LiquidAmbientBackground()

            VStack(spacing: 0) {
                groupFilterBar

                if isRefreshing {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.8)
                        Text(refreshProgress.isEmpty ? "正在更新书架目录…" : refreshProgress)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }

                if BookCacheManager.shared.isDownloading {
                    downloadBanner
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }

                if filteredBooks.isEmpty {
                    emptyStateView
                } else {
                    ScrollView {
                        if settings.bookshelfLayout == .grid {
                            gridContent
                        } else {
                            listContent
                        }
                    }
                    .refreshable {
                        await refreshBookshelfUpdates()
                    }
                }
            }
        }
        .navigationTitle("书架")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $searchText, prompt: "筛选书架书名或作者")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 10) {
                    Button {
                        Task { await refreshBookshelfUpdates() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isRefreshing)

                    Menu {
                        Button {
                            showFileImporter = true
                        } label: {
                            Label("导入本地书籍 (TXT/EPUB/PDF)", systemImage: "doc.badge.plus")
                        }
                        Button {
                            showAddByURL = true
                        } label: {
                            Label("通过网址添加书籍", systemImage: "link.badge.plus")
                        }
                        Divider()
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                settings.bookshelfLayout = (settings.bookshelfLayout == .grid) ? .list : .grid
                            }
                        } label: {
                            Label(
                                settings.bookshelfLayout == .grid ? "切换列表视图" : "切换网格视图",
                                systemImage: settings.bookshelfLayout == .grid ? "list.bullet" : "square.grid.3x3"
                            )
                        }
                        Menu("排序方式") {
                            ForEach(BookshelfSortOrder.allCases) { order in
                                Button {
                                    settings.bookshelfSort = order
                                } label: {
                                    if settings.bookshelfSort == order {
                                        Label(order.rawValue, systemImage: "checkmark")
                                    } else {
                                        Text(order.rawValue)
                                    }
                                }
                            }
                        }
                        Button {
                            showGroupManager = true
                        } label: {
                            Label("分组管理", systemImage: "folder.badge.gearshape")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [
                .plainText,
                .pdf,
                UTType(filenameExtension: "epub") ?? .data
            ],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                var successCount = 0
                var lastErr: String?
                for url in urls {
                    do {
                        _ = try LocalBookImporter.importBook(from: url, modelContext: modelContext)
                        successCount += 1
                    } catch {
                        lastErr = error.localizedDescription
                    }
                }
                if successCount > 0 {
                    alertMessage = "成功导入 \(successCount) 本本地书籍"
                } else if let lastErr {
                    alertMessage = "导入失败：\(lastErr)"
                }
            case .failure(let err):
                alertMessage = "选择文件失败：\(err.localizedDescription)"
            }
        }
        .fullScreenCover(item: $readingBook) { book in
            ReaderView(book: book)
        }
        .sheet(item: $detailBook) { book in
            NavigationStack {
                BookDetailView(book: book, onStartReading: {
                    detailBook = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        readingBook = book
                    }
                })
            }
        }
        .sheet(item: $changeSourceBook) { book in
            ChangeSourceSheet(book: book)
        }
        .sheet(isPresented: $showGroupManager) {
            GroupManageSheet()
        }
        .sheet(item: $assignGroupBook) { book in
            AssignGroupSheet(book: book)
        }
        .alert("通过网址添加书籍", isPresented: $showAddByURL) {
            TextField("输入书籍详情页 URL", text: $addURLText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) { addURLText = "" }
            Button("解析并加入") {
                let url = addURLText.trimmingCharacters(in: .whitespacesAndNewlines)
                addURLText = ""
                Task { await addBookByURL(url) }
            }
        } message: {
            Text("系统将自动匹配对应书源并解析书籍详情与目录")
        }
        .alert("提示", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    // MARK: - 分组悬浮胶囊栏

    private var groupFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                groupPill(title: "全部 (\(allBooks.count))", id: -1)
                groupPill(title: "未分组", id: 0)
                ForEach(groups.filter(\.isVisible)) { g in
                    groupPill(title: g.name, id: g.groupId)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private func groupPill(title: String, id: Int) -> some View {
        let selected = selectedGroupId == id
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                selectedGroupId = id
            }
        } label: {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? .white : .primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .liquidGlassCapsule(isSelected: selected)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 网格视图

    private var gridContent: some View {
        let columns = [GridItem(.adaptive(minimum: 102, maximum: 130), spacing: 14)]
        return LazyVGrid(columns: columns, spacing: 18) {
            ForEach(filteredBooks) { book in
                Button {
                    readingBook = book
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        ZStack(alignment: .topTrailing) {
                            BookCoverView(coverUrl: book.displayCover, title: book.name, author: book.author, cornerRadius: 14)
                                .aspectRatio(0.72, contentMode: .fit)

                            // 未读章节数 / 置顶角标
                            HStack(spacing: 3) {
                                if book.isPinned {
                                    Image(systemName: "pin.fill")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(4)
                                        .background(Color.orange, in: Circle())
                                }
                                if book.unreadChapterCount > 0 {
                                    Text("\(min(book.unreadChapterCount, 999))")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(book.lastCheckCount > 0 ? Color.red : Color.accentColor, in: Capsule())
                                }
                            }
                            .padding(6)
                        }

                        Text(book.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Text(book.durChapterTitle ?? book.author)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .contextMenu { bookContextMenu(for: book) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 24)
    }

    // MARK: - 列表视图

    private var listContent: some View {
        LazyVStack(spacing: 12) {
            ForEach(filteredBooks) { book in
                Button {
                    readingBook = book
                } label: {
                    HStack(spacing: 14) {
                        BookCoverView(coverUrl: book.displayCover, title: book.name, author: book.author, cornerRadius: 10)
                            .frame(width: 62, height: 86)

                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                if book.isPinned {
                                    Image(systemName: "pin.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                                Text(book.name)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer()
                                if book.unreadChapterCount > 0 {
                                    Text("\(book.unreadChapterCount)")
                                        .font(.caption2.bold())
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(book.lastCheckCount > 0 ? Color.red : Color.accentColor, in: Capsule())
                                }
                            }

                            HStack(spacing: 6) {
                                Label(book.author, systemImage: "person")
                                Text("·")
                                Text(book.originName)
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                            Text("读至：\(book.durChapterTitle ?? "尚未开始阅读")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            if let latest = book.latestChapterTitle, !latest.isEmpty {
                                Text("最新：\(latest)")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .liquidGlassCard(cornerRadius: 20, padding: 12)
                }
                .buttonStyle(.plain)
                .contextMenu { bookContextMenu(for: book) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 24)
    }

    @ViewBuilder
    private func bookContextMenu(for book: Book) -> some View {
        Button {
            detailBook = book
        } label: {
            Label("书籍详情", systemImage: "info.circle")
        }
        Button {
            book.isPinned.toggle()
            try? modelContext.save()
        } label: {
            Label(book.isPinned ? "取消置顶" : "置顶书籍", systemImage: book.isPinned ? "pin.slash" : "pin")
        }
        if !book.isLocal {
            Button {
                changeSourceBook = book
            } label: {
                Label("切换书源", systemImage: "arrow.triangle.2.circlepath")
            }
        }
        Button {
            assignGroupBook = book
        } label: {
            Label("移动分组", systemImage: "folder")
        }
        Divider()
        Button(role: .destructive) {
            deleteBook(book)
        } label: {
            Label("移出书架", systemImage: "trash")
        }
    }

    private var downloadBanner: some View {
        let mgr = BookCacheManager.shared
        return HStack(spacing: 10) {
            ProgressView()
            VStack(alignment: .leading, spacing: 2) {
                Text("正在缓存《\(mgr.downloadingBookName)》")
                    .font(.caption.weight(.semibold))
                Text("\(mgr.completedCount) / \(mgr.totalCount) 章")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("取消") {
                mgr.cancel()
            }
            .font(.caption.weight(.medium))
            .buttonStyle(.bordered)
        }
        .liquidGlassCard(cornerRadius: 16, padding: 10)
    }

    private var emptyStateView: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "books.vertical.fill")
                .font(.system(size: 54))
                .foregroundStyle(Color.accentColor.gradient)
                .padding(22)
                .liquidGlassCard(cornerRadius: 28, padding: 0)

            Text("书架空空如也")
                .font(.title3.weight(.semibold))

            Text("导入本地 TXT / EPUB / PDF 书籍，或在「书源」导入 Legado 书源后前往「发现」搜索在线小说。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)

            Button {
                showFileImporter = true
            } label: {
                Label("导入本地书籍", systemImage: "doc.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .liquidGlassCapsule(isSelected: true)
            }
            .buttonStyle(.plain)
            Spacer()
        }
    }

    // MARK: - 书架并发刷新章节

    private func refreshBookshelfUpdates() async {
        let onlineBooks = allBooks.filter { !$0.isLocal && $0.canUpdate }
        guard !onlineBooks.isEmpty else { return }
        isRefreshing = true
        defer {
            isRefreshing = false
            refreshProgress = ""
        }

        let sourceMap = Dictionary(uniqueKeysWithValues: sourceRecords.compactMap { rec -> (String, LegadoBookSource)? in
            guard let s = rec.toLegadoSource() else { return nil }
            return (s.bookSourceUrl, s)
        })

        var done = 0
        for book in onlineBooks {
            done += 1
            refreshProgress = "更新中 (\(done)/\(onlineBooks.count)) \(book.name)"
            guard let source = sourceMap[book.origin] else { continue }
            do {
                let tocUrl = book.tocUrl.isEmpty ? book.bookUrl : book.tocUrl
                let chapters = try await WebBookService.shared.fetchChapterList(bookUrl: book.bookUrl, tocUrl: tocUrl, source: source)
                guard !chapters.isEmpty else { continue }

                let oldCount = book.totalChapterNum
                syncChapters(chapters, for: book)
                book.totalChapterNum = chapters.count
                book.latestChapterTitle = chapters.last?.title
                book.lastCheckTime = Date()
                if chapters.count > oldCount {
                    book.lastCheckCount = chapters.count - oldCount
                    book.latestChapterTime = Date()
                }
            } catch {
                continue
            }
        }
        try? modelContext.save()
    }

    private func syncChapters(_ parsed: [ParsedChapter], for book: Book) {
        let targetUrl = book.bookUrl
        let existing = (try? modelContext.fetch(FetchDescriptor<BookChapter>(predicate: #Predicate<BookChapter> { $0.bookUrl == targetUrl }))) ?? []
        let cachedByUrl = Dictionary(existing.map { ($0.url, $0.cachedContent) }, uniquingKeysWith: { first, _ in first })

        for old in existing {
            modelContext.delete(old)
        }
        for ch in parsed {
            let cached = cachedByUrl[ch.url] ?? nil
            modelContext.insert(BookChapter(
                bookUrl: targetUrl,
                url: ch.url,
                title: ch.title,
                index: ch.index,
                isVolume: ch.isVolume,
                baseUrl: ch.baseUrl,
                cachedContent: cached,
                isDownloaded: cached != nil,
                updateTime: ch.updateTime
            ))
        }
    }

    private func addBookByURL(_ urlString: String) async {
        guard !urlString.isEmpty else { return }
        let sources = sourceRecords.compactMap { $0.toLegadoSource() }
        let matched = sources.first { src in
            if let pat = src.bookUrlPattern, !pat.isEmpty,
               urlString.range(of: pat, options: .regularExpression) != nil {
                return true
            }
            if let host = URL(string: src.bookSourceUrl)?.host, !host.isEmpty {
                return urlString.contains(host)
            }
            return false
        }

        guard let source = matched else {
            alertMessage = "未找到匹配该网址的已导入书源"
            return
        }

        do {
            let info = try await WebBookService.shared.fetchBookInfo(bookUrl: urlString, source: source)
            let chapters = try await WebBookService.shared.fetchChapterList(bookUrl: urlString, tocUrl: info.tocUrl, source: source)
            let book = Book(
                bookUrl: urlString,
                tocUrl: info.tocUrl,
                origin: source.bookSourceUrl,
                originName: source.bookSourceName,
                name: info.name ?? "未命名书籍",
                author: info.author ?? "未知作者",
                kind: info.kind,
                coverUrl: info.coverUrl,
                intro: info.intro,
                latestChapterTitle: chapters.last?.title ?? info.latestChapterTitle,
                totalChapterNum: chapters.count,
                wordCount: info.wordCount
            )
            modelContext.insert(book)
            for ch in chapters {
                modelContext.insert(BookChapter(bookUrl: book.bookUrl, url: ch.url, title: ch.title, index: ch.index, isVolume: ch.isVolume, baseUrl: ch.baseUrl))
            }
            try modelContext.save()
            alertMessage = "已成功添加《\(book.name)》"
        } catch {
            alertMessage = "解析失败：\(error.localizedDescription)"
        }
    }

    private func deleteBook(_ book: Book) {
        let targetUrl = book.bookUrl
        let chapters = (try? modelContext.fetch(FetchDescriptor<BookChapter>(predicate: #Predicate<BookChapter> { $0.bookUrl == targetUrl }))) ?? []
        for ch in chapters { modelContext.delete(ch) }
        if book.isLocal, let fileURL = book.localFileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
        modelContext.delete(book)
        try? modelContext.save()
    }
}

/// 分组管理弹窗
struct GroupManageSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BookGroupRecord.sortOrder) private var groups: [BookGroupRecord]
    @State private var newGroupName: String = ""

    var body: some View {
        NavigationStack {
            List {
                Section("新建分组") {
                    HStack {
                        TextField("输入分组名称（如：玄幻、追更）", text: $newGroupName)
                        Button("添加") {
                            let trimmed = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            let nextId = (groups.map(\.groupId).max() ?? 0) + 1
                            modelContext.insert(BookGroupRecord(groupId: nextId, name: trimmed, sortOrder: nextId))
                            try? modelContext.save()
                            newGroupName = ""
                        }
                        .disabled(newGroupName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Section("已有分组") {
                    if groups.isEmpty {
                        Text("暂无自定义分组").foregroundStyle(.secondary)
                    } else {
                        ForEach(groups) { g in
                            HStack {
                                Text(g.name)
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { g.isVisible },
                                    set: { g.isVisible = $0; try? modelContext.save() }
                                ))
                                .labelsHidden()
                            }
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                modelContext.delete(groups[idx])
                            }
                            try? modelContext.save()
                        }
                    }
                }
            }
            .navigationTitle("书架分组管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

/// 移动书籍分组弹窗
struct AssignGroupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BookGroupRecord.sortOrder) private var groups: [BookGroupRecord]
    let book: Book

    var body: some View {
        NavigationStack {
            List {
                Button {
                    book.groupId = 0
                    try? modelContext.save()
                    dismiss()
                } label: {
                    HStack {
                        Text("未分组")
                        Spacer()
                        if book.groupId == 0 { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                    }
                }
                ForEach(groups) { g in
                    Button {
                        book.groupId = g.groupId
                        try? modelContext.save()
                        dismiss()
                    } label: {
                        HStack {
                            Text(g.name)
                            Spacer()
                            if book.groupId == g.groupId { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                        }
                    }
                }
            }
            .navigationTitle("移动到分组")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
