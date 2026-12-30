import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import UIKit

/// 替换净化规则管理界面（支持新建/编辑/开关、网络 URL/剪贴板/本地 JSON 导入导出与实时测试）
struct ReplaceRuleListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ReplaceRuleRecord.sortOrder) private var rules: [ReplaceRuleRecord]

    @State private var showEditor: Bool = false
    @State private var editingRule: ReplaceRuleRecord? = nil
    @State private var showURLImport: Bool = false
    @State private var importURLText: String = ""
    @State private var showFileImporter: Bool = false
    @State private var exportFileURL: URL? = nil
    @State private var alertMessage: String? = nil

    var body: some View {
        Group {
            if rules.isEmpty {
                VStack(spacing: 16) {
                    ContentUnavailableView(
                        "暂无替换净化规则",
                        systemImage: "wand.and.stars",
                        description: Text("可一键导入预置常用去广告规则，或导入兼容安卓阅读 3.0 的替换规则 JSON。")
                    )
                    Button {
                        installPresetAdCleanRules()
                    } label: {
                        Label("一键导入预置去广告规则", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                            .liquidGlassCapsule(isSelected: true, variant: .regular)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                .background(NeutralPageBackground())
            } else {
                List {
                    ForEach(rules) { rule in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(rule.name)
                                        .font(.headline)
                                    if rule.isRegex {
                                        Text("正则")
                                            .font(.caption2.weight(.medium))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color(.tertiarySystemFill), in: Capsule())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text(rule.pattern)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if !rule.scope.isEmpty {
                                    Text("作用域：\(rule.scope)")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                editingRule = rule
                                showEditor = true
                            }

                            Spacer()

                            Toggle("启用 \(rule.name)", isOn: Binding(
                                get: { rule.isEnabled },
                                set: { rule.isEnabled = $0; try? modelContext.save() }
                            ))
                            .labelsHidden()
                        }
                    }
                    .onDelete { offsets in
                        for idx in offsets { modelContext.delete(rules[idx]) }
                        try? modelContext.save()
                    }
                }
                .appleBooksListSurface()
            }
        }
        .navigationTitle("替换净化 (\(rules.count))")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        editingRule = nil
                        showEditor = true
                    } label: {
                        Label("新建规则", systemImage: "plus")
                    }
                    Button {
                        installPresetAdCleanRules()
                    } label: {
                        Label("一键导入预置去广告规则", systemImage: "sparkles")
                    }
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
                    Divider()
                    Button {
                        exportToClipboard()
                    } label: {
                        Label("复制全部规则 JSON", systemImage: "doc.on.doc")
                    }
                    Button {
                        exportToFile()
                    } label: {
                        Label("导出 replaceRule.json 文件", systemImage: "square.and.arrow.up")
                    }
                    .disabled(rules.isEmpty)
                } label: {
                    Image(systemName: "plus.circle")
                }
                .accessibilityLabel("替换规则操作")
            }
        }
        .alert("网络导入替换规则", isPresented: $showURLImport) {
            TextField("输入替换规则 JSON 链接", text: $importURLText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) { importURLText = "" }
            Button("导入") {
                let url = importURLText.trimmingCharacters(in: .whitespacesAndNewlines)
                importURLText = ""
                Task { await importFromURL(url) }
            }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.json, .plainText], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    decodeAndInsert(data: data)
                }
            }
        }
        .sheet(isPresented: $showEditor) {
            NavigationStack {
                ReplaceRuleEditorSheet(existing: editingRule)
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
        .alert("替换规则", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private func importFromURL(_ urlStr: String) async {
        guard !urlStr.isEmpty else { return }
        do {
            let data = try await NetworkClient.shared.fetchData(urlString: urlStr)
            decodeAndInsert(data: data)
        } catch {
            alertMessage = "网络导入失败：\(error.localizedDescription)"
        }
    }

    private func importFromClipboard() {
        guard let text = UIPasteboard.general.string, let data = text.data(using: .utf8) else {
            alertMessage = "剪贴板为空"
            return
        }
        decodeAndInsert(data: data)
    }

    private func decodeAndInsert(data: Data) {
        if let list = try? JSONDecoder().decode([LegadoReplaceRuleDTO].self, from: data) {
            for dto in list { modelContext.insert(dto.toRecord()) }
            try? modelContext.save()
            alertMessage = "成功导入 \(list.count) 条替换规则"
        } else if let single = try? JSONDecoder().decode(LegadoReplaceRuleDTO.self, from: data) {
            modelContext.insert(single.toRecord())
            try? modelContext.save()
            alertMessage = "成功导入 1 条替换规则"
        } else {
            alertMessage = "JSON 格式无效"
        }
    }

    private func exportToClipboard() {
        let dtos = rules.map { LegadoReplaceRuleDTO(from: $0) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(dtos), let str = String(data: data, encoding: .utf8) {
            UIPasteboard.general.string = str
            alertMessage = "已复制 \(dtos.count) 条替换规则到剪贴板"
        }
    }

    private func exportToFile() {
        let dtos = rules.map { LegadoReplaceRuleDTO(from: $0) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        guard let data = try? encoder.encode(dtos) else {
            alertMessage = "导出替换规则失败"
            return
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("replaceRule.json")
        do {
            try data.write(to: tmp, options: .atomic)
            exportFileURL = tmp
        } catch {
            AppLogger.backup.error("导出 replaceRule.json 失败: \(error.localizedDescription, privacy: .public)")
            alertMessage = "导出失败：\(error.localizedDescription)"
        }
    }

    private func installPresetAdCleanRules() {
        let presets: [(name: String, pattern: String, replacement: String, isRegex: Bool)] = [
            ("去除网页网址与域名广告", #"(?i)(?:https?://|www\.)[a-z0-9\-\.]+\.[a-z]{2,}(?:/[^\s\u4e00-\u9fa5]*)?"#, "", true),
            ("去除求月票推荐票打赏行", #"(?m)^.*(?:求月票|求推荐票|求订阅|求收藏|打赏支持|投推荐票|点个收藏).*$"#, "", true),
            ("去除章末加群与最新章节提示", #"(?m)^.*(?:本章未完|请翻页|请记住本书首发域名|手机版阅读网址|加入书架方便阅读|书友群).*$"#, "", true),
            ("去除常见广告括号注脚", #"[（(]\s*(?:未完待续|本章完|求票|ps：|PS：)[^）)]{0,40}[）)]"#, "", true),
            ("合并异常连续空白符", #"[ \t]{3,}"#, " ", true)
        ]
        let existingNames = Set(rules.map(\.name))
        var added = 0
        var order = (rules.map(\.sortOrder).max() ?? 0) + 1
        for p in presets where !existingNames.contains(p.name) {
            modelContext.insert(ReplaceRuleRecord(
                name: p.name,
                groupName: "预置去广告",
                pattern: p.pattern,
                replacement: p.replacement,
                scope: "",
                isEnabled: true,
                isRegex: p.isRegex,
                scopeTitle: false,
                scopeContent: true,
                sortOrder: order
            ))
            order += 1
            added += 1
        }
        do {
            try modelContext.save()
            alertMessage = added > 0 ? "已导入 \(added) 条预置去广告净化规则并启用" : "预置去广告规则均已存在"
        } catch {
            AppLogger.storage.error("保存预置去广告规则失败: \(error.localizedDescription, privacy: .public)")
            alertMessage = "导入失败：\(error.localizedDescription)"
        }
    }
}

struct ReplaceRuleEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let existing: ReplaceRuleRecord?

    @State private var name: String = ""
    @State private var groupName: String = ""
    @State private var pattern: String = ""
    @State private var replacement: String = ""
    @State private var scope: String = ""
    @State private var isRegex: Bool = true
    @State private var scopeContent: Bool = true
    @State private var scopeTitle: Bool = false
    @State private var testInput: String = ""

    private var testOutput: String {
        guard !testInput.isEmpty, !pattern.isEmpty else { return "" }
        let snap = ReplaceRuleSnapshot(
            name: name, pattern: pattern, replacement: replacement, scope: "",
            isEnabled: true, isRegex: isRegex, scopeTitle: true, scopeContent: true
        )
        return ContentPurifier.purify(testInput, bookName: "", bookOrigin: "", rules: [snap])
    }

    var body: some View {
        Form {
            Section("规则定义") {
                TextField("规则名称（如：去除广告网址）", text: $name)
                TextField("分组（可选）", text: $groupName)
                TextField("匹配内容 / 正则表达式", text: $pattern)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("替换为（留空表示删除）", text: $replacement)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("作用域（书名或书源，逗号分隔，留空全局）", text: $scope)
                    .textInputAutocapitalization(.never)
            }

            Section("选项") {
                Toggle("使用正则表达式", isOn: $isRegex)
                Toggle("作用于正文", isOn: $scopeContent)
                Toggle("作用于章节标题", isOn: $scopeTitle)
            }

            Section("即时测试") {
                TextField("输入样本文本测试替换效果", text: $testInput)
                if !testOutput.isEmpty {
                    Text(testOutput)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(existing == nil ? "新建替换规则" : "编辑替换规则")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let r = existing {
                name = r.name
                groupName = r.groupName
                pattern = r.pattern
                replacement = r.replacement
                scope = r.scope
                isRegex = r.isRegex
                scopeContent = r.scopeContent
                scopeTitle = r.scopeTitle
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    guard !pattern.isEmpty else { return }
                    if let r = existing {
                        r.name = name.isEmpty ? pattern : name
                        r.groupName = groupName
                        r.pattern = pattern
                        r.replacement = replacement
                        r.scope = scope
                        r.isRegex = isRegex
                        r.scopeContent = scopeContent
                        r.scopeTitle = scopeTitle
                    } else {
                        modelContext.insert(ReplaceRuleRecord(
                            name: name.isEmpty ? pattern : name,
                            groupName: groupName,
                            pattern: pattern,
                            replacement: replacement,
                            scope: scope,
                            isEnabled: true,
                            isRegex: isRegex,
                            scopeTitle: scopeTitle,
                            scopeContent: scopeContent
                        ))
                    }
                    try? modelContext.save()
                    dismiss()
                }
                .disabled(pattern.isEmpty)
            }
        }
    }
}
