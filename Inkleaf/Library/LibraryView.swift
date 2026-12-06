import SwiftUI
import UniformTypeIdentifiers

/// 书架页面：文件夹导航、笔记本网格、排序、收藏、最近删除。
struct LibraryView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// 当前文件夹；nil 表示根目录。
    var folderID: UUID? = nil
    var isFavoritesScope: Bool = false

    @State private var showingNewNotebook = false
    @State private var showingNewFolder = false
    @State private var showingNewMenu = false
    @State private var newFolderName = ""
    @State private var searchText = ""
    @State private var showingSettings = false
    @State private var showingImporter = false
    @State private var importFailed = false
    @State private var sidebarSection: LibrarySidebarSection = .documents
    @AppStorage("library.listView") private var isListView = false

    /// 宽屏 iPad 书架根目录显示 GoodNotes 风格左侧分类栏。
    /// 收藏夹独立页面（从收藏区“全部”进入）保持原有的整页浏览方式。
    private var showsSidebar: Bool {
        folderID == nil && !isFavoritesScope && horizontalSizeClass == .regular
    }

    private var isFavoritesContent: Bool {
        isFavoritesScope || (showsSidebar && sidebarSection == .favorites)
    }

    private var isTrashContent: Bool {
        showsSidebar && sidebarSection == .trash
    }

    private var currentFolders: [Folder] {
        isFavoritesContent || isTrashContent ? [] : library.subfolders(in: folderID)
    }

    private var currentNotebooks: [Notebook] {
        isFavoritesContent ? library.favorites : library.notebooks(in: folderID)
    }

    private var title: String {
        if isTrashContent { return "最近删除" }
        if isFavoritesContent { return "收藏" }
        if let folder = folderID.flatMap({ library.folder(id: $0) }) { return folder.name }
        return "书架"
    }

    var body: some View {
        Group {
            if showsSidebar {
                HStack(spacing: 0) {
                    LibrarySidebarView(selection: $sidebarSection) {
                        showingSettings = true
                    }

                    mainContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                mainContent
            }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    isListView.toggle()
                } label: {
                    Label(
                        isListView ? "网格视图" : "列表视图",
                        systemImage: isListView ? "square.grid.2x2" : "list.bullet"
                    )
                }
                .accessibilityIdentifier("library.toggleView")

                sortMenu

                if !isFavoritesContent {
                    Button {
                        newFolderName = ""
                        showingNewFolder = true
                    } label: {
                        Label("新建文件夹", systemImage: "folder.badge.plus")
                    }
                    .accessibilityIdentifier("library.newFolder")
                }

                // 保留既有自动化入口：直接打开新建笔记本。
                Button {
                    showingNewNotebook = true
                } label: {
                    Label("新建笔记本", systemImage: "square.and.pencil")
                }
                .accessibilityIdentifier("library.newNotebook")

                Button {
                    showingImporter = true
                } label: {
                    Label("导入", systemImage: "square.and.arrow.down")
                }
                .accessibilityIdentifier("library.import")

                newMenuButton
            }
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink {
                    TrashView()
                } label: {
                    Label("最近删除", systemImage: "trash")
                }
                .accessibilityIdentifier("library.trash")
            }
            if !showsSidebar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingSettings = true
                    } label: {
                        Label("设置", systemImage: "gearshape")
                    }
                    .accessibilityIdentifier("library.settings")
                }
            }
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.pdf, .folder]) { result in
            if case .success(let url) = result {
                importFailed = library.importNotebook(from: url, folderID: folderID) == nil
            }
        }
        .alert("无法导入", isPresented: $importFailed) {
            Button("好", role: .cancel) {}
        } message: {
            Text("请选择 PDF 文件，或 Inkleaf 导出的 .inkleaf 文件夹。")
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView(settings: AppSettings.shared)
        }
        .sheet(isPresented: $showingNewNotebook) {
            NewNotebookSheet { name, cover, paper, paperFormat in
                _ = library.createNotebook(
                    name: name,
                    cover: cover,
                    paper: paper,
                    paperFormat: paperFormat,
                    folderID: folderID
                )
            }
        }
        .alert("新建文件夹", isPresented: $showingNewFolder) {
            TextField("文件夹名称", text: $newFolderName)
                .accessibilityIdentifier("newFolder.name")
            Button("取消", role: .cancel) {}
            Button("创建") {
                _ = library.createFolder(name: newFolderName, parentID: folderID)
            }
            .accessibilityIdentifier("newFolder.create")
        }
    }

    // MARK: 主区

    @ViewBuilder
    private var mainContent: some View {
        if isTrashContent {
            TrashView(embedded: true)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("library.shelf")
        } else if showsSearch {
            shelfContent
                .searchable(
                    text: $searchText,
                    placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "搜索名称或内容"
                )
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("library.shelf")
        } else {
            shelfContent
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("library.shelf")
        }
    }

    /// GoodNotes 蓝色「+ 新建」胶囊按钮。
    private var newMenuButton: some View {
        Button {
            showingNewMenu = true
        } label: {
            Label("新建", systemImage: "plus")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    Color(red: 0.20, green: 0.43, blue: 0.95).gradient,
                    in: Capsule()
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("新建")
        .accessibilityIdentifier("library.newMenu")
        .popover(isPresented: $showingNewMenu, arrowEdge: .top) {
            LibraryNewMenuPopover(
                onCreateNotebook: { showingNewNotebook = true },
                onCreateFolder: {
                    newFolderName = ""
                    showingNewFolder = true
                },
                onImport: { showingImporter = true }
            )
        }
    }

    // MARK: 书架内容

    /// 只有书架根目录（文稿分类）提供跨文件夹的名称搜索；子文件夹、收藏与回收站保持原有浏览方式。
    private var showsSearch: Bool {
        folderID == nil && !isFavoritesContent && !isTrashContent
    }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var shelfContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !isFavoritesContent, folderID != nil, !isSearching {
                    breadcrumbRow
                }

                if isSearching {
                    searchResultList
                } else {
                    if !isFavoritesContent, folderID == nil, !library.favorites.isEmpty {
                        favoriteStrip
                    }

                    if currentFolders.isEmpty && currentNotebooks.isEmpty {
                        emptyState
                    } else {
                        if !currentFolders.isEmpty {
                            folderRow
                        }
                        if isListView {
                            notebookList
                        } else {
                            notebookGrid
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    /// 文件夹路径：书架 › 课程 › 2026 秋，点按任一级可返回。
    private var breadcrumbRow: some View {
        let path = library.path(to: folderID)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                NavigationLink {
                    LibraryView()
                } label: {
                    Text("书架")
                }
                .accessibilityIdentifier("library.breadcrumb.root")

                ForEach(path) { folder in
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)

                    NavigationLink {
                        LibraryView(folderID: folder.id)
                    } label: {
                        Text(folder.name)
                    }
                    .accessibilityIdentifier("library.breadcrumb.\(folder.name)")
                }
            }
            .font(.subheadline)
        }
        .accessibilityIdentifier("library.breadcrumb")
    }

    /// 搜索结果：名称 + 所在文件夹路径，点按直接进入编辑器。
    private var searchResultList: some View {
        let nameResults = library.searchNotebooks(matching: searchText)
        let contentResults = library.searchContent(matching: searchText)
        return VStack(alignment: .leading, spacing: 12) {
            if nameResults.isEmpty && contentResults.isEmpty {
                ContentUnavailableView {
                    Label("没有找到笔记本", systemImage: "magnifyingglass")
                } description: {
                    Text("换个名称或关键词试试，也可以先用编辑器写入文本框内容。")
                }
                .accessibilityIdentifier("library.search.empty")
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
            } else {
                if !nameResults.isEmpty {
                    Text("找到 \(nameResults.count) 个笔记本")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("library.search.count")

                    LazyVStack(spacing: 0) {
                        ForEach(nameResults) { result in
                            NavigationLink(value: EditorRoute(notebook: result.notebook)) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(result.notebook.name)
                                        .font(.headline)
                                        .lineLimit(1)
                                        .foregroundStyle(.primary)
                                    Label(result.folderPathText, systemImage: "folder")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.search.result.\(result.notebook.name)")

                            if result.id != nameResults.last?.id {
                                Divider()
                            }
                        }
                    }
                }

                if !contentResults.isEmpty {
                    Text("内容匹配")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.top, nameResults.isEmpty ? 0 : 8)

                    LazyVStack(spacing: 0) {
                        ForEach(contentResults) { result in
                            ForEach(result.hits, id: \.pageID) { hit in
                                NavigationLink(value: EditorRoute(
                                    notebook: result.notebook,
                                    initialPageID: hit.pageID,
                                    initialSearchQuery: searchText
                                )) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("\(result.notebook.name) · 第 \(hit.pageNumber) 页")
                                            .font(.headline)
                                            .lineLimit(1)
                                            .foregroundStyle(.primary)
                                        Text(snippet(of: hit.text))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("library.search.content.\(result.notebook.name).\(hit.pageNumber)")

                                Divider()
                            }
                        }
                    }
                }
            }
        }
    }

    private func snippet(of text: String) -> String {
        guard let range = text.range(of: searchText, options: .caseInsensitive) else {
            return String(text.prefix(80))
        }
        let start = text.index(range.lowerBound, offsetBy: -20, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: 40, limitedBy: text.endIndex) ?? text.endIndex
        return String(text[start..<end])
    }

    // MARK: 子视图

    private var sortMenu: some View {
        Menu {
            ForEach(LibrarySort.allCases) { option in
                Button {
                    library.setSort(option)
                } label: {
                    Label(
                        option.title,
                        systemImage: library.sort == option ? "checkmark" : option.systemImage
                    )
                }
                .accessibilityIdentifier("library.sort.\(option.rawValue)")
            }
        } label: {
            Label("排序", systemImage: "arrow.up.arrow.down")
        }
        .accessibilityIdentifier("library.sort")
    }

    private var favoriteStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("收藏", systemImage: "star.fill")
                    .font(.headline)
                    .foregroundStyle(.yellow)
                Spacer()
                NavigationLink("全部") {
                    LibraryView(isFavoritesScope: true)
                }
                .font(.subheadline)
                .accessibilityIdentifier("library.favorites.all")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(library.favorites.prefix(5)) { notebook in
                        NavigationLink(value: EditorRoute(notebook: notebook)) {
                            VStack(spacing: 4) {
                                CoverView(cover: notebook.cover)
                                    .frame(width: 72, height: 96)
                                Text(notebook.name)
                                    .font(.caption2)
                                    .lineLimit(1)
                                    .frame(width: 72)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.bottom, 4)
    }

    private var folderRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(currentFolders) { folder in
                    NavigationLink {
                        LibraryView(folderID: folder.id)
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 44))
                                .foregroundStyle(.tint)
                            Text(folder.name)
                                .font(.caption)
                                .lineLimit(1)
                                .frame(width: 80)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library.folder.\(folder.name)")
                }
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label {
                Text(emptyTitle)
            } icon: {
                Image(systemName: isFavoritesContent ? "star" : "books.vertical")
            }
        } description: {
            Text(emptyMessage)
        } actions: {
            if !isFavoritesContent {
                Button("新建笔记本") {
                    showingNewNotebook = true
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("library.emptyState.create")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    private var emptyTitle: String {
        if isFavoritesContent { return "还没有收藏" }
        return folderID == nil ? "还没有笔记本" : "这个文件夹是空的"
    }

    private var emptyMessage: String {
        if isFavoritesContent {
            return "点笔记本卡片右上角的星标，就会出现在这里。"
        }
        return "点右上角的 + 新建一个笔记本，开始你的第一篇手写笔记。"
    }

    private var notebookList: some View {
        LazyVStack(spacing: 0) {
            ForEach(currentNotebooks) { notebook in
                HStack(spacing: 12) {
                    NavigationLink(value: EditorRoute(notebook: notebook)) {
                        HStack(spacing: 14) {
                            CoverView(cover: notebook.cover)
                                .frame(width: 44, height: 58)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(notebook.name)
                                    .font(.headline)
                                    .lineLimit(1)
                                    .foregroundStyle(.primary)
                                Text("\(notebook.pageCount) 页 · \(notebook.paper.title)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(notebook.modifiedAt, format: .dateTime.year().month().day().hour().minute())
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }

                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library.notebook.\(notebook.name)")

                    FavoriteStarButton(notebook: notebook)
                    NotebookMenu(notebook: notebook)
                }
                .padding(.vertical, 8)

                if notebook.id != currentNotebooks.last?.id {
                    Divider().padding(.leading, 58)
                }
            }
        }
    }

    private var notebookGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 160), spacing: 20)],
            spacing: 24
        ) {
            ForEach(currentNotebooks) { notebook in
                ZStack(alignment: .topTrailing) {
                    NavigationLink(value: EditorRoute(notebook: notebook)) {
                        NotebookCell(notebook: notebook)
                    }
                    .buttonStyle(.plain)
                    // -perfProbe 性能验收：记录点按卡片到 PDF 首页显示的耗时。
                    .simultaneousGesture(
                        TapGesture().onEnded { PerformanceProbe.markNotebookOpenStart() },
                        including: PerformanceProbe.isEnabled ? .all : .none
                    )
                    .accessibilityIdentifier("library.notebook.\(notebook.name)")

                    HStack(spacing: 2) {
                        NotebookMenu(notebook: notebook)
                        FavoriteStarButton(notebook: notebook)
                    }
                    .padding(8)
                }
            }
        }
    }
}

/// 卡片右上角的一键收藏星标：空心表示未收藏，实心金黄色表示已收藏。
struct FavoriteStarButton: View {
    let notebook: Notebook
    @Environment(LibraryModel.self) private var library

    private var isFavorite: Bool {
        library.notebooks.first(where: { $0.id == notebook.id })?.isFavorite ?? notebook.isFavorite
    }

    var body: some View {
        Button {
            library.toggleFavorite(id: notebook.id)
        } label: {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isFavorite ? Color.yellow : Color.primary.opacity(0.62))
                .frame(width: 30, height: 30)
                .background(.ultraThinMaterial, in: Circle())
                .overlay {
                    Circle()
                        .strokeBorder(Color.black.opacity(0.08))
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFavorite ? "取消收藏 \(notebook.name)" : "收藏 \(notebook.name)")
        .accessibilityAddTraits(isFavorite ? .isSelected : [])
        .accessibilityIdentifier("library.favorite.\(notebook.name)")
    }
}

/// 书架中的笔记本缩略卡片。
struct NotebookCell: View {
    let notebook: Notebook

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            CoverView(cover: notebook.cover)
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .shadow(color: .black.opacity(0.16), radius: 7, x: 0, y: 4)

            Text(notebook.name)
                .font(.headline)
                .lineLimit(2)
                .foregroundStyle(.primary)

            Text("\(notebook.pageCount) 页")
                .font(.caption)
                .foregroundStyle(.secondary)

            Text(notebook.modifiedAt, format: .dateTime.year().month().day().hour().minute())
                .font(.caption2)
                .foregroundStyle(.tertiary)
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
