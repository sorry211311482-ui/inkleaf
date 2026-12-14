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
    @AppStorage("library.sidebarCollapsed") private var isSidebarCollapsed = false

    /// 宽屏 iPad 书架根目录支持 GoodNotes 风格左侧分类栏（可折叠）。
    /// 收藏夹独立页面（从收藏区“全部”进入）保持原有的整页浏览方式。
    private var canShowSidebar: Bool {
        folderID == nil && !isFavoritesScope && horizontalSizeClass == .regular
    }

    private var showsSidebar: Bool {
        canShowSidebar && !isSidebarCollapsed
    }

    private var isFavoritesContent: Bool {
        isFavoritesScope || (canShowSidebar && sidebarSection == .favorites)
    }

    private var isTrashContent: Bool {
        canShowSidebar && sidebarSection == .trash
    }

    private func toggleSidebar() {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            isSidebarCollapsed.toggle()
        }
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
            if canShowSidebar {
                HStack(spacing: 0) {
                    if showsSidebar {
                        LibrarySidebarView(
                            selection: $sidebarSection,
                            onCollapse: { toggleSidebar() },
                            onOpenSettings: { showingSettings = true }
                        )
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    }

                    mainContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background {
                    // 键盘快捷键 ⌘⌥S 快速切换左侧书架分类栏。
                    Button("") { toggleSidebar() }
                        .keyboardShortcut("s", modifiers: [.command, .option])
                        .frame(width: 0, height: 0)
                        .opacity(0)
                        .accessibilityHidden(true)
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
            TrashView(
                embedded: true,
                onExpandSidebar: (canShowSidebar && isSidebarCollapsed) ? { toggleSidebar() } : nil,
                onSelectSection: { section in sidebarSection = section },
                onOpenSettings: { showingSettings = true }
            )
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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                if canShowSidebar && isSidebarCollapsed {
                    Button(action: toggleSidebar) {
                        Image(systemName: "sidebar.left")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.78))
                            .frame(width: 32, height: 32)
                            .background(Color.primary.opacity(0.055), in: Circle())
                            .overlay {
                                Circle()
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("展开侧边栏")
                    .accessibilityIdentifier("library.sidebar.toggle")
                }

                Text(headerTitle)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("library.title")

                Spacer(minLength: 8)

                if showsSearch && horizontalSizeClass == .regular {
                    LibrarySearchBar(text: $searchText)
                        .frame(minWidth: 200, idealWidth: 236, maxWidth: 248)
                        .frame(height: 34)
                }

                newMenuButton
                displayAndSortMenu
            }

            if showsSearch && horizontalSizeClass != .regular {
                LibrarySearchBar(text: $searchText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 36)
            }

            if !isSearching {
                sortIndicatorBar
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 14)
        .padding(.bottom, 4)
        .overlay(alignment: .topLeading) {
            legacyAutomationControls
        }
    }

    /// 大标题下方的轻量化单行排序条（24 pt），直观展示并切换当前排序方式。
    private var sortIndicatorBar: some View {
        HStack(spacing: 0) {
            Menu {
                sortActions(identifierPrefix: "library.sortBar")
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 11, weight: .medium))
                    Text(library.sort.title)
                        .font(.system(size: 12.5, weight: .medium))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .foregroundStyle(.secondary)
                .padding(.trailing, 8)
                .frame(height: 24)
                .contentShape(Capsule())
            }
            .accessibilityLabel("排序方式：\(library.sort.title)")
            .accessibilityIdentifier("library.sortBar")

            Spacer(minLength: 0)
        }
        .frame(height: 24)
    }

    /// 合并的「显示模式与排序」菜单：网格/列表切换 + 排序方式；折叠态或窄屏补齐分类与设置入口。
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
                if canShowSidebar {
                    ForEach(LibrarySidebarSection.allCases) { section in
                        Button {
                            sidebarSection = section
                        } label: {
                            Label(
                                section.title,
                                systemImage: sidebarSection == section ? "checkmark" : section.systemImage
                            )
                        }
                        .accessibilityIdentifier("library.viewSortMenu.section.\(section.rawValue)")
                    }
                    Divider()
                    Button("设置", systemImage: "gearshape") { showingSettings = true }
                        .accessibilityIdentifier("library.viewSortMenu.settings")
                } else {
                    Button("最近删除", systemImage: "trash") { showingTrash = true }
                    Button("设置", systemImage: "gearshape") { showingSettings = true }
                }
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
            .padding(.horizontal, 28)
            .padding(.top, 12)
            .padding(.bottom, 28)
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

    private func folderTitleMenuButton(for folder: Folder) -> some View {
        Menu {
            folderContextMenuItems(for: folder)
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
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
                                Text("\(LibraryDateFormatter.string(from: folder.modifiedAt)) · \(folderItemCount(for: folder)) 项")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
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
                                Text(LibraryDateFormatter.string(from: notebook.modifiedAt))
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
                    NotebookMenu(notebook: notebook, style: .ellipsis)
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
            columns: [GridItem(.adaptive(minimum: 168, maximum: 210), spacing: 30)],
            spacing: 32
        ) {
            ForEach(currentFolders) { folder in
                VStack(alignment: .center, spacing: 8) {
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

                    VStack(alignment: .center, spacing: 3) {
                        HStack(alignment: .center, spacing: 2) {
                            NavigationLink {
                                LibraryView(folderID: folder.id)
                            } label: {
                                Text(folder.name)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                            }
                            .buttonStyle(.plain)

                            folderTitleMenuButton(for: folder)
                        }

                        Text("\(LibraryDateFormatter.string(from: folder.modifiedAt)) · \(folderItemCount(for: folder)) 项")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 4)
                }
            }

            ForEach(currentNotebooks) { notebook in
                NotebookGridCard(notebook: notebook)
            }
        }
    }
}

/// 书架卡片中文本地化相对/简洁时间格式化器。
enum LibraryDateFormatter {
    private static let zhLocale = Locale(identifier: "zh_Hans_CN")

    static func string(
        from date: Date,
        now: Date = Date(),
        calendar: Calendar = .current,
        timeZone: TimeZone? = nil
    ) -> String {
        var cal = calendar
        cal.locale = zhLocale
        if let timeZone {
            cal.timeZone = timeZone
        }

        let timeFormatter = DateFormatter()
        timeFormatter.locale = zhLocale
        timeFormatter.calendar = cal
        timeFormatter.timeZone = cal.timeZone
        timeFormatter.dateFormat = "HH:mm"
        let timePart = timeFormatter.string(from: date)

        let startOfToday = cal.startOfDay(for: now)
        let startOfDate = cal.startOfDay(for: date)
        let dayDelta = cal.dateComponents([.day], from: startOfDate, to: startOfToday).day

        switch dayDelta {
        case 0:
            return "今天 \(timePart)"
        case 1:
            return "昨天 \(timePart)"
        case 2:
            return "前天 \(timePart)"
        default:
            let dateFormatter = DateFormatter()
            dateFormatter.locale = zhLocale
            dateFormatter.calendar = cal
            dateFormatter.timeZone = cal.timeZone
            if cal.component(.year, from: date) == cal.component(.year, from: now) {
                dateFormatter.dateFormat = "M月d日 HH:mm"
            } else {
                dateFormatter.dateFormat = "yyyy年M月d日 HH:mm"
            }
            return dateFormatter.string(from: date)
        }
    }
}

/// 网格模式下的笔记本卡片：封面贴合星标、居中标题下拉菜单与长按/右键上下文菜单共享状态。
private struct NotebookGridCard: View {
    let notebook: Notebook

    @State private var showingRename = false
    @State private var showingDeleteConfirm = false
    @State private var showingMove = false
    @State private var showingChangeCover = false
    @State private var newName = ""

    private var isLandscapeBook: Bool {
        notebook.paperFormat.size.isLandscape
    }

    var body: some View {
        VStack(alignment: .center, spacing: 8) {
            ZStack(alignment: .bottom) {
                NavigationLink(value: EditorRoute(notebook: notebook)) {
                    NotebookCell(notebook: notebook)
                }
                .buttonStyle(.plain)
                // -perfProbe 性能验收：记录点按卡片到 PDF 首页显示的耗时。
                .simultaneousGesture(
                    TapGesture().onEnded { PerformanceProbe.markNotebookOpenStart() },
                    including: PerformanceProbe.isEnabled ? .all : .none
                )
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("library.notebook.\(notebook.name)")
                .contextMenu {
                    NotebookMenuActionItems(
                        notebook: notebook,
                        onRename: {
                            newName = notebook.name
                            showingRename = true
                        },
                        onChangeCover: { showingChangeCover = true },
                        onMove: { showingMove = true },
                        onDelete: { showingDeleteConfirm = true }
                    )
                }

                // 星标直接对齐实际封面边界右上角（4:3 横版白板与 3:4 竖版笔记本/PDF 均紧贴封面内角）。
                Color.clear
                    .aspectRatio(isLandscapeBook ? 4.0 / 3.0 : 3.0 / 4.0, contentMode: .fit)
                    .allowsHitTesting(false)
                    .overlay(alignment: .topTrailing) {
                        FavoriteStarButton(notebook: notebook)
                            .padding(3)
                    }
                    .padding(.horizontal, 12)
            }

            VStack(alignment: .center, spacing: 3) {
                HStack(alignment: .center, spacing: 2) {
                    NavigationLink(value: EditorRoute(notebook: notebook)) {
                        Text(notebook.name)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                    .buttonStyle(.plain)

                    NotebookMenu(
                        notebook: notebook,
                        style: .titleChevron,
                        onRename: {
                            newName = notebook.name
                            showingRename = true
                        },
                        onChangeCover: { showingChangeCover = true },
                        onMove: { showingMove = true },
                        onDelete: { showingDeleteConfirm = true }
                    )
                }

                Text("\(LibraryDateFormatter.string(from: notebook.modifiedAt)) · \(notebook.pageCount) 页")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
        }
        .modifier(
            NotebookActionPresentationModifier(
                notebook: notebook,
                showingRename: $showingRename,
                showingDeleteConfirm: $showingDeleteConfirm,
                showingMove: $showingMove,
                showingChangeCover: $showingChangeCover,
                newName: $newName
            )
        )
    }
}

private struct LibrarySearchBar: UIViewRepresentable {
    @Binding var text: String

    func makeUIView(context: Context) -> UISearchBar {
        let searchBar = UISearchBar()
        searchBar.searchBarStyle = .minimal
        searchBar.placeholder = "搜索名称或内容"
        searchBar.searchTextField.accessibilityIdentifier = "library.searchField"
        searchBar.searchTextField.font = .systemFont(ofSize: 14)
        searchBar.searchTextField.layer.cornerRadius = 17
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

/// 封面右上角轻量化收藏星标：26×26 柔和圆底 + 34×34 舒适点击热区。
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
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(
                    isFavorite
                        ? Color(red: 0.98, green: 0.76, blue: 0.16)
                        : Color.primary.opacity(0.62)
                )
                .frame(width: 26, height: 26)
                .background(.ultraThinMaterial, in: Circle())
                .overlay {
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                }
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFavorite ? "取消收藏 \(notebook.name)" : "收藏 \(notebook.name)")
        .accessibilityAddTraits(isFavorite ? .isSelected : [])
        .accessibilityIdentifier("library.favorite.\(notebook.name)")
    }
}

/// 书架中的笔记本封面容器（外层保持整列 3:4 占位盒，内部封面水平内收 12 pt 并底部对齐）。
struct NotebookCell: View {
    let notebook: Notebook

    private var isLandscapeBook: Bool {
        notebook.paperFormat.size.isLandscape
    }

    var body: some View {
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
            .padding(.horizontal, 12)
        }
    }
}

/// 书架中的现代大号文件夹封面容器：外层保持整列 3:4 占位盒，内部立体文件夹水平内收 12 pt 并底部对齐。
struct FolderCell: View {
    let folder: Folder
    let itemCount: Int

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
                .aspectRatio(3.0 / 4.0, contentMode: .fit)

            FolderGlyphView(color: folder.color, icon: folder.icon)
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
        }
    }
}
