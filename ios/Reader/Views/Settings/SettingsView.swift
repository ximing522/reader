import SwiftUI
import SwiftData
import AVFoundation
import UniformTypeIdentifiers

/// 「我的」与个性化设置中心（顶部醒目提供「阅读排版与个性化」入口，零主线程全量书源查询）
struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var books: [Book]
    @Query private var replaceRules: [ReplaceRuleRecord]
    @Query(sort: \BookmarkRecord.createdAt, order: .reverse) private var bookmarks: [BookmarkRecord]

    @State private var settings = AppSettings.shared
    @State private var enabledSourceCount: Int = 0
    @State private var totalSourceCount: Int = 0
    @State private var alertMessage: String? = nil
    @State private var exportBackupURL: URL? = nil
    @State private var showRestoreFilePicker: Bool = false

    var body: some View {
        ZStack {
            NeutralPageBackground()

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

            // 醒目置顶入口：阅读排版与个性化（直接对齐 Apple Books 主题 + 安卓开源阅读 ReadBookConfig）
            Section("个性化与排版") {
                NavigationLink {
                    ReaderSettingsSheet(isStandalone: true)
                } label: {
                    HStack(spacing: 14) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(settings.activeTheme.backgroundColor)
                            .frame(width: 42, height: 42)
                            .overlay {
                                Text("Aa")
                                    .font(.system(size: 16, weight: .bold, design: .serif))
                                    .foregroundStyle(settings.activeTheme.textColor)
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.8)
                            }

                        VStack(alignment: .leading, spacing: 3) {
                            Text("阅读排版与个性化")
                                .font(.headline)
                            Text("\(settings.activeTheme.name) · \(settings.fontFamily.rawValue) \(Int(settings.fontSize))pt · \(settings.pageTurnMode.displayName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.vertical, 4)
                }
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
                    Label("全部书签与笔记", systemImage: "bookmark")
                        .badge(bookmarks.count)
                }
            }

            // 备份与同步（WebDAV + 本地 ZIP）
            Section("备份与同步（兼容安卓开源阅读 3.0 备份包）") {
                NavigationLink {
                    WebDAVSettingsView()
                } label: {
                    HStack {
                        Label("WebDAV 云端同步", systemImage: "icloud.and.arrow.up")
                        Spacer()
                        Text(settings.webdavUsername.isEmpty ? "未配置" : "已配置")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Button { exportLocalBackup() } label: {
                    Label("导出本地备份 (.zip)", systemImage: "square.and.arrow.up")
                }

                Button { showRestoreFilePicker = true } label: {
                    Label("从本地备份恢复 (.zip)", systemImage: "arrow.down.doc")
                }
            }

            // 听书 TTS 设置
            Section("听书朗读 (TTS)") {
                HStack {
                    Text("朗读语速")
                    Slider(value: $settings.ttsRate, in: 0.35...0.70, step: 0.02)
                    Text(String(format: "%.2fx", settings.ttsRate * 2))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Picker("中文人声", selection: $settings.ttsVoiceIdentifier) {
                    Text("系统默认中文").tag("")
                    ForEach(TTSService.shared.availableChineseVoices, id: \.identifier) { voice in
                        Text("\(voice.name) (\(voice.language))").tag(voice.identifier)
                    }
                }
            }

            // 缓存与存储
            Section("存储管理") {
                Button(role: .destructive) { clearAllChapterCache() } label: {
                    Label("清理在线章节缓存", systemImage: "trash")
                }
                Button(role: .destructive) {
                    ImageCacheService.shared.clearDiskCache()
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
        }
        .navigationTitle("我的")
        .navigationBarTitleDisplayMode(.large)
        .task {
            let actor = BookSourceStoreActor.shared(for: modelContext.container)
            let res = await actor.fetchPage(group: "全部", query: "", offset: 0, limit: 1)
            enabledSourceCount = res.stats.enabledCount
            totalSourceCount = res.stats.totalCount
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
                    alertMessage = try BackupManager.restoreFromBackupZIP(data: data, modelContext: modelContext)
                } catch {
                    alertMessage = "恢复失败：\(error.localizedDescription)"
                }
            }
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
            alertMessage = "生成备份失败：\(error.localizedDescription)"
        }
    }

    private func clearAllChapterCache() {
        let container = modelContext.container
        Task {
            let actor = ChapterStoreActor(modelContainer: container)
            let cleared = await actor.clearCache(bookUrl: nil)
            alertMessage = "已后台清理 \(cleared) 章离线缓存内容"
        }
    }
}

/// 开源协议、上游版权与免责声明页（以安卓开源阅读 Legado 原项目为核心参考，完整保留 GPL-3.0 协议）
struct OpenSourceLicenseView: View {
    var body: some View {
        ZStack {
            NeutralPageBackground()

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
        }
        .navigationTitle("开源协议与致谢")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// WebDAV 同步与备份管理页面
struct WebDAVSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var settings = AppSettings.shared
    @State private var backups: [WebDAVService.RemoteBackupItem] = []
    @State private var isBusy: Bool = false
    @State private var statusMessage: String? = nil

    var body: some View {
        ZStack {
            NeutralPageBackground()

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
                Section("云端备份（点击恢复）") {
                    ForEach(backups) { item in
                        Button { Task { await restoreBackup(item) } } label: {
                            HStack {
                                Image(systemName: "doc.zipper").foregroundStyle(Color.accentColor)
                                Text(item.name).font(.subheadline).foregroundStyle(.primary)
                                Spacer()
                                Text("恢复").font(.caption).foregroundStyle(Color.accentColor)
                            }
                        }
                        .disabled(isBusy)
                    }
                }
            }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("WebDAV 同步")
        .navigationBarTitleDisplayMode(.inline)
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

    private func restoreBackup(_ item: WebDAVService.RemoteBackupItem) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let data = try await WebDAVService.shared.downloadBackup(
                from: item.href,
                username: settings.webdavUsername,
                password: settings.webdavPassword
            )
            statusMessage = try BackupManager.restoreFromBackupZIP(data: data, modelContext: modelContext)
        } catch {
            statusMessage = "恢复失败：\(error.localizedDescription)"
        }
    }
}

/// 全部书签汇总页
struct AllBookmarksView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BookmarkRecord.createdAt, order: .reverse) private var bookmarks: [BookmarkRecord]

    var body: some View {
        ZStack {
            NeutralPageBackground()

            List {
            if bookmarks.isEmpty {
                ContentUnavailableView("暂无书签", systemImage: "bookmark", description: Text("在阅读界面点击右上角书签按钮即可记录进度与批注。"))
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
                                .lineLimit(2)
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
                    try? modelContext.save()
                }
            }
            }
            .appleBooksListSurface()
        }
        .navigationTitle("全部书签")
        .navigationBarTitleDisplayMode(.inline)
    }
}
