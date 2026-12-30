import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// 书架主页（参考 Apple 图书 Apple Books：顶部「正在阅读」精选大卡 + 书库网格/列表 + 功能层 Liquid Glass 分组胶囊，零主线程书源查询）
struct BookshelfView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Book.durChapterTime, order: .reverse) private var allBooks: [Book]
    @Query(sort: \BookGroupRecord.sortOrder) private var groups: [BookGroupRecord]

    @State private var settings = AppSettings.shared
    @State private var selectedGroupId: Int = -1 // -1 表示全部
    @State private var searchText: String = ""
    @State private var isRefreshing: Bool = false
    @State private var refreshProgress: String = ""
    @State private var isImportingLocal: Bool = false

    @State private var isBatchManaging: Bool = false
    @State private var selectedBookUrls: Set<String> = []
    @State private var showBatchGroupSheet: Bool = false

    @State private var showFileImporter: Bool = false
    @State private var showGroupManager: Bool = false
    @State private var showTypographySettings: Bool = false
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

    /// Apple Books 风格「正在阅读」最近读过的第一本书
    private var currentReadingBook: Book? {
        guard !isBatchManaging, selectedGroupId == -1, searchText.trimmingCharacters(in: .whitespaces).isEmpty else {
            return nil
        }
        return allBooks.first
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            NeutralPageBackground()

            VStack(spacing: 0) {
                if isRefreshing || isImportingLocal {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.8)
                        Text(isImportingLocal ? "正在后台解析导入本地书籍…" : (refreshProgress.isEmpty ? "正在更新书架目录…" : refreshProgress))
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

                if allBooks.isEmpty {
                    emptyStateView
                } else {
                    let books = filteredBooks
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 20) {
                            if let spotlight = currentReadingBook {
                                readingNowSpotlightCard(spotlight)
                                    .padding(.horizontal, 16)
                                    .padding(.top, 4)
                            }

                            VStack(alignment: .leading, spacing: 10) {
                                HIGSectionHeader(title: "书库", trailing: "\(books.count) 本")
                                    .padding(.horizontal, 16)

                                groupFilterBar

                                if books.isEmpty {
                                    Text("当前分组或搜索条件下暂无书籍")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity, alignment: .center)
                                        .padding(.vertical, 40)
                                } else if settings.bookshelfLayout == .grid {
                                    gridContent(books)
                                } else {
                                    listContent(books)
                                }
                            }
                        }
                        .padding(.bottom, isBatchManaging ? 90 : 28)
                    }
                    .refreshable {
                        await refreshBookshelfUpdates()
                    }
                    .onAppear {
                        let covers = books.prefix(24).compactMap(\.displayCover)
                        ImageCacheService.shared.prefetch(sources: covers, maxPixelSize: 320)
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
        .searchable(text: $searchText, prompt: "搜索书架书名或作者")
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
                            showTypographySettings = true
                        } label: {
                            Text("Aa")
                                .font(.system(size: 16, weight: .semibold, design: .serif))
                        }
                        .accessibilityLabel("阅读排版与个性化设置")

                        Button {
                            Task { await refreshBookshelfUpdates() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .disabled(isRefreshing)
                        .accessibilityLabel("刷新书架章节")

                        Menu {
                            Button { showFileImporter = true } label: {
                                Label("导入本地书籍 (TXT/EPUB/PDF)", systemImage: "doc.badge.plus")
                            }
                            Button { showAddByURL = true } label: {
                                Label("通过网址添加书籍", systemImage: "link.badge.plus")
                            }
                            Button { showTypographySettings = true } label: {
                                Label("阅读排版与主题个性化", systemImage: "textformat.size")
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
                                    Button { settings.bookshelfSort = order } label: {
                                        if settings.bookshelfSort == order {
                                            Label(order.rawValue, systemImage: "checkmark")
                                        } else {
                                            Text(order.rawValue)
                                        }
                                    }
                                }
                            }
                            Button { showGroupManager = true } label: {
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
                Task {
                    isImportingLocal = true
                    defer { isImportingLocal = false }
                    var successCount = 0
                    var lastErr: String?
                    for url in urls {
                        do {
                            _ = try await LocalBookImporter.importBookAsync(
                                from: url,
                                modelContainer: modelContext.container,
                                mainContext: modelContext
                            )
                            successCount += 1
                        } catch {
                            lastErr = error.localizedDescription
                        }
                    }
                    if successCount > 0 {
                        alertMessage = "成功在后台导入 \(successCount) 本本地书籍"
                    } else if let lastErr {
                        alertMessage = "导入失败：\(lastErr)"
                    }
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
        .sheet(isPresented: $showTypographySettings) {
            ReaderSettingsSheet()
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

    // MARK: - Apple Books 风格「正在阅读」顶部精选卡片（内容层纯纸感卡片，无玻璃）

    private func readingNowSpotlightCard(_ book: Book) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HIGSectionHeader(title: "正在阅读")

            Button {
                readingBook = book
            } label: {
                HStack(spacing: 16) {
                    BookCoverView(coverUrl: book.displayCover, title: book.name, author: book.author, cornerRadius: 8)
                        .frame(width: 82, height: 116)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(book.name)
                            .font(.system(.headline, design: .serif, weight: .bold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)

                        Text("\(book.author) · \(book.originName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Text(book.durChapterTitle ?? "尚未开始阅读")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Spacer(minLength: 2)

                        HStack(spacing: 10) {
                            ProgressView(value: book.readingProgress)
                                .tint(Color.accentColor)
                            Text("\(Int(book.readingProgress * 100))%")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        HStack {
                            Text("继续阅读")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(Color.accentColor, in: Capsule())
                            Spacer()
                            if book.unreadChapterCount > 0 {
                                Text("余 \(book.unreadChapterCount) 章")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .contentSurfaceCard(cornerRadius: 22, padding: 16)
            }
            .buttonStyle(.plain)
            .contextMenu { bookContextMenu(for: book) }
        }
    }

    // MARK: - 功能层：Liquid Glass 分组胶囊筛选栏（Regular 变体）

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
            .padding(.vertical, 4)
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
            Button { showBatchGroupSheet = true } label: {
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

    // MARK: - Apple Books 书库网格视图（纯内容层零玻璃采样，120fps 懒加载网格）

    private func gridContent(_ books: [Book]) -> some View {
        let columns = [GridItem(.adaptive(minimum: 100, maximum: 128), spacing: 16)]
        return LazyVGrid(columns: columns, spacing: 22) {
            ForEach(books) { book in
                let isSelected = selectedBookUrls.contains(book.bookUrl)
                Button {
                    if isBatchManaging {
                        toggleSelection(book)
                    } else {
                        readingBook = book
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        ZStack(alignment: .topTrailing) {
                            BookCoverView(coverUrl: book.displayCover, title: book.name, author: book.author, cornerRadius: 8)
                                .aspectRatio(0.68, contentMode: .fit)

                            // 内容卡片角标使用轻量化深色胶囊而非实时玻璃模糊，既符合 HIG 内容层不用玻璃规范，又消除网格滚动 GPU 离屏采样
                            HStack(spacing: 4) {
                                if isBatchManaging {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundStyle(isSelected ? Color.accentColor : .white)
                                        .padding(4)
                                        .background(Color.black.opacity(0.55), in: Circle())
                                } else {
                                    if book.isPinned {
                                        Image(systemName: "pin.fill")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.white)
                                            .padding(5)
                                            .background(Color.black.opacity(0.58), in: Circle())
                                    }
                                    if book.unreadChapterCount > 0 {
                                        Text("\(min(book.unreadChapterCount, 999))")
                                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(Color.black.opacity(0.62), in: Capsule())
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

                        Text(book.totalChapterNum > 0 ? "\(Int(book.readingProgress * 100))% · \(book.author)" : book.author)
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
    }

    // MARK: - Apple Books 书库列表视图

    private func listContent(_ books: [Book]) -> some View {
        LazyVStack(spacing: 10) {
            ForEach(books) { book in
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

                        BookCoverView(coverUrl: book.displayCover, title: book.name, author: book.author, cornerRadius: 7)
                            .frame(width: 56, height: 80)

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

                            Text("\(book.author) · \(book.originName)")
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
                    .contentSurfaceCard(cornerRadius: 18, padding: 12)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if !isBatchManaging { bookContextMenu(for: book) }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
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
        Button { detailBook = book } label: { Label("书籍详情", systemImage: "info.circle") }
        Button {
            book.isPinned.toggle()
            try? modelContext.save()
        } label: {
            Label(book.isPinned ? "取消置顶" : "置顶书籍", systemImage: book.isPinned ? "pin.slash" : "pin")
        }
        if !book.isLocal {
            Button { changeSourceBook = book } label: { Label("切换书源", systemImage: "arrow.triangle.2.circlepath") }
        }
        Button { assignGroupBook = book } label: { Label("移动分组", systemImage: "folder") }
        Divider()
        Button(role: .destructive) { deleteBook(book) } label: { Label("移出书架", systemImage: "trash") }
    }

    private var downloadBanner: some View {
        let mgr = BookCacheManager.shared
        return HStack(spacing: 10) {
            ProgressView()
            VStack(alignment: .leading, spacing: 2) {
                Text("正在缓存《\(mgr.downloadingBookName)》").font(.caption.weight(.semibold))
                Text("\(mgr.completedCount) / \(mgr.totalCount) 章").font(.caption2).foregroundStyle(.secondary)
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
            Image(systemName: "book.closed.fill")
                .font(.system(size: 46))
                .foregroundStyle(Color.accentColor)
                .padding(22)
                .contentSurfaceCard(cornerRadius: 24, padding: 0)

            Text("书架空空如也")
                .font(.title2.weight(.bold))

            Text("导入本地 TXT / EPUB / PDF 书籍，或在「书源」后台导入 Legado 书源后前往「发现」搜索在线小说。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)

            Button { showFileImporter = true } label: {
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

    // MARK: - 书架并发刷新章节（使用后台 BookSourceStoreActor 按需加载书源）

    private func refreshBookshelfUpdates() async {
        let onlineBooks = allBooks.filter { !$0.isLocal && $0.canUpdate }
        guard !onlineBooks.isEmpty else { return }
        isRefreshing = true
        defer {
            isRefreshing = false
            refreshProgress = ""
        }

        let actor = BookSourceStoreActor.shared(for: modelContext.container)
        var done = 0
        for book in onlineBooks {
            done += 1
            refreshProgress = "更新中 (\(done)/\(onlineBooks.count)) \(book.name)"
            guard let source = await actor.fetchFullSource(url: book.origin) else { continue }
            do {
                let tocUrl = book.tocUrl.isEmpty ? book.bookUrl : book.tocUrl
                let chapters = try await WebBookService.shared.fetchChapterList(bookUrl: book.bookUrl, tocUrl: tocUrl, source: source)
                guard !chapters.isEmpty else { continue }

                let oldCount = book.totalChapterNum
                let chapterActor = ChapterStoreActor(modelContainer: modelContext.container)
                await chapterActor.syncChapters(bookUrl: book.bookUrl, parsed: chapters, preserveCache: true)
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

    private func addBookByURL(_ urlString: String) async {
        guard !urlString.isEmpty else { return }
        let actor = BookSourceStoreActor.shared(for: modelContext.container)
        let sources = await actor.fetchEnabledFullSources()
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
            alertMessage = "未找到匹配该网址的已启用书源"
            return
        }

        do {
            let info = try await WebBookService.shared.fetchBookInfo(bookUrl: urlString, source: source)
            let chapters = try await WebBookService.shared.fetchChapterList(bookUrl: urlString, tocUrl: info.tocUrl, source: source)
            let chapterActor = ChapterStoreActor(modelContainer: modelContext.container)
            await chapterActor.syncChapters(bookUrl: urlString, parsed: chapters, preserveCache: false)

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
            try modelContext.save()
            alertMessage = "已成功添加《\(book.name)》"
        } catch {
            alertMessage = "解析失败：\(error.localizedDescription)"
        }
    }

    private func deleteBook(_ book: Book) {
        let targetUrl = book.bookUrl
        let container = modelContext.container
        if book.isLocal, let fileURL = book.localFileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
        modelContext.delete(book)
        try? modelContext.save()
        Task.detached(priority: .utility) {
            let chapterActor = ChapterStoreActor(modelContainer: container)
            await chapterActor.deleteChapters(bookUrl: targetUrl)
        }
    }
}

/// 分组管理弹窗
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
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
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

/// 移动书籍分组弹窗
struct AssignGroupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BookGroupRecord.sortOrder) private var groups: [BookGroupRecord]
    let books: [Book]
    var onDone: (() -> Void)? = nil

    var body: some View {
        NavigationStack {
            List {
                Button { assign(groupId: 0) } label: {
                    HStack {
                        Text("未分组")
                        Spacer()
                        if books.count == 1 && books[0].groupId == 0 {
                            Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                        }
                    }
                }
                ForEach(groups) { g in
                    Button { assign(groupId: g.groupId) } label: {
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
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
    }

    private func assign(groupId: Int) {
        for book in books { book.groupId = groupId }
        try? modelContext.save()
        onDone?()
        dismiss()
    }
}
