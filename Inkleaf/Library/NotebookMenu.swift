import SwiftUI

/// 长按笔记本弹出的操作菜单。
struct NotebookMenu: View {
    let notebook: Notebook
    @Environment(LibraryModel.self) private var library

    @State private var showingRename = false
    @State private var showingDeleteConfirm = false
    @State private var newName = ""

    var body: some View {
        Menu {
            Button {
                newName = notebook.name
                showingRename = true
            } label: {
                Label("重命名", systemImage: "pencil")
            }
            .accessibilityIdentifier("notebook.menu.rename")

            Divider()

            Button(role: .destructive) {
                showingDeleteConfirm = true
            } label: {
                Label("删除", systemImage: "trash")
            }
            .accessibilityIdentifier("notebook.menu.delete")
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .padding(6)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("notebook.menu")
        .alert("重命名笔记本", isPresented: $showingRename) {
            TextField("名称", text: $newName)
                .accessibilityIdentifier("rename.field")
            Button("取消", role: .cancel) {}
            Button("保存") {
                library.rename(id: notebook.id, to: newName)
            }
            .accessibilityIdentifier("rename.save")
        } message: {
            Text("输入新的笔记本名称。")
        }
        .alert("删除“\(notebook.name)”？", isPresented: $showingDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                library.delete(id: notebook.id)
            }
            .accessibilityIdentifier("confirmDelete.delete")
        } message: {
            Text("笔记本会移到“最近删除”，30 天内可以恢复。")
        }
    }
}
