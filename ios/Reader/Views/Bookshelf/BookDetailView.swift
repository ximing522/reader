import SwiftUI
import SwiftData

/// 书籍详情页（封面 Hero 区使用 Clear 变体 + ~35% 深色遮罩，内容层卡片严格不透明无玻璃，支持本地 TXT 目录规则/编码重解析）
struct BookDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var allBooks: [Book]

    let book: Book
    var onStartReading: (() -> Void)? = nil

    @State private var bookSource: LegadoBookSource? = nil
    @State private var chapters: [BookChapter] = []
    @State private var isLoadingInfo: Bool = false
    @State private var statusMessage: String? = nil
    @State private var showChangeSource: Bool = false
    @State private var showChapterSheet: Bool = false
    @State private var showEditSheet: Bool = false
    @State private var showTxtRuleSheet: Bool = false
    @State private var openReaderDirectly: Bool = false

    private var isInBookshelf: Bool {
        allBooks.contains { $0.bookUrl == book.bookUrl }
    }

    var body: some View {
        ZStack {
            NeutralPageBackground()

            ScrollView {
                VStack(spacing: 16) {
                    heroCoverHeader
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
            if !book.isLocal {
                let actor = BookSourceStoreActor(modelContainer: modelContext.container)
                bookSource = await actor.fetchFullSource(url: book.origin)
            }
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
        .sheet(isPresented: $showTxtRuleSheet) {
            TxtReparseSheet(book: book) {
                loadLocalChapters()
                statusMessage = "已按新规则重新分章，共 \(chapters.count) 章"
            }
        }
        .fullScreenCover(isPresented: $openReaderDirectly) {
            ReaderView(book: book)
        }
    }

    /// 封面照片背景 + 35% 深色遮罩 + Clear Liquid Glass 胶囊标签（严格遵循 Apple HIG Clear over Media 规范）
    private var heroCoverHeader: some View {
        ZStack {
            BookCoverView(coverUrl: book.displayCover, title: book.name, author: book.author, cornerRadius: 24)
                .blur(radius: 26)
                .scaleEffect(1.15)
                .overlay(Color.black.opacity(0.35)) // 35% 深色遮罩保障亮封面文字清晰

            HStack(alignment: .top, spacing: 16) {
                BookCoverView(coverUrl: book.displayCover, title: book.name, author: book.author, cornerRadius: 14)
                    .frame(width: 98, height: 136)

                VStack(alignment: .leading, spacing: 7) {
                    Text(book.name)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)

                    Text(book.author)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.86))

                    HStack(spacing: 6) {
                        Text(book.originName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .liquidGlassCapsule(variant: .clearOverMedia)

                        if let kind = book.kind, !kind.isEmpty {
                            Text(kind.components(separatedBy: ",").first ?? kind)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .liquidGlassCapsule(variant: .clearOverMedia)
                        }
                    }

                    if let wc = book.wordCount, !wc.isEmpty {
                        Text("字数：\(wc)")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.78))
                    }

                    if let latest = book.latestChapterTitle, !latest.isEmpty {
                        Text("最新：\(latest)")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(18)
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            Button {
                toggleBookshelf()
            } label: {
                Label(isInBookshelf ? "已在书架" : "加入书架", systemImage: isInBookshelf ? "checkmark.circle.fill" : "plus.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .liquidGlassCapsule(isSelected: false, variant: .regular)
            }
            .buttonStyle(.plain)

            Button {
                if !isInBookshelf { ensureInBookshelf() }
                triggerRead()
            } label: {
                Label(book.durChapterIndex > 0 ? "继续阅读" : "开始阅读", systemImage: "book.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .liquidGlassCapsule(isSelected: true, variant: .regular)
            }
            .buttonStyle(.plain)
        }
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HIGSectionHeader(title: "内容简介")
            Text(book.displayIntro)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineSpacing(5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentSurfaceCard(cornerRadius: 20, padding: 16)
    }

    private var tocCard: some View {
        VStack(spacing: 12) {
            HStack {
                HIGSectionHeader(title: "目录", trailing: "共 \(max(chapters.count, book.totalChapterNum)) 章")
                if isLoadingInfo {
                    ProgressView().scaleEffect(0.8)
                } else {
                    Button("查看目录") {
                        showChapterSheet = true
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if book.isLocalTxt {
                Button {
                    showTxtRuleSheet = true
                } label: {
                    Label("切换 TXT 目录正则 / 文本编码", systemImage: "text.magnifyingglass")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .liquidGlassCapsule(variant: .regular)
                }
                .buttonStyle(.plain)
            } else if !book.isLocal {
                HStack(spacing: 10) {
                    Button {
                        showChangeSource = true
                    } label: {
                        Label("换源", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .liquidGlassCapsule(variant: .regular)
                    }
                    .buttonStyle(.plain)

                    Button {
                        Task { await refreshBookInfoAndToc() }
                    } label: {
                        Label("刷新目录", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .liquidGlassCapsule(variant: .regular)
                    }
                    .buttonStyle(.plain)

                    Menu {
                        Button("缓存后 50 章") { startCache(count: 50) }
                        Button("缓存全部章节") { startCache(count: nil) }
                        Button("清除本书缓存", role: .destructive) { clearBookCache() }
                    } label: {
                        Label("离线缓存", systemImage: "arrow.down.circle")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .liquidGlassCapsule(variant: .regular)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .contentSurfaceCard(cornerRadius: 20, padding: 16)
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
        .contentSurfaceCard(cornerRadius: 20, padding: 16)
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

/// 本地 TXT 重新分章正则与编码切换弹窗（对齐安卓阅读 TXT 目录规则）
struct TxtReparseSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    let book: Book
    let onReparsed: () -> Void

    @State private var selectedCharset: String = "自动识别"
    @State private var customRegex: String = ""
    @State private var errorMsg: String? = nil

    private let charsets = ["自动识别", "UTF-8", "GB18030", "Big5", "UTF-16"]

    var body: some View {
        NavigationStack {
            Form {
                Section("文件字符编码") {
                    Picker("编码格式", selection: $selectedCharset) {
                        ForEach(charsets, id: \.self) { Text($0).tag($0) }
                    }
                }
                Section("预设分章规则（点击立即应用）") {
                    ForEach(TxtBookParser.defaultPresets) { preset in
                        Button {
                            reparse(pattern: preset.pattern)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(preset.name).foregroundStyle(.primary)
                                Text(preset.pattern).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
                Section("自定义章节正则表达式") {
                    TextField("例如：^第\\d+章.*", text: $customRegex)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("按自定义正则重新分章") {
                        reparse(pattern: customRegex.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                    .disabled(customRegex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let errorMsg {
                    Section {
                        Text(errorMsg).foregroundStyle(.red).font(.caption)
                    }
                }
            }
            .navigationTitle("TXT 目录与编码设置")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                selectedCharset = book.charset ?? "自动识别"
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
    }

    private func reparse(pattern: String) {
        guard let fileURL = book.localFileURL else {
            errorMsg = "本地文件不存在"
            return
        }
        do {
            let preferred = (selectedCharset == "自动识别") ? nil : selectedCharset
            let (text, detected) = try TxtBookParser.readText(from: fileURL, preferredCharset: preferred)
            let parsed = TxtBookParser.parseChapters(bookUrl: book.bookUrl, text: text, customPattern: pattern.isEmpty ? nil : pattern)
            let targetUrl = book.bookUrl
            let old = (try? modelContext.fetch(FetchDescriptor<BookChapter>(predicate: #Predicate<BookChapter> { $0.bookUrl == targetUrl }))) ?? []
            for item in old { modelContext.delete(item) }
            for ch in parsed {
                modelContext.insert(BookChapter(
                    bookUrl: targetUrl,
                    url: ch.url,
                    title: ch.title,
                    index: ch.index,
                    startOffset: ch.startOffset,
                    endOffset: ch.endOffset,
                    isDownloaded: true
                ))
            }
            book.charset = detected
            book.totalChapterNum = parsed.count
            book.latestChapterTitle = parsed.last?.title
            book.durChapterIndex = min(book.durChapterIndex, max(parsed.count - 1, 0))
            try modelContext.save()
            onReparsed()
            dismiss()
        } catch {
            errorMsg = "重新解析失败：\(error.localizedDescription)"
        }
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
