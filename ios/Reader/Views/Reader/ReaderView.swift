import SwiftUI
import SwiftData
import UIKit

/// 原生沉浸式阅读器（支持仿真/平滑/滚动三种翻页、TextKit 精准分页、预加载下一章、换源、书签、替换净化与锁屏听书）
struct ReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var sourceRecords: [BookSourceRecord]
    @Query(sort: \ReplaceRuleRecord.sortOrder) private var replaceRules: [ReplaceRuleRecord]

    let book: Book

    @State private var settings = AppSettings.shared
    @State private var tts = TTSService.shared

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

    @State private var showChapterList: Bool = false
    @State private var showSettingsSheet: Bool = false
    @State private var showChangeSource: Bool = false
    @State private var showAddBookmarkAlert: Bool = false
    @State private var bookmarkNote: String = ""
    @State private var toastMessage: String? = nil

    private var currentChapter: BookChapter? {
        chapters.indices.contains(currentChapterIndex) ? chapters[currentChapterIndex] : nil
    }

    private var bookSource: LegadoBookSource? {
        sourceRecords.first(where: { $0.bookSourceUrl == book.origin })?.toLegadoSource()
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
                            ProgressView()
                                .tint(theme.textColor)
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

            // 听书悬浮玻璃条
            if tts.isSpeaking {
                VStack {
                    Spacer()
                    ttsFloatingBar
                        .padding(.horizontal, 16)
                        .padding(.bottom, showHUD ? 156 : 24)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Toast 轻提示
            if let toastMessage {
                VStack {
                    Text(toastMessage)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .liquidGlassCapsule()
                        .padding(.top, 64)
                    Spacer()
                }
                .transition(.opacity)
            }

            // iOS 26/27 Liquid Glass 上下悬浮 HUD 控制栏
            if showHUD {
                VStack {
                    topGlassHUD
                    Spacer()
                    bottomGlassHUD
                }
                .transition(.opacity)
            }
        }
        .statusBarHidden(!showHUD)
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake
            setupTTSCallbacks()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            saveReadingProgress()
        }
        .task {
            await initializeReader()
        }
        .onChange(of: currentPageIndex) { _, _ in
            saveReadingProgress()
        }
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
            ReaderSettingsSheet {
                applyPurifyAndPaginate()
            }
        }
        .sheet(isPresented: $showChangeSource) {
            ChangeSourceSheet(book: book) {
                Task { await initializeReader() }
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

    // MARK: - 阅读内容画布（滚动模式 / 分页仿真与平滑模式）

    @ViewBuilder
    private func readerCanvas(theme: ReaderTheme, size: CGSize) -> some View {
        if settings.pageTurnMode == .scroll {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(currentChapter?.title ?? "")
                        .font(settings.fontFamily.swiftUIFont(size: CGFloat(settings.fontSize + 5)).bold())
                        .foregroundStyle(theme.textColor)
                        .padding(.top, 20)

                    Text(ContentPurifier.formatParagraphs(currentPurifiedContent, indent: settings.indentParagraph))
                        .font(settings.fontFamily.swiftUIFont(size: CGFloat(settings.fontSize)))
                        .foregroundStyle(theme.textColor)
                        .lineSpacing(CGFloat(settings.lineSpacing))

                    HStack(spacing: 14) {
                        Button {
                            goPreviousChapter()
                        } label: {
                            Label("上一章", systemImage: "chevron.left")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .liquidGlassCapsule()
                        }
                        .disabled(currentChapterIndex <= 0)

                        Button {
                            goNextChapter()
                        } label: {
                            Label("下一章", systemImage: "chevron.right")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .liquidGlassCapsule()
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
        } else {
            ReaderPageViewController(
                pages: pages,
                currentPageIndex: $currentPageIndex,
                transitionStyle: settings.pageTurnMode == .curl ? .pageCurl : .scroll,
                theme: theme,
                horizontalMargin: CGFloat(settings.horizontalMargin),
                bookName: book.name,
                chapterProgressText: chapterProgressText,
                onTapCenter: {
                    withAnimation(.easeInOut(duration: 0.22)) { showHUD.toggle() }
                },
                onReachPreviousChapter: {
                    goPreviousChapter(jumpToLastPage: true)
                },
                onReachNextChapter: {
                    goNextChapter()
                }
            )
            .id(settings.pageTurnMode) // 切换仿真/平滑翻页时安全重建 UIPageViewController
        }
    }

    // MARK: - iOS 26/27 Liquid Glass 顶部悬浮 HUD

    private var topGlassHUD: some View {
        HStack(spacing: 12) {
            Button {
                tts.stop()
                saveReadingProgress()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.headline)
                    .frame(width: 36, height: 36)
                    .liquidGlassCapsule()
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(book.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(currentChapter?.title ?? "加载中")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if !book.isLocal {
                Button {
                    showChangeSource = true
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                        .liquidGlassCapsule()
                }
            }

            Button {
                showAddBookmarkAlert = true
            } label: {
                Image(systemName: "bookmark.fill")
                    .font(.subheadline)
                    .frame(width: 34, height: 34)
                    .liquidGlassCapsule()
            }

            Menu {
                Button {
                    Task { await loadChapter(at: currentChapterIndex, forceReload: true) }
                } label: {
                    Label("重新加载本章", systemImage: "arrow.clockwise")
                }
                Button {
                    book.useReplaceRule.toggle()
                    try? modelContext.save()
                    applyPurifyAndPaginate()
                    showToast(book.useReplaceRule ? "已开启替换净化" : "已关闭替换净化")
                } label: {
                    Label(book.useReplaceRule ? "关闭本书替换净化" : "开启本书替换净化", systemImage: "wand.and.stars")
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
                    .liquidGlassCapsule()
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassCard(cornerRadius: 24, padding: 0)
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    // MARK: - iOS 26/27 Liquid Glass 底部悬浮 HUD

    private var bottomGlassHUD: some View {
        VStack(spacing: 14) {
            // 章节进度条
            HStack(spacing: 12) {
                Button("上一章") { goPreviousChapter() }
                    .font(.caption.weight(.medium))
                    .disabled(currentChapterIndex <= 0)

                Slider(
                    value: Binding(
                        get: { Double(currentChapterIndex) },
                        set: { newVal in
                            let idx = Int(newVal)
                            if idx != currentChapterIndex {
                                currentChapterIndex = idx
                            }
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

            // 4 个快捷控制入口
            HStack {
                hudActionButton(icon: "list.bullet", label: "目录") {
                    showChapterList = true
                }
                hudActionButton(
                    icon: tts.isSpeaking ? "stop.circle.fill" : "headphones",
                    label: tts.isSpeaking ? "停止听书" : "听书"
                ) {
                    toggleTTS()
                }
                hudActionButton(
                    icon: settings.isNightTheme ? "sun.max.fill" : "moon.fill",
                    label: settings.isNightTheme ? "日间" : "夜间"
                ) {
                    settings.toggleNightMode()
                    repaginate()
                }
                hudActionButton(icon: "textformat.size", label: "设置") {
                    showSettingsSheet = true
                }
            }
        }
        .foregroundStyle(.primary)
        .liquidGlassCard(cornerRadius: 26, padding: 16)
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
            Text(tts.activeParagraphText.isEmpty ? "正在朗读…" : tts.activeParagraphText)
                .font(.caption)
                .lineLimit(1)
            Spacer()
            Button {
                tts.togglePauseResume()
            } label: {
                Image(systemName: tts.isPaused ? "play.fill" : "pause.fill")
                    .font(.subheadline)
            }
            Button {
                tts.stop()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.bold())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassCard(cornerRadius: 20, padding: 0)
    }

    // MARK: - 加载、预缓存与排版逻辑

    private func initializeReader() async {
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

            // 自动预缓存下一章
            prefetchNextChapter(after: index)

            // 若正在听书则自动朗读新章节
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
        if let ch = currentChapter {
            book.durChapterTitle = ch.title
        }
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
        tts.onNextChapterRequested = {
            goNextChapter()
        }
        tts.onPreviousChapterRequested = {
            goPreviousChapter()
        }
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
