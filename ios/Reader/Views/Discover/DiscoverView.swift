import SwiftUI
import SwiftData

/// 发现、多源并发搜书与 RSS 订阅界面（全异步后台加载发现源，点击展开时按需解析 exploreUrl，千条书源零卡顿）
struct DiscoverView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \RssSourceRecord.lastUpdateTime, order: .reverse) private var rssSources: [RssSourceRecord]

    @State private var settings = AppSettings.shared
    @State private var activeMode: Int = 0 // 0: 搜书与发现, 1: RSS 订阅
    @State private var keyword: String = ""
    @State private var exploreFilter: String = ""

    @State private var exploreSummaries: [BookSourceSummary] = []
    @State private var expandedKindsCache: [String: (source: LegadoBookSource, kinds: [ExploreKind])] = [:]
    @State private var expandedSourceUrls: Set<String> = []
    @State private var exploreVisibleLimit: Int = 60

    @State private var isSearching: Bool = false
    @State private var searchProgress: (done: Int, total: Int) = (0, 0)
    @State private var aggregatedResults: [AggregatedSearchBook] = []
    @State private var searchTask: Task<Void, Never>? = nil

    @State private var selectedGroupForPicker: AggregatedSearchBook? = nil
    @State private var selectedSearchItem: SearchBookItem? = nil
    @State private var selectedExplore: (source: LegadoBookSource, kind: ExploreKind)? = nil

    @State private var showAddRssSheet: Bool = false
    @State private var newRssName: String = ""
    @State private var newRssUrl: String = ""

    var body: some View {
        ZStack {
            NeutralPageBackground()

            VStack(spacing: 0) {
                Picker("发现模块", selection: $activeMode) {
                    Text("搜书与发现").tag(0)
                    Text("RSS 订阅 (\(rssSources.count))").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                if activeMode == 0 {
                    bookDiscoverContent
                } else {
                    rssSubscriptionContent
                }
            }
        }
        .navigationTitle("发现")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $keyword, prompt: activeMode == 0 ? "多源并发搜索书名或作者" : "筛选订阅源名称")
        .onSubmit(of: .search) {
            if activeMode == 0 { startSearch() }
        }
        .task {
            await loadExploreSummaries()
        }
        .onChange(of: exploreFilter) { _, _ in
            Task { await loadExploreSummaries() }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if activeMode == 0 {
                    HStack(spacing: 10) {
                        if isSearching {
                            Button("停止", role: .destructive) { cancelSearch() }
                        }
                        Menu {
                            Toggle("精准搜索（仅匹配含关键词书名/作者）", isOn: $settings.exactSearchOnly)
                            if !aggregatedResults.isEmpty {
                                Button("清空当前搜索结果") {
                                    cancelSearch()
                                    aggregatedResults = []
                                    keyword = ""
                                }
                            }
                        } label: {
                            Image(systemName: "line.3.horizontal.decrease.circle")
                        }
                    }
                } else {
                    Button { showAddRssSheet = true } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("添加 RSS 订阅源")
                }
            }
        }
        .sheet(item: $selectedSearchItem) { item in
            NavigationStack { BookDetailView(book: item.toBook()) }
                .appleBooksSheetStyle()
        }
        .sheet(item: $selectedGroupForPicker) { group in
            SearchSourcePickerSheet(group: group) { chosen in
                selectedGroupForPicker = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    selectedSearchItem = chosen
                }
            }
            .appleBooksSheetStyle()
        }
        .navigationDestination(isPresented: Binding(
            get: { selectedExplore != nil },
            set: { if !$0 { selectedExplore = nil } }
        )) {
            if let exp = selectedExplore {
                ExploreFeedView(source: exp.source, kind: exp.kind)
            }
        }
        .alert("添加 RSS 订阅源", isPresented: $showAddRssSheet) {
            TextField("订阅名称（如：少数派）", text: $newRssName)
            TextField("RSS / Atom 链接 (https://...)", text: $newRssUrl)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {
                newRssName = ""
                newRssUrl = ""
            }
            Button("添加") {
                let url = newRssUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = newRssName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !url.isEmpty else { return }
                modelContext.insert(RssSourceRecord(sourceUrl: url, sourceName: name.isEmpty ? url : name))
                try? modelContext.save()
                newRssName = ""
                newRssUrl = ""
            }
        }
    }

    // MARK: - 搜书与书源发现

    @ViewBuilder
    private var bookDiscoverContent: some View {
        if isSearching || !aggregatedResults.isEmpty {
            searchResultsView
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !settings.searchHistory.isEmpty {
                        searchHistorySection
                    }
                    exploreDirectorySection
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
    }

    private var searchHistorySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HIGSectionHeader(title: "搜索历史")
                Button("清空") { settings.clearSearchHistory() }
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(settings.searchHistory, id: \.self) { term in
                        Button {
                            keyword = term
                            startSearch()
                        } label: {
                            Text(term)
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .liquidGlassCapsule(variant: .regular)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var exploreDirectorySection: some View {
        let visibleSlice = Array(exploreSummaries.prefix(exploreVisibleLimit))
        return VStack(alignment: .leading, spacing: 12) {
            HIGSectionHeader(title: "发现频道", trailing: "共 \(exploreSummaries.count) 个发现源")

            if exploreSummaries.count > 6 || !exploreFilter.isEmpty {
                TextField("过滤发现书源名称…", text: $exploreFilter)
                    .textFieldStyle(.roundedBorder)
            }

            if visibleSlice.isEmpty {
                ContentUnavailableView(
                    "暂无可用发现源",
                    systemImage: "safari",
                    description: Text("请先在「书源」导入 Legado 书源，带 exploreUrl 的书源会自动展示在此处。")
                )
                .contentSurfaceCard(cornerRadius: 20, padding: 16)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(visibleSlice) { summary in
                        let isExpanded = expandedSourceUrls.contains(summary.bookSourceUrl)
                        let cached = expandedKindsCache[summary.bookSourceUrl]
                        VStack(alignment: .leading, spacing: 10) {
                            Button {
                                toggleExploreExpand(summary: summary)
                            } label: {
                                HStack {
                                    Text(summary.bookSourceName)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if let cached {
                                        Text("\(cached.kinds.count) 项")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)

                            if isExpanded {
                                if let cached {
                                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                                        ForEach(cached.kinds) { kind in
                                            Button {
                                                if kind.url != nil {
                                                    selectedExplore = (cached.source, kind)
                                                }
                                            } label: {
                                                Text(kind.title)
                                                    .font(.caption.weight(.medium))
                                                    .foregroundStyle(kind.url == nil ? .secondary : .primary)
                                                    .lineLimit(1)
                                                    .frame(maxWidth: .infinity)
                                                    .padding(.vertical, 8)
                                                    .padding(.horizontal, 8)
                                                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(kind.url == nil)
                                        }
                                    }
                                } else {
                                    ProgressView().scaleEffect(0.8)
                                }
                            }
                        }
                        .contentSurfaceCard(cornerRadius: 20, padding: 14)
                    }

                    if exploreSummaries.count > exploreVisibleLimit {
                        Button("显示更多发现源（\(exploreVisibleLimit) / \(exploreSummaries.count)）") {
                            exploreVisibleLimit += 60
                        }
                        .font(.footnote.weight(.medium))
                        .padding(.vertical, 10)
                    }
                }
            }
        }
    }

    private var searchResultsView: some View {
        VStack(spacing: 0) {
            if isSearching {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.8)
                    Text("并发搜书中：\(searchProgress.done)/\(searchProgress.total) 书源，已聚合 \(aggregatedResults.count) 本")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
            }

            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(aggregatedResults) { group in
                        Button {
                            if group.sourceCount > 1 {
                                selectedGroupForPicker = group
                            } else {
                                selectedSearchItem = group.primary
                            }
                        } label: {
                            HStack(spacing: 14) {
                                BookCoverView(
                                    coverUrl: group.primary.coverUrl,
                                    title: group.primary.name,
                                    author: group.primary.author,
                                    cornerRadius: 8
                                )
                                .frame(width: 58, height: 82)

                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(group.primary.name)
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text("\(group.sourceCount) 源")
                                            .font(.caption2.bold().monospacedDigit())
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Color.accentColor, in: Capsule())
                                    }

                                    Text("\(group.primary.author) · \(group.primary.originName)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)

                                    if let latest = group.primary.latestChapterTitle, !latest.isEmpty {
                                        Text("最新：\(latest)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }

                                    if let intro = group.primary.intro, !intro.isEmpty {
                                        Text(intro)
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(2)
                                    }
                                }
                            }
                            .contentSurfaceCard(cornerRadius: 20, padding: 12)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
    }

    // MARK: - RSS 订阅模块

    private var rssSubscriptionContent: some View {
        let filteredRss = rssSources.filter {
            let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            return q.isEmpty || $0.sourceName.localizedCaseInsensitiveContains(q) || $0.sourceUrl.localizedCaseInsensitiveContains(q)
        }
        return Group {
            if filteredRss.isEmpty {
                ContentUnavailableView(
                    "暂无 RSS 订阅源",
                    systemImage: "dot.radiowaves.up.forward",
                    description: Text("点击右上角 + 添加标准 RSS 2.0 / Atom 订阅链接。")
                )
            } else {
                List {
                    ForEach(filteredRss) { rss in
                        NavigationLink {
                            RssFeedListView(source: rss)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(rss.sourceName).font(.headline)
                                Text(rss.sourceUrl).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .onDelete { offsets in
                        for idx in offsets { modelContext.delete(filteredRss[idx]) }
                        try? modelContext.save()
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
    }

    // MARK: - 后台异步发现与搜索

    private func loadExploreSummaries() async {
        let actor = BookSourceStoreActor.shared(for: modelContext.container)
        let list = await actor.fetchExploreSourceSummaries(filter: exploreFilter)
        await MainActor.run {
            self.exploreSummaries = list
        }
    }

    private func toggleExploreExpand(summary: BookSourceSummary) {
        let url = summary.bookSourceUrl
        if expandedSourceUrls.contains(url) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                expandedSourceUrls.remove(url)
            }
            return
        }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            expandedSourceUrls.insert(url)
        }
        if expandedKindsCache[url] == nil {
            let actor = BookSourceStoreActor.shared(for: modelContext.container)
            Task.detached {
                guard let full = await actor.fetchFullSource(url: url) else { return }
                let kinds = full.parseExploreKinds()
                await MainActor.run {
                    self.expandedKindsCache[url] = (full, kinds)
                }
            }
        }
    }

    private func startSearch() {
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        cancelSearch()
        settings.addSearchHistory(q)

        let exact = settings.exactSearchOnly
        let container = modelContext.container
        aggregatedResults = []
        isSearching = true
        searchProgress = (0, 0)

        let aggregator = SearchResultAggregator(query: q)

        searchTask = Task {
            let actor = BookSourceStoreActor.shared(for: container)
            let sources = await actor.fetchEnabledFullSources()
            await MainActor.run { searchProgress = (0, sources.count) }

            // 后台 250ms 节流刷新 UI，避免数百书源并发回调频繁刷主线程导致滚动掉帧
            let flushTask = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    guard !Task.isCancelled else { break }
                    if let snapshot = await aggregator.consumeIfDirty() {
                        await MainActor.run {
                            self.aggregatedResults = snapshot.results
                            self.searchProgress = snapshot.progress
                        }
                    }
                }
            }

            await WebBookService.shared.searchBooks(
                keyword: q,
                sources: sources,
                maxConcurrent: 6,
                onResult: { items in
                    let filtered = exact ? items.filter {
                        $0.name.localizedCaseInsensitiveContains(q) || $0.author.localizedCaseInsensitiveContains(q)
                    } : items
                    guard !filtered.isEmpty else { return }
                    Task { await aggregator.merge(filtered) }
                },
                onProgress: { done, total in
                    Task { await aggregator.setProgress(done: done, total: total) }
                }
            )

            flushTask.cancel()
            let finalSnapshot = await aggregator.snapshot()
            await MainActor.run {
                self.aggregatedResults = finalSnapshot.results
                self.searchProgress = finalSnapshot.progress
                self.isSearching = false
            }
        }
    }

    private func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        isSearching = false
    }
}

/// 后台搜索结果聚合与排序 Actor（将高频去重与排序移出主线程，配合 250ms 节流推送保证搜索列表 120fps 丝滑）
private actor SearchResultAggregator {
    private let lowerQuery: String
    private var map: [String: AggregatedSearchBook] = [:]
    private var progress: (Int, Int) = (0, 0)
    private var dirty: Bool = false

    init(query: String) {
        self.lowerQuery = query.lowercased()
    }

    func merge(_ items: [SearchBookItem]) {
        for item in items {
            let normName = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let normAuthor = item.author.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let key = "\(normName)|\(normAuthor)"
            if var existing = map[key] {
                existing.merge(item)
                map[key] = existing
            } else if let sameNameKey = map.keys.first(where: { $0.hasPrefix("\(normName)|") && (normAuthor.isEmpty || $0.hasSuffix("|")) }),
                      var existing = map[sameNameKey] {
                existing.merge(item)
                map[sameNameKey] = existing
            } else {
                map[key] = AggregatedSearchBook(
                    normalizedName: normName,
                    normalizedAuthor: normAuthor,
                    primary: item,
                    sources: [item]
                )
            }
        }
        dirty = true
    }

    func setProgress(done: Int, total: Int) {
        progress = (done, total)
        dirty = true
    }

    func consumeIfDirty() -> (results: [AggregatedSearchBook], progress: (Int, Int))? {
        guard dirty else { return nil }
        dirty = false
        return snapshot()
    }

    func snapshot() -> (results: [AggregatedSearchBook], progress: (Int, Int)) {
        let sorted = map.values.sorted { a, b in
            let aExact = a.normalizedName == lowerQuery
            let bExact = b.normalizedName == lowerQuery
            if aExact != bExact { return aExact }
            if a.sourceCount != b.sourceCount { return a.sourceCount > b.sourceCount }
            return a.primary.name < b.primary.name
        }
        return (sorted, progress)
    }
}

/// 聚合搜索多书源选择弹窗
struct SearchSourcePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let group: AggregatedSearchBook
    let onSelect: (SearchBookItem) -> Void

    var body: some View {
        NavigationStack {
            List(group.sources) { item in
                Button { onSelect(item) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(item.originName).font(.headline).foregroundStyle(.primary)
                            Spacer()
                            Text("\(item.respondTimeMs)ms").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Text("\(item.name) · \(item.author)").font(.caption).foregroundStyle(.secondary)
                        if let latest = item.latestChapterTitle, !latest.isEmpty {
                            Text("最新：\(latest)").font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .navigationTitle("选择书源（\(group.sourceCount) 个）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
    }
}

/// 发现频道分页书籍列表页
struct ExploreFeedView: View {
    let source: LegadoBookSource
    let kind: ExploreKind

    @State private var items: [SearchBookItem] = []
    @State private var page: Int = 1
    @State private var isLoading: Bool = false
    @State private var errorMsg: String? = nil
    @State private var selectedItem: SearchBookItem? = nil

    var body: some View {
        ZStack {
            NeutralPageBackground()
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(items) { item in
                        Button { selectedItem = item } label: {
                            HStack(spacing: 12) {
                                BookCoverView(coverUrl: item.coverUrl, title: item.name, author: item.author, cornerRadius: 8)
                                    .frame(width: 58, height: 80)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.name).font(.headline).foregroundStyle(.primary).lineLimit(1)
                                    Text(item.author).font(.caption).foregroundStyle(.secondary)
                                    if let intro = item.intro {
                                        Text(intro).font(.caption2).foregroundStyle(.tertiary).lineLimit(2)
                                    }
                                }
                                Spacer()
                            }
                            .contentSurfaceCard(cornerRadius: 18, padding: 12)
                        }
                        .buttonStyle(.plain)
                    }

                    if isLoading {
                        ProgressView().padding()
                    } else if let errorMsg {
                        Text(errorMsg).font(.caption).foregroundStyle(.secondary).padding()
                    } else if !items.isEmpty {
                        Button("加载下一页") {
                            page += 1
                            Task { await loadPage() }
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.vertical, 10)
                        .padding(.horizontal, 22)
                        .liquidGlassCapsule(variant: .regular)
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("\(source.bookSourceName) · \(kind.title)")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadPage() }
        .sheet(item: $selectedItem) { item in
            NavigationStack { BookDetailView(book: item.toBook()) }
        }
    }

    private func loadPage() async {
        guard let url = kind.url else { return }
        isLoading = true
        errorMsg = nil
        defer { isLoading = false }
        do {
            let fetched = try await WebBookService.shared.exploreBooks(source: source, exploreUrl: url, page: page)
            let existingUrls = Set(items.map(\.bookUrl))
            let fresh = fetched.filter { !existingUrls.contains($0.bookUrl) }
            items.append(contentsOf: fresh)
            if items.isEmpty { errorMsg = "该频道暂无解析结果" }
        } catch {
            errorMsg = "加载失败：\(error.localizedDescription)"
        }
    }
}

/// RSS 订阅文章列表与阅读页
struct RssFeedListView: View {
    let source: RssSourceRecord
    @State private var articles: [RssArticleItem] = []
    @State private var isLoading: Bool = false
    @State private var errorMsg: String? = nil

    var body: some View {
        List {
            if isLoading && articles.isEmpty {
                HStack {
                    Spacer()
                    ProgressView("正在拉取订阅…")
                    Spacer()
                }
            } else if let errorMsg, articles.isEmpty {
                Text(errorMsg).foregroundStyle(.secondary)
            } else {
                ForEach(articles) { art in
                    NavigationLink {
                        RssArticleDetailView(article: art)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(art.title).font(.headline).lineLimit(2)
                            if !art.summary.isEmpty {
                                Text(art.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            if !art.pubDate.isEmpty {
                                Text(art.pubDate).font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(source.sourceName)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await loadFeed() }
        .task { await loadFeed() }
    }

    private func loadFeed() async {
        isLoading = true
        errorMsg = nil
        defer { isLoading = false }
        do {
            articles = try await RssFeedParser.fetchArticles(from: source.sourceUrl, sourceName: source.sourceName)
            if articles.isEmpty { errorMsg = "未解析到文章条目" }
        } catch {
            errorMsg = "拉取失败：\(error.localizedDescription)"
        }
    }
}

struct RssArticleDetailView: View {
    let article: RssArticleItem

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(article.title).font(.title2.weight(.bold))
                if !article.pubDate.isEmpty {
                    Text("\(article.sourceName) · \(article.pubDate)").font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                Text(article.summary.isEmpty ? "该条目仅提供外链，请点击右上角在浏览器中打开全文。" : article.summary)
                    .font(.body)
                    .lineSpacing(6)
            }
            .padding(20)
        }
        .navigationTitle("订阅阅读")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let url = URL(string: article.link), !article.link.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Link(destination: url) { Image(systemName: "safari") }
                        .accessibilityLabel("在 Safari 中打开原文")
                }
            }
        }
    }
}
