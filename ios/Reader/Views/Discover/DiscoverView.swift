import SwiftUI
import SwiftData

/// 发现与多源并发聚合搜书界面（对齐安卓开源阅读 发现 + 并发搜索）
struct DiscoverView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BookSourceRecord.customOrder) private var sourceRecords: [BookSourceRecord]

    @State private var settings = AppSettings.shared
    @State private var keyword: String = ""
    @State private var isSearching: Bool = false
    @State private var searchProgress: (done: Int, total: Int) = (0, 0)
    @State private var aggregatedResults: [AggregatedSearchBook] = []
    @State private var searchTask: Task<Void, Never>? = nil

    @State private var selectedSearchItem: SearchBookItem? = nil
    @State private var selectedExplore: (source: LegadoBookSource, kind: ExploreKind)? = nil
    @State private var expandedSourceUrls: Set<String> = []

    private var enabledSources: [LegadoBookSource] {
        sourceRecords.filter(\.enabled).compactMap { $0.toLegadoSource() }
    }

    private var exploreSources: [LegadoBookSource] {
        sourceRecords.filter { $0.enabled && $0.enabledExplore && $0.hasExplore }.compactMap { $0.toLegadoSource() }
    }

    var body: some View {
        ZStack {
            LiquidAmbientBackground()

            VStack(spacing: 0) {
                searchBarView
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)

                if isSearching || !aggregatedResults.isEmpty {
                    searchResultsView
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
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
        }
        .navigationTitle("发现")
        .navigationBarTitleDisplayMode(.large)
        .sheet(item: $selectedSearchItem) { item in
            NavigationStack {
                BookDetailView(book: item.toBook())
            }
        }
        .navigationDestination(isPresented: Binding(
            get: { selectedExplore != nil },
            set: { if !$0 { selectedExplore = nil } }
        )) {
            if let exp = selectedExplore {
                ExploreFeedView(source: exp.source, kind: exp.kind)
            }
        }
    }

    // MARK: - Liquid Glass 悬浮搜索栏

    private var searchBarView: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField("多源并发搜索书名或作者…", text: $keyword)
                .submitLabel(.search)
                .onSubmit { startSearch() }

            if !keyword.isEmpty {
                Button {
                    cancelSearch()
                    keyword = ""
                    aggregatedResults = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }

            if isSearching {
                Button("停止") { cancelSearch() }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
            } else if !keyword.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("搜索") { startSearch() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .liquidGlassCard(cornerRadius: 20, padding: 0)
    }

    // MARK: - 搜索历史

    private var searchHistorySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("搜索历史")
                    .font(.headline)
                Spacer()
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
                                .padding(.vertical, 6)
                                .liquidGlassCapsule()
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - 发现 / 书海目录

    private var exploreDirectorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("发现频道")
                    .font(.headline)
                Spacer()
                Text("共 \(exploreSources.count) 个发现源")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if exploreSources.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.title)
                        .foregroundStyle(Color.accentColor)
                    Text("暂无可用发现源")
                        .font(.subheadline.weight(.semibold))
                    Text("请先在「书源」页面导入 Legado 书源，带 exploreUrl 的书源会自动显示在此处。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .liquidGlassCard(cornerRadius: 22, padding: 24)
            } else {
                ForEach(exploreSources) { src in
                    let isExpanded = expandedSourceUrls.contains(src.bookSourceUrl)
                    let kinds = src.parseExploreKinds()
                    VStack(alignment: .leading, spacing: 10) {
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                if isExpanded {
                                    expandedSourceUrls.remove(src.bookSourceUrl)
                                } else {
                                    expandedSourceUrls.insert(src.bookSourceUrl)
                                }
                            }
                        } label: {
                            HStack {
                                Text(src.bookSourceName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("\(kinds.count) 项")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)

                        if isExpanded {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 8)], spacing: 8) {
                                ForEach(kinds) { kind in
                                    Button {
                                        if kind.url != nil {
                                            selectedExplore = (src, kind)
                                        }
                                    } label: {
                                        Text(kind.title)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(kind.url == nil ? .secondary : .primary)
                                            .lineLimit(1)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 7)
                                            .padding(.horizontal, 8)
                                            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(kind.url == nil)
                                }
                            }
                        }
                    }
                    .liquidGlassCard(cornerRadius: 20, padding: 14)
                }
            }
        }
    }

    // MARK: - 实时聚合搜索结果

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
                .padding(.bottom, 8)
            }

            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(aggregatedResults) { group in
                        Button {
                            selectedSearchItem = group.primary
                        } label: {
                            HStack(spacing: 14) {
                                BookCoverView(
                                    coverUrl: group.primary.coverUrl,
                                    title: group.primary.name,
                                    author: group.primary.author,
                                    cornerRadius: 10
                                )
                                .frame(width: 60, height: 84)

                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(group.primary.name)
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text("\(group.sourceCount) 源")
                                            .font(.caption2.bold())
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Color.accentColor.gradient, in: Capsule())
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
                            .liquidGlassCard(cornerRadius: 20, padding: 12)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
    }

    // MARK: - 搜索调度

    private func startSearch() {
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        cancelSearch()
        settings.addSearchHistory(q)

        let sources = enabledSources
        aggregatedResults = []
        isSearching = true
        searchProgress = (0, sources.count)

        searchTask = Task {
            await WebBookService.shared.searchBooks(
                keyword: q,
                sources: sources,
                maxConcurrent: 8,
                onResult: { items in
                    Task { @MainActor in
                        mergeSearchItems(items, query: q)
                    }
                },
                onProgress: { done, total in
                    Task { @MainActor in
                        searchProgress = (done, total)
                    }
                }
            )
            await MainActor.run {
                isSearching = false
            }
        }
    }

    private func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        isSearching = false
    }

    @MainActor
    private func mergeSearchItems(_ items: [SearchBookItem], query: String) {
        for item in items {
            let normName = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let normAuthor = item.author.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let idx = aggregatedResults.firstIndex(where: { $0.normalizedName == normName && ($0.normalizedAuthor == normAuthor || $0.normalizedAuthor.isEmpty || normAuthor.isEmpty) }) {
                aggregatedResults[idx].merge(item)
            } else {
                aggregatedResults.append(AggregatedSearchBook(
                    normalizedName: normName,
                    normalizedAuthor: normAuthor,
                    primary: item,
                    sources: [item]
                ))
            }
        }
        let lowerQ = query.lowercased()
        aggregatedResults.sort { a, b in
            let aExact = a.normalizedName == lowerQ
            let bExact = b.normalizedName == lowerQ
            if aExact != bExact { return aExact }
            if a.sourceCount != b.sourceCount { return a.sourceCount > b.sourceCount }
            return a.primary.name < b.primary.name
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
            LiquidAmbientBackground()
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(items) { item in
                        Button {
                            selectedItem = item
                        } label: {
                            HStack(spacing: 12) {
                                BookCoverView(coverUrl: item.coverUrl, title: item.name, author: item.author, cornerRadius: 10)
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
                            .liquidGlassCard(cornerRadius: 18, padding: 12)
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
                        .font(.subheadline.weight(.medium))
                        .padding(.vertical, 10)
                        .padding(.horizontal, 20)
                        .liquidGlassCapsule()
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
