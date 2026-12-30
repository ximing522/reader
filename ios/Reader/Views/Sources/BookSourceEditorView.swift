import SwiftUI
import SwiftData

/// 书源编辑器与全模式实时调试器（对齐安卓开源阅读：可视化规则、JSON 源码、调试搜索 / 发现 URL / 详情 URL）
struct BookSourceEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let existingRecord: BookSourceRecord?

    @State private var mode: Int = 0 // 0: 表单, 1: 原始 JSON, 2: 实时调试
    @State private var source = LegadoBookSource()
    @State private var rawJSONText: String = ""

    @State private var debugInput: String = "凡人修仙传"
    @State private var debugLogs: [String] = []
    @State private var isDebugging: Bool = false
    @State private var errorAlert: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            Picker("编辑模式", selection: $mode) {
                Text("可视化规则").tag(0)
                Text("JSON 源码").tag(1)
                Text("实时调试").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .onChange(of: mode) { _, newValue in
                if newValue == 1 {
                    syncSourceToJSON()
                } else if newValue == 0 {
                    syncJSONToSource()
                }
            }

            switch mode {
            case 0:
                formEditorView
            case 1:
                rawJSONView
            default:
                debuggerView
            }
        }
        .navigationTitle(existingRecord == nil ? "新建书源" : source.bookSourceName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("保存") { saveSource() } }
        }
        .onAppear {
            if let existing = existingRecord, let decoded = existing.toLegadoSource() {
                source = decoded
                if let key = decoded.ruleSearch?.checkKeyWord, !key.isEmpty {
                    debugInput = key
                }
            }
            syncSourceToJSON()
        }
        .alert("错误", isPresented: Binding(
            get: { errorAlert != nil },
            set: { if !$0 { errorAlert = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(errorAlert ?? "")
        }
    }

    private var formEditorView: some View {
        Form {
            Section("基础信息") {
                TextField("书源名称", text: $source.bookSourceName)
                TextField("书源地址 (bookSourceUrl)", text: $source.bookSourceUrl)
                TextField("分组", text: optionalBinding(\.bookSourceGroup))
                TextField("搜索地址 (searchUrl)", text: optionalBinding(\.searchUrl))
                TextField("发现地址 (exploreUrl)", text: optionalBinding(\.exploreUrl))
                TextField("请求头 (header JSON)", text: optionalBinding(\.header))
                Toggle("启用书源", isOn: $source.enabled)
                Toggle("启用发现", isOn: $source.enabledExplore)
            }

            Section("搜索规则 (ruleSearch)") {
                TextField("书籍列表 (bookList)", text: searchBinding(\.bookList))
                TextField("书名 (name)", text: searchBinding(\.name))
                TextField("作者 (author)", text: searchBinding(\.author))
                TextField("详情链接 (bookUrl)", text: searchBinding(\.bookUrl))
                TextField("封面 (coverUrl)", text: searchBinding(\.coverUrl))
                TextField("最新章节 (lastChapter)", text: searchBinding(\.lastChapter))
                TextField("简介 (intro)", text: searchBinding(\.intro))
            }

            Section("详情规则 (ruleBookInfo)") {
                TextField("书名 (name)", text: infoBinding(\.name))
                TextField("作者 (author)", text: infoBinding(\.author))
                TextField("目录页链接 (tocUrl)", text: infoBinding(\.tocUrl))
                TextField("封面 (coverUrl)", text: infoBinding(\.coverUrl))
                TextField("简介 (intro)", text: infoBinding(\.intro))
            }

            Section("目录规则 (ruleToc)") {
                TextField("章节列表 (chapterList)", text: tocBinding(\.chapterList))
                TextField("章节名称 (chapterName)", text: tocBinding(\.chapterName))
                TextField("章节链接 (chapterUrl)", text: tocBinding(\.chapterUrl))
                TextField("目录下一页 (nextTocUrl)", text: tocBinding(\.nextTocUrl))
            }

            Section("正文规则 (ruleContent)") {
                TextField("正文内容 (content)", text: contentBinding(\.content))
                TextField("正文下一页 (nextContentUrl)", text: contentBinding(\.nextContentUrl))
                TextField("替换净化 (replaceRegex)", text: contentBinding(\.replaceRegex))
            }
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
    }

    private var rawJSONView: some View {
        TextEditor(text: $rawJSONText)
            .font(.system(.caption, design: .monospaced))
            .padding(12)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }

    private var debuggerView: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    TextField("搜索词 / 发现URL(标题::URL) / 详情URL", text: $debugInput)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        runDebug()
                    } label: {
                        if isDebugging {
                            ProgressView()
                        } else {
                            Text("开始调试")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isDebugging || debugInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("提示：输入关键词调试搜索；输入 http(s)://... 直接调试书籍详情、目录与首章正文；输入 标题::URL 调试发现规则。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(debugLogs.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(line.hasPrefix("✗") ? .red : (line.hasPrefix("✓") ? .green : .primary))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(14)
            }
            .contentSurfaceCard(cornerRadius: 16, padding: 0)
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    // MARK: - Bindings & Helpers

    private func optionalBinding(_ keyPath: WritableKeyPath<LegadoBookSource, String?>) -> Binding<String> {
        Binding(
            get: { source[keyPath: keyPath] ?? "" },
            set: { source[keyPath: keyPath] = $0.isEmpty ? nil : $0 }
        )
    }

    private func searchBinding(_ keyPath: WritableKeyPath<SearchRule, String?>) -> Binding<String> {
        Binding(
            get: { source.ruleSearch?[keyPath: keyPath] ?? "" },
            set: {
                if source.ruleSearch == nil { source.ruleSearch = SearchRule() }
                source.ruleSearch?[keyPath: keyPath] = $0.isEmpty ? nil : $0
            }
        )
    }

    private func infoBinding(_ keyPath: WritableKeyPath<BookInfoRule, String?>) -> Binding<String> {
        Binding(
            get: { source.ruleBookInfo?[keyPath: keyPath] ?? "" },
            set: {
                if source.ruleBookInfo == nil { source.ruleBookInfo = BookInfoRule() }
                source.ruleBookInfo?[keyPath: keyPath] = $0.isEmpty ? nil : $0
            }
        )
    }

    private func tocBinding(_ keyPath: WritableKeyPath<TocRule, String?>) -> Binding<String> {
        Binding(
            get: { source.ruleToc?[keyPath: keyPath] ?? "" },
            set: {
                if source.ruleToc == nil { source.ruleToc = TocRule() }
                source.ruleToc?[keyPath: keyPath] = $0.isEmpty ? nil : $0
            }
        )
    }

    private func contentBinding(_ keyPath: WritableKeyPath<ContentRule, String?>) -> Binding<String> {
        Binding(
            get: { source.ruleContent?[keyPath: keyPath] ?? "" },
            set: {
                if source.ruleContent == nil { source.ruleContent = ContentRule() }
                source.ruleContent?[keyPath: keyPath] = $0.isEmpty ? nil : $0
            }
        )
    }

    private func syncSourceToJSON() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(source), let str = String(data: data, encoding: .utf8) {
            rawJSONText = str
        }
    }

    private func syncJSONToSource() {
        guard let data = rawJSONText.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(LegadoBookSource.self, from: data) else {
            return
        }
        source = decoded
    }

    private func saveSource() {
        if mode == 1 {
            guard let data = rawJSONText.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(LegadoBookSource.self, from: data) else {
                errorAlert = "JSON 格式有误，请检查语法后再保存"
                return
            }
            source = decoded
        }

        guard !source.bookSourceUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorAlert = "书源地址 (bookSourceUrl) 不能为空"
            return
        }

        if let existing = existingRecord {
            existing.update(from: source)
        } else {
            modelContext.insert(BookSourceRecord(from: source))
        }
        try? modelContext.save()
        dismiss()
    }

    private func runDebug() {
        if mode == 1 { syncJSONToSource() }
        debugLogs = []
        isDebugging = true
        let targetSource = source
        let key = debugInput.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            let log: @Sendable (String) -> Void = { msg in
                Task { @MainActor in debugLogs.append(msg) }
            }
            if key.contains("::") {
                let urlPart = key.components(separatedBy: "::").dropFirst().joined(separator: "::")
                log("开始调试发现频道: \(urlPart)")
                do {
                    let books = try await WebBookService.shared.exploreBooks(source: targetSource, exploreUrl: urlPart, page: 1)
                    log("✓ 发现解析成功，共 \(books.count) 本书")
                    if let first = books.first {
                        log("  首本: 《\(first.name)》 \(first.bookUrl)")
                    }
                } catch {
                    log("✗ 发现调试异常: \(error.localizedDescription)")
                }
            } else if key.hasPrefix("http://") || key.hasPrefix("https://") {
                log("开始调试详情页 URL: \(key)")
                do {
                    let info = try await WebBookService.shared.fetchBookInfo(bookUrl: key, source: targetSource, log: log)
                    let chapters = try await WebBookService.shared.fetchChapterList(bookUrl: key, tocUrl: info.tocUrl, source: targetSource, log: log)
                    if let first = chapters.first {
                        let content = try await WebBookService.shared.fetchChapterContent(chapterUrl: first.url, baseUrl: first.baseUrl, source: targetSource, log: log)
                        log("✓ 首章正文预览:\n\(String(content.prefix(200)))")
                    }
                } catch {
                    log("✗ 详情调试异常: \(error.localizedDescription)")
                }
            } else {
                await WebBookService.shared.debugSource(source: targetSource, keyword: key, onLog: log)
            }
            await MainActor.run { isDebugging = false }
        }
    }
}
