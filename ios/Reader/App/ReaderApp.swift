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
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            self.modelContainer = try ModelContainer(for: schema, configurations: [config])
        } catch {
            fatalError("无法初始化 SwiftData 数据库: \(error)")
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
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let sources = try LegadoBookSource.decodeSources(from: data)
                let existing = (try? context.fetch(FetchDescriptor<BookSourceRecord>())) ?? []
                let map = Dictionary(uniqueKeysWithValues: existing.map { ($0.bookSourceUrl, $0) })
                for s in sources {
                    if let rec = map[s.bookSourceUrl] {
                        rec.update(from: s)
                    } else {
                        context.insert(BookSourceRecord(from: s))
                    }
                }
                try context.save()
                importAlertMessage = "成功导入 \(sources.count) 个书源"
            } catch {
                importAlertMessage = "书源导入失败：\(error.localizedDescription)"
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
            do {
                let book = try LocalBookImporter.importBook(from: url, modelContext: context)
                importAlertMessage = "已将《\(book.name)》导入书架（共 \(book.totalChapterNum) 章）"
            } catch {
                importAlertMessage = "书籍导入失败：\(error.localizedDescription)"
            }
        }
    }
}
