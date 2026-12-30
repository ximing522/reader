import SwiftUI
import SwiftData

/// 书架分组管理弹窗（独立模块化拆出，统一 Apple Books 列表质感与错误日志）
struct GroupManageSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BookGroupRecord.sortOrder) private var groups: [BookGroupRecord]
    @State private var newGroupName: String = ""
    @State private var renamingGroup: BookGroupRecord? = nil
    @State private var renameText: String = ""
    @State private var errorMessage: String? = nil

    var body: some View {
        NavigationStack {
            ZStack {
                NeutralPageBackground()

                List {
                    Section("新建分组") {
                        HStack {
                            TextField("输入分组名称（如：玄幻、追更）", text: $newGroupName)
                            Button("添加") {
                                let trimmed = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmed.isEmpty else { return }
                                let nextId = (groups.map(\.groupId).max() ?? 0) + 1
                                modelContext.insert(BookGroupRecord(groupId: nextId, name: trimmed, sortOrder: nextId))
                                saveContext("新建书架分组")
                                newGroupName = ""
                            }
                            .fontWeight(.semibold)
                            .disabled(newGroupName.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }

                    Section("已有分组（点击可重命名）") {
                        if groups.isEmpty {
                            Text("暂无自定义分组").foregroundStyle(.secondary)
                        } else {
                            ForEach(groups) { g in
                                HStack {
                                    Button(g.name) {
                                        renamingGroup = g
                                        renameText = g.name
                                    }
                                    .foregroundStyle(.primary)
                                    Spacer()
                                    Toggle("显示分组 \(g.name)", isOn: Binding(
                                        get: { g.isVisible },
                                        set: {
                                            g.isVisible = $0
                                            saveContext("切换分组显示状态")
                                        }
                                    ))
                                    .labelsHidden()
                                }
                            }
                            .onDelete { offsets in
                                for idx in offsets { modelContext.delete(groups[idx]) }
                                saveContext("删除分组")
                            }
                        }
                    }
                }
                .appleBooksListSurface()
            }
            .navigationTitle("书架分组管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .alert("重命名分组", isPresented: Binding(
                get: { renamingGroup != nil },
                set: { if !$0 { renamingGroup = nil } }
            )) {
                TextField("新分组名称", text: $renameText)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty, let g = renamingGroup {
                        g.name = trimmed
                        saveContext("重命名分组")
                    }
                }
            }
            .alert("保存失败", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .appleBooksSheetStyle()
    }

    private func saveContext(_ action: String) {
        do {
            try modelContext.save()
        } catch {
            AppLogger.storage.error("\(action, privacy: .public)失败: \(error.localizedDescription, privacy: .public)")
            errorMessage = "\(action)失败：\(error.localizedDescription)"
        }
    }
}

/// 移动书籍分组弹窗
struct AssignGroupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BookGroupRecord.sortOrder) private var groups: [BookGroupRecord]
    let books: [Book]
    var onDone: (() -> Void)? = nil
    @State private var errorMessage: String? = nil

    var body: some View {
        NavigationStack {
            ZStack {
                NeutralPageBackground()

                List {
                    Button { assign(groupId: 0) } label: {
                        HStack {
                            Text("未分组").foregroundStyle(.primary)
                            Spacer()
                            if books.count == 1 && books[0].groupId == 0 {
                                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                    ForEach(groups) { g in
                        Button { assign(groupId: g.groupId) } label: {
                            HStack {
                                Text(g.name).foregroundStyle(.primary)
                                Spacer()
                                if books.count == 1 && books[0].groupId == g.groupId {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }
                }
                .appleBooksListSurface()
            }
            .navigationTitle("移动到分组 (\(books.count) 本)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .alert("操作失败", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .appleBooksSheetStyle()
    }

    private func assign(groupId: Int) {
        for book in books { book.groupId = groupId }
        do {
            try modelContext.save()
            onDone?()
            dismiss()
        } catch {
            AppLogger.storage.error("移动书籍分组失败: \(error.localizedDescription, privacy: .public)")
            errorMessage = "移动分组失败：\(error.localizedDescription)"
        }
    }
}
