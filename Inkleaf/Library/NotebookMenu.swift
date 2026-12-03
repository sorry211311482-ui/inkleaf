import SwiftUI

/// 长按笔记本弹出的操作菜单。
struct NotebookMenu: View {
    let notebook: Notebook
    @Environment(LibraryModel.self) private var library

    @State private var showingRename = false
    @State private var showingDeleteConfirm = false
    @State private var showingMove = false
    @State private var showingChangeCover = false
    @State private var newName = ""

    private var isFavorite: Bool {
        library.notebooks.first(where: { $0.id == notebook.id })?.isFavorite ?? false
    }

    var body: some View {
        Menu {
            Button {
                newName = notebook.name
                showingRename = true
            } label: {
                Label("重命名", systemImage: "pencil")
            }
            .accessibilityIdentifier("notebook.menu.rename")

            Button {
                library.toggleFavorite(id: notebook.id)
            } label: {
                Label(
                    isFavorite ? "取消收藏" : "收藏",
                    systemImage: isFavorite ? "star.slash" : "star"
                )
            }
            .accessibilityIdentifier("notebook.menu.favorite")

            Button {
                library.copyNotebook(id: notebook.id)
            } label: {
                Label("复制", systemImage: "doc.on.doc")
            }
            .accessibilityIdentifier("notebook.menu.copy")

            Button {
                showingChangeCover = true
            } label: {
                Label("更换封面", systemImage: "paintpalette")
            }
            .accessibilityIdentifier("notebook.menu.cover")

            Button {
                showingMove = true
            } label: {
                Label("移动", systemImage: "folder")
            }
            .accessibilityIdentifier("notebook.menu.move")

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
        .sheet(isPresented: $showingMove) {
            MoveDestinationSheet(notebook: notebook)
        }
        .sheet(isPresented: $showingChangeCover) {
            ChangeCoverSheet(notebook: notebook)
        }
    }
}

/// 选择把笔记本移动到哪个文件夹，或从当前文件夹移出到根目录。
struct MoveDestinationSheet: View {
    let notebook: Notebook
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        library.move(id: notebook.id, to: nil)
                        dismiss()
                    } label: {
                        HStack {
                            Label("书架", systemImage: "books.vertical")
                            Spacer()
                            if notebook.folderID == nil {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    .accessibilityIdentifier("move.destination.root")
                }

                Section("文件夹") {
                    ForEach(library.folders.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending })) { folder in
                        Button {
                            library.move(id: notebook.id, to: folder.id)
                            dismiss()
                        } label: {
                            HStack {
                                Label(folder.name, systemImage: "folder")
                                Spacer()
                                if notebook.folderID == folder.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        .accessibilityIdentifier("move.destination.\(folder.name)")
                    }
                }
            }
            .navigationTitle("移动到")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}

/// 更换封面。
struct ChangeCoverSheet: View {
    let notebook: Notebook
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss

    private var currentCover: CoverStyle {
        library.notebooks.first(where: { $0.id == notebook.id })?.cover ?? notebook.cover
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 16)], spacing: 20) {
                    ForEach(CoverStyle.allCases) { style in
                        Button {
                            library.changeCover(id: notebook.id, to: style)
                        } label: {
                            VStack(spacing: 8) {
                                CoverView(cover: style)
                                    .frame(height: 132)
                                    .overlay {
                                        if currentCover == style {
                                            RoundedRectangle(cornerRadius: 10)
                                                .strokeBorder(.tint, lineWidth: 3)
                                        }
                                    }
                                Text(style.title)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("changeCover.\(style.rawValue)")
                    }
                }
                .padding(20)
            }
            .navigationTitle("更换封面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
