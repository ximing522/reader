import SwiftUI
import SwiftData

/// 目录与书签抽屉弹窗（支持章节检索、倒序切换、缓存状态指示与一键定位当前章）
struct ChapterListSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BookmarkRecord.createdAt, order: .reverse) private var allBookmarks: [BookmarkRecord]

    let book: Book
    let chapters: [BookChapter]
    let currentIndex: Int
    let onSelectChapter: (Int) -> Void

    @State private var activeTab: Int = 0 // 0: 目录, 1: 书签
    @State private var searchText: String = ""
    @State private var isReversed: Bool = false

    private var bookBookmarks: [BookmarkRecord] {
        allBookmarks.filter { $0.bookUrl == book.bookUrl }
    }

    private var displayedChapters: [BookChapter] {
        let base = isReversed ? Array(chapters.reversed()) : chapters
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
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
                        List(displayedChapters, id: \.index) { ch in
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
                                            .foregroundStyle(.green.opacity(0.75))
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
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                proxy.scrollTo(currentIndex, anchor: .center)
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
                                        Text(bm.chapterTitle)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        if !bm.quoteText.isEmpty {
                                            Text("“\(bm.quoteText)”")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(2)
                                        }
                                        if !bm.note.isEmpty {
                                            Text("批注：\(bm.note)")
                                                .font(.caption)
                                                .foregroundStyle(Color.accentColor)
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
                    }
                }
            }
            .navigationTitle(book.name)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "搜索章节名称")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if activeTab == 0 {
                        Button {
                            isReversed.toggle()
                        } label: {
                            Label(isReversed ? "正序" : "倒序", systemImage: "arrow.up.arrow.down")
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
