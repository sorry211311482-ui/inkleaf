import SwiftUI

/// 书架页面。目前支持：空状态引导、新建笔记本、打开占位编辑器。
struct LibraryView: View {
    @Environment(LibraryModel.self) private var library
    @State private var showingNewNotebook = false

    var body: some View {
        Group {
            if library.notebooks.isEmpty {
                emptyState
            } else {
                notebookGrid
            }
        }
        .navigationTitle("书架")
        .accessibilityIdentifier("library.shelf")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingNewNotebook = true
                } label: {
                    Label("新建笔记本", systemImage: "plus")
                }
                .accessibilityIdentifier("library.newNotebook")
            }
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink {
                    TrashView()
                } label: {
                    Label("最近删除", systemImage: "trash")
                }
                .accessibilityIdentifier("library.trash")
            }
        }
        .sheet(isPresented: $showingNewNotebook) {
            NewNotebookSheet { name, cover, paper in
                _ = library.createNotebook(name: name, cover: cover, paper: paper)
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label {
                Text("还没有笔记本")
            } icon: {
                Image(systemName: "books.vertical")
            }
        } description: {
            Text("点右上角的 + 新建一个笔记本，开始你的第一篇手写笔记。")
        } actions: {
            Button("新建笔记本") {
                showingNewNotebook = true
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("library.emptyState.create")
        }
        .accessibilityIdentifier("library.emptyState")
    }

    private var notebookGrid: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 160), spacing: 20)],
                spacing: 24
            ) {
                ForEach(library.notebooks) { notebook in
                    VStack(alignment: .trailing, spacing: 4) {
                        HStack(alignment: .top, spacing: 4) {
                            NavigationLink(value: notebook) {
                                NotebookCell(notebook: notebook)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.notebook.\(notebook.name)")

                            NotebookMenu(notebook: notebook)
                        }
                    }
                }
            }
            .padding(20)
        }
    }
}

/// 书架中的笔记本缩略卡片。
struct NotebookCell: View {
    let notebook: Notebook

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CoverView(cover: notebook.cover)
                .aspectRatio(3.0 / 4.0, contentMode: .fit)

            Text(notebook.name)
                .font(.headline)
                .lineLimit(1)
                .foregroundStyle(.primary)

            Text(notebook.modifiedAt, format: .dateTime.month().day().hour().minute())
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// 笔记本封面。纯色渐变 + 书脊，后续功能可替换为更精细的封面。
struct CoverView: View {
    let cover: CoverStyle

    var body: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(gradient)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(.black.opacity(0.18))
                    .frame(width: 8)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(.black.opacity(0.08))
            }
    }

    private var gradient: LinearGradient {
        let colors: [Color]
        switch cover {
        case .forest: colors = [.init(red: 0.20, green: 0.42, blue: 0.34), .init(red: 0.10, green: 0.26, blue: 0.22)]
        case .ocean: colors = [.init(red: 0.22, green: 0.44, blue: 0.62), .init(red: 0.10, green: 0.24, blue: 0.40)]
        case .sunset: colors = [.init(red: 0.85, green: 0.52, blue: 0.36), .init(red: 0.62, green: 0.28, blue: 0.30)]
        case .plum: colors = [.init(red: 0.48, green: 0.30, blue: 0.50), .init(red: 0.28, green: 0.16, blue: 0.34)]
        case .slate: colors = [.init(red: 0.38, green: 0.41, blue: 0.45), .init(red: 0.22, green: 0.24, blue: 0.27)]
        case .sand: colors = [.init(red: 0.80, green: 0.71, blue: 0.55), .init(red: 0.62, green: 0.52, blue: 0.38)]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
