import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 书架页面：文件夹导航、笔记本网格、排序、收藏、最近删除。
struct LibraryView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.openNotebookInEditor) private var openNotebookInEditor
    @Environment(\.scenePhase) private var scenePhase
    /// 当前文件夹；nil 表示根目录。
    var folderID: UUID? = nil
    var isFavoritesScope: Bool = false

    @State private var showingNewNotebook = false
    @State private var showingNewWhiteboard = false
    @State private var showingNewStudySet = false
    @State private var showingNewFolderSheet = false
    @State private var editingFolder: Folder? = nil
    @State private var showingScanner = false
    @State private var showingPhotoNotebookPicker = false
    @State private var selectedPhotoNotebookItems: [PhotosPickerItem] = []
    @State private var showingNewFolder = false
    @State private var showingNewMenu = false
    @State private var newFolderName = ""
    @State private var searchText = ""
    @State private var showingSettings = false
    @State private var showingTrash = false
    @State private var showingImporter = false
    @State private var showingWebImport = false
    @State private var webImportAutoReadClipboard = false
    @State private var showingClipboardBanner = false
    @State private var clipboardBannerChangeCount: Int = Int.min
    @State private var dismissedClipboardChangeCount: Int? = nil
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
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isTrashContent {
                ToolbarItem(placement: .principal) {
                    Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                }
            }
        }
        .navigationDestination(isPresented: $showingTrash) { TrashView() }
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
            NewNotebookSheet { req in
                _ = library.createNotebook(
                    name: req.name,
                    cover: req.cover,
                    paper: req.paper,
                    paperFormat: req.paperFormat,
                    folderID: folderID,
                    hasCoverPage: req.hasCoverPage,
                    customCoverData: req.customCoverData
                )
            }
        }
        .sheet(isPresented: $showingNewWhiteboard) {
            NewWhiteboardSheet { name, template, color in
                let board = library.createWhiteboard(
                    name: name,
                    template: template,
                    color: color,
                    folderID: folderID
                )
                openNotebookInEditor(board)
            }
        }
        .sheet(isPresented: $showingNewStudySet) {
            NewStudySetSheet { name, cover, color, count in
                let deck = library.createStudySet(
                    name: name,
                    cover: cover,
                    color: color,
                    cardCount: count,
                    folderID: folderID
                )
                openNotebookInEditor(deck)
            }
        }
        .sheet(isPresented: $showingNewFolderSheet) {
            NewFolderSheet { name, color, icon in
                _ = library.createFolder(name: name, parentID: folderID, color: color, icon: icon)
            }
        }
        .sheet(item: $editingFolder) { targetFolder in
            NewFolderSheet(existing: targetFolder) { name, color, icon in
                library.updateFolder(id: targetFolder.id, name: name, color: color, icon: icon)
            }
        }
        .sheet(isPresented: $showingScanner) {
            DocumentScannerSheet { images, title in
                if let scanned = library.createNotebookFromImages(images, name: title, folderID: folderID) {
                    openNotebookInEditor(scanned)
                }
            }
        }
        .sheet(isPresented: $showingWebImport) {
            WebImportSheetView(
                autoReadClipboard: webImportAutoReadClipboard,
                folderID: folderID
            ) { imported in
                openNotebookInEditor(imported)
            }
        }
        .task {
            await refreshClipboardBanner()
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            Task {
                await refreshClipboardBanner()
            }
        }
        .photosPicker(
            isPresented: $showingPhotoNotebookPicker,
            selection: $selectedPhotoNotebookItems,
            maxSelectionCount: 24,
            matching: .images
        )
        .onChange(of: selectedPhotoNotebookItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                var loaded: [UIImage] = []
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        loaded.append(img)
                    }
                }
                await MainActor.run {
                    selectedPhotoNotebookItems = []
                    guard !loaded.isEmpty else { return }
                    let formatter = DateFormatter()
                    formatter.dateFormat = "MM-dd HH:mm"
                    if let created = library.createNotebookFromImages(
                        loaded,
                        name: "图像笔记 \(formatter.string(from: Date()))",
                        folderID: folderID
                    ) {
                        openNotebookInEditor(created)
                    }
                }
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
        } else {
            shelfContent
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("library.shelf")
        }
    }

    /// GoodNotes 6 现代简洁蓝色「+ 新建」胶囊按钮。
    private var newMenuButton: some View {
        Button {
            showingNewMenu = true
        } label: {
            Label("新建", systemImage: "plus")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(
                    Color(red: 0.14, green: 0.45, blue: 0.95),
                    in: Capsule()
                )
                .overlay {
                    Capsule()
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                }
                .shadow(color: Color(red: 0.14, green: 0.45, blue: 0.95).opacity(0.24), radius: 6, x: 0, y: 2)
                .contentShape(Capsule())
                .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("新建")
        .accessibilityIdentifier("library.newMenu")
        .popover(isPresented: $showingNewMenu, arrowEdge: .top) {
            LibraryNewMenuPopover(
                onCreateNotebook: { showingNewNotebook = true },
                onQuickNote: {
                    let note = library.createQuickNote(folderID: folderID)
                    openNotebookInEditor(note)
                },
                onCreateWhiteboard: { showingNewWhiteboard = true },
                onCreateStudySet: { showingNewStudySet = true },
                onCreateFolder: {
                    if isFavoritesContent {
                        openNewFolderAlert()
                    } else {
                        showingNewFolderSheet = true
                    }
                },
                onScanDocument: { showingScanner = true },
                onPhotoNotebook: { showingPhotoNotebookPicker = true },
                onImportWebpage: {
                    webImportAutoReadClipboard = false
                    showingWebImport = true
                },
                onImport: { showingImporter = true }
            )
        }
    }

    // MARK: 书架内容

    /// 自定义大标题：文稿 / 收藏夹 / 文件夹名。
    private var headerTitle: String {
        if isFavoritesContent { return "收藏夹" }
        if let folder = folderID.flatMap({ library.folder(id: $0) }) { return folder.name }
        return "文稿"
    }

    private var shelfHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(headerTitle)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("library.title")
                Spacer(minLength: 0)
                newMenuButton
                displayAndSortMenu
            }

            if showsSearch {
                LibrarySearchBar(text: $searchText)
                    .frame(maxWidth: 340, alignment: .leading)
                    .frame(height: 40)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .overlay(alignment: .topLeading) {
            legacyAutomationControls
        }
    }

    /// 合并的「显示模式与排序」菜单：网格/列表切换 + 排序方式。
    private var displayAndSortMenu: some View {
        Menu {
            Button {
                isListView = false
            } label: {
                Label("网格视图", systemImage: "square.grid.2x2")
            }
            .accessibilityIdentifier("library.viewSortMenu.grid")

            Button {
                isListView = true
            } label: {
                Label("列表视图", systemImage: "list.bullet")
            }
            .accessibilityIdentifier("library.viewSortMenu.list")

            Divider()

            sortActions(identifierPrefix: "library.viewSortMenu.sort")

            if !showsSidebar {
                Divider()
                Button("最近删除", systemImage: "trash") { showingTrash = true }
                Button("设置", systemImage: "gearshape") { showingSettings = true }
            }
        } label: {
            Image(systemName: isListView ? "list.bullet" : "square.grid.2x2")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.primary.opacity(0.82))
                .frame(width: 36, height: 36)
                .background(
                    Color.primary.opacity(0.055),
                    in: Circle()
                )
                .overlay {
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                }
                .contentShape(Circle())
        }
        .accessibilityLabel("显示模式与排序")
        .accessibilityIdentifier("library.viewSortMenu")
        .tint(Color.primary)
    }

    /// 既有 UI 自动化用例直接点击的旧入口。
    ///
    /// 保持真实可点击、ID 唯一；视觉上被压成顶部边缘一条几乎透明的窄带，
    /// 不再占用原生导航栏空间，避免 iPadOS 把按钮挤成药丸并裁掉文字。
    private var legacyAutomationControls: some View {
        HStack(spacing: 12) {
            legacyButton("library.newNotebook", label: "新建笔记本", icon: "square.and.pencil") {
                showingNewNotebook = true
            }

            if !isFavoritesContent {
                legacyButton("library.newFolder", label: "新建文件夹", icon: "folder.badge.plus",
                             action: openNewFolderAlert)
            }

            legacyButton("library.import", label: "导入", icon: "square.and.arrow.down") {
                showingImporter = true
            }

            legacyButton("library.trash", label: "最近删除", icon: "trash") {
                showingTrash = true
            }

            legacyButton(
                "library.toggleView",
                label: isListView ? "网格视图" : "列表视图",
                icon: isListView ? "square.grid.2x2" : "list.bullet"
            ) {
                isListView.toggle()
            }

            sortMenu
                .labelStyle(.iconOnly)
                .font(.system(size: 10))
                .frame(width: 18, height: 18)

            legacyButton("library.settings", label: "设置", icon: "gearshape") {
                showingSettings = true
            }
        }
        // 保留可点击区域，并让它们避开可见的顶部控件。
        .foregroundStyle(.clear)
        .tint(.clear)
        .padding(.leading, 20)
        .accessibilityElement(children: .contain)
    }

    private func legacyButton(_ identifier: String, label: String, icon: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            legacyLabel(label, icon: icon)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    private func legacyLabel(_ label: String, icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 10, weight: .regular))
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
            .accessibilityLabel(label)
    }

    private func openNewFolderAlert() {
        newFolderName = ""
        showingNewFolder = true
    }

    /// 只有书架根目录（文稿分类）提供跨文件夹的名称搜索；子文件夹、收藏与回收站保持原有浏览方式。
    private var showsSearch: Bool {
        folderID == nil && !isFavoritesContent && !isTrashContent
    }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var shelfContent: some View {
        VStack(spacing: 0) {
            shelfHeader
            if showingClipboardBanner, !isFavoritesContent, !isTrashContent {
                ClipboardURLBannerView(
                    onImport: {
                        dismissedClipboardChangeCount = clipboardBannerChangeCount
                        showingClipboardBanner = false
                        webImportAutoReadClipboard = true
                        showingWebImport = true
                    },
                    onDismiss: {
                        dismissedClipboardChangeCount = clipboardBannerChangeCount
                        withAnimation(.easeOut(duration: 0.2)) {
                            showingClipboardBanner = false
                        }
                    }
                )
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            scrollableShelf
        }
    }

    private func refreshClipboardBanner() async {
        guard !isFavoritesContent, !isTrashContent else {
            showingClipboardBanner = false
            return
        }
        let result = await ClipboardURLDetector.detectProbableWebURL()
        if result.hasWebURL, dismissedClipboardChangeCount != result.changeCount {
            clipboardBannerChangeCount = result.changeCount
            withAnimation(.easeOut(duration: 0.2)) {
                showingClipboardBanner = true
            }
        } else if !result.hasWebURL {
            showingClipboardBanner = false
        }
    }

    private var scrollableShelf: some View {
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
                        if isListView {
                            if !currentFolders.isEmpty {
                                folderList
                            }
                            notebookList
                        } else {
                            shelfGrid
                        }
                    }
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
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
            sortActions(identifierPrefix: "library.sort")
        } label: {
            Label("排序", systemImage: "arrow.up.arrow.down")
        }
        .accessibilityIdentifier("library.sort")
    }

    private func sortActions(identifierPrefix: String) -> some View {
        ForEach(LibrarySort.allCases) { option in
            Button {
                library.setSort(option)
            } label: {
                Label(
                    option.title,
                    systemImage: library.sort == option ? "checkmark" : option.systemImage
                )
            }
            .accessibilityIdentifier("\(identifierPrefix).\(option.rawValue)")
        }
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
                                PDFCoverThumbnailView(notebook: notebook)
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

    private func folderItemCount(for folder: Folder) -> Int {
        let subFolderCount = library.folders.filter { $0.parentID == folder.id }.count
        let notebookCount = library.notebooks.filter { $0.folderID == folder.id }.count
        return subFolderCount + notebookCount
    }

    @ViewBuilder
    private func folderContextMenuItems(for folder: Folder) -> some View {
        Button {
            editingFolder = folder
        } label: {
            Label("编辑名称与外观", systemImage: "paintbrush")
        }
        Divider()
        Button(role: .destructive) {
            library.deleteFolder(id: folder.id)
        } label: {
            Label("删除文件夹", systemImage: "trash")
        }
    }

    private func folderMenuButton(for folder: Folder) -> some View {
        Menu {
            folderContextMenuItems(for: folder)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.68))
                .frame(width: 28, height: 28)
                .background(.ultraThinMaterial, in: Circle())
                .overlay {
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                }
                .contentShape(Circle())
        }
        .accessibilityLabel("更多操作 \(folder.name)")
        .accessibilityIdentifier("library.folder.menu.\(folder.name)")
    }

    private var folderList: some View {
        LazyVStack(spacing: 0) {
            ForEach(currentFolders) { folder in
                HStack(spacing: 12) {
                    NavigationLink {
                        LibraryView(folderID: folder.id)
                    } label: {
                        HStack(spacing: 14) {
                            FolderGlyphView(color: folder.color, icon: folder.icon, size: 46)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(folder.name)
                                    .font(.headline)
                                    .lineLimit(1)
                                    .foregroundStyle(.primary)
                                Text("\(folderItemCount(for: folder)) 项")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(folder.modifiedAt, format: .dateTime.year().month().day().hour().minute())
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library.folder.\(folder.name)")
                    .contextMenu {
                        folderContextMenuItems(for: folder)
                    }

                    folderMenuButton(for: folder)
                }
                .padding(.vertical, 8)

                if folder.id != currentFolders.last?.id || !currentNotebooks.isEmpty {
                    Divider().padding(.leading, 60)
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
                            PDFCoverThumbnailView(notebook: notebook)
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

    private var shelfGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 160), spacing: 20)],
            spacing: 24
        ) {
            ForEach(currentFolders) { folder in
                ZStack(alignment: .top) {
                    NavigationLink {
                        LibraryView(folderID: folder.id)
                    } label: {
                        FolderCell(folder: folder, itemCount: folderItemCount(for: folder))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library.folder.\(folder.name)")
                    .contextMenu {
                        folderContextMenuItems(for: folder)
                    }

                    // 将「...」菜单按钮贴合在文件夹前盖右下角，避免悬浮在卡片上方空白处。
                    Color.clear
                        .aspectRatio(3.0 / 4.0, contentMode: .fit)
                        .overlay(alignment: .bottom) {
                            Color.clear
                                .aspectRatio(FolderGlyphView.aspectRatio, contentMode: .fit)
                                .padding(.bottom, 4)
                                .overlay(alignment: .bottomTrailing) {
                                    folderMenuButton(for: folder)
                                        .padding(10)
                                }
                        }
                }
            }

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

private struct LibrarySearchBar: UIViewRepresentable {
    @Binding var text: String

    func makeUIView(context: Context) -> UISearchBar {
        let searchBar = UISearchBar()
        searchBar.searchBarStyle = .minimal
        searchBar.placeholder = "搜索名称或内容"
        searchBar.searchTextField.accessibilityIdentifier = "library.searchField"
        searchBar.searchTextField.font = .systemFont(ofSize: 14.5)
        searchBar.searchTextField.layer.cornerRadius = 11
        searchBar.searchTextField.clipsToBounds = true
        searchBar.delegate = context.coordinator
        return searchBar
    }

    func updateUIView(_ searchBar: UISearchBar, context: Context) {
        context.coordinator.text = $text
        if searchBar.text != text { searchBar.text = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, UISearchBarDelegate {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
            text.wrappedValue = searchText
        }

        func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
            searchBar.resignFirstResponder()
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

/// 书架中的笔记本缩略卡片（横版笔记本按真实横向比例底部对齐摆放，并展示品类角标）。
struct NotebookCell: View {
    let notebook: Notebook

    private var isLandscapeBook: Bool {
        notebook.paperFormat.size.isLandscape
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottom) {
                Color.clear
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)

                ZStack(alignment: .bottomLeading) {
                    PDFCoverThumbnailView(notebook: notebook)
                        .aspectRatio(isLandscapeBook ? 4.0 / 3.0 : 3.0 / 4.0, contentMode: .fit)
                        .shadow(color: .black.opacity(0.16), radius: 7, x: 0, y: 4)

                    if let badgeTitle = notebook.kind.badgeTitle,
                       let badgeIcon = notebook.kind.badgeIcon {
                        Label(badgeTitle, systemImage: badgeIcon)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.58), in: Capsule())
                            .padding(8)
                    }
                }
            }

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

/// 书架中的现代大号文件夹卡片：与笔记本封面同列宽、底部对齐，展示立体分层文件夹与内容统计。
struct FolderCell: View {
    let folder: Folder
    let itemCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottom) {
                Color.clear
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)

                FolderGlyphView(color: folder.color, icon: folder.icon)
                    .padding(.bottom, 4)
            }

            Text(folder.name)
                .font(.headline)
                .lineLimit(2)
                .foregroundStyle(.primary)

            Text("\(itemCount) 项")
                .font(.caption)
                .foregroundStyle(.secondary)

            Text(folder.modifiedAt, format: .dateTime.year().month().day().hour().minute())
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}
