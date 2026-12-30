import SwiftUI
import SwiftData
import UIKit

/// 原生沉浸式阅读器（后台异步 TextKit 分页 + 预排版下一章内存缓存 + 轻量 ChapterSummary 目录 + LazyVStack 滚动 + 后台全文检索）
struct ReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var systemColorScheme
    @Query(sort: \ReplaceRuleRecord.sortOrder) private var replaceRules: [ReplaceRuleRecord]

    let book: Book

    @State private var settings = AppSettings.shared
    @State private var tts = TTSService.shared

    @State private var bookSource: LegadoBookSource? = nil
    @State private var chapters: [ChapterSummary] = []
    @State private var currentChapterIndex: Int = 0
    @State private var currentRawContent: String = ""
    @State private var currentPurifiedContent: String = ""
    @State private var pages: [ReaderPage] = []
    @State private var currentPageIndex: Int = 0
    @State private var viewportSize: CGSize = UIScreen.main.bounds.size

    // 后台分页、防竞态切章令牌与下一章预排版缓存（杜绝切章串章，切章 0ms 瞬开）
    @State private var chapterLoadTask: Task<Void, Never>? = nil
    @State private var chapterLoadGeneration: Int = 0
    @State private var paginateTask: Task<Void, Never>? = nil
    @State private var prefetchedChapterCache: [Int: (chapterUrl: String, raw: String, purified: String, pages: [ReaderPage], signature: String)] = [:]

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

    private var currentChapter: ChapterSummary? {
        chapters.indices.contains(currentChapterIndex) ? chapters[currentChapterIndex] : nil
    }

    private var chapterProgressText: String {
        guard !chapters.isEmpty else { return "0%" }
        let pct = Double(currentChapterIndex + 1) / Double(chapters.count) * 100.0
        return String(format: "%.1f%%", pct)
    }

    private var activeResolvedTheme: ReaderTheme {
        settings.resolvedTheme(for: systemColorScheme)
    }

    private var effectiveLayoutSignature: String {
        "\(settings.layoutSignature)|\(activeResolvedTheme.backgroundHex)|\(activeResolvedTheme.textHex)"
    }

    var body: some View {
        let theme = activeResolvedTheme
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
                                    requestChapterLoad(at: currentChapterIndex, forceReload: true)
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
                        scheduleRepaginate(debounceMs: 0)
                    }
                }
                .onChange(of: geo.size) { _, newSize in
                    if newSize.width > 0 && newSize.height > 0 {
                        viewportSize = newSize
                        scheduleRepaginate(debounceMs: 40)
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
        .preferredColorScheme(settings.followSystemAppearance ? nil : (theme.isDark ? .dark : .light))
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake
            if !settings.followSystemBrightness {
                UIScreen.main.brightness = CGFloat(settings.customBrightness)
            }
            setupTTSCallbacks()
        }
        .onDisappear {
            chapterLoadTask?.cancel()
            paginateTask?.cancel()
            stopAutoPaging()
            UIApplication.shared.isIdleTimerDisabled = false
            saveReadingProgress()
        }
        .task { await initializeReader() }
        .onChange(of: effectiveLayoutSignature) { _, _ in
            prefetchedChapterCache.removeAll()
            scheduleRepaginate(debounceMs: 35)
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
                    requestChapterLoad(at: idx, jumpToLastPage: false)
                }
            )
        }
        .sheet(isPresented: $showSettingsSheet) {
            ReaderSettingsSheet {
                prefetchedChapterCache.removeAll()
                scheduleRepaginate(debounceMs: 35)
            }
        }
        .sheet(isPresented: $showChangeSource) {
            ChangeSourceSheet(book: book) {
                prefetchedChapterCache.removeAll()
                Task { await initializeReader() }
            }
        }
        .sheet(isPresented: $showBookSearch) {
            BookSearchSheet(book: book) { chapIndex in
                showBookSearch = false
                showHUD = false
                requestChapterLoad(at: chapIndex)
            }
        }
        .sheet(isPresented: $showReplaceRules, onDismiss: {
            prefetchedChapterCache.removeAll()
            scheduleRepaginate(debounceMs: 0)
        }) {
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

    // MARK: - 阅读内容画布（LazyVStack 滚动 / 跟手覆盖 / 仿真与平滑）

    @ViewBuilder
    private func readerCanvas(theme: ReaderTheme, size: CGSize) -> some View {
        let chrome = ReaderPageChromeConfig(from: settings)
        switch settings.pageTurnMode {
        case .scroll:
            let paragraphs = ContentPurifier.formatParagraphs(currentPurifiedContent, indentCount: settings.paragraphIndentCount)
                .components(separatedBy: "\n")
            ScrollView {
                LazyVStack(alignment: settings.titleAlignment == 1 ? .center : .leading, spacing: CGFloat(settings.paragraphSpacing)) {
                    if settings.titleAlignment != 2 {
                        Text(currentChapter?.title ?? "")
                            .font(settings.fontFamily.swiftUIFont(size: CGFloat(settings.fontSize + settings.titleSizeDelta), weightLevel: 2))
                            .foregroundStyle(theme.textColor)
                            .frame(maxWidth: .infinity, alignment: settings.titleAlignment == 1 ? .center : .leading)
                            .padding(.top, CGFloat(settings.marginTop + settings.titleTopSpacing))
                            .padding(.bottom, CGFloat(max(0, settings.titleBottomSpacing - settings.paragraphSpacing)))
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
                .padding(.leading, CGFloat(settings.marginLeft))
                .padding(.trailing, CGFloat(settings.marginRight))
                .padding(.bottom, CGFloat(settings.marginBottom))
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
                chrome: chrome,
                bookName: book.name,
                chapterProgressText: chapterProgressText,
                onTapCenter: {
                    if isAutoPaging { stopAutoPaging() }
                    withAnimation(.easeInOut(duration: 0.22)) { showHUD.toggle() }
                },
                onReachPreviousChapter: { goPreviousChapter(jumpToLastPage: true) },
                onReachNextChapter: { goNextChapter() }
            )

        case .none:
            InstantPageTurnView(
                pages: pages,
                currentPageIndex: $currentPageIndex,
                theme: theme,
                chrome: chrome,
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
                chapterIndex: currentChapterIndex,
                pages: pages,
                currentPageIndex: $currentPageIndex,
                transitionStyle: settings.pageTurnMode == .curl ? .pageCurl : .scroll,
                theme: theme,
                chrome: chrome,
                layoutSignature: effectiveLayoutSignature,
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

    // MARK: - 功能层 Liquid Glass 顶部与底部 HUD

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
                    requestChapterLoad(at: currentChapterIndex, forceReload: true)
                } label: {
                    Label("重新加载本章", systemImage: "arrow.clockwise")
                }
                Button { showReplaceRules = true } label: {
                    Label("管理替换净化规则", systemImage: "wand.and.stars")
                }
                Button {
                    book.useReplaceRule.toggle()
                    try? modelContext.save()
                    prefetchedChapterCache.removeAll()
                    scheduleRepaginate(debounceMs: 0)
                    showToast(book.useReplaceRule ? "已开启替换净化" : "已关闭替换净化")
                } label: {
                    Label(book.useReplaceRule ? "关闭本书替换净化" : "开启本书替换净化", systemImage: "checkmark.circle")
                }
                if !book.isLocal, let source = bookSource {
                    Button {
                        BookCacheManager.shared.downloadChapters(
                            bookUrl: book.bookUrl,
                            bookName: book.name,
                            chapters: chapters,
                            source: source,
                            fromIndex: currentChapterIndex,
                            count: 50,
                            modelContainer: modelContext.container
                        )
                        showToast("已开始后台缓存后续 50 章")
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
                        requestChapterLoad(at: currentChapterIndex)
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
                Image(systemName: icon).font(.system(size: 18, weight: .medium))
                Text(label).font(.caption2)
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

    // MARK: - 后台异步目录加载、正文加载与预排版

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
        let container = modelContext.container
        if !book.isLocal {
            let sourceActor = BookSourceStoreActor.shared(for: container)
            bookSource = await sourceActor.fetchFullSource(url: book.origin)
        }

        let chapterActor = ChapterStoreActor(modelContainer: container)
        var loaded = await chapterActor.fetchChapterSummaries(bookUrl: book.bookUrl)

        if loaded.isEmpty && !book.isLocal, let source = bookSource {
            isLoading = true
            do {
                let tocUrl = book.tocUrl.isEmpty ? book.bookUrl : book.tocUrl
                let parsed = try await WebBookService.shared.fetchChapterList(bookUrl: book.bookUrl, tocUrl: tocUrl, source: source)
                await chapterActor.syncChapters(bookUrl: book.bookUrl, parsed: parsed, preserveCache: true)
                book.totalChapterNum = parsed.count
                book.latestChapterTitle = parsed.last?.title
                try? modelContext.save()
                loaded = await chapterActor.fetchChapterSummaries(bookUrl: book.bookUrl)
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
        requestChapterLoad(at: startIndex, restoreCharPos: book.durChapterPos)
    }

    /// 统一防竞态切章入口：取消旧章节加载与旧分页任务并递增代次令牌，彻底杜绝快滑/连点导致串到上一章正文
    private func requestChapterLoad(
        at index: Int,
        forceReload: Bool = false,
        jumpToLastPage: Bool = false,
        restoreCharPos: Int? = nil
    ) {
        guard chapters.indices.contains(index) else { return }
        chapterLoadTask?.cancel()
        paginateTask?.cancel()
        chapterLoadGeneration += 1
        let generation = chapterLoadGeneration
        chapterLoadTask = Task {
            await loadChapter(
                at: index,
                generation: generation,
                forceReload: forceReload,
                jumpToLastPage: jumpToLastPage,
                restoreCharPos: restoreCharPos
            )
        }
    }

    private func loadChapter(
        at index: Int,
        generation: Int,
        forceReload: Bool = false,
        jumpToLastPage: Bool = false,
        restoreCharPos: Int? = nil
    ) async {
        guard chapters.indices.contains(index), generation == chapterLoadGeneration else { return }
        currentChapterIndex = index
        let chapter = chapters[index]
        errorMessage = nil

        // 0ms 瞬切：严格同时校验 chapterUrl、排版签名与非乱码，绝不串章
        if !forceReload,
           let cached = prefetchedChapterCache[index],
           cached.chapterUrl == chapter.url,
           cached.signature == effectiveLayoutSignature,
           !CharsetDecoder.looksCorrupted(cached.raw) {
            currentRawContent = cached.raw
            currentPurifiedContent = cached.purified
            pages = cached.pages
            applyTargetPageIndex(jumpToLastPage: jumpToLastPage, restoreCharPos: restoreCharPos)
            updateBookProgress(index: index, title: chapter.title)
            prefetchNextChapter(after: index)
            if tts.isSpeaking {
                tts.startSpeaking(text: currentPurifiedContent, bookTitle: book.name, chapterTitle: chapter.title)
            }
            return
        }

        // 切章拉取前清空旧章节页面，彻底杜绝旧章正文残留在新章标题下
        currentRawContent = ""
        currentPurifiedContent = ""
        pages = []
        currentPageIndex = 0
        isLoading = true

        let container = modelContext.container
        let isLocal = book.isLocal
        let localURL = book.localFileURL
        let localExt = book.localExtension
        let charset = book.charset
        let bookUrl = book.bookUrl
        let source = bookSource
        let nextUrl = chapters.indices.contains(index + 1) ? chapters[index + 1].url : nil

        do {
            let text: String
            if isLocal {
                text = try await Task.detached(priority: .userInitiated) {
                    try LocalBookImporter.loadLocalChapterContent(
                        localFileURL: localURL,
                        localExtension: localExt,
                        charset: charset,
                        chapter: chapter
                    )
                }.value
            } else {
                let chapterActor = ChapterStoreActor(modelContainer: container)
                if !forceReload,
                   let cached = await chapterActor.fetchCachedContent(bookUrl: bookUrl, chapterIndex: index, expectedUrl: chapter.url),
                   !cached.isEmpty {
                    text = cached
                } else if let source {
                    let fetched = try await WebBookService.shared.fetchChapterContent(
                        chapterUrl: chapter.url,
                        baseUrl: chapter.baseUrl,
                        source: source,
                        nextChapterUrl: nextUrl
                    )
                    await chapterActor.saveCachedContent(bookUrl: bookUrl, chapterIndex: index, chapterUrl: chapter.url, content: fetched)
                    if generation == chapterLoadGeneration && chapters.indices.contains(index) {
                        chapters[index].isDownloaded = true
                    }
                    text = fetched
                } else {
                    throw NSError(domain: "Reader", code: 404, userInfo: [NSLocalizedDescriptionKey: "找不到当前书籍对应的书源，请点击右上角换源"])
                }
            }

            guard generation == chapterLoadGeneration && !Task.isCancelled else { return }

            let (purified, newPages) = await computePurifiedAndPages(rawText: text, chapterTitle: chapter.title)
            guard generation == chapterLoadGeneration && !Task.isCancelled else { return }

            currentRawContent = text
            currentPurifiedContent = purified
            pages = newPages
            applyTargetPageIndex(jumpToLastPage: jumpToLastPage, restoreCharPos: restoreCharPos)
            updateBookProgress(index: index, title: chapter.title)

            prefetchNextChapter(after: index)

            if tts.isSpeaking {
                tts.startSpeaking(text: currentPurifiedContent, bookTitle: book.name, chapterTitle: chapter.title)
            }
        } catch {
            guard generation == chapterLoadGeneration && !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
            currentRawContent = ""
            currentPurifiedContent = ""
            pages = []
        }

        if generation == chapterLoadGeneration {
            isLoading = false
        }
    }

    private func computePurifiedAndPages(rawText: String, chapterTitle: String) async -> (String, [ReaderPage]) {
        let rules = replaceRules.map { $0.toSnapshot() }
        let bookName = book.name
        let bookOrigin = book.origin
        let useReplace = book.useReplaceRule
        let convertMode = settings.chineseConvertMode
        let config = ReaderTypographySnapshot(from: settings, resolvedTheme: activeResolvedTheme)
        let size = viewportSize

        return await Task.detached(priority: .userInitiated) {
            let purifiedBody = ContentPurifier.purify(
                rawText,
                bookName: bookName,
                bookOrigin: bookOrigin,
                rules: rules,
                isTitle: false,
                useReplaceRule: useReplace,
                chineseConvertMode: convertMode
            )
            let purifiedTitle = ContentPurifier.purify(
                chapterTitle,
                bookName: bookName,
                bookOrigin: bookOrigin,
                rules: rules,
                isTitle: true,
                useReplaceRule: useReplace,
                chineseConvertMode: convertMode
            )
            let computedPages = ReaderPaginator.paginate(
                chapterTitle: purifiedTitle,
                bodyText: purifiedBody,
                viewportSize: size,
                config: config
            )
            return (purifiedBody, computedPages)
        }.value
    }

    private func scheduleRepaginate(debounceMs: UInt64) {
        paginateTask?.cancel()
        guard !currentRawContent.isEmpty else { return }
        let raw = currentRawContent
        let title = currentChapter?.title ?? book.name
        let anchorCharPos = pages.indices.contains(currentPageIndex) ? pages[currentPageIndex].charRange.location : 0

        paginateTask = Task {
            if debounceMs > 0 {
                try? await Task.sleep(nanoseconds: debounceMs * 1_000_000)
                if Task.isCancelled { return }
            }
            let (purified, newPages) = await computePurifiedAndPages(rawText: raw, chapterTitle: title)
            if Task.isCancelled { return }
            await MainActor.run {
                self.currentPurifiedContent = purified
                self.pages = newPages
                if anchorCharPos > 0, let matched = newPages.firstIndex(where: { NSLocationInRange(anchorCharPos, $0.charRange) }) {
                    self.currentPageIndex = matched
                } else {
                    self.currentPageIndex = min(max(self.currentPageIndex, 0), max(newPages.count - 1, 0))
                }
            }
        }
    }

    /// 后台预加载 + 预排版下一章，让翻到下一章时做到 0ms 零卡顿瞬切
    private func prefetchNextChapter(after index: Int) {
        let nextIndex = index + 1
        guard chapters.indices.contains(nextIndex) else { return }
        let sig = effectiveLayoutSignature
        let nextChap = chapters[nextIndex]
        if let existing = prefetchedChapterCache[nextIndex],
           existing.chapterUrl == nextChap.url,
           existing.signature == sig { return }

        let container = modelContext.container
        let isLocal = book.isLocal
        let localURL = book.localFileURL
        let localExt = book.localExtension
        let charset = book.charset
        let bookUrl = book.bookUrl
        let source = bookSource
        let afterNextUrl = chapters.indices.contains(nextIndex + 1) ? chapters[nextIndex + 1].url : nil
        let rules = replaceRules.map { $0.toSnapshot() }
        let bookName = book.name
        let bookOrigin = book.origin
        let useReplace = book.useReplaceRule
        let convertMode = settings.chineseConvertMode
        let config = ReaderTypographySnapshot(from: settings, resolvedTheme: activeResolvedTheme)
        let size = viewportSize

        Task.detached(priority: .utility) {
            let rawText: String?
            if isLocal {
                rawText = try? LocalBookImporter.loadLocalChapterContent(
                    localFileURL: localURL,
                    localExtension: localExt,
                    charset: charset,
                    chapter: nextChap
                )
            } else {
                let chapterActor = ChapterStoreActor(modelContainer: container)
                if let cached = await chapterActor.fetchCachedContent(bookUrl: bookUrl, chapterIndex: nextIndex, expectedUrl: nextChap.url), !cached.isEmpty {
                    rawText = cached
                } else if let source, let fetched = try? await WebBookService.shared.fetchChapterContent(
                    chapterUrl: nextChap.url,
                    baseUrl: nextChap.baseUrl,
                    source: source,
                    nextChapterUrl: afterNextUrl
                ) {
                    await chapterActor.saveCachedContent(bookUrl: bookUrl, chapterIndex: nextIndex, chapterUrl: nextChap.url, content: fetched)
                    rawText = fetched
                } else {
                    rawText = nil
                }
            }

            guard let rawText, !rawText.isEmpty, !CharsetDecoder.looksCorrupted(rawText) else { return }
            let purifiedBody = ContentPurifier.purify(
                rawText, bookName: bookName, bookOrigin: bookOrigin,
                rules: rules, isTitle: false, useReplaceRule: useReplace, chineseConvertMode: convertMode
            )
            let purifiedTitle = ContentPurifier.purify(
                nextChap.title, bookName: bookName, bookOrigin: bookOrigin,
                rules: rules, isTitle: true, useReplaceRule: useReplace, chineseConvertMode: convertMode
            )
            let prePages = ReaderPaginator.paginate(
                chapterTitle: purifiedTitle, bodyText: purifiedBody, viewportSize: size, config: config
            )

            await MainActor.run {
                if self.prefetchedChapterCache.count > 4 {
                    self.prefetchedChapterCache.removeAll()
                }
                self.prefetchedChapterCache[nextIndex] = (nextChap.url, rawText, purifiedBody, prePages, sig)
                if self.chapters.indices.contains(nextIndex) && self.chapters[nextIndex].url == nextChap.url {
                    self.chapters[nextIndex].isDownloaded = true
                }
            }
        }
    }

    private func applyTargetPageIndex(jumpToLastPage: Bool, restoreCharPos: Int?) {
        if jumpToLastPage {
            currentPageIndex = max(pages.count - 1, 0)
        } else if let pos = restoreCharPos, pos > 0,
                  let matchedIdx = pages.firstIndex(where: { NSLocationInRange(pos, $0.charRange) }) {
            currentPageIndex = matchedIdx
        } else {
            currentPageIndex = 0
        }
    }

    private func updateBookProgress(index: Int, title: String) {
        book.durChapterIndex = index
        book.durChapterTitle = title
        book.durChapterTime = Date()
        book.lastCheckCount = 0
        try? modelContext.save()
    }

    private func goPreviousChapter(jumpToLastPage: Bool = false) {
        guard currentChapterIndex > 0 else {
            showToast("已经是第一章")
            return
        }
        requestChapterLoad(at: currentChapterIndex - 1, jumpToLastPage: jumpToLastPage)
    }

    private func goNextChapter() {
        guard currentChapterIndex + 1 < chapters.count else {
            showToast("已经是最后一章")
            return
        }
        requestChapterLoad(at: currentChapterIndex + 1, jumpToLastPage: false)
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
                requestChapterLoad(at: currentChapterIndex + 1)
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

/// 书内全文搜索弹窗（全后台 ChapterStoreActor 执行检索，绝不阻塞主线程）
struct BookSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    let book: Book
    let onJumpToChapter: (Int) -> Void

    @State private var query: String = ""
    @State private var hits: [BookSearchHit] = []
    @State private var isSearching: Bool = false
    @State private var searchTask: Task<Void, Never>? = nil

    var body: some View {
        NavigationStack {
            List {
                if isSearching {
                    HStack {
                        Spacer()
                        ProgressView("后台全文检索中…")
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
            .onDisappear { searchTask?.cancel() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
    }

    private func runSearch() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        searchTask?.cancel()
        isSearching = true
        hits = []

        let container = modelContext.container
        let bookUrl = book.bookUrl
        let isLocal = book.isLocal
        let localURL = book.localFileURL
        let localExt = book.localExtension
        let charset = book.charset

        searchTask = Task {
            let actor = ChapterStoreActor(modelContainer: container)
            let found = await actor.searchInBook(
                bookUrl: bookUrl,
                query: q,
                isLocal: isLocal,
                localFileURL: localURL,
                localExt: localExt,
                charset: charset
            )
            if !Task.isCancelled {
                await MainActor.run {
                    self.hits = found
                    self.isSearching = false
                }
            }
        }
    }
}
