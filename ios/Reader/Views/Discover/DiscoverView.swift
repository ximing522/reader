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
        .background(NeutralPageBackground())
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
            .contentMargins(.bottom, 28, for: .scrollContent)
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
                        .accessibilityLabel("搜索历史 \(term)")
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

                                    HStack(spacing: 6) {
                                        Text("\(group.primary.author) · \(group.primary.originName)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        if let wc = group.primary.wordCount, !wc.isEmpty {
                                            Text(wc)
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1)
                                                .background(Color(.tertiarySystemFill), in: Capsule())
                                        }
                                    }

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
                        .accessibilityLabel("\(group.primary.name)，作者 \(group.primary.author)，共 \(group.sourceCount) 个书源")
                    }

                    // 相似推荐（基于当前结果作者/分类一键延伸探索）
                    let relatedTerms = relatedRecommendationTerms
                    if !relatedTerms.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("相似推荐")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(relatedTerms, id: \.self) { term in
                                        Button {
                                            keyword = term
                                            startSearch()
                                        } label: {
                                            Text(term)
                                                .font(.caption.weight(.medium))
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 6)
                                                .liquidGlassCapsule(variant: .regular)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        .padding(.top, 8)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 36)
            }
            .contentMargins(.bottom, 24, for: .scrollContent)
        }
    }

    private var relatedRecommendationTerms: [String] {
        var terms: [String] = []
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for g in aggregatedResults.prefix(12) {
            let author = g.primary.author.trimmingCharacters(in: .whitespacesAndNewlines)
            if !author.isEmpty && author != "未知作者" && author.lowercased() != q && !terms.contains(author) {
                terms.append(author)
            }
            if let kind = g.primary.kind {
                for tag in kind.split(whereSeparator: { ",，/ ".contains($0) }) {
                    let t = tag.trimmingCharacters(in: .whitespacesAndNewlines)
                    if t.count >= 2 && t.count <= 6 && t.lowercased() != q && !terms.contains(t) {
                        terms.append(t)
                    }
                }
            }
            if terms.count >= 8 { break }
        }
        return terms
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
                .appleBooksListSurface()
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

/// 聚合搜索多书源选择、发现频道与 RSS 详情视图已拆分至 DiscoverSubViews.swift
