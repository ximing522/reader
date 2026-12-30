import SwiftUI
import SwiftData

/// 书籍详情页（对齐安卓开源阅读书籍详情：简介、目录、换源、缓存、净化开关、编辑、加入/移出书架）
struct BookDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var sourceRecords: [BookSourceRecord]
    @Query private var allBooks: [Book]

    let book: Book
    var onStartReading: (() -> Void)? = nil

    @State private var chapters: [BookChapter] = []
    @State private var isLoadingInfo: Bool = false
    @State private var statusMessage: String? = nil
    @State private var showChangeSource: Bool = false
    @State private var showChapterSheet: Bool = false
    @State private var showEditSheet: Bool = false
    @State private var openReaderDirectly: Bool = false

    private var isInBookshelf: Bool {
        allBooks.contains { $0.bookUrl == book.bookUrl }
    }

    private var bookSource: LegadoBookSource? {
        sourceRecords.first(where: { $0.bookSourceUrl == book.origin })?.toLegadoSource()
    }

    var body: some View {
        ZStack {
            LiquidAmbientBackground()

            ScrollView {
                VStack(spacing: 16) {
                    headerCard
                    actionBar
                    introCard
                    tocCard
                    optionsCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
        .navigationTitle("书籍详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("编辑") { showEditSheet = true }
            }
        }
        .task {
            loadLocalChapters()
            if !book.isLocal && chapters.isEmpty {
                await refreshBookInfoAndToc()
            }
        }
        .sheet(isPresented: $showChangeSource) {
            ChangeSourceSheet(book: book)
        }
        .sheet(isPresented: $showChapterSheet) {
            ChapterListSheet(
                book: book,
                chapters: chapters,
                currentIndex: book.durChapterIndex,
                onSelectChapter: { idx in
                    book.durChapterIndex = idx
                    book.durChapterPos = 0
                    try? modelContext.save()
                    showChapterSheet = false
                    triggerRead()
                }
            )
        }
        .sheet(isPresented: $showEditSheet) {
            EditBookInfoSheet(book: book)
        }
        .fullScreenCover(isPresented: $openReaderDirectly) {
            ReaderView(book: book)
        }
    }

    private var headerCard: some View {
        HStack(alignment: .top, spacing: 16) {
            BookCoverView(coverUrl: book.displayCover, title: book.name, author: book.author, cornerRadius: 14)
                .frame(width: 100, height: 138)

            VStack(alignment: .leading, spacing: 7) {
                Text(book.name)
                    .font(.title3.weight(.bold))
                    .lineLimit(2)

                Label(book.author, systemImage: "person.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    Text(book.originName)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                        .foregroundStyle(Color.accentColor)

                    if let kind = book.kind, !kind.isEmpty {
                        Text(kind.components(separatedBy: ",").first ?? kind)
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.thinMaterial, in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                }

                if let wc = book.wordCount, !wc.isEmpty {
                    Text("字数：\(wc)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let latest = book.latestChapterTitle, !latest.isEmpty {
                    Text("最新：\(latest)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .liquidGlassCard(cornerRadius: 24, padding: 16)
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            Button {
                toggleBookshelf()
            } label: {
                Label(isInBookshelf ? "已在书架" : "加入书架", systemImage: isInBookshelf ? "checkmark.circle.fill" : "plus.circle")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .liquidGlassCapsule(isSelected: false)
            }
            .buttonStyle(.plain)

            Button {
                if !isInBookshelf {
                    ensureInBookshelf()
                }
                triggerRead()
            } label: {
                Label(book.durChapterIndex > 0 ? "继续阅读" : "开始阅读", systemImage: "book.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .liquidGlassCapsule(isSelected: true)
            }
            .buttonStyle(.plain)
        }
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("内容简介")
                .font(.headline)
            Text(book.displayIntro)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineSpacing(5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 22, padding: 16)
    }

    private var tocCard: some View {
        VStack(spacing: 12) {
            HStack {
                Label("目录（共 \(max(chapters.count, book.totalChapterNum)) 章）", systemImage: "list.bullet")
                    .font(.headline)
                Spacer()
                if isLoadingInfo {
                    ProgressView().scaleEffect(0.8)
                } else {
                    Button("查看目录") {
                        showChapterSheet = true
                    }
                    .font(.subheadline.weight(.medium))
                }
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !book.isLocal {
                HStack(spacing: 10) {
                    Button {
                        showChangeSource = true
                    } label: {
                        Label("换源", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .liquidGlassCapsule()
                    }
                    .buttonStyle(.plain)

                    Button {
                        Task { await refreshBookInfoAndToc() }
                    } label: {
                        Label("刷新目录", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .liquidGlassCapsule()
                    }
                    .buttonStyle(.plain)

                    Menu {
                        Button("缓存后 50 章") { startCache(count: 50) }
                        Button("缓存全部章节") { startCache(count: nil) }
                        Button("清除本书缓存", role: .destructive) { clearBookCache() }
                    } label: {
                        Label("离线缓存", systemImage: "arrow.down.circle")
                            .font(.caption.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .liquidGlassCapsule()
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .liquidGlassCard(cornerRadius: 22, padding: 16)
    }

    private var optionsCard: some View {
        VStack(spacing: 10) {
            Toggle("启用正文替换净化规则", isOn: Binding(
                get: { book.useReplaceRule },
                set: { book.useReplaceRule = $0; try? modelContext.save() }
            ))
            if !book.isLocal {
                Divider()
                Toggle("下拉书架时自动检查更新", isOn: Binding(
                    get: { book.canUpdate },
                    set: { book.canUpdate = $0; try? modelContext.save() }
                ))
            }
        }
        .font(.subheadline)
        .liquidGlassCard(cornerRadius: 22, padding: 16)
    }

    // MARK: - 业务逻辑

    private func triggerRead() {
        if let onStartReading {
            onStartReading()
        } else {
            openReaderDirectly = true
        }
    }

    private func loadLocalChapters() {
        let targetUrl = book.bookUrl
        let descriptor = FetchDescriptor<BookChapter>(
            predicate: #Predicate<BookChapter> { $0.bookUrl == targetUrl },
            sortBy: [SortDescriptor(\.index)]
        )
        chapters = (try? modelContext.fetch(descriptor)) ?? []
    }

    private func ensureInBookshelf() {
        if !isInBookshelf {
            modelContext.insert(book)
            try? modelContext.save()
        }
    }

    private func toggleBookshelf() {
        if isInBookshelf {
            let targetUrl = book.bookUrl
            if let existing = allBooks.first(where: { $0.bookUrl == targetUrl }) {
                modelContext.delete(existing)
                try? modelContext.save()
            }
        } else {
            modelContext.insert(book)
            try? modelContext.save()
        }
    }

    private func refreshBookInfoAndToc() async {
        guard let source = bookSource else {
            statusMessage = "未找到对应书源，请先导入或换源"
            return
        }
        isLoadingInfo = true
        statusMessage = "正在加载书籍详情与目录…"
        defer { isLoadingInfo = false }

        do {
            let info = try await WebBookService.shared.fetchBookInfo(bookUrl: book.bookUrl, source: source)
            if let name = info.name, !name.isEmpty { book.name = name }
            if let author = info.author, !author.isEmpty { book.author = author }
            if let cover = info.coverUrl, !cover.isEmpty { book.coverUrl = cover }
            if let intro = info.intro, !intro.isEmpty { book.intro = intro }
            if let kind = info.kind, !kind.isEmpty { book.kind = kind }
            if let wc = info.wordCount, !wc.isEmpty { book.wordCount = wc }
            book.tocUrl = info.tocUrl

            let parsed = try await WebBookService.shared.fetchChapterList(bookUrl: book.bookUrl, tocUrl: info.tocUrl, source: source)
            let targetUrl = book.bookUrl
            let old = (try? modelContext.fetch(FetchDescriptor<BookChapter>(predicate: #Predicate<BookChapter> { $0.bookUrl == targetUrl }))) ?? []
            let cachedMap = Dictionary(old.map { ($0.url, $0.cachedContent) }, uniquingKeysWith: { a, _ in a })
            for item in old { modelContext.delete(item) }

            for ch in parsed {
                let cached = cachedMap[ch.url] ?? nil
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
            book.totalChapterNum = parsed.count
            book.latestChapterTitle = parsed.last?.title ?? info.latestChapterTitle
            try? modelContext.save()
            loadLocalChapters()
            statusMessage = "已更新，共 \(parsed.count) 章"
        } catch {
            statusMessage = "加载失败：\(error.localizedDescription)"
        }
    }

    private func startCache(count: Int?) {
        guard let source = bookSource else { return }
        ensureInBookshelf()
        BookCacheManager.shared.downloadChapters(
            book: book,
            chapters: chapters,
            source: source,
            fromIndex: book.durChapterIndex,
            count: count,
            modelContext: modelContext
        )
        statusMessage = "已开始后台离线缓存"
    }

    private func clearBookCache() {
        for ch in chapters {
            ch.cachedContent = nil
            ch.isDownloaded = false
        }
        try? modelContext.save()
        statusMessage = "已清除本书缓存"
    }
}

/// 编辑书籍信息弹窗
struct EditBookInfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    let book: Book

    @State private var name: String = ""
    @State private var author: String = ""
    @State private var coverUrl: String = ""
    @State private var intro: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("基本信息") {
                    TextField("书名", text: $name)
                    TextField("作者", text: $author)
                    TextField("自定义封面链接", text: $coverUrl)
                        .textInputAutocapitalization(.never)
                }
                Section("简介") {
                    TextEditor(text: $intro)
                        .frame(minHeight: 120)
                }
            }
            .navigationTitle("编辑书籍信息")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                name = book.name
                author = book.author
                coverUrl = book.customCoverUrl ?? book.coverUrl ?? ""
                intro = book.customIntro ?? book.intro ?? ""
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        book.name = name
                        book.author = author
                        book.customCoverUrl = coverUrl.isEmpty ? nil : coverUrl
                        book.customIntro = intro.isEmpty ? nil : intro
                        try? modelContext.save()
                        dismiss()
                    }
                }
            }
        }
    }
}
