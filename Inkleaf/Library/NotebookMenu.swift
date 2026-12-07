import PhotosUI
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

/// 更换封面（支持 4 大系列 21 款封面与相册自选图封面）。
struct ChangeCoverSheet: View {
    let notebook: Notebook
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var selectedCategory: CoverCategory? = nil
    @State private var photoItem: PhotosPickerItem? = nil

    private var currentNotebook: Notebook {
        library.notebooks.first(where: { $0.id == notebook.id }) ?? notebook
    }

    private var currentCover: CoverStyle {
        currentNotebook.cover
    }

    private var visibleCovers: [CoverStyle] {
        guard let selectedCategory else { return CoverStyle.allCases }
        return CoverStyle.allCases.filter { $0.category == selectedCategory }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                categoryButton(title: "全部", category: nil)
                                ForEach(CoverCategory.allCases) { cat in
                                    categoryButton(title: cat.title, category: cat)
                                }
                            }
                        }
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            Label("相册选图", systemImage: "photo.badge.plus")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("changeCover.customPhoto")
                    }

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 16)], spacing: 20) {
                        ForEach(visibleCovers) { style in
                            let selected = currentNotebook.customCoverAssetID == nil && currentCover == style
                            Button {
                                library.changeCover(id: notebook.id, to: style)
                            } label: {
                                VStack(spacing: 8) {
                                    CoverView(cover: style)
                                        .frame(height: 138)
                                        .overlay {
                                            if selected {
                                                RoundedRectangle(cornerRadius: 10)
                                                    .strokeBorder(.tint, lineWidth: 3)
                                            }
                                        }
                                    Text(style.title)
                                        .font(.caption.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("changeCover.\(style.rawValue)")
                        }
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
        .onChange(of: photoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await MainActor.run {
                        library.changeCover(id: notebook.id, to: currentCover, customCoverData: data)
                        dismiss()
                    }
                }
            }
        }
    }

    private func categoryButton(title: String, category: CoverCategory?) -> some View {
        let active = selectedCategory == category
        return Button {
            withAnimation(.easeOut(duration: 0.15)) { selectedCategory = category }
        } label: {
            Text(title)
                .font(.caption.weight(active ? .semibold : .medium))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(active ? Color.accentColor : Color.primary.opacity(0.06), in: Capsule())
                .foregroundStyle(active ? Color.white : .primary)
        }
        .buttonStyle(.plain)
    }
}
