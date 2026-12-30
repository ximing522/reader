import SwiftUI
import SwiftData

/// 目录与书签抽屉弹窗（接收轻量 ChapterSummary 数组 + 防抖后台过滤 + 原生 List 懒加载复用，5000+ 章毫秒级秒开流畅滚动）
struct ChapterListSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BookmarkRecord.createdAt, order: .reverse) private var allBookmarks: [BookmarkRecord]

    let book: Book
    let chapters: [ChapterSummary]
    let currentIndex: Int
    let onSelectChapter: (Int) -> Void

    @State private var activeTab: Int = 0 // 0: 目录, 1: 书签
    @State private var searchText: String = ""
    @State private var isReversed: Bool = false
    @State private var filteredChapters: [ChapterSummary]? = nil
    @State private var filterTask: Task<Void, Never>? = nil

    /// 未筛选且正序时零拷贝直接复用原数组，保证 5000+ 章目录首帧 0ms 瞬开
    private var displayedChapters: [ChapterSummary] {
        filteredChapters ?? chapters
    }

    private var bookBookmarks: [BookmarkRecord] {
        allBookmarks.filter { $0.bookUrl == book.bookUrl }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                NeutralPageBackground()

                VStack(spacing: 0) {
                Picker("", selection: $activeTab) {
                    Text("目录 (\(chapters.count))").tag(0)
                    Text("书签 (\(bookBookmarks.count))").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                if activeTab == 0 {
                    ScrollViewReader { proxy in
                        List(displayedChapters) { ch in
                            Button {
                                onSelectChapter(ch.index)
                            } label: {
                                HStack(spacing: 10) {
                                    Text(ch.title)
                                        .font(ch.isVolume ? .subheadline.weight(.bold) : .subheadline)
                                        .foregroundStyle(ch.index == currentIndex ? Color.accentColor : .primary)
                                        .lineLimit(1)
                                    Spacer()
                                    if ch.isDownloaded {
                                        Image(systemName: "arrow.down.circle.fill")
                                            .font(.caption2)
                                            .foregroundStyle(Color.accentColor.opacity(0.75))
                                    }
                                    if ch.index == currentIndex {
                                        Image(systemName: "bookmark.fill")
                                            .font(.caption)
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .id(ch.index)
                        }
                        .listStyle(.plain)
                        .onAppear {
                            DispatchQueue.main.async {
                                proxy.scrollTo(currentIndex, anchor: .center)
                            }
                        }
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                HStack(spacing: 12) {
                                    Button {
                                        isReversed.toggle()
                                        rebuildDisplayedChapters(debounce: false)
                                    } label: {
                                        Label(isReversed ? "正序" : "倒序", systemImage: "arrow.up.arrow.down")
                                    }
                                    Button {
                                        withAnimation { proxy.scrollTo(currentIndex, anchor: .center) }
                                    } label: {
                                        Image(systemName: "scope")
                                    }
                                    .accessibilityLabel("定位当前章节")
                                }
                            }
                        }
                    }
                } else {
                    if bookBookmarks.isEmpty {
                        ContentUnavailableView("暂无本书书签", systemImage: "bookmark", description: Text("在阅读界面点击书签按钮即可记录当前位置与批注"))
                    } else {
                        List {
                            ForEach(bookBookmarks) { bm in
                                Button {
                                    onSelectChapter(bm.chapterIndex)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(bm.chapterTitle).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                        if !bm.quoteText.isEmpty {
                                            Text("“\(bm.quoteText)”").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                        }
                                        if !bm.note.isEmpty {
                                            Text("批注：\(bm.note)").font(.caption).foregroundStyle(Color.accentColor)
                                        }
                                    }
                                }
                            }
                            .onDelete { offsets in
                                for idx in offsets { modelContext.delete(bookBookmarks[idx]) }
                                try? modelContext.save()
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }
                }
                }
            }
            .navigationTitle(book.name)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "搜索章节名称")
            .onChange(of: searchText) { _, _ in
                rebuildDisplayedChapters(debounce: true)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .appleBooksSheetStyle()
    }

    private func rebuildDisplayedChapters(debounce: Bool) {
        filterTask?.cancel()
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isReversed && query.isEmpty {
            filteredChapters = nil
            return
        }
        let sourceList = chapters
        let reversed = isReversed

        filterTask = Task.detached(priority: .userInitiated) {
            if debounce {
                try? await Task.sleep(nanoseconds: 140_000_000)
                if Task.isCancelled { return }
            }
            var result = reversed ? Array(sourceList.reversed()) : sourceList
            if !query.isEmpty {
                result = result.filter { $0.title.localizedCaseInsensitiveContains(query) }
            }
            if Task.isCancelled { return }
            await MainActor.run {
                self.filteredChapters = result
            }
        }
    }
}
