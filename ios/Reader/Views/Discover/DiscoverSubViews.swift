import SwiftUI
import SwiftData

/// 聚合搜索多书源选择弹窗（从 DiscoverView 模块化拆分，统一 Apple Books 弹窗视觉）
struct SearchSourcePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let group: AggregatedSearchBook
    let onSelect: (SearchBookItem) -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                NeutralPageBackground()

                List(group.sources) { item in
                    Button { onSelect(item) } label: {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                            HStack {
                                Text(item.originName)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("\(item.respondTimeMs)ms")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Text("\(item.name) · \(item.author)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let latest = item.latestChapterTitle, !latest.isEmpty {
                                Text("最新：\(latest)")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .accessibilityLabel("\(item.originName)，响应 \(item.respondTimeMs) 毫秒")
                }
                .appleBooksListSurface()
            }
            .navigationTitle("选择书源（\(group.sourceCount) 个）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
        .appleBooksSheetStyle()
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
                            HStack(spacing: DesignTokens.Spacing.md) {
                                BookCoverView(coverUrl: item.coverUrl, title: item.name, author: item.author, cornerRadius: DesignTokens.CornerRadius.cover)
                                    .frame(width: 58, height: 80)
                                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                                    Text(item.name).font(.headline).foregroundStyle(.primary).lineLimit(1)
                                    Text(item.author).font(.caption).foregroundStyle(.secondary)
                                    if let intro = item.intro {
                                        Text(intro).font(.caption2).foregroundStyle(.tertiary).lineLimit(2)
                                    }
                                }
                                Spacer()
                            }
                            .contentSurfaceCard(cornerRadius: DesignTokens.CornerRadius.card, padding: DesignTokens.Spacing.md)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(item.name)，作者 \(item.author)")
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
                .padding(DesignTokens.Spacing.lg)
            }
        }
        .navigationTitle("\(source.bookSourceName) · \(kind.title)")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadPage() }
        .sheet(item: $selectedItem) { item in
            NavigationStack { BookDetailView(book: item.toBook()) }
                .appleBooksSheetStyle()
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
            AppLogger.network.error("发现频道拉取失败: \(error.localizedDescription, privacy: .public)")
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
        ZStack {
            NeutralPageBackground()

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
            .appleBooksListSurface()
        }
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
            AppLogger.network.error("RSS 订阅拉取失败: \(error.localizedDescription, privacy: .public)")
            errorMsg = "拉取失败：\(error.localizedDescription)"
        }
    }
}

struct RssArticleDetailView: View {
    let article: RssArticleItem

    var body: some View {
        ZStack {
            NeutralPageBackground()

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
                .padding(DesignTokens.Spacing.xl)
            }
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
