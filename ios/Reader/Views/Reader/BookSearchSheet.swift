import SwiftUI
import SwiftData

/// 书内全文搜索弹窗（全后台 ChapterStoreActor 执行检索，绝不阻塞主线程，统一 Apple Books 弹窗视觉）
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
            ZStack {
                NeutralPageBackground()

                List {
                    if isSearching {
                        HStack {
                            Spacer()
                            ProgressView("后台全文检索中…")
                            Spacer()
                        }
                    } else if hits.isEmpty && !query.isEmpty {
                        ContentUnavailableView(
                            "未找到匹配内容",
                            systemImage: "magnifyingglass",
                            description: Text("在线书籍仅检索已缓存章节，本地书籍支持全文检索")
                        )
                    } else {
                        ForEach(hits) { hit in
                            Button { onJumpToChapter(hit.chapterIndex) } label: {
                                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                                    Text(hit.chapterTitle)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(hit.snippet)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                .padding(.vertical, 2)
                            }
                            .accessibilityLabel("跳转到 \(hit.chapterTitle)")
                        }
                    }
                }
                .appleBooksListSurface()
            }
            .navigationTitle("全文搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "输入正文关键词后按搜索")
            .onSubmit(of: .search) { runSearch() }
            .onDisappear { searchTask?.cancel() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .appleBooksSheetStyle()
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
