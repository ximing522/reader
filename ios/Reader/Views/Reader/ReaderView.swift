import SwiftUI
import SwiftData
import UIKit

/// 原生沉浸式阅读器（后台异步 TextKit 分页 + 预排版下一章内存缓存 + 轻量 ChapterSummary 目录 + LazyVStack 滚动 + 后台全文检索）
struct ReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \ReplaceRuleRecord.sortOrder) private var replaceRules: [ReplaceRuleRecord]

    let book: Book

    @State private var settings = AppSettings.shared
    @State private var tts = TTSService.shared

    @State private var bookSource: LegadoBookSource? = nil
    @State private var chapters: [ChapterSummary] = []
    @State private var currentChapterIndex: Int = 0
    @State private var displayedChapterIndex: Int = 0
    @State private var currentRawContent: String = ""
    @State private var currentPurifiedContent: String = ""
    @State private var pages: [ReaderPage] = []
    @State private var currentPageIndex: Int = 0
    @State private var viewportSize: CGSize = CGSize(
        width: UIScreen.main.bounds.width,
        height: max(320, UIScreen.main.bounds.height - 78)
    )

    // 后台分页、防竞态切章门禁、多章静默预加载、原文内存缓存与真正 LRU 预排版缓存（杜绝切章转圈与串章）
    @State private var chapterLoadTask: Task<Void, Never>? = nil
    @State private var chapterLoadGate = ChapterLoadGate()
    @State private var paginateTask: Task<Void, Never>? = nil
    @State private var lastRepaginateAt: Date = .distantPast
    @State private var lastScheduledSignature: String = ""
    @State private var prefetchTask: Task<Void, Never>? = nil
    @State private var progressSaveTask: Task<Void, Never>? = nil
    @State private var prefetchedChapterCache = LRUCache<ChapterPrefetchKey, PrefetchedChapterEntry>(capacity: 16)
    @State private var rawChapterCache = LRUCache<String, String>(capacity: 24)
    @State private var previousChapterSlice: ReaderChapterSlice? = nil
    @State private var nextChapterSlice: ReaderChapterSlice? = nil
    @State private var transitionTracker = ReaderTransitionTracker()

    @State private var isLoading: Bool = false
    @State private var isSwitchingChapter: Bool = false
    @State private var errorMessage: String? = nil
    @State private var showHUD: Bool = false
    @State private var isScrubbingChapter: Bool = false
    @State private var scrubbingChapterIndex: Int? = nil
    @State private var scrubStartedAt: Date = .distantPast

    @State private var isAutoPaging: Bool = false
    @State private var autoPageTask: Task<Void, Never>? = nil

    @State private var showChapterList: Bool = false
    @State private var showSettingsSheet: Bool = false
    @State private var showTTSSettingsSheet: Bool = false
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
        "\(settings.layoutSignature)|\(activeResolvedTheme.backgroundHex)|\(activeResolvedTheme.textHex)|\(Int(viewportSize.width))x\(Int(viewportSize.height))"
    }

    /// 三章连续页流快照（上一章末页 ⇄ 本章全部页 ⇄ 下一章首页），供仿真/平滑/覆盖/无动画无缝跨章翻页使用
    private var continuousPageStream: ReaderContinuousPageStream {
        let currentSlice: ReaderChapterSlice?
        if !pages.isEmpty {
            let title = chapters.indices.contains(displayedChapterIndex)
                ? chapters[displayedChapterIndex].title
                : (pages.first?.chapterTitle ?? book.name)
            currentSlice = ReaderChapterSlice(
                chapterIndex: displayedChapterIndex,
                chapterTitle: title,
                totalChapters: chapters.count,
                pages: pages
            )
        } else {
            currentSlice = nil
        }
        let validPrev = (previousChapterSlice?.chapterIndex == displayedChapterIndex - 1) ? previousChapterSlice : nil
        let validNext = (nextChapterSlice?.chapterIndex == displayedChapterIndex + 1) ? nextChapterSlice : nil
        return ReaderContinuousPageStream(
            previousChapter: validPrev,
            currentChapter: currentSlice,
            nextChapter: validNext
        )
    }

    var body: some View {
        let theme = activeResolvedTheme
        ZStack {
            theme.backgroundColor.ignoresSafeArea()

            GeometryReader { geo in
                // 在 Face ID / 动态岛机型上（bottom safeArea ~34pt）仅保留 16pt 贴近 Home Indicator 上沿，
                // 顶部严守安全区不碰动态岛，使 iPhone 17 实际正文占比对齐 Apple Books
                let bottomSafePad: CGFloat = geo.safeAreaInsets.bottom > 16 ? 16 : geo.safeAreaInsets.bottom
                let canvasSize = CGSize(
                    width: geo.size.width,
                    height: max(200, geo.size.height - bottomSafePad)
                )

                ZStack {
                    if isLoading && pages.isEmpty && currentPurifiedContent.isEmpty {
                        VStack(spacing: 12) {
                            ProgressView().tint(theme.textColor)
                            Text("正在加载章节正文…")
                                .font(.subheadline)
                                .foregroundStyle(theme.secondaryTextColor)
                        }
                    } else if let errorMessage, pages.isEmpty && currentPurifiedContent.isEmpty {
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
                                    Button("智能推荐换源") { showChangeSource = true }
                                        .buttonStyle(.bordered)
                                }
                            }
                        }
                    } else {
                        readerCanvas(theme: theme, size: canvasSize)
                            // 呼出菜单 HUD 时彻底屏蔽底层翻页点击与拖拽热区，杜绝控件区与翻页区重叠误触
                            .allowsHitTesting(!showHUD)
                    }
                }
                .frame(width: canvasSize.width, height: canvasSize.height)
                .padding(.bottom, bottomSafePad)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                .onAppear {
                    if canvasSize.width > 0 && canvasSize.height > 0 {
                        let changed = abs(viewportSize.width - canvasSize.width) > 1 || abs(viewportSize.height - canvasSize.height) > 1
                        viewportSize = canvasSize
                        if changed {
                            invalidatePrefetchedPages()
                            scheduleRepaginate(immediate: true)
                        }
                    }
                }
                .onChange(of: canvasSize) { _, newSize in
                    if newSize.width > 0 && newSize.height > 0 {
                        let changed = abs(viewportSize.width - newSize.width) > 1 || abs(viewportSize.height - newSize.height) > 1
                        viewportSize = newSize
                        if changed {
                            invalidatePrefetchedPages()
                            scheduleRepaginate(immediate: false)
                        }
                    }
                }
            }
            .ignoresSafeArea(edges: .bottom)

            if isSwitchingChapter {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.75)
                        Text("正在切换章节…")
                            .font(.caption.weight(.medium))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .liquidGlassCapsule(variant: .regular)
                    .padding(.bottom, showHUD ? 228 : 34)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            if isAutoPaging {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        Label("自动翻页中（每 \(Int(settings.autoPageInterval)) 秒）", systemImage: "play.circle.fill")
                            .font(.caption.weight(.semibold))
                        Button("停止") { stopAutoPaging() }
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.red)
                            .frame(minWidth: 48, minHeight: 44)
                            .contentShape(Rectangle())
                            .buttonStyle(.plain)
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 8)
                    .background {
                        Capsule(style: .continuous)
                            .fill(Color.black.opacity(0.001))
                            .onTapGesture {}
                    }
                    .liquidGlassCapsule(variant: .regular)
                    .padding(.bottom, showHUD ? 228 : 30)
                }
                .zIndex(15)
            }

            if tts.isSpeaking {
                VStack {
                    Spacer()
                    ttsFloatingBar
                        .padding(.horizontal, 16)
                        .padding(.bottom, showHUD ? 228 : 28)
                }
                .zIndex(16)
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
                .allowsHitTesting(false)
                .zIndex(30)
                .transition(.opacity)
            }

            if showHUD {
                VStack(spacing: 0) {
                    topGlassHUD

                    // 严格仅覆盖顶部与底部 HUD 之间的中间阅读空白区，绝不垫在任何控件下方，也不与按钮/滑杆竞争手势
                    Color.black.opacity(0.001)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard !isScrubbingChapter else { return }
                            withAnimation(.easeInOut(duration: 0.20)) {
                                showHUD = false
                            }
                        }

                    if isScrubbingChapter,
                       let targetIdx = scrubbingChapterIndex,
                       chapters.indices.contains(targetIdx) {
                        scrubPreviewBanner(index: targetIdx, chapter: chapters[targetIdx])
                            .padding(.horizontal, 20)
                            .padding(.bottom, 14)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }

                    bottomGlassHUD
                }
                .zIndex(20)
                .transition(.opacity)
            }

            // 护眼暖色温柔和滤镜（不拦截触摸事件）
            if settings.eyeCareWarmth > 0.01 {
                Color(red: 1.0, green: 0.72, blue: 0.30)
                    .opacity(settings.eyeCareWarmth * 0.35)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        .statusBarHidden(settings.hideStatusBar && !showHUD)
        .preferredColorScheme(settings.followSystemAppearance ? nil : (theme.isDark ? .dark : .light))
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake
            applyBrightness(for: theme)
            setupTTSCallbacks()
        }
        .onChange(of: theme.isDark) { _, _ in
            applyBrightness(for: activeResolvedTheme)
        }
        .onDisappear {
            chapterLoadTask?.cancel()
            paginateTask?.cancel()
            prefetchTask?.cancel()
            progressSaveTask?.cancel()
            stopAutoPaging()
            UIApplication.shared.isIdleTimerDisabled = false
            flushReadingProgressImmediately()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active {
                flushReadingProgressImmediately()
            }
        }
        .task { await initializeReader() }
        .onChange(of: effectiveLayoutSignature) { _, _ in
            triggerLayoutUpdate(immediate: false)
        }
        .onChange(of: settings.preloadChapterCount) { _, _ in
            prefetchNextChapter(after: displayedChapterIndex, delayMs: 250)
        }
        .onChange(of: tts.activeParagraphText) { _, spoken in
            syncPageToTTSParagraph(spoken)
        }
        .onChange(of: currentPageIndex) { _, _ in
            scheduleProgressPersistence(clearUnreadBadge: false)
        }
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
        .sheet(isPresented: $showSettingsSheet, onDismiss: {
            triggerLayoutUpdate(immediate: true)
        }) {
            ReaderSettingsSheet {
                triggerLayoutUpdate(immediate: false)
            }
        }
        .sheet(isPresented: $showTTSSettingsSheet) {
            NavigationStack {
                CustomTTSSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showTTSSettingsSheet = false }
                                .fontWeight(.semibold)
                        }
                    }
            }
            .appleBooksSheetStyle()
        }
        .sheet(isPresented: $showChangeSource) {
            ChangeSourceSheet(book: book) {
                invalidatePrefetchedPages()
                rawChapterCache.removeAll()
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
            invalidatePrefetchedPages()
            scheduleRepaginate(immediate: true)
        }) {
            NavigationStack {
                ReplaceRuleListView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("完成") { showReplaceRules = false }
                        }
                    }
            }
            .appleBooksSheetStyle()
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
            let activeTTSNeedle = tts.isSpeaking ? String(tts.activeParagraphText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20)) : ""
            ScrollViewReader { scrollProxy in
                ScrollView {
                    LazyVStack(alignment: settings.titleAlignment == 1 ? .center : .leading, spacing: CGFloat(settings.paragraphSpacing)) {
                        if settings.titleAlignment != 2 {
                            Text(chapters.indices.contains(displayedChapterIndex) ? chapters[displayedChapterIndex].title : "")
                                .font(settings.fontFamily.swiftUIFont(size: CGFloat(settings.fontSize + settings.titleSizeDelta), weightLevel: 2))
                                .foregroundStyle(theme.textColor)
                                .frame(maxWidth: .infinity, alignment: settings.titleAlignment == 1 ? .center : .leading)
                                .padding(.top, CGFloat(settings.marginTop + settings.titleTopSpacing))
                                .padding(.bottom, CGFloat(max(0, settings.titleBottomSpacing - settings.paragraphSpacing)))
                                .id("chapter_top")
                        } else {
                            Color.clear.frame(height: 1).id("chapter_top")
                        }

                        ForEach(Array(paragraphs.enumerated()), id: \.offset) { idx, para in
                            let isHighlighted = !activeTTSNeedle.isEmpty && para.contains(activeTTSNeedle)
                            Text(para)
                                .font(settings.fontFamily.swiftUIFont(size: CGFloat(settings.fontSize), weightLevel: settings.fontWeightLevel))
                                .tracking(CGFloat(settings.letterSpacing))
                                .foregroundStyle(theme.textColor)
                                .lineSpacing(CGFloat(settings.lineSpacing))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, isHighlighted ? 4 : 0)
                                .padding(.horizontal, isHighlighted ? 6 : 0)
                                .background(
                                    isHighlighted
                                        ? Color.accentColor.opacity(0.16)
                                        : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                                .textSelection(.enabled)
                                .id(idx)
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
                .scrollDisabled(showHUD)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard ReaderChromeFormatter.shouldAllowPageTurn(hudVisible: showHUD) else { return }
                    withAnimation(.easeInOut(duration: 0.22)) { showHUD.toggle() }
                }
                .onChange(of: displayedChapterIndex) { _, _ in
                    withAnimation(.easeOut(duration: 0.18)) {
                        scrollProxy.scrollTo("chapter_top", anchor: .top)
                    }
                }
                .onChange(of: tts.activeParagraphText) { _, spoken in
                    let needle = String(spoken.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
                    guard tts.isSpeaking, !needle.isEmpty,
                          let hit = paragraphs.firstIndex(where: { $0.contains(needle) }) else { return }
                    withAnimation(.easeInOut(duration: 0.25)) {
                        scrollProxy.scrollTo(hit, anchor: .center)
                    }
                }
            }

        case .cover:
            CoverPageTurnView(
                chapterIndex: displayedChapterIndex,
                pageStream: continuousPageStream,
                currentPageIndex: $currentPageIndex,
                theme: theme,
                chrome: chrome,
                bookName: book.name,
                activeTTSParagraph: tts.isSpeaking ? tts.activeParagraphText : nil,
                isInteractionEnabled: ReaderChromeFormatter.shouldAllowPageTurn(hudVisible: showHUD),
                transitionTracker: transitionTracker,
                onTapCenter: {
                    if isAutoPaging { stopAutoPaging() }
                    withAnimation(.easeInOut(duration: 0.22)) { showHUD.toggle() }
                },
                onCommitAdjacentChapter: { targetChapter, targetPage in
                    commitAdjacentChapter(to: targetChapter, pageIndex: targetPage)
                },
                onReachPreviousChapter: { goPreviousChapter(jumpToLastPage: true) },
                onReachNextChapter: { goNextChapter() },
                onHighlightSelection: { quote in saveHighlightQuote(quote) }
            )

        case .none:
            InstantPageTurnView(
                chapterIndex: displayedChapterIndex,
                pageStream: continuousPageStream,
                currentPageIndex: $currentPageIndex,
                theme: theme,
                chrome: chrome,
                bookName: book.name,
                activeTTSParagraph: tts.isSpeaking ? tts.activeParagraphText : nil,
                isInteractionEnabled: ReaderChromeFormatter.shouldAllowPageTurn(hudVisible: showHUD),
                onTapCenter: {
                    if isAutoPaging { stopAutoPaging() }
                    withAnimation(.easeInOut(duration: 0.22)) { showHUD.toggle() }
                },
                onCommitAdjacentChapter: { targetChapter, targetPage in
                    commitAdjacentChapter(to: targetChapter, pageIndex: targetPage)
                },
                onReachPreviousChapter: { goPreviousChapter(jumpToLastPage: true) },
                onReachNextChapter: { goNextChapter() },
                onHighlightSelection: { quote in saveHighlightQuote(quote) }
            )

        case .slide, .curl:
            ReaderPageViewController(
                chapterIndex: displayedChapterIndex,
                pageStream: continuousPageStream,
                currentPageIndex: $currentPageIndex,
                canGoPreviousChapter: displayedChapterIndex > 0,
                canGoNextChapter: displayedChapterIndex + 1 < chapters.count,
                transitionStyle: settings.pageTurnMode == .curl ? .pageCurl : .scroll,
                theme: theme,
                chrome: chrome,
                layoutSignature: effectiveLayoutSignature,
                bookName: book.name,
                activeTTSParagraph: tts.isSpeaking ? tts.activeParagraphText : nil,
                isInteractionEnabled: ReaderChromeFormatter.shouldAllowPageTurn(hudVisible: showHUD),
                transitionTracker: transitionTracker,
                onTapCenter: {
                    if isAutoPaging { stopAutoPaging() }
                    withAnimation(.easeInOut(duration: 0.22)) { showHUD.toggle() }
                },
                onCommitAdjacentChapter: { targetChapter, targetPage in
                    commitAdjacentChapter(to: targetChapter, pageIndex: targetPage)
                },
                onReachPreviousChapter: { goPreviousChapter(jumpToLastPage: true) },
                onReachNextChapter: { goNextChapter() },
                onHighlightSelection: { quote in saveHighlightQuote(quote) }
            )
            .id(settings.pageTurnMode)
        }
    }

    // MARK: - 功能层 Liquid Glass 顶部与底部 HUD

    private var topGlassHUD: some View {
        HStack(spacing: 2) {
            Button {
                stopAutoPaging()
                tts.stop()
                flushReadingProgressImmediately()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.headline)
                    .frame(width: 36, height: 36)
                    .liquidGlassCapsule(variant: .regular)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
            .padding(.horizontal, 4)

            Spacer(minLength: 4)

            Button { showBookSearch = true } label: {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline)
                    .frame(width: 36, height: 36)
                    .liquidGlassCapsule(variant: .regular)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("全文搜索")

            if !book.isLocal {
                Button {
                    flushReadingProgressImmediately()
                    showChangeSource = true
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .liquidGlassCapsule(variant: .regular)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换书源")
            }

            Button { showAddBookmarkAlert = true } label: {
                Image(systemName: "bookmark.fill")
                    .font(.subheadline)
                    .frame(width: 36, height: 36)
                    .liquidGlassCapsule(variant: .regular)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
                    invalidatePrefetchedPages()
                    scheduleRepaginate(immediate: true)
                    showToast(book.useReplaceRule ? "已开启替换净化" : "已关闭替换净化")
                } label: {
                    Label(book.useReplaceRule ? "关闭本书替换净化" : "开启本书替换净化", systemImage: "checkmark.circle")
                }
                if !book.isLocal, let source = bookSource {
                    Menu("离线缓存章节") {
                        Button("缓存后续 50 章") { startOfflineCache(source: source, count: 50) }
                        Button("缓存后续 100 章") { startOfflineCache(source: source, count: 100) }
                        Button("缓存全书剩余章节") { startOfflineCache(source: source, count: nil) }
                    }
                }
                Button { showTTSSettingsSheet = true } label: {
                    Label("听书与自定义 TTS 设置", systemImage: "waveform.and.mic")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .liquidGlassCapsule(variant: .regular)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("更多阅读操作")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Color.black.opacity(0.001))
                .onTapGesture {}
        }
        .foregroundStyle(.primary)
        .liquidGlassSurface(variant: .regular, cornerRadius: 26, padding: 0)
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    /// 拖动章节进度滑杆时的独立悬浮预览卡片（拖动仅预览不跳转，松手才真正切换章节）
    private func scrubPreviewBanner(index: Int, chapter: ChapterSummary) -> some View {
        let total = max(chapters.count, 1)
        let pct = Double(index + 1) / Double(total) * 100.0
        return VStack(spacing: 4) {
            Text(chapter.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            HStack(spacing: 8) {
                Text("第 \(index + 1) / \(total) 章 · \(String(format: "%.1f%%", pct))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(index == displayedChapterIndex ? "当前章节" : "松手跳转")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(index == displayedChapterIndex ? Color.secondary : Color.accentColor)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .liquidGlassSurface(variant: .regular, cornerRadius: 20, padding: 0)
        .allowsHitTesting(false)
    }

    private var bottomGlassHUD: some View {
        let activeSliderIndex = scrubbingChapterIndex ?? displayedChapterIndex
        return VStack(spacing: 18) {
            // 第一区：章节进度滑杆 + 独立 44pt 胶囊上一章/下一章（与滑杆轨道拉足 14pt 横向间隔防误触）
            VStack(spacing: 8) {
                HStack {
                    Text(chapters.indices.contains(activeSliderIndex) ? chapters[activeSliderIndex].title : (currentChapter?.title ?? ""))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text("\(activeSliderIndex + 1) / \(max(chapters.count, 1))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 4)

                HStack(spacing: 14) {
                    Button {
                        goPreviousChapter()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left")
                                .font(.caption2.weight(.bold))
                            Text("上一章")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 12)
                        .frame(minWidth: 74, minHeight: 44)
                        .background(Color(.tertiarySystemFill).opacity(0.65), in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(displayedChapterIndex <= 0 || isScrubbingChapter)
                    .opacity(displayedChapterIndex <= 0 ? 0.42 : 1.0)
                    .accessibilityLabel("上一章")

                    Slider(
                        value: Binding(
                            get: { Double(scrubbingChapterIndex ?? displayedChapterIndex) },
                            set: { newVal in
                                let clamped = min(max(Int(round(newVal)), 0), max(chapters.count - 1, 0))
                                scrubbingChapterIndex = clamped
                            }
                        ),
                        in: 0...Double(max(chapters.count - 1, 1)),
                        step: 1
                    ) { editing in
                        if editing {
                            scrubStartedAt = Date()
                            withAnimation(.easeOut(duration: 0.14)) {
                                isScrubbingChapter = true
                                if scrubbingChapterIndex == nil {
                                    scrubbingChapterIndex = displayedChapterIndex
                                }
                            }
                        } else {
                            let target = scrubbingChapterIndex ?? displayedChapterIndex
                            let dragDuration = Date().timeIntervalSince(scrubStartedAt)
                            withAnimation(.easeOut(duration: 0.14)) {
                                isScrubbingChapter = false
                                scrubbingChapterIndex = nil
                            }
                            if target != displayedChapterIndex {
                                // 防误触轨道轻点：极短时间(<80ms)跨大段(>3章)视为误碰轨道，要求按住拖动跳转
                                if dragDuration < 0.08 && abs(target - displayedChapterIndex) > 3 {
                                    showToast("防误触：请按住进度滑块拖动以跳转章节")
                                } else {
                                    requestChapterLoad(at: target)
                                }
                            }
                        }
                    }
                    .frame(minHeight: 44)
                    .accessibilityLabel("章节进度滑杆")

                    Button {
                        goNextChapter()
                    } label: {
                        HStack(spacing: 3) {
                            Text("下一章")
                                .font(.caption.weight(.semibold))
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.bold))
                        }
                        .padding(.horizontal, 12)
                        .frame(minWidth: 74, minHeight: 44)
                        .background(Color(.tertiarySystemFill).opacity(0.65), in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(displayedChapterIndex + 1 >= chapters.count || isScrubbingChapter)
                    .opacity(displayedChapterIndex + 1 >= chapters.count ? 0.42 : 1.0)
                    .accessibilityLabel("下一章")
                }
            }

            Divider()
                .opacity(0.45)

            // 第二区：四大主控按钮（独立 56pt 高热区 + 10pt 横向间距 + 清晰独立圆角底衬，彻底隔离滑杆与屏幕底部）
            HStack(spacing: 10) {
                hudActionButton(icon: "list.bullet", label: "目录") { showChapterList = true }
                hudActionButton(
                    icon: tts.isSpeaking ? "stop.circle.fill" : "headphones",
                    label: tts.isSpeaking ? "停止听书" : "听书",
                    isActive: tts.isSpeaking
                ) { toggleTTS() }
                hudActionButton(
                    icon: activeResolvedTheme.isDark ? "sun.max.fill" : "moon.fill",
                    label: activeResolvedTheme.isDark ? "日间" : "夜间"
                ) {
                    settings.toggleNightMode(currentlyDark: activeResolvedTheme.isDark)
                }
                Button {
                    showSettingsSheet = true
                } label: {
                    VStack(spacing: 5) {
                        Text("Aa")
                            .font(.system(size: 19, weight: .bold, design: .serif))
                            .frame(height: 22)
                        Text("主题与排版")
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Color(.tertiarySystemFill).opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("主题与排版设置")
            }
        }
        .padding(18)
        .background {
            // 仅作背景兄弟层吸收按钮空隙的空白点击，绝不包住控件、绝不与按钮/滑杆争抢手势
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color.black.opacity(0.001))
                .onTapGesture {}
        }
        .foregroundStyle(.primary)
        .liquidGlassSurface(variant: .regular, cornerRadius: 28, padding: 0)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private func hudActionButton(icon: String, label: String, isActive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .medium))
                    .frame(height: 22)
                Text(label)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isActive ? Color.accentColor : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(
                (isActive ? Color.accentColor.opacity(0.14) : Color(.tertiarySystemFill).opacity(0.45)),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var ttsFloatingBar: some View {
        HStack(spacing: 2) {
            Image(systemName: "waveform")
                .foregroundStyle(Color.accentColor)
                .symbolEffect(.variableColor.iterative, isActive: !tts.isPaused)
                .padding(.leading, 4)

            VStack(alignment: .leading, spacing: 2) {
                Text(tts.activeParagraphText.isEmpty ? "正在朗读…" : tts.activeParagraphText)
                    .font(.caption)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(tts.activeEngineLabel)
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)
                    if let timerLabel = tts.sleepTimerLabel {
                        Text("定时 \(timerLabel)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else if let notice = tts.statusNotice {
                        Text(notice)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 4)

            Spacer(minLength: 2)

            Button {
                cycleTTSSpeed()
            } label: {
                Text(String(format: "%.2fx", settings.ttsRate * 2))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color(.tertiarySystemFill), in: Capsule())
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换听书倍速，当前 \(String(format: "%.2f", settings.ttsRate * 2)) 倍")

            Button { showTTSSettingsSheet = true } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.subheadline)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("配置听书语速与自定义 TTS")

            Menu {
                Button("不定时") { tts.setSleepTimer(minutes: 0) }
                Button("15 分钟后关闭") { tts.setSleepTimer(minutes: 15) }
                Button("30 分钟后关闭") { tts.setSleepTimer(minutes: 30) }
                Button("60 分钟后关闭") { tts.setSleepTimer(minutes: 60) }
            } label: {
                Image(systemName: "timer")
                    .font(.subheadline)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("听书定时关闭")

            Button { tts.togglePauseResume() } label: {
                Image(systemName: tts.isPaused ? "play.fill" : "pause.fill")
                    .font(.subheadline)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tts.isPaused ? "继续朗读" : "暂停朗读")

            Button { tts.stop() } label: {
                Image(systemName: "xmark")
                    .font(.caption.bold())
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("停止听书")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.black.opacity(0.001))
                .onTapGesture {}
        }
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

    /// 统一防竞态切章入口：取消旧章节加载与旧分页任务并颁发新 ChapterLoadGate 令牌，彻底杜绝快滑/连点导致串到上一章正文
    private func requestChapterLoad(
        at index: Int,
        forceReload: Bool = false,
        jumpToLastPage: Bool = false,
        restoreCharPos: Int? = nil
    ) {
        guard chapters.indices.contains(index) else { return }
        chapterLoadTask?.cancel()
        paginateTask?.cancel()
        let chapter = chapters[index]
        let token = chapterLoadGate.beginLoad(chapterIndex: index, chapterUrl: chapter.url)
        chapterLoadTask = Task {
            await loadChapter(
                at: index,
                token: token,
                forceReload: forceReload,
                jumpToLastPage: jumpToLastPage,
                restoreCharPos: restoreCharPos
            )
        }
    }

    private func loadChapter(
        at index: Int,
        token: ChapterLoadGate.Token,
        forceReload: Bool = false,
        jumpToLastPage: Bool = false,
        restoreCharPos: Int? = nil
    ) async {
        guard chapters.indices.contains(index), chapterLoadGate.isValid(token) else { return }
        let chapter = chapters[index]
        errorMessage = nil

        let prefetchKey = ChapterPrefetchKey(
            bookUrl: book.bookUrl,
            chapterUrl: chapter.url,
            chapterTitle: chapter.title,
            layoutSignature: effectiveLayoutSignature
        )
        let rawKey = "\(book.bookUrl)|\(chapter.url)"

        // 0ms 瞬切：LRU 命中（bookUrl + chapterUrl + title + layoutSignature 四重一致且无乱码），绝不串章且触发流畅翻页动画
        if !forceReload,
           let cached = prefetchedChapterCache.get(prefetchKey),
           !CharsetDecoder.looksCorrupted(cached.raw) {
            currentChapterIndex = index
            displayedChapterIndex = index
            currentRawContent = cached.raw
            currentPurifiedContent = cached.purified
            pages = cached.pages
            isLoading = false
            isSwitchingChapter = false
            applyTargetPageIndex(jumpToLastPage: jumpToLastPage, restoreCharPos: restoreCharPos)
            refreshAdjacentChapterSlices(for: index)
            scheduleProgressPersistence(clearUnreadBadge: true)
            prefetchNextChapter(after: index, delayMs: cached.pages.count <= 2 ? 320 : 480)
            if tts.isSpeaking {
                tts.startSpeaking(text: currentPurifiedContent, bookTitle: book.name, chapterTitle: chapter.title)
            }
            return
        }

        // 未命中预排版缓存时保留旧页在屏幕上（杜绝白屏转圈硬切），仅首次打开无页面时显示全屏加载态
        let hadDisplayedPages = !pages.isEmpty
        if hadDisplayedPages {
            isSwitchingChapter = true
        } else {
            isLoading = true
        }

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
            if !forceReload,
               let memRaw = rawChapterCache.get(rawKey),
               !memRaw.isEmpty,
               !CharsetDecoder.looksCorrupted(memRaw) {
                text = memRaw
            } else if isLocal {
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
                   let cached = await chapterActor.fetchCachedContent(
                       bookUrl: bookUrl,
                       chapterIndex: index,
                       expectedUrl: chapter.url,
                       expectedTitle: chapter.title
                   ),
                   !cached.isEmpty {
                    text = cached
                } else if let source {
                    let fetched = try await WebBookService.shared.fetchChapterContent(
                        chapterUrl: chapter.url,
                        baseUrl: chapter.baseUrl,
                        source: source,
                        nextChapterUrl: nextUrl
                    )
                    await chapterActor.saveCachedContent(
                        bookUrl: bookUrl,
                        chapterIndex: index,
                        chapterUrl: chapter.url,
                        chapterTitle: chapter.title,
                        content: fetched
                    )
                    if chapterLoadGate.isValid(token) && chapters.indices.contains(index) {
                        chapters[index].isDownloaded = true
                    }
                    text = fetched
                } else {
                    throw NSError(domain: "Reader", code: 404, userInfo: [NSLocalizedDescriptionKey: "找不到当前书籍对应的书源，请点击右上角换源"])
                }
            }

            guard chapterLoadGate.isValid(token) && !Task.isCancelled else { return }

            let (purified, newPages) = await computePurifiedAndPages(rawText: text, chapterTitle: chapter.title)
            guard chapterLoadGate.isValid(token) && !Task.isCancelled else { return }

            // 原子提交新章节与分页，让 UIPageViewController / CoverPageTurnView 直接从旧章末页平滑翻入新章首页
            rawChapterCache.set(text, forKey: rawKey)
            currentChapterIndex = index
            displayedChapterIndex = index
            currentRawContent = text
            currentPurifiedContent = purified
            pages = newPages
            prefetchedChapterCache.set(
                PrefetchedChapterEntry(raw: text, purified: purified, pages: newPages),
                forKey: prefetchKey
            )
            applyTargetPageIndex(jumpToLastPage: jumpToLastPage, restoreCharPos: restoreCharPos)
            refreshAdjacentChapterSlices(for: index)
            scheduleProgressPersistence(clearUnreadBadge: true)

            // 首次打开书本时快速补全下一章（120ms），翻页切章时延后至动画完全落定（450ms）再低优预加载
            prefetchNextChapter(after: index, delayMs: hadDisplayedPages ? 450 : 120)

            if tts.isSpeaking {
                tts.startSpeaking(text: currentPurifiedContent, bookTitle: book.name, chapterTitle: chapter.title)
            }
        } catch {
            guard chapterLoadGate.isValid(token) && !Task.isCancelled else { return }
            AppLogger.reader.error("章节加载失败 [\(chapter.title, privacy: .public)]: \(error.localizedDescription, privacy: .public)")
            if hadDisplayedPages {
                currentChapterIndex = displayedChapterIndex
                showToast("切章失败：\(error.localizedDescription)")
            } else {
                errorMessage = error.localizedDescription
                currentRawContent = ""
                currentPurifiedContent = ""
                pages = []
            }
        }

        if chapterLoadGate.isValid(token) {
            isLoading = false
            isSwitchingChapter = false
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

    /// 原生三章连续页流翻过章边界后的 0ms 原子提交（不再异步切章、不再二次 setViewControllers、不阻塞主线程存盘）
    private func commitAdjacentChapter(to targetIndex: Int, pageIndex targetPageIndex: Int) {
        guard chapters.indices.contains(targetIndex) else { return }
        let chapter = chapters[targetIndex]
        let prefetchKey = ChapterPrefetchKey(
            bookUrl: book.bookUrl,
            chapterUrl: chapter.url,
            chapterTitle: chapter.title,
            layoutSignature: effectiveLayoutSignature
        )
        guard let cached = prefetchedChapterCache.get(prefetchKey),
              !cached.pages.isEmpty,
              !CharsetDecoder.looksCorrupted(cached.raw) else {
            // 极端兜底：目标章恰好被缓存淘汰时走常规异步加载
            requestChapterLoad(at: targetIndex, jumpToLastPage: targetPageIndex > 0)
            return
        }

        // 推进代次门禁并取消可能残留的旧切章/重排任务，杜绝异步回写串章
        chapterLoadTask?.cancel()
        paginateTask?.cancel()
        _ = chapterLoadGate.beginLoad(chapterIndex: targetIndex, chapterUrl: chapter.url)

        let clampedPage = min(max(targetPageIndex, 0), cached.pages.count - 1)
        errorMessage = nil
        isLoading = false
        isSwitchingChapter = false
        currentChapterIndex = targetIndex
        displayedChapterIndex = targetIndex
        currentRawContent = cached.raw
        currentPurifiedContent = cached.purified
        pages = cached.pages
        currentPageIndex = clampedPage

        // 立刻用缓存刷新上一章（刚离开的旧章仍在 LRU 中）与下一章切片，供下一次无缝跨章与预热使用
        refreshAdjacentChapterSlices(for: targetIndex)
        scheduleProgressPersistence(clearUnreadBadge: true)
        prefetchNextChapter(after: targetIndex, delayMs: cached.pages.count <= 2 ? 320 : 480)

        if tts.isSpeaking {
            tts.startSpeaking(text: currentPurifiedContent, bookTitle: book.name, chapterTitle: chapter.title)
        }
    }

    private func invalidatePrefetchedPages() {
        prefetchedChapterCache.removeAll()
        previousChapterSlice = nil
        nextChapterSlice = nil
    }

    /// 同步从当前排版签名的 LRU 缓存刷新上一章/下一章切片（仅在排版签名完全一致且无乱码时挂入连续页流）
    private func refreshAdjacentChapterSlices(for centerIndex: Int) {
        let sig = effectiveLayoutSignature
        previousChapterSlice = cachedSlice(at: centerIndex - 1, layoutSignature: sig)
        nextChapterSlice = cachedSlice(at: centerIndex + 1, layoutSignature: sig)
    }

    private func cachedSlice(at index: Int, layoutSignature: String) -> ReaderChapterSlice? {
        guard chapters.indices.contains(index) else { return nil }
        let ch = chapters[index]
        let key = ChapterPrefetchKey(
            bookUrl: book.bookUrl,
            chapterUrl: ch.url,
            chapterTitle: ch.title,
            layoutSignature: layoutSignature
        )
        guard let entry = prefetchedChapterCache.get(key),
              !entry.pages.isEmpty,
              !CharsetDecoder.looksCorrupted(entry.raw) else {
            return nil
        }
        return ReaderChapterSlice(
            chapterIndex: index,
            chapterTitle: ch.title,
            totalChapters: chapters.count,
            pages: entry.pages
        )
    }

    /// 统一排版变更入口：去重同签名重复回调避免取消竞态，且保证即使系统暂缓 sheet 后方 .onChange 也能实时重排
    private func triggerLayoutUpdate(immediate: Bool) {
        let sig = effectiveLayoutSignature
        if !immediate && sig == lastScheduledSignature {
            return
        }
        lastScheduledSignature = sig
        invalidatePrefetchedPages()
        scheduleRepaginate(immediate: immediate)
    }

    /// 即时 + 节流重排：点击预设/按钮/关面板 0ms 立即生效；连续拖动滑块时每 40ms 顺滑实时刷新，绝不吞掉最后一次改动，并在完成后自动重预热相邻章节
    private func scheduleRepaginate(immediate: Bool) {
        paginateTask?.cancel()
        guard !currentRawContent.isEmpty else { return }
        let raw = currentRawContent
        let chapIdx = displayedChapterIndex
        let title = chapters.indices.contains(chapIdx) ? chapters[chapIdx].title : book.name
        let chapUrl = chapters.indices.contains(chapIdx) ? chapters[chapIdx].url : ""
        let sig = effectiveLayoutSignature
        let anchorCharPos = pages.indices.contains(currentPageIndex) ? pages[currentPageIndex].charRange.location : 0
        let now = Date()
        let elapsedMs = now.timeIntervalSince(lastRepaginateAt) * 1000.0
        let waitMs: UInt64 = (immediate || elapsedMs >= 45) ? 0 : 35

        paginateTask = Task {
            if waitMs > 0 {
                try? await Task.sleep(nanoseconds: waitMs * 1_000_000)
                if Task.isCancelled { return }
            }
            let (purified, newPages) = await computePurifiedAndPages(rawText: raw, chapterTitle: title)
            if Task.isCancelled { return }
            await MainActor.run {
                guard self.displayedChapterIndex == chapIdx else { return }
                self.lastRepaginateAt = Date()
                self.currentPurifiedContent = purified
                self.pages = newPages
                if !chapUrl.isEmpty {
                    let key = ChapterPrefetchKey(
                        bookUrl: self.book.bookUrl,
                        chapterUrl: chapUrl,
                        chapterTitle: title,
                        layoutSignature: sig
                    )
                    self.prefetchedChapterCache.set(
                        PrefetchedChapterEntry(raw: raw, purified: purified, pages: newPages),
                        forKey: key
                    )
                }
                if anchorCharPos > 0, let matched = newPages.firstIndex(where: { NSLocationInRange(anchorCharPos, $0.charRange) }) {
                    self.currentPageIndex = matched
                } else {
                    self.currentPageIndex = min(max(self.currentPageIndex, 0), max(newPages.count - 1, 0))
                }
                self.refreshAdjacentChapterSlices(for: chapIdx)
                self.prefetchNextChapter(after: chapIdx, delayMs: 180)
            }
        }
    }

    /// 后台静默多章预加载 + 预排版（降为 .utility 优先级 + 翻页动画结束后再启动 + 手势期间自动让步，绝不抢占主线程与 CoreText 锁）
    private func prefetchNextChapter(after index: Int, delayMs: UInt64 = 450) {
        prefetchTask?.cancel()
        let aheadCount = max(1, min(settings.preloadChapterCount, 5))
        var targetIndices: [Int] = []
        for step in 1...aheadCount {
            let idx = index + step
            if chapters.indices.contains(idx) { targetIndices.append(idx) }
        }
        if index - 1 >= 0 && chapters.indices.contains(index - 1) {
            targetIndices.append(index - 1)
        }
        guard !targetIndices.isEmpty else { return }

        let sig = effectiveLayoutSignature
        let totalChaptersCount = chapters.count
        let snapshotChapters = targetIndices.map { (index: $0, chapter: chapters[$0], nextUrl: chapters.indices.contains($0 + 1) ? chapters[$0 + 1].url : nil) }
        let container = modelContext.container
        let isLocal = book.isLocal
        let localURL = book.localFileURL
        let localExt = book.localExtension
        let charset = book.charset
        let bookUrl = book.bookUrl
        let source = bookSource
        let rules = replaceRules.map { $0.toSnapshot() }
        let bookName = book.name
        let bookOrigin = book.origin
        let useReplace = book.useReplaceRule
        let convertMode = settings.chineseConvertMode
        let config = ReaderTypographySnapshot(from: settings, resolvedTheme: activeResolvedTheme)
        let size = viewportSize
        let tracker = transitionTracker

        prefetchTask = Task.detached(priority: .utility) {
            if delayMs > 0 {
                try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
                if Task.isCancelled { return }
            }

            let chapterActor = ChapterStoreActor(modelContainer: container)
            for target in snapshotChapters {
                if Task.isCancelled { break }
                let targetKey = ChapterPrefetchKey(
                    bookUrl: bookUrl,
                    chapterUrl: target.chapter.url,
                    chapterTitle: target.chapter.title,
                    layoutSignature: sig
                )
                let rawKey = "\(bookUrl)|\(target.chapter.url)"
                let (cachedEntry, cachedRaw) = await MainActor.run {
                    (self.prefetchedChapterCache.get(targetKey), self.rawChapterCache.get(rawKey))
                }
                if let cachedEntry, !cachedEntry.pages.isEmpty {
                    await MainActor.run {
                        guard self.effectiveLayoutSignature == sig else { return }
                        if target.index == self.displayedChapterIndex + 1, self.nextChapterSlice?.chapterIndex != target.index {
                            self.nextChapterSlice = ReaderChapterSlice(
                                chapterIndex: target.index,
                                chapterTitle: target.chapter.title,
                                totalChapters: totalChaptersCount,
                                pages: cachedEntry.pages
                            )
                        } else if target.index == self.displayedChapterIndex - 1, self.previousChapterSlice?.chapterIndex != target.index {
                            self.previousChapterSlice = ReaderChapterSlice(
                                chapterIndex: target.index,
                                chapterTitle: target.chapter.title,
                                totalChapters: totalChaptersCount,
                                pages: cachedEntry.pages
                            )
                        }
                    }
                    continue
                }

                // 若用户当前正在手指拖拽或翻页动画进行中，主动让步避让，绝不与主线程抢占 CPU 与 CoreText 锁
                while await MainActor.run(body: { tracker.isActive }) {
                    try? await Task.sleep(nanoseconds: 160_000_000)
                    if Task.isCancelled { return }
                }

                let rawText: String?
                if let cachedRaw, !cachedRaw.isEmpty, !CharsetDecoder.looksCorrupted(cachedRaw) {
                    rawText = cachedRaw
                } else if isLocal {
                    rawText = try? LocalBookImporter.loadLocalChapterContent(
                        localFileURL: localURL,
                        localExtension: localExt,
                        charset: charset,
                        chapter: target.chapter
                    )
                } else {
                    if let cached = await chapterActor.fetchCachedContent(
                        bookUrl: bookUrl,
                        chapterIndex: target.index,
                        expectedUrl: target.chapter.url,
                        expectedTitle: target.chapter.title
                    ), !cached.isEmpty {
                        rawText = cached
                    } else if let source {
                        do {
                            let fetched = try await WebBookService.shared.fetchChapterContent(
                                chapterUrl: target.chapter.url,
                                baseUrl: target.chapter.baseUrl,
                                source: source,
                                nextChapterUrl: target.nextUrl
                            )
                            await chapterActor.saveCachedContent(
                                bookUrl: bookUrl,
                                chapterIndex: target.index,
                                chapterUrl: target.chapter.url,
                                chapterTitle: target.chapter.title,
                                content: fetched
                            )
                            rawText = fetched
                        } catch {
                            AppLogger.reader.debug("后台预加载第 \(target.index) 章失败（已忽略）: \(error.localizedDescription, privacy: .public)")
                            rawText = nil
                        }
                    } else {
                        rawText = nil
                    }
                }

                guard !Task.isCancelled, let rawText, !rawText.isEmpty, !CharsetDecoder.looksCorrupted(rawText) else {
                    continue
                }

                while await MainActor.run(body: { tracker.isActive }) {
                    try? await Task.sleep(nanoseconds: 160_000_000)
                    if Task.isCancelled { return }
                }

                let purifiedBody = ContentPurifier.purify(
                    rawText, bookName: bookName, bookOrigin: bookOrigin,
                    rules: rules, isTitle: false, useReplaceRule: useReplace, chineseConvertMode: convertMode
                )
                let purifiedTitle = ContentPurifier.purify(
                    target.chapter.title, bookName: bookName, bookOrigin: bookOrigin,
                    rules: rules, isTitle: true, useReplaceRule: useReplace, chineseConvertMode: convertMode
                )
                let prePages = ReaderPaginator.paginate(
                    chapterTitle: purifiedTitle, bodyText: purifiedBody, viewportSize: size, config: config
                )

                guard !Task.isCancelled, !prePages.isEmpty else { continue }
                await MainActor.run {
                    self.rawChapterCache.set(rawText, forKey: rawKey)
                    self.prefetchedChapterCache.set(
                        PrefetchedChapterEntry(raw: rawText, purified: purifiedBody, pages: prePages),
                        forKey: targetKey
                    )
                    if self.chapters.indices.contains(target.index) && self.chapters[target.index].url == target.chapter.url {
                        self.chapters[target.index].isDownloaded = true
                    }
                    // 若刚预排版好的正好是当前阅读章的下一章或上一章，立即挂入连续页流以触发空闲期页面预渲染
                    if self.effectiveLayoutSignature == sig {
                        if target.index == self.displayedChapterIndex + 1 {
                            self.nextChapterSlice = ReaderChapterSlice(
                                chapterIndex: target.index,
                                chapterTitle: target.chapter.title,
                                totalChapters: totalChaptersCount,
                                pages: prePages
                            )
                        } else if target.index == self.displayedChapterIndex - 1 {
                            self.previousChapterSlice = ReaderChapterSlice(
                                chapterIndex: target.index,
                                chapterTitle: target.chapter.title,
                                totalChapters: totalChaptersCount,
                                pages: prePages
                            )
                        }
                    }
                }
            }
        }
    }

    private func applyBrightness(for theme: ReaderTheme) {
        guard !settings.followSystemBrightness else { return }
        UIScreen.main.brightness = CGFloat(theme.isDark ? settings.nightCustomBrightness : settings.customBrightness)
    }

    private func startOfflineCache(source: LegadoBookSource, count: Int?) {
        let started = BookCacheManager.shared.downloadChapters(
            bookUrl: book.bookUrl,
            bookName: book.name,
            chapters: chapters,
            source: source,
            fromIndex: currentChapterIndex,
            count: count,
            modelContainer: modelContext.container
        )
        if !started {
            showToast("已开启「仅 Wi-Fi 缓存」，当前非 Wi-Fi 网络已暂停下载")
        } else {
            let label = count.map { "后续 \($0) 章" } ?? "全书剩余章节"
            showToast("已开始后台缓存\(label)")
        }
    }

    private func saveHighlightQuote(_ quote: String) {
        let trimmed = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let pos = pages.indices.contains(currentPageIndex) ? pages[currentPageIndex].charRange.location : 0
        modelContext.insert(BookmarkRecord(
            bookUrl: book.bookUrl,
            bookName: book.name,
            bookAuthor: book.author,
            chapterIndex: currentChapterIndex,
            chapterTitle: currentChapter?.title ?? "第 \(currentChapterIndex + 1) 章",
            chapterPos: pos,
            quoteText: String(trimmed.prefix(160)),
            note: "阅读划线摘录"
        ))
        do {
            try modelContext.save()
            showToast("已划线并存入书签笔记")
        } catch {
            AppLogger.storage.error("保存划线笔记失败: \(error.localizedDescription, privacy: .public)")
            showToast("保存失败：\(error.localizedDescription)")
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

    /// 防抖后台落盘阅读进度（合并切章与翻页重复触发，800ms 后在后台 @ModelActor 执行 SQLite 写入，翻页动画期间零磁盘 I/O）
    private func scheduleProgressPersistence(clearUnreadBadge: Bool) {
        guard !chapters.isEmpty, chapters.indices.contains(displayedChapterIndex) else { return }
        progressSaveTask?.cancel()
        let bookUrl = book.bookUrl
        let targetIndex = displayedChapterIndex
        let targetTitle = chapters[targetIndex].title
        let targetPos = pages.indices.contains(currentPageIndex) ? pages[currentPageIndex].charRange.location : 0
        let container = modelContext.container

        progressSaveTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            let actor = ChapterStoreActor(modelContainer: container)
            await actor.persistBookProgress(
                bookUrl: bookUrl,
                chapterIndex: targetIndex,
                chapterTitle: targetTitle,
                chapterPos: targetPos,
                clearUnreadBadge: clearUnreadBadge
            )
        }
    }

    /// 退出阅读器、退后台或换源前立即把最新进度同步到主线程 Book 模型并落盘一次，确保书架立即可见且绝不丢进度
    private func flushReadingProgressImmediately() {
        progressSaveTask?.cancel()
        progressSaveTask = nil
        guard !chapters.isEmpty, chapters.indices.contains(displayedChapterIndex) else { return }
        let targetPos = pages.indices.contains(currentPageIndex) ? pages[currentPageIndex].charRange.location : 0
        let targetTitle = chapters[displayedChapterIndex].title
        book.durChapterIndex = displayedChapterIndex
        book.durChapterTitle = targetTitle
        book.durChapterPos = targetPos
        book.durChapterTime = Date()
        book.lastCheckCount = 0
        do {
            try modelContext.save()
        } catch {
            AppLogger.storage.error("立即保存阅读进度失败: \(error.localizedDescription, privacy: .public)")
        }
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
        do {
            try modelContext.save()
            bookmarkNote = ""
            showToast("已添加书签")
        } catch {
            AppLogger.storage.error("保存书签失败: \(error.localizedDescription, privacy: .public)")
            showToast("书签保存失败：\(error.localizedDescription)")
        }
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
            } else {
                tts.stop()
                showToast("已朗读至全书末尾")
            }
        }
        tts.onNextChapterRequested = { goNextChapter() }
        tts.onPreviousChapterRequested = { goPreviousChapter() }
    }

    /// 听读同步自动翻页：当朗读推进到后续页面时自动翻至高亮所在页
    private func syncPageToTTSParagraph(_ spoken: String) {
        guard tts.isSpeaking, settings.pageTurnMode != .scroll, !pages.isEmpty else { return }
        let trimmed = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        let needle = String(trimmed.prefix(24))
        if let hitIdx = pages.firstIndex(where: { $0.attributedText.string.contains(needle) }),
           hitIdx != currentPageIndex {
            currentPageIndex = hitIdx
        }
    }

    private func cycleTTSSpeed() {
        let presets: [Float] = [0.50, 0.625, 0.75, 0.875, 1.00]
        if let next = presets.first(where: { $0 > settings.ttsRate + 0.02 }) {
            settings.ttsRate = next
        } else {
            settings.ttsRate = presets[0]
        }
        showToast(String(format: "听书倍速 %.2fx（下一句生效）", settings.ttsRate * 2))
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
