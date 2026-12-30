import SwiftUI
import SwiftData
import UIKit

/// 原生沉浸式阅读器（Apple Books 优雅纸感排版 + 功能层 Liquid Glass 悬浮 HUD + 实时响应排版自定义）
struct ReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ReplaceRuleRecord.sortOrder) private var replaceRules: [ReplaceRuleRecord]

    let book: Book

    @State private var settings = AppSettings.shared
    @State private var tts = TTSService.shared

    @State private var bookSource: LegadoBookSource? = nil
    @State private var chapters: [BookChapter] = []
    @State private var currentChapterIndex: Int = 0
    @State private var currentRawContent: String = ""
    @State private var currentPurifiedContent: String = ""
    @State private var pages: [ReaderPage] = []
    @State private var currentPageIndex: Int = 0
    @State private var viewportSize: CGSize = UIScreen.main.bounds.size

    @State private var isLoading: Bool = false
    @State private var errorMessage: String? = nil
    @State private var showHUD: Bool = false

    @State private var isAutoPaging: Bool = false
    @State private var autoPageTask: Task<Void, Never>? = nil

    @State private var showChapterList: Bool = false
    @State private var showSettingsSheet: Bool = false
    @State private var showChangeSource: Bool = false
    @State private var showBookSearch: Bool = false
    @State private var showReplaceRules: Bool = false
    @State private var showAddBookmarkAlert: Bool = false
    @State private var bookmarkNote: String = ""
    @State private var toastMessage: String? = nil

    private var currentChapter: BookChapter? {
        chapters.indices.contains(currentChapterIndex) ? chapters[currentChapterIndex] : nil
    }

    private var chapterProgressText: String {
        guard !chapters.isEmpty else { return "0%" }
        let pct = Double(currentChapterIndex + 1) / Double(chapters.count) * 100.0
        return String(format: "%.1f%%", pct)
    }

    var body: some View {
        let theme = settings.activeTheme
        ZStack {
            theme.backgroundColor.ignoresSafeArea()

            GeometryReader { geo in
                ZStack {
                    if isLoading && currentPurifiedContent.isEmpty {
                        VStack(spacing: 12) {
                            ProgressView().tint(theme.textColor)
                            Text("正在加载章节正文…")
                                .font(.subheadline)
                                .foregroundStyle(theme.secondaryTextColor)
                        }
                    } else if let errorMessage, currentPurifiedContent.isEmpty {
                        VStack(spacing: 14) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.largeTitle)
                                .foregroundStyle(.orange)
                            Text(errorMessage)
                                .font(.subheadline)
                                .foregroundStyle(theme.textColor)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 32)
                            HStack(spacing: 12) {
                                Button("重新加载") {
                                    Task { await loadChapter(at: currentChapterIndex, forceReload: true) }
                                }
                                .buttonStyle(.borderedProminent)
                                if !book.isLocal {
                                    Button("切换书源") { showChangeSource = true }
                                        .buttonStyle(.bordered)
                                }
                            }
                        }
                    } else {
                        readerCanvas(theme: theme, size: geo.size)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .onAppear {
                    if geo.size.width > 0 && geo.size.height > 0 {
                        viewportSize = geo.size
                        repaginate()
                    }
                }
                .onChange(of: geo.size) { _, newSize in
                    if newSize.width > 0 && newSize.height > 0 {
                        viewportSize = newSize
                        repaginate()
                    }
                }
            }

            if isAutoPaging {
                VStack {
                    Spacer()
                    HStack(spacing: 12) {
                        Label("自动翻页中（每 \(Int(settings.autoPageInterval)) 秒）", systemImage: "play.circle.fill")
                            .font(.caption.weight(.semibold))
                        Button("停止") { stopAutoPaging() }
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.red)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .liquidGlassCapsule(variant: .regular)
                    .padding(.bottom, showHUD ? 160 : 26)
                }
            }

            if tts.isSpeaking {
                VStack {
                    Spacer()
                    ttsFloatingBar
                        .padding(.horizontal, 16)
                        .padding(.bottom, showHUD ? 160 : 24)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let toastMessage {
                VStack {
                    Text(toastMessage)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .liquidGlassCapsule(variant: .regular)
                        .padding(.top, 64)
                    Spacer()
                }
                .transition(.opacity)
            }

            if showHUD {
                VStack {
                    topGlassHUD
                    Spacer()
                    bottomGlassHUD
                }
                .transition(.opacity)
            }
        }
        .statusBarHidden(settings.hideStatusBar && !showHUD)
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake
            if !settings.followSystemBrightness {
                UIScreen.main.brightness = CGFloat(settings.customBrightness)
            }
            setupTTSCallbacks()
        }
        .onDisappear {
            stopAutoPaging()
            UIApplication.shared.isIdleTimerDisabled = false
            saveReadingProgress()
        }
        .task { await initializeReader() }
        .onChange(of: settings.layoutSignature) { _, _ in
            applyPurifyAndPaginate()
        }
        .onChange(of: currentPageIndex) { _, _ in saveReadingProgress() }
        .sheet(isPresented: $showChapterList) {
            ChapterListSheet(
                book: book,
                chapters: chapters,
                currentIndex: currentChapterIndex,
                onSelectChapter: { idx in
                    showChapterList = false
                    showHUD = false
                    Task { await loadChapter(at: idx, jumpToLastPage: false) }
                }
            )
        }
        .sheet(isPresented: $showSettingsSheet) {
            ReaderSettingsSheet { applyPurifyAndPaginate() }
        }
        .sheet(isPresented: $showChangeSource) {
            ChangeSourceSheet(book: book) { Task { await initializeReader() } }
        }
        .sheet(isPresented: $showBookSearch) {
            BookSearchSheet(book: book, chapters: chapters) { chapIndex in
                showBookSearch = false
                showHUD = false
                Task { await loadChapter(at: chapIndex) }
            }
        }
        .sheet(isPresented: $showReplaceRules, onDismiss: { applyPurifyAndPaginate() }) {
            NavigationStack {
                ReplaceRuleListView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("完成") { showReplaceRules = false }
                        }
                    }
            }
        }
        .alert("添加书签", isPresented: $showAddBookmarkAlert) {
            TextField("可选：添加阅读批注", text: $bookmarkNote)
            Button("取消", role: .cancel) { bookmarkNote = "" }
            Button("保存") { saveBookmark() }
        } message: {
            Text(currentChapter?.title ?? book.name)
        }
    }

    // MARK: - 阅读内容画布（4 种翻页模式，严格纯色无玻璃）

    @ViewBuilder
    private func readerCanvas(theme: ReaderTheme, size: CGSize) -> some View {
        switch settings.pageTurnMode {
        case .scroll:
            let paragraphs = ContentPurifier.formatParagraphs(currentPurifiedContent, indent: settings.indentParagraph)
                .components(separatedBy: "\n")
            ScrollView {
                VStack(alignment: settings.titleAlignment == 1 ? .center : .leading, spacing: CGFloat(settings.paragraphSpacing)) {
                    if settings.titleAlignment != 2 {
                        Text(currentChapter?.title ?? "")
                            .font(settings.fontFamily.swiftUIFont(size: CGFloat(settings.fontSize + 5), weightLevel: 2))
                            .foregroundStyle(theme.textColor)
                            .frame(maxWidth: .infinity, alignment: settings.titleAlignment == 1 ? .center : .leading)
                            .padding(.top, CGFloat(settings.verticalMargin + 8))
                    }

                    ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, para in
                        Text(para)
                            .font(settings.fontFamily.swiftUIFont(size: CGFloat(settings.fontSize), weightLevel: settings.fontWeightLevel))
                            .tracking(CGFloat(settings.letterSpacing))
                            .foregroundStyle(theme.textColor)
                            .lineSpacing(CGFloat(settings.lineSpacing))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    HStack(spacing: 14) {
                        Button { goPreviousChapter() } label: {
                            Label("上一章", systemImage: "chevron.left")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .liquidGlassCapsule(variant: .regular)
                        }
                        .disabled(currentChapterIndex <= 0)

                        Button { goNextChapter() } label: {
                            Label("下一章", systemImage: "chevron.right")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .liquidGlassCapsule(variant: .regular)
                        }
                        .disabled(currentChapterIndex + 1 >= chapters.count)
                    }
                    .padding(.vertical, 28)
                }
                .padding(.horizontal, CGFloat(settings.horizontalMargin))
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.22)) { showHUD.toggle() }
            }

        case .cover:
            CoverPageTurnView(
                pages: pages,
                currentPageIndex: $currentPageIndex,
                theme: theme,
                horizontalMargin: CGFloat(settings.horizontalMargin),
                verticalMargin: CGFloat(settings.verticalMargin),
                bookName: book.name,
                chapterProgressText: chapterProgressText,
                onTapCenter: {
                    if isAutoPaging { stopAutoPaging() }
                    withAnimation(.easeInOut(duration: 0.22)) { showHUD.toggle() }
                },
                onReachPreviousChapter: { goPreviousChapter(jumpToLastPage: true) },
                onReachNextChapter: { goNextChapter() }
            )

        case .slide, .curl:
            ReaderPageViewController(
                pages: pages,
                currentPageIndex: $currentPageIndex,
                transitionStyle: settings.pageTurnMode == .curl ? .pageCurl : .scroll,
                theme: theme,
                horizontalMargin: CGFloat(settings.horizontalMargin),
                verticalMargin: CGFloat(settings.verticalMargin),
                layoutSignature: settings.layoutSignature,
                bookName: book.name,
                chapterProgressText: chapterProgressText,
                onTapCenter: {
                    if isAutoPaging { stopAutoPaging() }
                    withAnimation(.easeInOut(duration: 0.22)) { showHUD.toggle() }
                },
                onReachPreviousChapter: { goPreviousChapter(jumpToLastPage: true) },
                onReachNextChapter: { goNextChapter() }
            )
            .id(settings.pageTurnMode)
        }
    }

    // MARK: - 功能层 Liquid Glass 顶部悬浮 HUD

    private var topGlassHUD: some View {
        HStack(spacing: 10) {
            Button {
                stopAutoPaging()
                tts.stop()
                saveReadingProgress()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.headline)
                    .frame(width: 36, height: 36)
                    .liquidGlassCapsule(variant: .regular)
            }
            .accessibilityLabel("返回书架")

            VStack(alignment: .leading, spacing: 2) {
                Text(book.name)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                Text(currentChapter?.title ?? "加载中")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button { showBookSearch = true } label: {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline)
                    .frame(width: 34, height: 34)
                    .liquidGlassCapsule(variant: .regular)
            }
            .accessibilityLabel("全文搜索")

            if !book.isLocal {
                Button { showChangeSource = true } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                        .liquidGlassCapsule(variant: .regular)
                }
                .accessibilityLabel("切换书源")
            }

            Button { showAddBookmarkAlert = true } label: {
                Image(systemName: "bookmark.fill")
                    .font(.subheadline)
                    .frame(width: 34, height: 34)
                    .liquidGlassCapsule(variant: .regular)
            }
            .accessibilityLabel("添加书签")

            Menu {
                Button {
                    if isAutoPaging { stopAutoPaging() } else { startAutoPaging() }
                } label: {
                    Label(isAutoPaging ? "停止自动翻页" : "开启自动翻页", systemImage: isAutoPaging ? "pause.circle" : "play.circle")
                }
                Button {
                    Task { await loadChapter(at: currentChapterIndex, forceReload: true) }
                } label: {
                    Label("重新加载本章", systemImage: "arrow.clockwise")
                }
                Button { showReplaceRules = true } label: {
                    Label("管理替换净化规则", systemImage: "wand.and.stars")
                }
                Button {
                    book.useReplaceRule.toggle()
                    try? modelContext.save()
                    applyPurifyAndPaginate()
                    showToast(book.useReplaceRule ? "已开启替换净化" : "已关闭替换净化")
                } label: {
                    Label(book.useReplaceRule ? "关闭本书替换净化" : "开启本书替换净化", systemImage: "checkmark.circle")
                }
                if !book.isLocal, let source = bookSource {
                    Button {
                        BookCacheManager.shared.downloadChapters(
                            book: book,
                            chapters: chapters,
                            source: source,
                            fromIndex: currentChapterIndex,
                            count: 50,
                            modelContext: modelContext
                        )
                        showToast("已开始缓存后续 50 章")
                    } label: {
                        Label("缓存后续 50 章", systemImage: "arrow.down.circle")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 34, height: 34)
                    .liquidGlassCapsule(variant: .regular)
            }
            .accessibilityLabel("更多阅读操作")
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .liquidGlassSurface(variant: .regular, cornerRadius: 26, padding: 0)
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    // MARK: - 功能层 Liquid Glass 底部悬浮 HUD（突出 Apple Books 风格 Aa 排版入口）

    private var bottomGlassHUD: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Button("上一章") { goPreviousChapter() }
                    .font(.caption.weight(.medium))
                    .disabled(currentChapterIndex <= 0)

                Slider(
                    value: Binding(
                        get: { Double(currentChapterIndex) },
                        set: { newVal in
                            let idx = Int(newVal)
                            if idx != currentChapterIndex { currentChapterIndex = idx }
                        }
                    ),
                    in: 0...Double(max(chapters.count - 1, 1)),
                    step: 1
                ) { editing in
                    if !editing {
                        Task { await loadChapter(at: currentChapterIndex) }
                    }
                }

                Button("下一章") { goNextChapter() }
                    .font(.caption.weight(.medium))
                    .disabled(currentChapterIndex + 1 >= chapters.count)
            }

            HStack {
                hudActionButton(icon: "list.bullet", label: "目录") { showChapterList = true }
                hudActionButton(
                    icon: tts.isSpeaking ? "stop.circle.fill" : "headphones",
                    label: tts.isSpeaking ? "停止听书" : "听书"
                ) { toggleTTS() }
                hudActionButton(
                    icon: settings.isNightTheme ? "sun.max.fill" : "moon.fill",
                    label: settings.isNightTheme ? "日间" : "夜间"
                ) {
                    settings.toggleNightMode()
                    repaginate()
                }
                Button {
                    showSettingsSheet = true
                } label: {
                    VStack(spacing: 4) {
                        Text("Aa")
                            .font(.system(size: 18, weight: .bold, design: .serif))
                        Text("主题与排版")
                            .font(.caption2.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(.primary)
        .liquidGlassSurface(variant: .regular, cornerRadius: 26, padding: 16)
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    private func hudActionButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                Text(label)
                    .font(.caption2)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    private var ttsFloatingBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform")
                .foregroundStyle(Color.accentColor)
                .symbolEffect(.variableColor.iterative, isActive: !tts.isPaused)

            VStack(alignment: .leading, spacing: 2) {
                Text(tts.activeParagraphText.isEmpty ? "正在朗读…" : tts.activeParagraphText)
                    .font(.caption)
                    .lineLimit(1)
                if let timerLabel = tts.sleepTimerLabel {
                    Text("定时关闭：\(timerLabel)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Menu {
                Button("不定时") { tts.setSleepTimer(minutes: 0) }
                Button("15 分钟后关闭") { tts.setSleepTimer(minutes: 15) }
                Button("30 分钟后关闭") { tts.setSleepTimer(minutes: 30) }
                Button("60 分钟后关闭") { tts.setSleepTimer(minutes: 60) }
            } label: {
                Image(systemName: "timer").font(.subheadline)
            }
            .accessibilityLabel("听书定时关闭")

            Button { tts.togglePauseResume() } label: {
                Image(systemName: tts.isPaused ? "play.fill" : "pause.fill").font(.subheadline)
            }
            .accessibilityLabel(tts.isPaused ? "继续朗读" : "暂停朗读")

            Button { tts.stop() } label: {
                Image(systemName: "xmark").font(.caption.bold())
            }
            .accessibilityLabel("停止听书")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassSurface(variant: .regular, cornerRadius: 22, padding: 0)
    }

    // MARK: - 自动翻页与加载逻辑

    private func startAutoPaging() {
        stopAutoPaging()
        isAutoPaging = true
        showHUD = false
        autoPageTask = Task {
            while !Task.isCancelled && isAutoPaging {
                let ns = UInt64(max(2.0, settings.autoPageInterval) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: ns)
                guard !Task.isCancelled && isAutoPaging else { break }
                await MainActor.run {
                    if currentPageIndex + 1 < pages.count {
                        currentPageIndex += 1
                    } else if currentChapterIndex + 1 < chapters.count {
                        goNextChapter()
                    } else {
                        stopAutoPaging()
                    }
                }
            }
        }
    }

    private func stopAutoPaging() {
        isAutoPaging = false
        autoPageTask?.cancel()
        autoPageTask = nil
    }

    private func initializeReader() async {
        if !book.isLocal {
            let actor = BookSourceStoreActor(modelContainer: modelContext.container)
            bookSource = await actor.fetchFullSource(url: book.origin)
        }

        let targetUrl = book.bookUrl
        let descriptor = FetchDescriptor<BookChapter>(
            predicate: #Predicate<BookChapter> { $0.bookUrl == targetUrl },
            sortBy: [SortDescriptor(\.index)]
        )
        var loaded = (try? modelContext.fetch(descriptor)) ?? []

        if loaded.isEmpty && !book.isLocal, let source = bookSource {
            isLoading = true
            do {
                let tocUrl = book.tocUrl.isEmpty ? book.bookUrl : book.tocUrl
                let parsed = try await WebBookService.shared.fetchChapterList(bookUrl: book.bookUrl, tocUrl: tocUrl, source: source)
                for ch in parsed {
                    modelContext.insert(BookChapter(
                        bookUrl: targetUrl,
                        url: ch.url,
                        title: ch.title,
                        index: ch.index,
                        isVolume: ch.isVolume,
                        baseUrl: ch.baseUrl,
                        updateTime: ch.updateTime
                    ))
                }
                book.totalChapterNum = parsed.count
                book.latestChapterTitle = parsed.last?.title
                try? modelContext.save()
                loaded = (try? modelContext.fetch(descriptor)) ?? []
            } catch {
                errorMessage = "目录获取失败：\(error.localizedDescription)"
            }
            isLoading = false
        }

        chapters = loaded
        guard !chapters.isEmpty else {
            if errorMessage == nil { errorMessage = "目录为空，请尝试刷新目录或切换书源" }
            return
        }

        let startIndex = min(max(book.durChapterIndex, 0), chapters.count - 1)
        await loadChapter(at: startIndex, restoreCharPos: book.durChapterPos)
    }

    private func loadChapter(
        at index: Int,
        forceReload: Bool = false,
        jumpToLastPage: Bool = false,
        restoreCharPos: Int? = nil
    ) async {
        guard chapters.indices.contains(index) else { return }
        currentChapterIndex = index
        let chapter = chapters[index]
        errorMessage = nil
        isLoading = true

        do {
            let text: String
            if book.isLocal {
                text = try LocalBookImporter.loadLocalChapterContent(book: book, chapter: chapter)
            } else if !forceReload, let cached = chapter.cachedContent, !cached.isEmpty {
                text = cached
            } else if let source = bookSource {
                let nextUrl = chapters.indices.contains(index + 1) ? chapters[index + 1].url : nil
                let fetched = try await WebBookService.shared.fetchChapterContent(
                    chapterUrl: chapter.url,
                    baseUrl: chapter.baseUrl,
                    source: source,
                    nextChapterUrl: nextUrl
                )
                chapter.cachedContent = fetched
                chapter.isDownloaded = true
                try? modelContext.save()
                text = fetched
            } else {
                throw NSError(domain: "Reader", code: 404, userInfo: [NSLocalizedDescriptionKey: "找不到当前书籍对应的书源，请点击右上角换源"])
            }

            currentRawContent = text
            applyPurifyAndPaginate()

            if jumpToLastPage {
                currentPageIndex = max(pages.count - 1, 0)
            } else if let pos = restoreCharPos, pos > 0,
                      let matchedIdx = pages.firstIndex(where: { NSLocationInRange(pos, $0.charRange) }) {
                currentPageIndex = matchedIdx
            } else {
                currentPageIndex = 0
            }

            book.durChapterIndex = index
            book.durChapterTitle = chapter.title
            book.durChapterTime = Date()
            book.lastCheckCount = 0
            try? modelContext.save()

            prefetchNextChapter(after: index)

            if tts.isSpeaking {
                tts.startSpeaking(text: currentPurifiedContent, bookTitle: book.name, chapterTitle: chapter.title)
            }
        } catch {
            errorMessage = error.localizedDescription
            currentRawContent = ""
            currentPurifiedContent = ""
            pages = []
        }

        isLoading = false
    }

    private func prefetchNextChapter(after index: Int) {
        guard !book.isLocal,
              chapters.indices.contains(index + 1),
              let source = bookSource else { return }
        let nextChap = chapters[index + 1]
        guard nextChap.cachedContent == nil else { return }
        let nextUrl = nextChap.url
        let nextBase = nextChap.baseUrl
        let afterNextUrl = chapters.indices.contains(index + 2) ? chapters[index + 2].url : nil

        Task {
            if let fetched = try? await WebBookService.shared.fetchChapterContent(
                chapterUrl: nextUrl,
                baseUrl: nextBase,
                source: source,
                nextChapterUrl: afterNextUrl
            ) {
                nextChap.cachedContent = fetched
                nextChap.isDownloaded = true
                try? modelContext.save()
            }
        }
    }

    private func applyPurifyAndPaginate() {
        let snapshots = replaceRules.map { $0.toSnapshot() }
        currentPurifiedContent = ContentPurifier.purify(
            currentRawContent,
            bookName: book.name,
            bookOrigin: book.origin,
            rules: snapshots,
            isTitle: false,
            useReplaceRule: book.useReplaceRule,
            chineseConvertMode: settings.chineseConvertMode
        )
        repaginate()
    }

    private func repaginate() {
        guard !currentPurifiedContent.isEmpty else {
            pages = []
            return
        }
        let title = ContentPurifier.purify(
            currentChapter?.title ?? book.name,
            bookName: book.name,
            bookOrigin: book.origin,
            rules: replaceRules.map { $0.toSnapshot() },
            isTitle: true,
            useReplaceRule: book.useReplaceRule,
            chineseConvertMode: settings.chineseConvertMode
        )
        let newPages = ReaderPaginator.paginate(
            chapterTitle: title,
            bodyText: currentPurifiedContent,
            viewportSize: viewportSize,
            settings: settings
        )
        pages = newPages
        currentPageIndex = min(max(currentPageIndex, 0), max(newPages.count - 1, 0))
    }

    private func goPreviousChapter(jumpToLastPage: Bool = false) {
        guard currentChapterIndex > 0 else {
            showToast("已经是第一章")
            return
        }
        Task { await loadChapter(at: currentChapterIndex - 1, jumpToLastPage: jumpToLastPage) }
    }

    private func goNextChapter() {
        guard currentChapterIndex + 1 < chapters.count else {
            showToast("已经是最后一章")
            return
        }
        Task { await loadChapter(at: currentChapterIndex + 1, jumpToLastPage: false) }
    }

    private func saveReadingProgress() {
        book.durChapterIndex = currentChapterIndex
        if let ch = currentChapter { book.durChapterTitle = ch.title }
        if pages.indices.contains(currentPageIndex) {
            book.durChapterPos = pages[currentPageIndex].charRange.location
        }
        book.durChapterTime = Date()
        try? modelContext.save()
    }

    private func saveBookmark() {
        let quote: String
        if pages.indices.contains(currentPageIndex) {
            quote = String(pages[currentPageIndex].attributedText.string.prefix(80))
                .replacingOccurrences(of: "\n", with: " ")
        } else {
            quote = String(currentPurifiedContent.prefix(80))
        }
        let pos = pages.indices.contains(currentPageIndex) ? pages[currentPageIndex].charRange.location : 0
        modelContext.insert(BookmarkRecord(
            bookUrl: book.bookUrl,
            bookName: book.name,
            bookAuthor: book.author,
            chapterIndex: currentChapterIndex,
            chapterTitle: currentChapter?.title ?? "第 \(currentChapterIndex + 1) 章",
            chapterPos: pos,
            quoteText: quote,
            note: bookmarkNote.trimmingCharacters(in: .whitespacesAndNewlines)
        ))
        try? modelContext.save()
        bookmarkNote = ""
        showToast("已添加书签")
    }

    private func toggleTTS() {
        if tts.isSpeaking {
            tts.stop()
        } else if !currentPurifiedContent.isEmpty {
            tts.startSpeaking(
                text: currentPurifiedContent,
                bookTitle: book.name,
                chapterTitle: currentChapter?.title ?? ""
            )
            withAnimation { showHUD = false }
        }
    }

    private func setupTTSCallbacks() {
        tts.onChapterFinished = {
            if currentChapterIndex + 1 < chapters.count {
                Task { await loadChapter(at: currentChapterIndex + 1) }
            }
        }
        tts.onNextChapterRequested = { goNextChapter() }
        tts.onPreviousChapterRequested = { goPreviousChapter() }
    }

    private func showToast(_ msg: String) {
        withAnimation { toastMessage = msg }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            withAnimation {
                if toastMessage == msg { toastMessage = nil }
            }
        }
    }
}

/// 书内全文搜索弹窗
struct BookSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    let book: Book
    let chapters: [BookChapter]
    let onJumpToChapter: (Int) -> Void

    struct Hit: Identifiable {
        let id = UUID()
        let chapterIndex: Int
        let chapterTitle: String
        let snippet: String
    }

    @State private var query: String = ""
    @State private var hits: [Hit] = []
    @State private var isSearching: Bool = false

    var body: some View {
        NavigationStack {
            List {
                if isSearching {
                    HStack {
                        Spacer()
                        ProgressView("正在全文检索…")
                        Spacer()
                    }
                } else if hits.isEmpty && !query.isEmpty {
                    ContentUnavailableView("未找到匹配内容", systemImage: "magnifyingglass", description: Text("在线书籍仅检索已缓存章节，本地书籍支持全文检索"))
                } else {
                    ForEach(hits) { hit in
                        Button { onJumpToChapter(hit.chapterIndex) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(hit.chapterTitle).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                Text(hit.snippet).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("全文搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "输入正文关键词后按搜索")
            .onSubmit(of: .search) { runSearch() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
    }

    private func runSearch() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearching = true
        hits = []
        var found: [Hit] = []
        for ch in chapters {
            let text: String? = book.isLocal ? (try? LocalBookImporter.loadLocalChapterContent(book: book, chapter: ch)) : ch.cachedContent
            guard let body = text, let range = body.range(of: q, options: .caseInsensitive) else { continue }
            let start = body.index(range.lowerBound, offsetBy: -20, limitedBy: body.startIndex) ?? body.startIndex
            let end = body.index(range.upperBound, offsetBy: 40, limitedBy: body.endIndex) ?? body.endIndex
            let snippet = String(body[start..<end]).replacingOccurrences(of: "\n", with: " ")
            found.append(Hit(chapterIndex: ch.index, chapterTitle: ch.title, snippet: "…\(snippet)…"))
            if found.count >= 120 { break }
        }
        hits = found
        isSearching = false
    }
}
