import SwiftUI
import SwiftData

@main
struct ReaderApp: App {
    let modelContainer: ModelContainer
    @State private var importAlertMessage: String?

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
        // 避免自签证书（轻松签/全能签/Sideloadly/个人证书）携带 iCloud 权限时触发 CoreData 134060 启动闪退。
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        let storeURL = appSupport.appendingPathComponent("ReaderLocalStore.sqlite")

        let localConfig = ModelConfiguration(
            "ReaderLocalStore",
            schema: schema,
            url: storeURL,
            allowsSave: true,
            cloudKitDatabase: .none
        )

        if let container = try? ModelContainer(for: schema, configurations: [localConfig]) {
            self.modelContainer = container
        } else {
            // 若旧库损坏，清理后重建本地库
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: storeURL.path + suffix)
            }
            if let recreated = try? ModelContainer(for: schema, configurations: [localConfig]) {
                self.modelContainer = recreated
            } else {
                // 最终兜底：内存容器，确保任何环境下永不启动闪退
                let memConfig = ModelConfiguration(
                    schema: schema,
                    isStoredInMemoryOnly: true,
                    groupContainer: .none,
                    cloudKitDatabase: .none
                )
                self.modelContainer = try! ModelContainer(for: schema, configurations: [memConfig])
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            MainTabView()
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
        }
        .modelContainer(modelContainer)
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
                importAlertMessage = "备份恢复失败：\(error.localizedDescription)"
            }
        } else if ["txt", "epub", "pdf"].contains(ext) {
            let container = modelContainer
            Task {
                do {
                    let book = try await LocalBookImporter.importBookAsync(from: url, modelContainer: container, mainContext: context)
                    importAlertMessage = "已将《\(book.name)》导入书架（共 \(book.totalChapterNum) 章）"
                } catch {
                    importAlertMessage = "书籍导入失败：\(error.localizedDescription)"
                }
            }
        }
    }
}
