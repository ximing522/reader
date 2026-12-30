import SwiftUI
import SwiftData

@main
struct ReaderApp: App {
    @Environment(\.scenePhase) private var scenePhase
    let modelContainer: ModelContainer
    private let startupStorageWarning: String?

    @State private var importAlertMessage: String?
    @State private var storageWarningMessage: String?

    init() {
        let schema = Schema([
            Book.self,
            BookChapter.self,
            BookSourceRecord.self,
            ReplaceRuleRecord.self,
            BookmarkRecord.self,
            BookGroupRecord.self,
            RssSourceRecord.self
        ])

        // 显式指定本地沙盒 SQLite 路径并禁用 CloudKit / AppGroup 自动探测，
        // 避免自签证书（轻松签/全能签/Sideloadly/AltStore）携带 iCloud 权限时触发 CoreData 134060 启动闪退。
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        do {
            try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        } catch {
            AppLogger.storage.error("创建 Application Support 目录失败: \(error.localizedDescription, privacy: .public)")
        }
        let storeURL = appSupport.appendingPathComponent("ReaderLocalStore.sqlite")

        let localConfig = ModelConfiguration(
            "ReaderLocalStore",
            schema: schema,
            url: storeURL,
            allowsSave: true,
            cloudKitDatabase: .none
        )

        var resolvedContainer: ModelContainer? = nil
        var warning: String? = nil

        do {
            resolvedContainer = try ModelContainer(for: schema, configurations: [localConfig])
        } catch let firstError {
            AppLogger.storage.error("打开本地数据库失败: \(firstError.localizedDescription, privacy: .public)")
            // 保留损坏库副本以便排查，不静默丢弃数据
            let backupURL = appSupport.appendingPathComponent("ReaderLocalStore_corrupt_\(Int(Date().timeIntervalSince1970)).sqlite")
            if FileManager.default.fileExists(atPath: storeURL.path) {
                try? FileManager.default.copyItem(at: storeURL, to: backupURL)
            }
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: storeURL.path + suffix)
            }

            do {
                resolvedContainer = try ModelContainer(for: schema, configurations: [localConfig])
                warning = "检测到本地数据库文件异常（\(firstError.localizedDescription)），已将原文件备份并重建空库。请前往「我的 → WebDAV 同步 / 本地备份恢复」导入历史书架与书源。"
            } catch let secondError {
                AppLogger.storage.fault("重建本地数据库仍失败，切入临时内存模式: \(secondError.localizedDescription, privacy: .public)")
                let memConfig = ModelConfiguration(
                    schema: schema,
                    isStoredInMemoryOnly: true,
                    groupContainer: .none,
                    cloudKitDatabase: .none
                )
                do {
                    resolvedContainer = try ModelContainer(for: schema, configurations: [memConfig])
                    warning = "本地持久化存储暂不可用（\(secondError.localizedDescription)），当前处于临时内存模式，重启后数据将不会保留。请检查设备剩余空间并尽快通过「我的」页面备份数据。"
                } catch {
                    fatalError("无法初始化 SwiftData 容器: \(error)")
                }
            }
        }

        self.modelContainer = resolvedContainer!
        self.startupStorageWarning = warning
    }

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .onAppear {
                    if let startupStorageWarning, storageWarningMessage == nil {
                        storageWarningMessage = startupStorageWarning
                    }
                }
                .onOpenURL { url in
                    handleIncomingFile(url)
                }
                .alert("文件导入", isPresented: Binding(
                    get: { importAlertMessage != nil },
                    set: { if !$0 { importAlertMessage = nil } }
                )) {
                    Button("确定", role: .cancel) {}
                } message: {
                    Text(importAlertMessage ?? "")
                }
                .alert("数据库异常提醒", isPresented: Binding(
                    get: { storageWarningMessage != nil },
                    set: { if !$0 { storageWarningMessage = nil } }
                )) {
                    Button("我知道了", role: .cancel) {}
                } message: {
                    Text(storageWarningMessage ?? "")
                }
        }
        .modelContainer(modelContainer)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                BackupManager.triggerAutoBackupIfNeeded(modelContext: modelContainer.mainContext)
            }
        }
    }

    @MainActor
    private func handleIncomingFile(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        let context = modelContainer.mainContext
        if ext == "json" {
            let container = modelContainer
            Task {
                do {
                    let data: Data = try await Task.detached(priority: .userInitiated) {
                        let accessed = url.startAccessingSecurityScopedResource()
                        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                        return try Data(contentsOf: url)
                    }.value
                    let actor = BookSourceStoreActor.shared(for: container)
                    let report = try await actor.importSourcesDetailed(from: data) { _, _ in }
                    if report.autoIsolatedCount > 0 {
                        importAlertMessage = "成功在后台导入 \(report.importedCount) 个书源（\(report.autoIsolatedCount) 个失效源已自动隔离）"
                    } else {
                        importAlertMessage = "成功在后台导入 \(report.importedCount) 个书源"
                    }
                } catch {
                    AppLogger.sourceImport.error("外部 JSON 书源导入失败: \(error.localizedDescription, privacy: .public)")
                    importAlertMessage = "书源导入失败：\(error.localizedDescription)"
                }
            }
        } else if ext == "zip" {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                importAlertMessage = try BackupManager.restoreFromBackupZIP(data: data, modelContext: context)
            } catch {
                AppLogger.backup.error("ZIP 备份恢复失败: \(error.localizedDescription, privacy: .public)")
                importAlertMessage = "备份恢复失败：\(error.localizedDescription)"
            }
        } else if ["txt", "epub", "pdf"].contains(ext) {
            let container = modelContainer
            Task {
                do {
                    let book = try await LocalBookImporter.importBookAsync(from: url, modelContainer: container, mainContext: context)
                    importAlertMessage = "已将《\(book.name)》导入书架（共 \(book.totalChapterNum) 章）"
                } catch {
                    AppLogger.storage.error("本地书籍导入失败: \(error.localizedDescription, privacy: .public)")
                    importAlertMessage = "书籍导入失败：\(error.localizedDescription)"
                }
            }
        }
    }
}
