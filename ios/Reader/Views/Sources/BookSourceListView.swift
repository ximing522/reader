import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import UIKit

/// 书源管理主页（HIG 中性列表 + 功能层分组胶囊 + URL/剪贴板/文件导入 + 导出 JSON 文件 + 批量校验与分组管理）
struct BookSourceListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BookSourceRecord.customOrder) private var records: [BookSourceRecord]

    @State private var searchText: String = ""
    @State private var selectedGroup: String = "全部"
    @State private var showURLImport: Bool = false
    @State private var importURLText: String = ""
    @State private var showFileImporter: Bool = false
    @State private var showNewSourceEditor: Bool = false
    @State private var editingRecord: BookSourceRecord? = nil
    @State private var showBatchRenameGroup: Bool = false
    @State private var batchGroupNameText: String = ""
    @State private var exportFileURL: URL? = nil

    @State private var isCheckingSources: Bool = false
    @State private var checkProgressText: String = ""
    @State private var isImporting: Bool = false
    @State private var alertMessage: String? = nil

    private var allGroups: [String] {
        var set = Set<String>()
        for rec in records {
            let parts = rec.bookSourceGroup
                .components(separatedBy: CharacterSet(charactersIn: ",，;；"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            for p in parts { set.insert(p) }
        }
        return ["全部", "已启用", "已禁用"] + set.sorted()
    }

    private var filteredRecords: [BookSourceRecord] {
        var list = records
        if selectedGroup == "已启用" {
            list = list.filter(\.enabled)
        } else if selectedGroup == "已禁用" {
            list = list.filter { !$0.enabled }
        } else if selectedGroup != "全部" {
            list = list.filter { $0.bookSourceGroup.localizedCaseInsensitiveContains(selectedGroup) }
        }

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            list = list.filter {
                $0.bookSourceName.localizedCaseInsensitiveContains(q)
                || $0.bookSourceUrl.localizedCaseInsensitiveContains(q)
                || $0.bookSourceGroup.localizedCaseInsensitiveContains(q)
            }
        }
        return list
    }

    var body: some View {
        ZStack {
            NeutralPageBackground()

            VStack(spacing: 0) {
                groupBar

                if isCheckingSources || isImporting {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.8)
                        Text(isImporting ? "正在解析导入书源…" : checkProgressText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }

                if filteredRecords.isEmpty {
                    emptyView
                } else {
                    List {
                        ForEach(filteredRecords) { rec in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(rec.bookSourceName)
                                            .font(.headline)
                                            .lineLimit(1)
                                        if !rec.bookSourceGroup.isEmpty {
                                            Text(rec.bookSourceGroup)
                                                .font(.caption2.weight(.medium))
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background(Color(.tertiarySystemFill), in: Capsule())
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Text(rec.bookSourceUrl)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .contentShape(Rectangle())
                                .onTapGesture { editingRecord = rec }

                                Spacer()

                                Toggle("启用 \(rec.bookSourceName)", isOn: Binding(
                                    get: { rec.enabled },
                                    set: { rec.enabled = $0; try? modelContext.save() }
                                ))
                                .labelsHidden()
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    modelContext.delete(rec)
                                    try? modelContext.save()
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                Button {
                                    editingRecord = rec
                                } label: {
                                    Label("编辑/调试", systemImage: "wrench.and.screwdriver")
                                }
                                .tint(.accentColor)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
        }
        .navigationTitle("书源 (\(records.filter(\.enabled).count)/\(records.count))")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $searchText, prompt: "搜索书源名称、分组或网址")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showURLImport = true
                    } label: {
                        Label("网络导入 (URL)", systemImage: "link.badge.plus")
                    }
                    Button {
                        importFromClipboard()
                    } label: {
                        Label("剪贴板导入 JSON", systemImage: "doc.on.clipboard")
                    }
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("本地文件导入 (.json)", systemImage: "folder.badge.plus")
                    }
                    Button {
                        showNewSourceEditor = true
                    } label: {
                        Label("新建书源", systemImage: "plus.square")
                    }
                    Divider()
                    Button {
                        Task { await checkSourcesHealth() }
                    } label: {
                        Label("校验当前列表书源有效性", systemImage: "checkmark.shield")
                    }
                    .disabled(isCheckingSources || filteredRecords.isEmpty)
                    Button {
                        batchToggleEnabled(true)
                    } label: {
                        Label("启用当前列表全部书源", systemImage: "checkmark.circle")
                    }
                    Button {
                        batchToggleEnabled(false)
                    } label: {
                        Label("禁用当前列表全部书源", systemImage: "xmark.circle")
                    }
                    Button {
                        batchGroupNameText = selectedGroup == "全部" ? "" : selectedGroup
                        showBatchRenameGroup = true
                    } label: {
                        Label("批量设置当前列表分组", systemImage: "tag")
                    }
                    Divider()
                    Button {
                        exportAllSourcesToClipboard()
                    } label: {
                        Label("复制当前书源 JSON", systemImage: "doc.on.doc")
                    }
                    Button {
                        prepareExportFile()
                    } label: {
                        Label("导出 bookSource.json 文件", systemImage: "square.and.arrow.up")
                    }
                    Divider()
                    Button(role: .destructive) {
                        deleteDisabledSources()
                    } label: {
                        Label("删除全部已禁用书源", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
                .accessibilityLabel("书源操作菜单")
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
            Text("支持单个书源或书源合集 JSON 链接（完全兼容安卓阅读 3.0 书源）")
        }
        .alert("批量设置书源分组", isPresented: $showBatchRenameGroup) {
            TextField("输入新分组名称（留空清除分组）", text: $batchGroupNameText)
            Button("取消", role: .cancel) {}
            Button("应用到当前 \(filteredRecords.count) 个书源") {
                let g = batchGroupNameText.trimmingCharacters(in: .whitespacesAndNewlines)
                for rec in filteredRecords { rec.bookSourceGroup = g }
                try? modelContext.save()
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.json, .plainText],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                var total = 0
                for url in urls {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url),
                       let count = try? saveSources(from: data) {
                        total += count
                    }
                }
                alertMessage = total > 0 ? "成功导入 \(total) 个书源" : "未能从文件中解析出有效书源"
            case .failure(let err):
                alertMessage = "打开文件失败：\(err.localizedDescription)"
            }
        }
        .sheet(item: $editingRecord) { rec in
            NavigationStack {
                BookSourceEditorView(existingRecord: rec)
            }
        }
        .sheet(isPresented: $showNewSourceEditor) {
            NavigationStack {
                BookSourceEditorView(existingRecord: nil)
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

    private var groupBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(allGroups, id: \.self) { g in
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

            Text("尚未导入书源")
                .font(.title2.weight(.bold))
            Text("完全兼容安卓开源阅读 (Legado 3.0) 书源格式，支持网络订阅链接、剪贴板或本地 JSON 一键导入。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)

            HStack(spacing: 12) {
                Button {
                    showURLImport = true
                } label: {
                    Label("网络导入", systemImage: "link")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .liquidGlassCapsule(isSelected: true, variant: .regular)
                }
                .buttonStyle(.plain)

                Button {
                    importFromClipboard()
                } label: {
                    Label("剪贴板导入", systemImage: "doc.on.clipboard")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .liquidGlassCapsule(variant: .regular)
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }

    // MARK: - 导入导出与批量校验

    private func importFromURL(_ urlStr: String) async {
        guard !urlStr.isEmpty else { return }
        isImporting = true
        defer { isImporting = false }
        do {
            let data = try await NetworkClient.shared.fetchData(urlString: urlStr)
            let count = try saveSources(from: data)
            alertMessage = "成功从网络导入 \(count) 个书源"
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
        do {
            let count = try saveSources(from: data)
            alertMessage = "成功从剪贴板导入 \(count) 个书源"
        } catch {
            alertMessage = "解析失败：\(error.localizedDescription)"
        }
    }

    private func saveSources(from data: Data) throws -> Int {
        let decoded = try LegadoBookSource.decodeSources(from: data)
        let existingMap = Dictionary(uniqueKeysWithValues: records.map { ($0.bookSourceUrl, $0) })
        for src in decoded {
            if let existing = existingMap[src.bookSourceUrl] {
                existing.update(from: src)
            } else {
                modelContext.insert(BookSourceRecord(from: src))
            }
        }
        try modelContext.save()
        return decoded.count
    }

    private func batchToggleEnabled(_ enabled: Bool) {
        for rec in filteredRecords { rec.enabled = enabled }
        try? modelContext.save()
    }

    private func deleteDisabledSources() {
        let disabled = records.filter { !$0.enabled }
        for rec in disabled { modelContext.delete(rec) }
        try? modelContext.save()
        alertMessage = "已清理 \(disabled.count) 个禁用书源"
    }

    private func exportAllSourcesToClipboard() {
        let sources = filteredRecords.compactMap { $0.toLegadoSource() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(sources), let str = String(data: data, encoding: .utf8) {
            UIPasteboard.general.string = str
            alertMessage = "已复制 \(sources.count) 个书源 JSON 到剪贴板"
        }
    }

    private func prepareExportFile() {
        let sources = filteredRecords.compactMap { $0.toLegadoSource() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        guard let data = try? encoder.encode(sources) else { return }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("bookSource.json")
        try? data.write(to: tmp)
        exportFileURL = tmp
    }

    private func checkSourcesHealth() async {
        let targets = filteredRecords
        guard !targets.isEmpty else { return }
        isCheckingSources = true
        defer {
            isCheckingSources = false
            checkProgressText = ""
        }

        var validCount = 0
        var invalidCount = 0
        for (idx, rec) in targets.enumerated() {
            checkProgressText = "正在校验 (\(idx + 1)/\(targets.count)) \(rec.bookSourceName)"
            guard let src = rec.toLegadoSource() else { continue }
            let testKey = src.ruleSearch?.checkKeyWord?.isEmpty == false ? src.ruleSearch!.checkKeyWord! : "我的"
            do {
                let res = try await WebBookService.shared.searchSingleSource(keyword: testKey, source: src, page: 1)
                if res.isEmpty {
                    rec.enabled = false
                    if !rec.bookSourceGroup.contains("失效") {
                        rec.bookSourceGroup = rec.bookSourceGroup.isEmpty ? "失效" : "\(rec.bookSourceGroup),失效"
                    }
                    invalidCount += 1
                } else {
                    rec.enabled = true
                    validCount += 1
                }
            } catch {
                rec.enabled = false
                if !rec.bookSourceGroup.contains("失效") {
                    rec.bookSourceGroup = rec.bookSourceGroup.isEmpty ? "失效" : "\(rec.bookSourceGroup),失效"
                }
                invalidCount += 1
            }
        }
        try? modelContext.save()
        alertMessage = "校验完成：有效 \(validCount) 个，已自动禁用失效源 \(invalidCount) 个"
    }
}

/// 系统原生分享表单桥接（用于导出 bookSource.json 与本地备份 ZIP）
struct ShareSheetView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
