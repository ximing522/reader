import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// 书架主页（遵循 Apple HIG：功能层分段/批量栏用 Liquid Glass，书架列表卡片用中性不透明底色，封面角标用 Clear 变体加遮罩）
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

    // 批量管理模式（对齐安卓阅读「书架管理」）
    @State private var isBatchManaging: Bool = false
    @State private var selectedBookUrls: Set<String> = []
    @State private var showBatchGroupSheet: Bool = false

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
        ZStack(alignment: .bottom) {
            NeutralPageBackground()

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

            if isBatchManaging {
                batchManagementBar
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationTitle(isBatchManaging ? "已选 \(selectedBookUrls.count) 本" : "书架")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $searchText, prompt: "筛选书架书名或作者")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if isBatchManaging {
                    Button(selectedBookUrls.count == filteredBooks.count ? "取消全选" : "全选") {
                        if selectedBookUrls.count == filteredBooks.count {
                            selectedBookUrls.removeAll()
                        } else {
                            selectedBookUrls = Set(filteredBooks.map(\.bookUrl))
                        }
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if isBatchManaging {
                    Button("完成") {
                        withAnimation {
                            isBatchManaging = false
                            selectedBookUrls.removeAll()
                        }
                    }
                    .fontWeight(.semibold)
                } else {
                    HStack(spacing: 12) {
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
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    isBatchManaging = true
                                    selectedBookUrls.removeAll()
                                }
                            } label: {
                                Label("书架批量管理", systemImage: "checklist")
                            }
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
            AssignGroupSheet(books: [book])
        }
        .sheet(isPresented: $showBatchGroupSheet) {
            let targets = allBooks.filter { selectedBookUrls.contains($0.bookUrl) }
            AssignGroupSheet(books: targets) {
                isBatchManaging = false
                selectedBookUrls.removeAll()
            }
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

    // MARK: - 功能层：Liquid Glass 分组筛选胶囊条（Regular 变体）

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
            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                selectedGroupId = id
            }
        } label: {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? .white : .primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .liquidGlassCapsule(isSelected: selected, variant: .regular)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 批量管理悬浮功能条（Liquid Glass Regular）

    private var batchManagementBar: some View {
        HStack(spacing: 12) {
            Button {
                showBatchGroupSheet = true
            } label: {
                Label("移动分组", systemImage: "folder")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .disabled(selectedBookUrls.isEmpty)

            Divider().frame(height: 22)

            Button(role: .destructive) {
                let targets = allBooks.filter { selectedBookUrls.contains($0.bookUrl) }
                for b in targets { deleteBook(b) }
                selectedBookUrls.removeAll()
                isBatchManaging = false
            } label: {
                Label("移出书架", systemImage: "trash")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .disabled(selectedBookUrls.isEmpty)
        }
        .liquidGlassSurface(variant: .regular, cornerRadius: 24, padding: 8)
    }

    // MARK: - 内容层：网格视图（仅封面角标使用 Clear over Media 变体）

    private var gridContent: some View {
        let columns = [GridItem(.adaptive(minimum: 102, maximum: 130), spacing: 14)]
        return LazyVGrid(columns: columns, spacing: 18) {
            ForEach(filteredBooks) { book in
                let isSelected = selectedBookUrls.contains(book.bookUrl)
                Button {
                    if isBatchManaging {
                        toggleSelection(book)
                    } else {
                        readingBook = book
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        ZStack(alignment: .topTrailing) {
                            BookCoverView(coverUrl: book.displayCover, title: book.name, author: book.author, cornerRadius: 14)
                                .aspectRatio(0.72, contentMode: .fit)

                            // 封面照片上的浮标：采用 Clear 变体 + ~35% 深色遮罩保证亮背景对比度
                            HStack(spacing: 4) {
                                if isBatchManaging {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundStyle(isSelected ? Color.accentColor : .white)
                                        .padding(4)
                                        .liquidGlassCapsule(variant: .clearOverMedia)
                                } else {
                                    if book.isPinned {
                                        Image(systemName: "pin.fill")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.white)
                                            .padding(5)
                                            .liquidGlassCapsule(variant: .clearOverMedia)
                                    }
                                    if book.unreadChapterCount > 0 {
                                        Text("\(min(book.unreadChapterCount, 999))")
                                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .liquidGlassCapsule(variant: .clearOverMedia)
                                    }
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
                .contextMenu {
                    if !isBatchManaging { bookContextMenu(for: book) }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 24)
    }

    // MARK: - 内容层：列表视图（不透明中性系统卡片，零玻璃材质）

    private var listContent: some View {
        LazyVStack(spacing: 10) {
            ForEach(filteredBooks) { book in
                let isSelected = selectedBookUrls.contains(book.bookUrl)
                Button {
                    if isBatchManaging {
                        toggleSelection(book)
                    } else {
                        readingBook = book
                    }
                } label: {
                    HStack(spacing: 14) {
                        if isBatchManaging {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                        }

                        BookCoverView(coverUrl: book.displayCover, title: book.name, author: book.author, cornerRadius: 10)
                            .frame(width: 60, height: 84)

                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                if book.isPinned {
                                    Image(systemName: "pin.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Text(book.name)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer()
                                if book.unreadChapterCount > 0 {
                                    Text("\(book.unreadChapterCount)")
                                        .font(.caption2.bold().monospacedDigit())
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(book.lastCheckCount > 0 ? Color.red : Color.accentColor, in: Capsule())
                                }
                            }

                            HStack(spacing: 6) {
                                Text(book.author)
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
                    .contentSurfaceCard(cornerRadius: 20, padding: 12)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if !isBatchManaging { bookContextMenu(for: book) }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 24)
    }

    private func toggleSelection(_ book: Book) {
        if selectedBookUrls.contains(book.bookUrl) {
            selectedBookUrls.remove(book.bookUrl)
        } else {
            selectedBookUrls.insert(book.bookUrl)
        }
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
            Button("取消") { mgr.cancel() }
                .font(.caption.weight(.medium))
                .buttonStyle(.bordered)
        }
        .contentSurfaceCard(cornerRadius: 16, padding: 10)
    }

    private var emptyStateView: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "books.vertical.fill")
                .font(.system(size: 48))
                .foregroundStyle(Color.accentColor)
                .padding(22)
                .contentSurfaceCard(cornerRadius: 26, padding: 0)

            Text("书架空空如也")
                .font(.title2.weight(.bold))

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
                    .liquidGlassCapsule(isSelected: true, variant: .regular)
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

        for old in existing { modelContext.delete(old) }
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

/// 分组管理弹窗（支持新建、重命名、显隐与删除）
struct GroupManageSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BookGroupRecord.sortOrder) private var groups: [BookGroupRecord]
    @State private var newGroupName: String = ""
    @State private var renamingGroup: BookGroupRecord? = nil
    @State private var renameText: String = ""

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
                Section("已有分组（点击可重命名）") {
                    if groups.isEmpty {
                        Text("暂无自定义分组").foregroundStyle(.secondary)
                    } else {
                        ForEach(groups) { g in
                            HStack {
                                Button(g.name) {
                                    renamingGroup = g
                                    renameText = g.name
                                }
                                .foregroundStyle(.primary)
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { g.isVisible },
                                    set: { g.isVisible = $0; try? modelContext.save() }
                                ))
                                .labelsHidden()
                            }
                        }
                        .onDelete { offsets in
                            for idx in offsets { modelContext.delete(groups[idx]) }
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
            .alert("重命名分组", isPresented: Binding(
                get: { renamingGroup != nil },
                set: { if !$0 { renamingGroup = nil } }
            )) {
                TextField("新分组名称", text: $renameText)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty, let g = renamingGroup {
                        g.name = trimmed
                        try? modelContext.save()
                    }
                }
            }
        }
    }
}

/// 移动书籍分组弹窗（支持单本或批量）
struct AssignGroupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BookGroupRecord.sortOrder) private var groups: [BookGroupRecord]
    let books: [Book]
    var onDone: (() -> Void)? = nil

    var body: some View {
        NavigationStack {
            List {
                Button {
                    assign(groupId: 0)
                } label: {
                    HStack {
                        Text("未分组")
                        Spacer()
                        if books.count == 1 && books[0].groupId == 0 {
                            Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                        }
                    }
                }
                ForEach(groups) { g in
                    Button {
                        assign(groupId: g.groupId)
                    } label: {
                        HStack {
                            Text(g.name)
                            Spacer()
                            if books.count == 1 && books[0].groupId == g.groupId {
                                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }
            }
            .navigationTitle("移动到分组 (\(books.count) 本)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func assign(groupId: Int) {
        for book in books {
            book.groupId = groupId
        }
        try? modelContext.save()
        onDone?()
        dismiss()
    }
}
