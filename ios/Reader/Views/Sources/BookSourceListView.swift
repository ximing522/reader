import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import UIKit

/// 书源管理主页（全异步后台 @ModelActor 架构：大批量导入带实时进度条、零主线程阻塞、分页渲染 + 200ms 防抖检索）
struct BookSourceListView: View {
    @Environment(\.modelContext) private var modelContext

    @State private var items: [BookSourceSummary] = []
    @State private var totalMatched: Int = 0
    @State private var stats = BookSourceStats(totalCount: 0, enabledCount: 0, groups: ["全部", "已启用", "已禁用"])
    @State private var isLoadingList: Bool = false

    @State private var searchText: String = ""
    @State private var selectedGroup: String = "全部"
    @State private var searchDebounceTask: Task<Void, Never>? = nil

    @State private var showURLImport: Bool = false
    @State private var importURLText: String = ""
    @State private var showFileImporter: Bool = false
    @State private var showNewSourceEditor: Bool = false
    @State private var editingSourceUrl: String? = nil
    @State private var showBatchRenameGroup: Bool = false
    @State private var batchGroupNameText: String = ""
    @State private var exportFileURL: URL? = nil

    // 后台导入与校验进度状态
    @State private var isImporting: Bool = false
    @State private var importProgress: (done: Int, total: Int) = (0, 0)
    @State private var isCheckingSources: Bool = false
    @State private var checkProgressText: String = ""
    @State private var alertMessage: String? = nil

    private let pageSize = 80

    var body: some View {
        ZStack {
            NeutralPageBackground()

            VStack(spacing: 0) {
                groupBar

                if isImporting {
                    importProgressBanner
                } else if isCheckingSources {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.85)
                        Text(checkProgressText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }

                if items.isEmpty && !isLoadingList && !isImporting {
                    emptyView
                } else {
                    List {
                        ForEach(items) { item in
                            sourceRow(item)
                                .onAppear {
                                    if item.id == items.last?.id && items.count < totalMatched {
                                        Task { await loadMore() }
                                    }
                                }
                        }

                        if items.count < totalMatched {
                            HStack {
                                Spacer()
                                Button("加载更多（已显示 \(items.count) / \(totalMatched)）") {
                                    Task { await loadMore() }
                                }
                                .font(.footnote.weight(.medium))
                                Spacer()
                            }
                            .padding(.vertical, 6)
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
        }
        .navigationTitle("书源 (\(stats.enabledCount)/\(stats.totalCount))")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $searchText, prompt: "搜索书源名称、分组或网址")
        .onChange(of: searchText) { _, _ in
            scheduleDebouncedReload()
        }
        .onChange(of: selectedGroup) { _, _ in
            Task { await reloadFirstPage() }
        }
        .task {
            await reloadFirstPage()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showURLImport = true } label: {
                        Label("网络导入 (URL)", systemImage: "link.badge.plus")
                    }
                    Button { importFromClipboard() } label: {
                        Label("剪贴板导入 JSON", systemImage: "doc.on.clipboard")
                    }
                    Button { showFileImporter = true } label: {
                        Label("本地文件导入 (.json)", systemImage: "folder.badge.plus")
                    }
                    Button { showNewSourceEditor = true } label: {
                        Label("新建书源", systemImage: "plus.square")
                    }
                    Divider()
                    Button {
                        Task { await checkCurrentSourcesHealth() }
                    } label: {
                        Label("校验当前列表书源有效性", systemImage: "checkmark.shield")
                    }
                    .disabled(isCheckingSources || items.isEmpty)
                    Button {
                        Task { await batchToggleEnabled(true) }
                    } label: {
                        Label("启用当前筛选全部书源", systemImage: "checkmark.circle")
                    }
                    Button {
                        Task { await batchToggleEnabled(false) }
                    } label: {
                        Label("禁用当前筛选全部书源", systemImage: "xmark.circle")
                    }
                    Button {
                        batchGroupNameText = selectedGroup == "全部" ? "" : selectedGroup
                        showBatchRenameGroup = true
                    } label: {
                        Label("批量设置当前列表分组", systemImage: "tag")
                    }
                    Divider()
                    Button {
                        Task { await exportToClipboard() }
                    } label: {
                        Label("复制当前书源 JSON", systemImage: "doc.on.doc")
                    }
                    Button {
                        Task { await prepareExportFile() }
                    } label: {
                        Label("导出 bookSource.json 文件", systemImage: "square.and.arrow.up")
                    }
                    Divider()
                    Button(role: .destructive) {
                        Task { await deleteDisabledSources() }
                    } label: {
                        Label("删除全部已禁用书源", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
                .accessibilityLabel("书源操作菜单")
                .disabled(isImporting)
            }
        }
        .alert("网络导入书源", isPresented: $showURLImport) {
            TextField("输入 Legado 书源 JSON 订阅链接", text: $importURLText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) { importURLText = "" }
            Button("导入") {
                let url = importURLText.trimmingCharacters(in: .whitespacesAndNewlines)
                importURLText = ""
                Task { await importFromURL(url) }
            }
        } message: {
            Text("支持单个书源或数千条书源合集链接，后台异步分批导入不卡顿")
        }
        .alert("批量设置书源分组", isPresented: $showBatchRenameGroup) {
            TextField("输入新分组名称（留空清除分组）", text: $batchGroupNameText)
            Button("取消", role: .cancel) {}
            Button("应用") {
                let g = batchGroupNameText.trimmingCharacters(in: .whitespacesAndNewlines)
                Task { await batchAssignGroup(g) }
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.json, .plainText],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                Task { await importFromFiles(urls) }
            } else if case .failure(let err) = result {
                alertMessage = "打开文件失败：\(err.localizedDescription)"
            }
        }
        .sheet(isPresented: Binding(
            get: { editingSourceUrl != nil },
            set: { if !$0 { editingSourceUrl = nil } }
        )) {
            if let url = editingSourceUrl {
                NavigationStack {
                    BookSourceEditorView(sourceUrl: url) {
                        Task { await reloadFirstPage() }
                    }
                }
            }
        }
        .sheet(isPresented: $showNewSourceEditor) {
            NavigationStack {
                BookSourceEditorView(sourceUrl: nil) {
                    Task { await reloadFirstPage() }
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { exportFileURL != nil },
            set: { if !$0 { exportFileURL = nil } }
        )) {
            if let fileURL = exportFileURL {
                ShareSheetView(activityItems: [fileURL])
            }
        }
        .alert("书源管理", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    // MARK: - 视图组件

    private var importProgressBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                ProgressView().scaleEffect(0.8)
                if importProgress.total > 0 {
                    Text("后台导入书源中：\(importProgress.done) / \(importProgress.total)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                } else {
                    Text("正在下载并解析书源数据…")
                        .font(.caption.weight(.semibold))
                }
                Spacer()
            }
            if importProgress.total > 0 {
                ProgressView(value: Double(importProgress.done), total: Double(max(importProgress.total, 1)))
                    .tint(Color.accentColor)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentSurfaceCard(cornerRadius: 16, padding: 0)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private func sourceRow(_ item: BookSourceSummary) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.bookSourceName)
                        .font(.headline)
                        .lineLimit(1)
                    if !item.bookSourceGroup.isEmpty {
                        Text(item.bookSourceGroup)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color(.tertiarySystemFill), in: Capsule())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Text(item.bookSourceUrl)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
            .onTapGesture { editingSourceUrl = item.bookSourceUrl }

            Spacer()

            Toggle("启用 \(item.bookSourceName)", isOn: Binding(
                get: { item.enabled },
                set: { newValue in
                    toggleSingle(url: item.bookSourceUrl, enabled: newValue)
                }
            ))
            .labelsHidden()
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                deleteSingle(url: item.bookSourceUrl)
            } label: {
                Label("删除", systemImage: "trash")
            }
            Button {
                editingSourceUrl = item.bookSourceUrl
            } label: {
                Label("编辑/调试", systemImage: "wrench.and.screwdriver")
            }
            .tint(.accentColor)
        }
    }

    private var groupBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(stats.groups, id: \.self) { g in
                    let isSel = selectedGroup == g
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            selectedGroup = g
                        }
                    } label: {
                        Text(g)
                            .font(.caption.weight(isSel ? .semibold : .medium))
                            .foregroundStyle(isSel ? .white : .primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .liquidGlassCapsule(isSelected: isSel, variant: .regular)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private var emptyView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "globe.asia.australia.fill")
                .font(.system(size: 46))
                .foregroundStyle(Color.accentColor)
                .padding(20)
                .contentSurfaceCard(cornerRadius: 24, padding: 0)

            Text(stats.totalCount == 0 ? "尚未导入书源" : "没有匹配的书源")
                .font(.title2.weight(.bold))
            Text("完全兼容安卓开源阅读 (Legado 3.0) 书源格式，支持大批量后台异步导入，千条书源依然流畅滚动。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)

            if stats.totalCount == 0 {
                HStack(spacing: 12) {
                    Button { showURLImport = true } label: {
                        Label("网络导入", systemImage: "link")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .liquidGlassCapsule(isSelected: true, variant: .regular)
                    }
                    .buttonStyle(.plain)

                    Button { importFromClipboard() } label: {
                        Label("剪贴板导入", systemImage: "doc.on.clipboard")
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .liquidGlassCapsule(variant: .regular)
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer()
        }
    }

    // MARK: - 后台异步查询与增量操作

    private func makeActor() -> BookSourceStoreActor {
        BookSourceStoreActor(modelContainer: modelContext.container)
    }

    private func scheduleDebouncedReload() {
        searchDebounceTask?.cancel()
        searchDebounceTask = Task {
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            await reloadFirstPage()
        }
    }

    private func reloadFirstPage() async {
        isLoadingList = true
        let actor = makeActor()
        let group = selectedGroup
        let q = searchText
        let res = await actor.fetchPage(group: group, query: q, offset: 0, limit: pageSize)
        await MainActor.run {
            self.items = res.items
            self.totalMatched = res.totalMatched
            self.stats = res.stats
            self.isLoadingList = false
        }
    }

    private func loadMore() async {
        guard !isLoadingList, items.count < totalMatched else { return }
        isLoadingList = true
        let actor = makeActor()
        let res = await actor.fetchPage(group: selectedGroup, query: searchText, offset: items.count, limit: pageSize)
        await MainActor.run {
            let existingIds = Set(self.items.map(\.id))
            let fresh = res.items.filter { !existingIds.contains($0.id) }
            self.items.append(contentsOf: fresh)
            self.totalMatched = res.totalMatched
            self.isLoadingList = false
        }
    }

    private func toggleSingle(url: String, enabled: Bool) {
        if let idx = items.firstIndex(where: { $0.bookSourceUrl == url }) {
            items[idx].enabled = enabled
            stats.enabledCount += enabled ? 1 : -1
        }
        let actor = makeActor()
        Task.detached {
            await actor.setEnabled(url: url, enabled: enabled)
        }
    }

    private func deleteSingle(url: String) {
        if let idx = items.firstIndex(where: { $0.bookSourceUrl == url }) {
            let wasEnabled = items[idx].enabled
            items.remove(at: idx)
            totalMatched = max(0, totalMatched - 1)
            stats.totalCount = max(0, stats.totalCount - 1)
            if wasEnabled { stats.enabledCount = max(0, stats.enabledCount - 1) }
        }
        let actor = makeActor()
        Task.detached {
            await actor.deleteSource(url: url)
        }
    }

    // MARK: - 后台异步批量导入

    private func importFromURL(_ urlStr: String) async {
        guard !urlStr.isEmpty else { return }
        isImporting = true
        importProgress = (0, 0)
        defer { isImporting = false }
        do {
            let data = try await NetworkClient.shared.fetchData(urlString: urlStr)
            let count = try await runBackgroundImport(data: data)
            await reloadFirstPage()
            alertMessage = "成功导入 \(count) 个书源"
        } catch {
            alertMessage = "网络导入失败：\(error.localizedDescription)"
        }
    }

    private func importFromClipboard() {
        guard let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            alertMessage = "剪贴板为空"
            return
        }
        if text.hasPrefix("http://") || text.hasPrefix("https://") {
            Task { await importFromURL(text) }
            return
        }
        guard let data = text.data(using: .utf8) else { return }
        Task {
            isImporting = true
            importProgress = (0, 0)
            defer { isImporting = false }
            do {
                let count = try await runBackgroundImport(data: data)
                await reloadFirstPage()
                alertMessage = "成功从剪贴板导入 \(count) 个书源"
            } catch {
                alertMessage = "解析失败：\(error.localizedDescription)"
            }
        }
    }

    private func importFromFiles(_ urls: [URL]) async {
        isImporting = true
        importProgress = (0, 0)
        defer { isImporting = false }
        var totalImported = 0
        var lastError: String?
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                totalImported += try await runBackgroundImport(data: data)
            } catch {
                lastError = error.localizedDescription
            }
        }
        await reloadFirstPage()
        if totalImported > 0 {
            alertMessage = "成功导入 \(totalImported) 个书源"
        } else if let lastError {
            alertMessage = "导入失败：\(lastError)"
        }
    }

    private func runBackgroundImport(data: Data) async throws -> Int {
        let actor = makeActor()
        return try await actor.importSources(from: data) { done, total in
            Task { @MainActor in
                self.importProgress = (done, total)
            }
        }
    }

    private func batchToggleEnabled(_ enabled: Bool) async {
        let actor = makeActor()
        let full = await actor.fetchPage(group: selectedGroup, query: searchText, offset: 0, limit: max(totalMatched, 10000))
        await actor.batchUpdate(urls: full.items.map(\.bookSourceUrl), enabled: enabled)
        await reloadFirstPage()
    }

    private func batchAssignGroup(_ groupName: String) async {
        let actor = makeActor()
        let full = await actor.fetchPage(group: selectedGroup, query: searchText, offset: 0, limit: max(totalMatched, 10000))
        await actor.batchUpdate(urls: full.items.map(\.bookSourceUrl), groupName: groupName)
        await reloadFirstPage()
    }

    private func deleteDisabledSources() async {
        let actor = makeActor()
        let removed = await actor.deleteDisabledSources()
        await reloadFirstPage()
        alertMessage = "已清理 \(removed) 个禁用书源"
    }

    private func exportToClipboard() async {
        let actor = makeActor()
        let full = await actor.fetchPage(group: selectedGroup, query: searchText, offset: 0, limit: max(totalMatched, 10000))
        if let data = await actor.exportJSONData(urls: full.items.map(\.bookSourceUrl)),
           let str = String(data: data, encoding: .utf8) {
            UIPasteboard.general.string = str
            alertMessage = "已复制 \(full.items.count) 个书源 JSON 到剪贴板"
        }
    }

    private func prepareExportFile() async {
        let actor = makeActor()
        let full = await actor.fetchPage(group: selectedGroup, query: searchText, offset: 0, limit: max(totalMatched, 10000))
        guard let data = await actor.exportJSONData(urls: full.items.map(\.bookSourceUrl)) else { return }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("bookSource.json")
        try? data.write(to: tmp)
        exportFileURL = tmp
    }

    private func checkCurrentSourcesHealth() async {
        let targets = items
        guard !targets.isEmpty else { return }
        isCheckingSources = true
        defer {
            isCheckingSources = false
            checkProgressText = ""
        }

        let actor = makeActor()
        var validCount = 0
        var invalidCount = 0

        for (idx, summary) in targets.enumerated() {
            checkProgressText = "正在校验 (\(idx + 1)/\(targets.count)) \(summary.bookSourceName)"
            guard let src = await actor.fetchFullSource(url: summary.bookSourceUrl) else { continue }
            let testKey = src.ruleSearch?.checkKeyWord?.isEmpty == false ? src.ruleSearch!.checkKeyWord! : "我的"
            do {
                let res = try await WebBookService.shared.searchSingleSource(keyword: testKey, source: src, page: 1)
                if res.isEmpty {
                    let newGroup = summary.bookSourceGroup.contains("失效") ? summary.bookSourceGroup : (summary.bookSourceGroup.isEmpty ? "失效" : "\(summary.bookSourceGroup),失效")
                    await actor.batchUpdate(urls: [summary.bookSourceUrl], enabled: false, groupName: newGroup)
                    invalidCount += 1
                } else {
                    await actor.setEnabled(url: summary.bookSourceUrl, enabled: true)
                    validCount += 1
                }
            } catch {
                let newGroup = summary.bookSourceGroup.contains("失效") ? summary.bookSourceGroup : (summary.bookSourceGroup.isEmpty ? "失效" : "\(summary.bookSourceGroup),失效")
                await actor.batchUpdate(urls: [summary.bookSourceUrl], enabled: false, groupName: newGroup)
                invalidCount += 1
            }
        }
        await reloadFirstPage()
        alertMessage = "校验完成（当前页 \(targets.count) 个）：有效 \(validCount) 个，已禁用失效源 \(invalidCount) 个"
    }
}

/// 系统原生分享表单桥接
struct ShareSheetView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
