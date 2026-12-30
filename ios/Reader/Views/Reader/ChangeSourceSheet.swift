import SwiftUI
import SwiftData

/// 一键换源弹窗（并发搜索全书源，显示最新章节与响应速度，点击秒切并自动对齐章节进度）
struct ChangeSourceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var sourceRecords: [BookSourceRecord]

    let book: Book
    var onSwitched: (() -> Void)? = nil

    @State private var candidates: [SearchBookItem] = []
    @State private var isSearching: Bool = false
    @State private var isSwitching: Bool = false
    @State private var statusText: String = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isSearching || isSwitching {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.85)
                        Text(isSwitching ? statusText : "正在并发搜索同名书源（已找到 \(candidates.count) 个）…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial)
                }

                List {
                    Section("当前书源") {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(book.originName).font(.subheadline.weight(.semibold))
                                Text(book.latestChapterTitle ?? "未知最新章")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("使用中")
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.accentColor, in: Capsule())
                        }
                    }

                    Section("可用候选书源 (\(candidates.count))") {
                        if candidates.isEmpty && !isSearching {
                            Text("未在其他启用书源中找到同名书籍")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(candidates) { item in
                                Button {
                                    Task { await switchTo(item) }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(item.originName)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                            Spacer()
                                            Text("\(item.respondTimeMs)ms")
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(item.respondTimeMs < 1500 ? .green : .orange)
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
                                .disabled(isSwitching)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
            .navigationTitle("切换书源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("重搜") { Task { await startSearch() } }
                        .disabled(isSearching || isSwitching)
                }
            }
            .task { await startSearch() }
        }
    }

    private func startSearch() async {
        candidates = []
        isSearching = true
        let sources = sourceRecords.filter(\.enabled).compactMap { $0.toLegadoSource() }
        await WebBookService.shared.findAlternativeSources(
            bookName: book.name,
            author: book.author,
            sources: sources,
            excludeOrigin: book.origin
        ) { match in
            Task { @MainActor in
                if !candidates.contains(where: { $0.origin == match.origin && $0.bookUrl == match.bookUrl }) {
                    candidates.append(match)
                    candidates.sort { $0.respondTimeMs < $1.respondTimeMs }
                }
            }
        }
        isSearching = false
    }

    private func switchTo(_ target: SearchBookItem) async {
        guard let source = sourceRecords.first(where: { $0.bookSourceUrl == target.origin })?.toLegadoSource() else {
            return
        }
        isSwitching = true
        statusText = "正在获取「\(target.originName)」目录…"
        defer { isSwitching = false }

        do {
            let info = try await WebBookService.shared.fetchBookInfo(bookUrl: target.bookUrl, source: source)
            let newChapters = try await WebBookService.shared.fetchChapterList(bookUrl: target.bookUrl, tocUrl: info.tocUrl, source: source)
            guard !newChapters.isEmpty else {
                statusText = "目标书源目录为空"
                return
            }

            let oldBookUrl = book.bookUrl
            let oldTitle = book.durChapterTitle ?? ""
            let oldIndex = book.durChapterIndex

            // 删除旧章节
            let oldChapters = (try? modelContext.fetch(FetchDescriptor<BookChapter>(predicate: #Predicate<BookChapter> { $0.bookUrl == oldBookUrl }))) ?? []
            for ch in oldChapters { modelContext.delete(ch) }

            // 更新书源与 URL
            book.bookUrl = target.bookUrl
            book.tocUrl = info.tocUrl
            book.origin = target.origin
            book.originName = target.originName
            book.totalChapterNum = newChapters.count
            book.latestChapterTitle = newChapters.last?.title ?? target.latestChapterTitle
            if let cover = info.coverUrl ?? target.coverUrl, (book.coverUrl?.isEmpty ?? true) {
                book.coverUrl = cover
            }

            // 写入新章节
            for ch in newChapters {
                modelContext.insert(BookChapter(
                    bookUrl: target.bookUrl,
                    url: ch.url,
                    title: ch.title,
                    index: ch.index,
                    isVolume: ch.isVolume,
                    baseUrl: ch.baseUrl,
                    updateTime: ch.updateTime
                ))
            }

            // 智能对齐阅读章节（优先同名匹配，次选索引位置对齐）
            if !oldTitle.isEmpty, let matched = newChapters.first(where: { $0.title.contains(oldTitle) || oldTitle.contains($0.title) }) {
                book.durChapterIndex = matched.index
                book.durChapterTitle = matched.title
            } else {
                let clamped = min(max(oldIndex, 0), newChapters.count - 1)
                book.durChapterIndex = clamped
                book.durChapterTitle = newChapters[clamped].title
            }
            book.durChapterPos = 0

            try? modelContext.save()
            onSwitched?()
            dismiss()
        } catch {
            statusText = "换源失败：\(error.localizedDescription)"
        }
    }
}
