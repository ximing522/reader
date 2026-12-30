import SwiftUI
import SwiftData
import AVFoundation

/// 「我的」与设置中心（WebDAV 同步、替换净化、全部书签、听书语音、缓存管理与关于）
struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var books: [Book]
    @Query private var sources: [BookSourceRecord]
    @Query private var replaceRules: [ReplaceRuleRecord]
    @Query(sort: \BookmarkRecord.createdAt, order: .reverse) private var bookmarks: [BookmarkRecord]

    @State private var settings = AppSettings.shared
    @State private var alertMessage: String? = nil

    var body: some View {
        ZStack {
            LiquidAmbientBackground()

            ScrollView {
                VStack(spacing: 16) {
                    statsHeaderCard

                    // 阅读管理分组
                    VStack(spacing: 0) {
                        NavigationLink {
                            ReplaceRuleListView()
                        } label: {
                            settingsRow(icon: "wand.and.stars", color: .purple, title: "替换净化规则", detail: "\(replaceRules.count) 条")
                        }
                        Divider().padding(.leading, 44)

                        NavigationLink {
                            AllBookmarksView()
                        } label: {
                            settingsRow(icon: "bookmark.fill", color: .orange, title: "全部书签与笔记", detail: "\(bookmarks.count) 条")
                        }
                        Divider().padding(.leading, 44)

                        NavigationLink {
                            WebDAVSettingsView()
                        } label: {
                            settingsRow(icon: "icloud.and.arrow.up", color: .blue, title: "WebDAV 备份与恢复", detail: settings.webdavUsername.isEmpty ? "未配置" : "已配置")
                        }
                    }
                    .liquidGlassCard(cornerRadius: 22, padding: 14)

                    // 听书语音设置
                    VStack(alignment: .leading, spacing: 12) {
                        Label("听书朗读设置 (TTS)", systemImage: "headphones")
                            .font(.headline)

                        HStack {
                            Text("朗读语速")
                                .font(.subheadline)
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
                        .font(.subheadline)
                    }
                    .liquidGlassCard(cornerRadius: 22, padding: 16)

                    // 缓存与数据维护
                    VStack(spacing: 0) {
                        Button {
                            clearAllChapterCache()
                        } label: {
                            settingsRow(icon: "trash", color: .red, title: "清理在线章节缓存", detail: "保留进度与书架")
                        }
                        .buttonStyle(.plain)
                    }
                    .liquidGlassCard(cornerRadius: 22, padding: 14)

                    // 关于
                    VStack(spacing: 6) {
                        Text("阅读 · iOS 原生版")
                            .font(.footnote.weight(.semibold))
                        Text("SwiftUI + SwiftData 原生重写 · 兼容 Legado 阅读 3.0 书源与备份格式")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.vertical, 12)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
        .navigationTitle("我的")
        .navigationBarTitleDisplayMode(.large)
        .alert("提示", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private var statsHeaderCard: some View {
        HStack(spacing: 0) {
            statColumn(value: "\(books.count)", label: "书架藏书")
            Divider().frame(height: 36)
            statColumn(value: "\(sources.filter(\.enabled).count)", label: "启用书源")
            Divider().frame(height: 36)
            statColumn(value: "\(bookmarks.count)", label: "阅读书签")
        }
        .liquidGlassCard(cornerRadius: 24, padding: 16)
    }

    private func statColumn(value: String, label: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(Color.accentColor)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func settingsRow(icon: String, color: Color, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
            Spacer()
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
    }

    private func clearAllChapterCache() {
        let chapters = (try? modelContext.fetch(FetchDescriptor<BookChapter>())) ?? []
        var cleared = 0
        for ch in chapters where ch.cachedContent != nil {
            ch.cachedContent = nil
            ch.isDownloaded = false
            cleared += 1
        }
        try? modelContext.save()
        alertMessage = "已清理 \(cleared) 章离线缓存内容"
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
        Form {
            Section("WebDAV 服务器配置（兼容坚果云 / Alist / 阅读3）") {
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
                Button("测试连接") { Task { await testConnection() } }
                    .disabled(isBusy)
                Button("立即备份到 WebDAV") { Task { await performBackup() } }
                    .disabled(isBusy)
                Button("刷新云端备份列表") { Task { await loadBackups() } }
                    .disabled(isBusy)
            }

            if let statusMessage {
                Section("状态") {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !backups.isEmpty {
                Section("云端备份（点击恢复）") {
                    ForEach(backups) { item in
                        Button {
                            Task { await restoreBackup(item) }
                        } label: {
                            HStack {
                                Image(systemName: "doc.zipper")
                                    .foregroundStyle(Color.accentColor)
                                Text(item.name)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("恢复")
                                    .font(.caption)
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .disabled(isBusy)
                    }
                }
            }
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
        List {
            if bookmarks.isEmpty {
                Text("暂无书签，在阅读界面点击右上角即可添加书签与批注。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(bookmarks) { bm in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(bm.bookName)
                                .font(.subheadline.weight(.semibold))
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
        .navigationTitle("全部书签")
        .navigationBarTitleDisplayMode(.inline)
    }
}
