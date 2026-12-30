import SwiftUI
import SwiftData
import AVFoundation
import UniformTypeIdentifiers

/// 「我的」与数据/听书/存储中心
/// 严格按实测要求：排版与个性化入口仅在阅读页内呼出菜单调节（此处不放置），并移除 ZStack 嵌套保障 iPhone 17 等机型底部 Liquid Glass 标签栏永不遮挡底部文字。
struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var books: [Book]
    @Query private var replaceRules: [ReplaceRuleRecord]
    @Query(sort: \BookmarkRecord.createdAt, order: .reverse) private var bookmarks: [BookmarkRecord]

    @State private var settings = AppSettings.shared
    @State private var enabledSourceCount: Int = 0
    @State private var totalSourceCount: Int = 0
    @State private var chapterCacheBytes: Int64 = 0
    @State private var coverCacheBytes: Int64 = 0

    @State private var alertMessage: String? = nil
    @State private var exportBackupURL: URL? = nil
    @State private var showRestoreFilePicker: Bool = false
    @State private var pendingRestoreData: Data? = nil
    @State private var pendingRestorePreview: BackupPreviewSummary? = nil

    var body: some View {
        List {
            // 数据概览
            Section {
                HStack(spacing: 0) {
                    statColumn(value: "\(books.count)", label: "书架藏书")
                    Divider().frame(height: 36)
                    statColumn(value: "\(enabledSourceCount)/\(totalSourceCount)", label: "启用书源")
                    Divider().frame(height: 36)
                    statColumn(value: "\(bookmarks.count)", label: "阅读书签")
                }
                .padding(.vertical, 6)
            }

            // 阅读与数据管理
            Section("阅读管理") {
                NavigationLink {
                    ReplaceRuleListView()
                } label: {
                    Label("替换净化规则", systemImage: "wand.and.stars")
                        .badge(replaceRules.count)
                }

                NavigationLink {
                    AllBookmarksView()
                } label: {
                    Label("全部书签与笔记（支持导出）", systemImage: "bookmark")
                        .badge(bookmarks.count)
                }
            }

            // 听书与自定义 TTS
            Section("听书与语音") {
                NavigationLink {
                    CustomTTSSettingsView()
                } label: {
                    HStack {
                        Label("听书与自定义 TTS", systemImage: "waveform.and.mic")
                        Spacer()
                        Text("\(TTSService.shared.activeEngineLabel) · \(String(format: "%.1fx", settings.ttsRate * 2))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // 备份与同步（WebDAV 自动备份 + 恢复前预览 + 兼容安卓阅读 3.0 备份包）
            Section("备份与同步（兼容安卓开源阅读 3.0 备份包）") {
                NavigationLink {
                    WebDAVSettingsView()
                } label: {
                    HStack {
                        Label("WebDAV 云端同步", systemImage: "icloud.and.arrow.up")
                        Spacer()
                        Text(settings.webdavUsername.isEmpty ? "未配置" : (settings.webdavAutoBackup ? "自动备份中" : "已配置"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Button { exportLocalBackup() } label: {
                    Label("导出本地备份 (.zip)", systemImage: "square.and.arrow.up")
                }

                Button { showRestoreFilePicker = true } label: {
                    Label("从本地备份恢复 (.zip，恢复前预览)", systemImage: "arrow.down.doc")
                }
            }

            // 缓存与存储管理
            Section("存储与离线缓存管理") {
                Toggle("仅 Wi-Fi 环境下离线缓存章节", isOn: $settings.cacheOnlyOnWiFi)

                HStack {
                    Label("在线章节离线缓存", systemImage: "doc.text")
                    Spacer()
                    Text(formatBytes(chapterCacheBytes))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Label("封面图片磁盘缓存", systemImage: "photo")
                    Spacer()
                    Text(formatBytes(coverCacheBytes))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Button(role: .destructive) { clearAllChapterCache() } label: {
                    Label("清理在线章节缓存", systemImage: "trash")
                }

                Button(role: .destructive) {
                    ImageCacheService.shared.clearDiskCache()
                    coverCacheBytes = 0
                    alertMessage = "已清理封面图片内存与磁盘缓存"
                } label: {
                    Label("清理封面图片缓存", systemImage: "photo.on.rectangle")
                }
            }

            // 开源协议与版权合规
            Section("关于与开源合规") {
                NavigationLink {
                    OpenSourceLicenseView()
                } label: {
                    Label("开源协议、版权声明与致谢", systemImage: "doc.plaintext")
                }
                HStack {
                    Text("版本")
                    Spacer()
                    Text("1.0.0 (SwiftUI 原生版)")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .appleBooksListSurface()
        .navigationTitle("我的")
        .navigationBarTitleDisplayMode(.large)
        .task {
            await refreshStatsAndCacheSizes()
        }
        .sheet(isPresented: Binding(
            get: { exportBackupURL != nil },
            set: { if !$0 { exportBackupURL = nil } }
        )) {
            if let url = exportBackupURL {
                ShareSheetView(activityItems: [url])
            }
        }
        .fileImporter(isPresented: $showRestoreFilePicker, allowedContentTypes: [.zip], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    let preview = try BackupManager.previewBackupZIP(data: data)
                    pendingRestoreData = data
                    pendingRestorePreview = preview
                } catch {
                    AppLogger.backup.error("预览本地备份包失败: \(error.localizedDescription, privacy: .public)")
                    alertMessage = "备份包解析失败：\(error.localizedDescription)"
                }
            }
        }
        .alert("确认恢复备份？", isPresented: Binding(
            get: { pendingRestorePreview != nil },
            set: {
                if !$0 {
                    pendingRestorePreview = nil
                    pendingRestoreData = nil
                }
            }
        )) {
            Button("取消", role: .cancel) {
                pendingRestorePreview = nil
                pendingRestoreData = nil
            }
            Button("确认恢复") {
                if let data = pendingRestoreData {
                    do {
                        alertMessage = try BackupManager.restoreFromBackupZIP(data: data, modelContext: modelContext)
                        Task { await refreshStatsAndCacheSizes() }
                    } catch {
                        AppLogger.backup.error("执行本地备份恢复失败: \(error.localizedDescription, privacy: .public)")
                        alertMessage = "恢复失败：\(error.localizedDescription)"
                    }
                }
                pendingRestorePreview = nil
                pendingRestoreData = nil
            }
        } message: {
            Text(pendingRestorePreview?.descriptionText ?? "")
        }
        .alert("提示", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private func refreshStatsAndCacheSizes() async {
        let container = modelContext.container
        let actor = BookSourceStoreActor.shared(for: container)
        let res = await actor.fetchPage(group: "全部", query: "", offset: 0, limit: 1)
        let chapterActor = ChapterStoreActor(modelContainer: container)
        let chapBytes = await chapterActor.cachedContentSizeBytes()
        let imgBytes = await ImageCacheService.shared.diskCacheSizeBytes()
        await MainActor.run {
            enabledSourceCount = res.stats.enabledCount
            totalSourceCount = res.stats.totalCount
            chapterCacheBytes = chapBytes
            coverCacheBytes = imgBytes
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 KB" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func statColumn(value: String, label: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func exportLocalBackup() {
        do {
            exportBackupURL = try BackupManager.createBackupFileURL(modelContext: modelContext)
        } catch {
            AppLogger.backup.error("导出本地备份失败: \(error.localizedDescription, privacy: .public)")
            alertMessage = "生成备份失败：\(error.localizedDescription)"
        }
    }

    private func clearAllChapterCache() {
        let container = modelContext.container
        Task {
            let actor = ChapterStoreActor(modelContainer: container)
            let cleared = await actor.clearCache(bookUrl: nil)
            chapterCacheBytes = 0
            alertMessage = "已后台清理 \(cleared) 章离线缓存内容"
        }
    }
}

/// 开源协议、上游版权与免责声明页（以安卓开源阅读 Legado 原项目为核心参考，完整保留 GPL-3.0 协议）
struct OpenSourceLicenseView: View {
    var body: some View {
        List {
            Section("项目开源协议") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("GNU General Public License v3.0 (GPL-3.0)")
                        .font(.headline)
                    Text("本应用基于 Swift / SwiftUI / SwiftData 原生重写，托管于 ximing522/reader 的 ios-native 分支，完整保留仓库根目录 LICENSE（GPL-3.0）及上游版权声明，并在 ios/NOTICE.md 中详细标注了来源与全部修改。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            Section("核心参考开源项目与版权归属") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Legado（安卓开源阅读 3.0 原版源码）").font(.subheadline.weight(.semibold))
                    Text("github.com/gedoor/legado · GPL-3.0")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("功能对齐、书源 JSON 规范、规则解析引擎（AnalyzeRule/AnalyzeUrl/RuleAnalyzer）、排版个性化配置（ReadBookConfig）、TXT 分章正则、替换净化与 WebDAV 备份格式均以安卓原版 Legado 为基准参考。")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Reader（所在仓库上游基线）").font(.subheadline.weight(.semibold))
                    Text("github.com/hectorqin/reader · Copyright (C) 2022 hectorqin · GPL-3.0")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("第三方开源依赖（保留原协议，不转授权）") {
                VStack(alignment: .leading, spacing: 3) {
                    Text("SwiftSoup").font(.subheadline.weight(.semibold))
                    Text("MIT License · Copyright (c) Nabil Chatbi").font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("ZIPFoundation").font(.subheadline.weight(.semibold))
                    Text("MIT License · Copyright (c) Thomas Zoechling").font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("第三方内容免责声明") {
                Text("本软件仅作为中立的本地文档阅读器与网络规则解析工具，不内置、不托管、亦不对任何第三方书源、RSS 订阅或网络文学内容进行转授权。用户自行导入的书籍与书源版权归原作者及相关平台所有。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .appleBooksListSurface()
        .navigationTitle("开源协议与致谢")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// WebDAV 同步与备份管理页面（支持自动备份开关 + 云端恢复前预览确认）
struct WebDAVSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var settings = AppSettings.shared
    @State private var backups: [WebDAVService.RemoteBackupItem] = []
    @State private var isBusy: Bool = false
    @State private var statusMessage: String? = nil
    @State private var pendingCloudData: Data? = nil
    @State private var pendingCloudPreview: BackupPreviewSummary? = nil
    @State private var pendingCloudName: String = ""

    var body: some View {
        Form {
            Section("WebDAV 服务器配置（兼容坚果云 / Alist / 安卓开源阅读）") {
                TextField("服务器地址", text: $settings.webdavURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("账号 / 邮箱", text: $settings.webdavUsername)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("应用密码", text: $settings.webdavPassword)
                TextField("子目录名称（默认 legado）", text: $settings.webdavSubDir)
                    .textInputAutocapitalization(.never)
                Toggle("退到后台自动增量备份（每 6 小时）", isOn: $settings.webdavAutoBackup)
            }

            Section("操作") {
                Button("测试连接") { Task { await testConnection() } }.disabled(isBusy)
                Button("立即备份到 WebDAV") { Task { await performBackup() } }.disabled(isBusy)
                Button("刷新云端备份列表") { Task { await loadBackups() } }.disabled(isBusy)
            }

            if let statusMessage {
                Section("状态") {
                    Text(statusMessage).font(.caption).foregroundStyle(.secondary)
                }
            }

            if !backups.isEmpty {
                Section("云端备份（点击预览并恢复）") {
                    ForEach(backups) { item in
                        Button { Task { await previewCloudBackup(item) } } label: {
                            HStack {
                                Image(systemName: "doc.zipper").foregroundStyle(Color.accentColor)
                                Text(item.name).font(.subheadline).foregroundStyle(.primary)
                                Spacer()
                                Text("预览恢复").font(.caption).foregroundStyle(Color.accentColor)
                            }
                        }
                        .disabled(isBusy)
                    }
                }
            }
        }
        .appleBooksListSurface()
        .navigationTitle("WebDAV 同步")
        .navigationBarTitleDisplayMode(.inline)
        .alert("确认恢复云端备份「\(pendingCloudName)」？", isPresented: Binding(
            get: { pendingCloudPreview != nil },
            set: {
                if !$0 {
                    pendingCloudPreview = nil
                    pendingCloudData = nil
                }
            }
        )) {
            Button("取消", role: .cancel) {
                pendingCloudPreview = nil
                pendingCloudData = nil
            }
            Button("确认恢复") {
                if let data = pendingCloudData {
                    do {
                        statusMessage = try BackupManager.restoreFromBackupZIP(data: data, modelContext: modelContext)
                    } catch {
                        statusMessage = "恢复失败：\(error.localizedDescription)"
                    }
                }
                pendingCloudPreview = nil
                pendingCloudData = nil
            }
        } message: {
            Text(pendingCloudPreview?.descriptionText ?? "")
        }
    }

    private func testConnection() async {
        isBusy = true
        defer { isBusy = false }
        do {
            statusMessage = try await WebDAVService.shared.testConnection(
                serverUrl: settings.webdavURL,
                username: settings.webdavUsername,
                password: settings.webdavPassword,
                subDir: settings.webdavSubDir
            )
            await loadBackups()
        } catch {
            statusMessage = "连接失败：\(error.localizedDescription)"
        }
    }

    private func performBackup() async {
        isBusy = true
        defer { isBusy = false }
        do {
            let (zipData, fileName) = try BackupManager.createBackupZIP(modelContext: modelContext)
            try await WebDAVService.shared.uploadBackup(
                zipData: zipData,
                fileName: fileName,
                serverUrl: settings.webdavURL,
                username: settings.webdavUsername,
                password: settings.webdavPassword,
                subDir: settings.webdavSubDir
            )
            settings.lastAutoBackupTimestamp = Date().timeIntervalSince1970
            statusMessage = "备份成功：\(fileName)（\(zipData.count / 1024) KB）"
            await loadBackups()
        } catch {
            statusMessage = "备份失败：\(error.localizedDescription)"
        }
    }

    private func loadBackups() async {
        do {
            backups = try await WebDAVService.shared.listBackups(
                serverUrl: settings.webdavURL,
                username: settings.webdavUsername,
                password: settings.webdavPassword,
                subDir: settings.webdavSubDir
            )
        } catch {
            statusMessage = "获取备份列表失败：\(error.localizedDescription)"
        }
    }

    private func previewCloudBackup(_ item: WebDAVService.RemoteBackupItem) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let data = try await WebDAVService.shared.downloadBackup(
                from: item.href,
                username: settings.webdavUsername,
                password: settings.webdavPassword
            )
            let preview = try BackupManager.previewBackupZIP(data: data)
            pendingCloudName = item.name
            pendingCloudData = data
            pendingCloudPreview = preview
        } catch {
            statusMessage = "下载/预览失败：\(error.localizedDescription)"
        }
    }
}

/// 全部书签与划线笔记汇总页（支持导出 Markdown 笔记文件）
struct AllBookmarksView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BookmarkRecord.createdAt, order: .reverse) private var bookmarks: [BookmarkRecord]
    @State private var exportURL: URL? = nil

    var body: some View {
        List {
            if bookmarks.isEmpty {
                ContentUnavailableView(
                    "暂无书签与笔记",
                    systemImage: "bookmark",
                    description: Text("在阅读界面点击书签按钮，或长按选中正文点击「划线存笔记」即可记录。")
                )
            } else {
                ForEach(bookmarks) { bm in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(bm.bookName).font(.headline)
                            Spacer()
                            Text(bm.createdAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Text(bm.chapterTitle)
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                        if !bm.quoteText.isEmpty {
                            Text("“\(bm.quoteText)”")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                        if !bm.note.isEmpty {
                            Text("笔记：\(bm.note)")
                                .font(.caption)
                                .foregroundStyle(.primary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onDelete { offsets in
                    for idx in offsets { modelContext.delete(bookmarks[idx]) }
                    do {
                        try modelContext.save()
                    } catch {
                        AppLogger.storage.error("删除书签失败: \(error.localizedDescription, privacy: .public)")
                    }
                }
            }
        }
        .appleBooksListSurface()
        .navigationTitle("全部书签与笔记")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !bookmarks.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        exportMarkdown()
                    } label: {
                        Label("导出笔记", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityLabel("导出全部书签笔记为 Markdown")
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { exportURL != nil },
            set: { if !$0 { exportURL = nil } }
        )) {
            if let url = exportURL {
                ShareSheetView(activityItems: [url])
            }
        }
    }

    private func exportMarkdown() {
        var lines: [String] = ["# 阅读书签与划线笔记导出", ""]
        let grouped = Dictionary(grouping: bookmarks, by: \.bookName)
        for bookName in grouped.keys.sorted() {
            lines.append("## 《\(bookName)》")
            lines.append("")
            for bm in grouped[bookName] ?? [] {
                lines.append("### \(bm.chapterTitle)")
                if !bm.quoteText.isEmpty {
                    lines.append("> \(bm.quoteText)")
                }
                if !bm.note.isEmpty {
                    lines.append("- **笔记**：\(bm.note)")
                }
                lines.append("- **时间**：\(bm.createdAt.formatted(date: .numeric, time: .shortened))")
                lines.append("")
            }
        }
        let md = lines.joined(separator: "\n")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("Reader_Bookmarks_Notes.md")
        do {
            try md.write(to: tmp, atomically: true, encoding: .utf8)
            exportURL = tmp
        } catch {
            AppLogger.backup.error("导出书签 Markdown 失败: \(error.localizedDescription, privacy: .public)")
        }
    }
}
