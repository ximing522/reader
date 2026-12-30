import SwiftUI
import SwiftData

/// 一键换源弹窗（使用 BookSourceStoreActor 后台获取书源，并发搜索同名书源，零主线程卡顿）
struct ChangeSourceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let book: Book
    var onSwitched: (() -> Void)? = nil

    @State private var candidates: [SearchBookItem] = []
    @State private var isSearching: Bool = false
    @State private var isSwitching: Bool = false
    @State private var statusText: String = ""

    var body: some View {
        NavigationStack {
            ZStack {
                NeutralPageBackground()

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
                    .background(Color(.secondarySystemBackground))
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
                .appleBooksListSurface()
                }
            }
            .navigationTitle("切换书源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("重搜") { Task { await startSearch() } }
                        .disabled(isSearching || isSwitching)
                }
            }
            .task { await startSearch() }
        }
        .appleBooksSheetStyle()
    }

    private func startSearch() async {
        candidates = []
        isSearching = true
        let actor = BookSourceStoreActor.shared(for: modelContext.container)
        let sources = await actor.fetchEnabledFullSources()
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
        let actor = BookSourceStoreActor.shared(for: modelContext.container)
        guard let source = await actor.fetchFullSource(url: target.origin) else { return }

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
            let oldTotal = book.totalChapterNum

            let chapterActor = ChapterStoreActor(modelContainer: modelContext.container)
            await chapterActor.deleteChapters(bookUrl: oldBookUrl)
            await chapterActor.syncChapters(bookUrl: target.bookUrl, parsed: newChapters, preserveCache: false)

            book.bookUrl = target.bookUrl
            book.tocUrl = info.tocUrl
            book.origin = target.origin
            book.originName = target.originName
            book.totalChapterNum = newChapters.count
            book.latestChapterTitle = newChapters.last?.title ?? target.latestChapterTitle
            if let cover = info.coverUrl ?? target.coverUrl, (book.coverUrl?.isEmpty ?? true) {
                book.coverUrl = cover
            }

            if let matched = Self.findBestMatchingChapter(oldTitle: oldTitle, oldIndex: oldIndex, oldTotal: oldTotal, in: newChapters) {
                book.durChapterIndex = matched.index
                book.durChapterTitle = matched.title
            } else {
                let clamped = min(max(oldIndex, 0), newChapters.count - 1)
                book.durChapterIndex = clamped
                book.durChapterTitle = newChapters[clamped].title
            }
            book.durChapterPos = 0

            do {
                try modelContext.save()
            } catch {
                AppLogger.storage.error("换源后保存书籍状态失败: \(error.localizedDescription, privacy: .public)")
            }
            onSwitched?()
            dismiss()
        } catch {
            statusText = "换源失败：\(error.localizedDescription)"
        }
    }

    /// 精准对齐相同章节（1. 归一化标题精确/包含匹配 → 2. 章节序号匹配 → 3. 按比例/原索引兜底）
    private static func findBestMatchingChapter(
        oldTitle: String,
        oldIndex: Int,
        oldTotal: Int,
        in newChapters: [ParsedChapter]
    ) -> ParsedChapter? {
        guard !newChapters.isEmpty else { return nil }
        let normOld = normalizeTitle(oldTitle)
        if !normOld.isEmpty {
            if let exact = newChapters.first(where: { normalizeTitle($0.title) == normOld }) {
                return exact
            }
            if let contains = newChapters.first(where: {
                let n = normalizeTitle($0.title)
                return !n.isEmpty && (n.contains(normOld) || normOld.contains(n))
            }) {
                return contains
            }
            if let num = extractChapterNumber(from: oldTitle),
               let byNum = newChapters.first(where: { extractChapterNumber(from: $0.title) == num }) {
                return byNum
            }
        }
        if oldTotal > 0 {
            let ratio = Double(oldIndex) / Double(max(oldTotal - 1, 1))
            let target = Int(round(ratio * Double(newChapters.count - 1)))
            return newChapters[min(max(target, 0), newChapters.count - 1)]
        }
        return newChapters[min(max(oldIndex, 0), newChapters.count - 1)]
    }

    private static func normalizeTitle(_ title: String) -> String {
        let strip = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols)
        return title.unicodeScalars.filter { !strip.contains($0) }.map(String.init).joined().lowercased()
    }

    private static func extractChapterNumber(from title: String) -> String? {
        let pattern = #"第\s*([0-9零一二两三四五六七八九十百千万亿]+)\s*[章节回卷集部篇话]"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: title, range: NSRange(location: 0, length: (title as NSString).length)),
              match.numberOfRanges > 1 else { return nil }
        return (title as NSString).substring(with: match.range(at: 1))
    }
}
