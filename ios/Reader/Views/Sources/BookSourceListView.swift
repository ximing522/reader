import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import UIKit

/// 书源管理主页（共享后台 @ModelActor 架构：大批量导入全程后台异步 + 阶段进度条 + 导入后即刻可滚动搜索 + 失效源自动沉底隔离）
struct BookSourceListView: View {
    @Environment(\.modelContext) private var modelContext

    @State private var items: [BookSourceSummary] = []
    @State private var totalMatched: Int = 0
    @State private var stats = BookSourceStats(totalCount: 0, enabledCount: 0, invalidCount: 0, groups: ["全部", "已启用", "已禁用"])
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

    // 后台导入与校验进度状态（非阻塞 Banner，导入期间列表仍可自由滚动与检索）
    @State private var isImporting: Bool = false
    @State private var importStageText: String = ""
    @State private var importProgress: (done: Int, total: Int) = (0, 0)
    @State private var isCheckingSources: Bool = false
    @State private var checkProgress: (done: Int, total: Int, invalid: Int) = (0, 0, 0)
    @State private var healthCheckTask: Task<Void, Never>? = nil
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
                    healthCheckProgressBanner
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
                    .appleBooksListSurface()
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
        .onDisappear {
            healthCheckTask?.cancel()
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
                        startConcurrentHealthCheck()
                    } label: {
                        Label("并发校验当前列表有效性", systemImage: "checkmark.shield")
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
                    if stats.invalidCount > 0 {
                        Button(role: .destructive) {
                            Task { await deleteInvalidSources() }
                        } label: {
                            Label("一键清理失效书源 (\(stats.invalidCount))", systemImage: "exclamationmark.triangle")
                        }
                    }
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
            Text("支持单个书源或数千条书源合集链接，全程后台异步分批导入，自动隔离失效源")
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
                .appleBooksSheetStyle()
            }
        }
        .sheet(isPresented: $showNewSourceEditor) {
            NavigationStack {
                BookSourceEditorView(sourceUrl: nil) {
                    Task { await reloadFirstPage() }
                }
            }
            .appleBooksSheetStyle()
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
                    let pct = Int(Double(importProgress.done) / Double(max(importProgress.total, 1)) * 100)
                    Text("后台导入书源：\(importProgress.done) / \(importProgress.total)（\(pct)%）")
                        .font(.caption.weight(.semibold).monospacedDigit())
                } else {
                    Text(importStageText.isEmpty ? "正在后台读取并解析书源…" : importStageText)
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

    private var healthCheckProgressBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.8)
                Text("后台并发校验：\(checkProgress.done)/\(checkProgress.total)（已发现失效 \(checkProgress.invalid)）")
                    .font(.caption.weight(.semibold).monospacedDigit())
                Spacer()
                Button("停止") {
                    healthCheckTask?.cancel()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.red)
            }
            if checkProgress.total > 0 {
                ProgressView(value: Double(checkProgress.done), total: Double(max(checkProgress.total, 1)))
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
                        .foregroundStyle(item.isMarkedInvalid || !item.enabled ? .secondary : .primary)
                        .lineLimit(1)
                    if item.isMarkedInvalid {
                        Text("失效")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(.orange)
                    } else if !item.bookSourceGroup.isEmpty {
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
                        let title = g == "失效" ? "失效 (\(stats.invalidCount))" : g
                        Text(title)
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
            Text("完全兼容安卓开源阅读 (Legado 3.0) 书源格式，支持数千条书源全程后台异步导入，自动隔离失效源不拖慢列表。")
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

    // MARK: - 共享后台 Actor 与增量操作

    private func sharedActor() -> BookSourceStoreActor {
        BookSourceStoreActor.shared(for: modelContext.container)
    }

    private func scheduleDebouncedReload() {
        searchDebounceTask?.cancel()
        searchDebounceTask = Task {
            try? await Task.sleep(nanoseconds: 160_000_000)
            guard !Task.isCancelled else { return }
            await reloadFirstPage()
        }
    }

    private func reloadFirstPage() async {
        isLoadingList = true
        let actor = sharedActor()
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
        let actor = sharedActor()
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
            let prev = items[idx].enabled
            items[idx].enabled = enabled
            if prev != enabled {
                stats.enabledCount = max(0, stats.enabledCount + (enabled ? 1 : -1))
            }
        }
        let actor = sharedActor()
        Task.detached {
            await actor.setEnabled(url: url, enabled: enabled)
        }
    }

    private func deleteSingle(url: String) {
        if let idx = items.firstIndex(where: { $0.bookSourceUrl == url }) {
            let removed = items.remove(at: idx)
            totalMatched = max(0, totalMatched - 1)
            stats.totalCount = max(0, stats.totalCount - 1)
            if removed.enabled && !removed.isMarkedInvalid {
                stats.enabledCount = max(0, stats.enabledCount - 1)
            }
            if removed.isMarkedInvalid {
                stats.invalidCount = max(0, stats.invalidCount - 1)
            }
        }
        let actor = sharedActor()
        Task.detached {
            await actor.deleteSource(url: url)
        }
    }

    // MARK: - 全程后台异步批量导入（文件读取 / 剪贴板编码 / JSON 解析 / 分批入库均不占主线程）

    private func importFromURL(_ urlStr: String) async {
        guard !urlStr.isEmpty else { return }
        isImporting = true
        importStageText = "正在下载书源订阅数据…"
        importProgress = (0, 0)
        defer {
            isImporting = false
            importStageText = ""
        }
        do {
            let data = try await NetworkClient.shared.fetchData(urlString: urlStr)
            importStageText = "正在后台解析书源 JSON…"
            let report = try await runBackgroundImport(data: data)
            await reloadFirstPage()
            alertMessage = formatImportReport(report, sourceLabel: "网络订阅")
        } catch {
            alertMessage = "网络导入失败：\(error.localizedDescription)"
        }
    }

    private func importFromClipboard() {
        guard let rawText = UIPasteboard.general.string, !rawText.isEmpty else {
            alertMessage = "剪贴板为空"
            return
        }
        // 大文本（如 10MB 书源合集）的 trim 与 UTF-8 编码放后台线程执行，零主线程卡顿
        isImporting = true
        importStageText = "正在后台读取剪贴板数据…"
        importProgress = (0, 0)
        Task {
            defer {
                isImporting = false
                importStageText = ""
            }
            let prepared: (url: String?, data: Data?) = await Task.detached(priority: .userInitiated) {
                let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return (nil, nil) }
                if trimmed.count < 2048 && (trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")) {
                    return (trimmed, nil)
                }
                return (nil, trimmed.data(using: .utf8))
            }.value

            if let urlStr = prepared.url {
                isImporting = false
                await importFromURL(urlStr)
                return
            }
            guard let data = prepared.data else {
                alertMessage = "剪贴板内容为空或编码无效"
                return
            }
            do {
                importStageText = "正在后台解析书源 JSON…"
                let report = try await runBackgroundImport(data: data)
                await reloadFirstPage()
                alertMessage = formatImportReport(report, sourceLabel: "剪贴板")
            } catch {
                alertMessage = "解析失败：\(error.localizedDescription)"
            }
        }
    }

    private func importFromFiles(_ urls: [URL]) async {
        isImporting = true
        importStageText = "正在后台读取本地书源文件…"
        importProgress = (0, 0)
        defer {
            isImporting = false
            importStageText = ""
        }
        var totalImported = 0
        var totalIsolated = 0
        var totalSkipped = 0
        var lastError: String?

        for url in urls {
            do {
                // 在后台线程执行磁盘 I/O，避免数 MB 文件阻塞主线程
                let data: Data = try await Task.detached(priority: .userInitiated) {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    return try Data(contentsOf: url)
                }.value
                importStageText = "正在后台解析 \(url.lastPathComponent)…"
                let report = try await runBackgroundImport(data: data)
                totalImported += report.importedCount
                totalIsolated += report.autoIsolatedCount
                totalSkipped += report.skippedMalformedCount
            } catch {
                lastError = error.localizedDescription
            }
        }
        await reloadFirstPage()
        if totalImported > 0 {
            let summary = BookSourceImportReport(
                importedCount: totalImported,
                autoIsolatedCount: totalIsolated,
                skippedMalformedCount: totalSkipped
            )
            alertMessage = formatImportReport(summary, sourceLabel: "本地文件")
        } else if let lastError {
            alertMessage = "导入失败：\(lastError)"
        } else {
            alertMessage = "未发现有效书源条目"
        }
    }

    private func runBackgroundImport(data: Data) async throws -> BookSourceImportReport {
        let actor = sharedActor()
        return try await actor.importSourcesDetailed(from: data) { done, total in
            Task { @MainActor in
                self.importProgress = (done, total)
            }
        }
    }

    private func formatImportReport(_ report: BookSourceImportReport, sourceLabel: String) -> String {
        var parts = ["已从\(sourceLabel)后台导入 \(report.importedCount) 个书源"]
        if report.autoIsolatedCount > 0 {
            parts.append("其中 \(report.autoIsolatedCount) 个失效/无规则源已自动禁用并沉底隔离")
        }
        if report.skippedMalformedCount > 0 {
            parts.append("跳过 \(report.skippedMalformedCount) 个无效网址条目")
        }
        return parts.joined(separator: "，")
    }

    private func batchToggleEnabled(_ enabled: Bool) async {
        let actor = sharedActor()
        let full = await actor.fetchPage(group: selectedGroup, query: searchText, offset: 0, limit: max(totalMatched, 10000))
        await actor.batchUpdate(urls: full.items.map(\.bookSourceUrl), enabled: enabled)
        await reloadFirstPage()
    }

    private func batchAssignGroup(_ groupName: String) async {
        let actor = sharedActor()
        let full = await actor.fetchPage(group: selectedGroup, query: searchText, offset: 0, limit: max(totalMatched, 10000))
        await actor.batchUpdate(urls: full.items.map(\.bookSourceUrl), groupName: groupName)
        await reloadFirstPage()
    }

    private func deleteDisabledSources() async {
        let actor = sharedActor()
        let removed = await actor.deleteDisabledSources()
        await reloadFirstPage()
        alertMessage = "已清理 \(removed) 个禁用书源"
    }

    private func deleteInvalidSources() async {
        let actor = sharedActor()
        let removed = await actor.deleteInvalidSources()
        if selectedGroup == "失效" { selectedGroup = "全部" }
        await reloadFirstPage()
        alertMessage = "已清理 \(removed) 个失效书源"
    }

    private func exportToClipboard() async {
        let actor = sharedActor()
        let full = await actor.fetchPage(group: selectedGroup, query: searchText, offset: 0, limit: max(totalMatched, 10000))
        if let data = await actor.exportJSONData(urls: full.items.map(\.bookSourceUrl)),
           let str = String(data: data, encoding: .utf8) {
            UIPasteboard.general.string = str
            alertMessage = "已复制 \(full.items.count) 个书源 JSON 到剪贴板"
        }
    }

    private func prepareExportFile() async {
        let actor = sharedActor()
        let full = await actor.fetchPage(group: selectedGroup, query: searchText, offset: 0, limit: max(totalMatched, 10000))
        guard let data = await actor.exportJSONData(urls: full.items.map(\.bookSourceUrl)) else { return }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("bookSource.json")
        try? data.write(to: tmp)
        exportFileURL = tmp
    }

    /// 并发有界书源健康校验（最多 8 并发、单源 6 秒快速超时、支持随时停止，最后单事务写回不卡列表）
    private func startConcurrentHealthCheck() {
        let targets = items
        guard !targets.isEmpty else { return }
        healthCheckTask?.cancel()
        isCheckingSources = true
        checkProgress = (0, targets.count, 0)

        let actor = sharedActor()
        healthCheckTask = Task {
            var validUrls: [String] = []
            var invalidUrls: [String] = []
            let maxConcurrent = 8
            var nextIdx = 0
            var completed = 0

            await withTaskGroup(of: (String, Bool).self) { group in
                let initial = min(maxConcurrent, targets.count)
                for _ in 0..<initial {
                    let target = targets[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        let ok = await Self.probeSourceHealth(url: target.bookSourceUrl, actor: actor)
                        return (target.bookSourceUrl, ok)
                    }
                }

                while let (url, isValid) = await group.next() {
                    if Task.isCancelled {
                        group.cancelAll()
                        break
                    }
                    completed += 1
                    if isValid {
                        validUrls.append(url)
                    } else {
                        invalidUrls.append(url)
                    }
                    let doneSnap = completed
                    let invalidSnap = invalidUrls.count
                    await MainActor.run {
                        self.checkProgress = (doneSnap, targets.count, invalidSnap)
                    }

                    if nextIdx < targets.count && !Task.isCancelled {
                        let target = targets[nextIdx]
                        nextIdx += 1
                        group.addTask {
                            let ok = await Self.probeSourceHealth(url: target.bookSourceUrl, actor: actor)
                            return (target.bookSourceUrl, ok)
                        }
                    }
                }
            }

            await actor.batchApplyHealthResults(validUrls: validUrls, invalidUrls: invalidUrls)
            await reloadFirstPage()
            await MainActor.run {
                self.isCheckingSources = false
                self.alertMessage = "校验完成（共 \(completed) 个）：有效 \(validUrls.count) 个，已自动禁用并沉底隔离失效源 \(invalidUrls.count) 个"
            }
        }
    }

    private nonisolated static func probeSourceHealth(url: String, actor: BookSourceStoreActor) async -> Bool {
        guard !Task.isCancelled, let src = await actor.fetchFullSource(url: url) else { return false }
        let testKey = (src.ruleSearch?.checkKeyWord?.isEmpty == false) ? src.ruleSearch!.checkKeyWord! : "我的"
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                do {
                    let res = try await WebBookService.shared.searchSingleSource(keyword: testKey, source: src, page: 1)
                    return !res.isEmpty
                } catch {
                    return false
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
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
