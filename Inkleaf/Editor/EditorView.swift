import SwiftUI
import PencilKit
import PDFKit

/// 当前笔记本内的查找命中。
struct FindMatch: Identifiable, Equatable {
    enum Kind: Equatable {
        /// 文本框或 PDF 文字：`rect` 是精确高亮矩形。
        case precise
        /// 手写 OCR：只可靠定位到页，不伪造精确高亮。
        case page
    }

    let id = UUID()
    let pageID: UUID
    let rect: CGRect
    var kind: Kind = .precise
    /// 手写命中时携带 OCR 上下文，用于搜索边栏摘要。
    var contextText: String?
}
import PhotosUI
import ImageIO
import AVFoundation
import UniformTypeIdentifiers

/// 单指手势归属策略：`requiresTwoFingerPan` 为 true 时，`UIScrollView` 只响应双指
/// 拖动/捏合，把单指留给选区、手柄或画布元素。
///
/// 这里是纯函数，方便单元测试覆盖「阅读模式 + `A|`」「画笔模式 + 活跃选区」
/// 与「普通阅读无选区」等关键组合。
enum PDFTextPointerPolicy {
    static func requiresTwoFingerPan(isReadOnlyMode: Bool,
                                     hasOverlayTool: Bool,
                                     toolMode: DrawingToolState.Mode,
                                     hasActivePDFTextSelection: Bool,
                                     hasTextSelection: Bool = false,
                                     hasSelectedImage: Bool = false,
                                     hasMixedSelection: Bool = false) -> Bool {
        // 活跃的 PDF 文字选区（含起止手柄拖动）始终优先，保证 UIScrollView 绝不抢手势。
        if hasActivePDFTextSelection { return true }
        // 顶部页工具（激光笔 / 胶带）需要单指绘制。
        if hasOverlayTool { return true }
        // 关键修复：阅读模式下的 `A|`（tool.pdfText）也必须让单指拖动用于选字，
        // 不能被 `isReadOnlyMode` 提前短路。
        if toolMode == .pdfText { return true }
        guard !isReadOnlyMode else { return false }
        return toolMode == .transform || toolMode == .shape
            || hasTextSelection || hasSelectedImage || hasMixedSelection
    }
}

/// 编辑器：垂直滚动浏览所有页面，顶部工具栏选择工具。
struct EditorView: View {
    let notebook: Notebook
    private let initialSearchPageID: UUID?
    var onBackToLibrary: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(OpenNotebookTabs.self) private var openTabs
    @Environment(LibraryModel.self) private var library
    @AppStorage("editor.textStylePreset") private var storedTextPreset = Data()

    @State private var model: EditorModel
    @State private var tools = DrawingToolState()
    @State private var controller = CanvasController()
    @State private var canvasViewport = CanvasViewport()
    @State private var settings = AppSettings.shared
    @State private var showingPalette = false
    @State private var exportedFile: ExportedFile?
    @State private var showingFind = false
    @State private var findQuery = ""
    @State private var findMatches: [FindMatch] = []
    @State private var findIndex = 0
    @State private var findHighlight: FindMatch?
    @State private var findTask: Task<Void, Never>?
    @State private var activePDFText: PDFPageTextDocument?
    @State private var searchIndexCoordinator = NotebookSearchIndexCoordinator()
    @State private var paletteRequest = 0
    @State private var penPopoverRequest = 0
    @State private var showingSettings = false
    @State private var showingMoreMenu = false
    @State private var showingSharePopover = false
    @State private var showingSqueezePalette = false
    @State private var squeezePalettePoint: CGPoint?
    @State private var pencilHUD: PencilHUDMessage?
    @State private var pencilHUDTask: Task<Void, Never>?
    @State private var showingNewPage = false
    @State private var showingPDFImporter = false
    @State private var pendingPDFImportPosition: NewPagePosition?
    @State private var pendingPDFInsertAtEnd = false
    @State private var pdfPickerItem: PDFImportPickerItem?
    @State private var pdfImportError: String?
    @State private var showingBookmarks = false
    @State private var showingSidebar = false
    @State private var sidebarTab: EditorSidebarTab = .pages
    @State private var sidebarFilter: SidebarPageFilter = .all
    @State private var showingOutlineTitle = false
    @State private var outlineTitleDraft = ""
    @State private var scrollPageID: UUID?
    @State private var zoom: CGFloat = 1
    @State private var positionBridge = EditorViewportPositionBridge()
    @State private var restoreRequest: ViewportRestoreRequest?
    @State private var viewportSize: CGSize = .zero
    @State private var isFocusMode = false
    @State private var isReadOnlyMode = false
    /// 当前是否有活跃的 PDF 文字选区（直接拖选或长按划选）。
    /// 有选区时单指手势留给选区/手柄，视口滚动改为双指，清除后立即恢复单指滚动。
    @State private var hasActivePDFTextSelection = false
    @State private var laserStyle: LaserStyle = .trail
    @State private var laserHue: LaserHue = .red
    @State private var tapeThickness: CGFloat = 26
    @State private var tapeHue: TapeHue = .charcoal
    @State private var textGuideDismissed = false
    @State private var perfPeakMB: Double = 0
    @State private var perfFootprintMB: Double = 0
    @State private var shapeSelection: (pageID: UUID, ids: Set<UUID>)?
    @State private var mixedSelection: PageLassoSelection?
    @State private var selectionError: String?
    @State private var textDraft: TextDraft?
    @State private var textSelection: (pageID: UUID, id: UUID)?
    @State private var textFormatting = TextFormattingController()
    @State private var imageSelection: (pageID: UUID, id: UUID)?
    @GestureState private var imageTransform: ImageTransformPreview?
    @GestureState private var lassoTransform: LassoTransformPreview?
    @State private var croppingImage: SelectedImage?
    @State private var imageTarget: ImageInsertionTarget?
    @State private var showingPhotoPicker = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showingCamera = false
    @State private var capturedPhoto: UIImage?
    @State private var imageError: String?
    @State private var imageDrop: ImageDropRequest?
    @State private var showingFlashcardStudy = false
    @State private var showingAISidebar = false
    @AppStorage(AISidebarMetrics.storageWidthKey)
    private var storedAISidebarWidth: Double = Double(AISidebarMetrics.defaultWidth)
    @State private var aiResizeStartWidth: CGFloat? = nil
    @State private var aiToastMessage: String? = nil
    @State private var aiToastTask: Task<Void, Never>? = nil
    @State private var expandedMarginNoteID: UUID? = nil
    @State private var pendingInlineAskQuote: AIQuoteContext? = nil
    @State private var measuredPaperFrameInViewport: CGRect = .zero
    @State private var viewportGlobalOrigin: CGPoint = .zero

    private struct ImageInsertionTarget {
        let pageID: UUID
        let region: CGRect
        let previousMode: DrawingToolState.Mode
        var drop: (point: CGPoint, pageBounds: CGRect)?

        func frame(for imageSize: CGSize) -> CGRect {
            let scale = min(region.width * 0.6 / imageSize.width, region.height * 0.6 / imageSize.height)
            let width = imageSize.width * scale
            let height = imageSize.height * scale
            let center = drop?.point ?? CGPoint(x: region.midX, y: region.midY)
            let bounds = drop?.pageBounds ?? region
            return CGRect(x: min(max(bounds.minX, center.x - width / 2), bounds.maxX - width),
                          y: min(max(bounds.minY, center.y - height / 2), bounds.maxY - height),
                          width: width, height: height)
        }
    }

    private struct ImageDropRequest {
        let id = UUID()
        let target: ImageInsertionTarget
        var data: Data?
    }

    private struct SelectedImage: Identifiable {
        let pageID: UUID
        let image: ImageElement
        var id: UUID { image.id }
    }

    private struct TextDraft {
        let pageID: UUID
        var element: TextElement
        var replacesExisting = false
        var preset: TextStylePreset?
    }

    private struct PencilHUDMessage: Identifiable, Equatable {
        let id = UUID()
        let text: String
        let icon: String
    }

    /// 从“文件”或测试参数拿到、等待选页的 PDF。
    private struct PDFImportPickerItem: Identifiable {
        let id = UUID()
        let url: URL
    }

    init(notebook: Notebook, initialPageID: UUID? = nil, initialSearchQuery: String? = nil,
         initialReadingPosition: NotebookReadingPosition? = nil,
         onBackToLibrary: @escaping () -> Void = {}) {
        self.notebook = notebook
        self.initialSearchPageID = initialSearchQuery == nil ? nil : initialPageID
        self.onBackToLibrary = onBackToLibrary
        let model = EditorModel(notebook: notebook, loadDrawings: false)
        let resolvedRestore: NotebookReadingPosition?
        if initialPageID == nil,
           initialSearchQuery == nil,
           let position = initialReadingPosition,
           model.index(of: position.pageID) != nil {
            resolvedRestore = position
        } else {
            resolvedRestore = nil
        }
        _model = State(initialValue: model)
        _scrollPageID = State(initialValue: initialPageID ?? resolvedRestore?.pageID ?? model.currentPageID)
        _restoreRequest = State(initialValue: resolvedRestore.map { ViewportRestoreRequest(position: $0) })
        _findQuery = State(initialValue: initialSearchQuery ?? "")
        _showingFind = State(initialValue: !model.loadFailed && initialSearchQuery != nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isFocusMode {
                GoodNotesTopChrome(
                    tabs: openTabs,
                    tools: tools,
                    isSidebarOpen: showingSidebar,
                    isFindOpen: showingFind,
                    isReadOnlyMode: isReadOnlyMode,
                    paperDescription: currentPaperDescription,
                    pageNumber: currentPageNumber,
                    pageCount: model.pages.count,
                    zoom: zoom,
                    isBookmarked: currentPageID.map(model.isBookmarked) ?? false,
                    insertEnabled: selectedPhoto == nil && capturedPhoto == nil,
                    pencilTestTriggerEnabled: pencilTestTriggerEnabled,
                    showsEditorActions: !model.loadFailed,
                    canJumpBack: canJumpBack,
                    jumpBackCount: jumpBackCount,
                    isAISidebarOpen: showingAISidebar,
                    showingSharePopover: $showingSharePopover,
                    showingMoreMenu: $showingMoreMenu,
                    onRenameTab: { id, name in
                        library.rename(id: id, to: name)
                        openTabs.sync(with: library.notebooks)
                    },
                    onReadOnlyToggle: toggleReadOnlyMode,
                    onJumpBack: jumpBackFromPDF,
                    onToggleAISidebar: toggleAISidebar,
                    onBackToLibrary: {
                        saveReadingPosition()
                        onBackToLibrary()
                    },
                    onSelectTab: { id in
                        saveReadingPosition()
                        openTabs.select(id)
                    },
                    onCloseTab: { id in
                        if id != notebook.id { saveReadingPosition() }
                        openTabs.close(id)
                        if openTabs.openNotebooks.isEmpty { onBackToLibrary() }
                    },
                    onPages: {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            closeFind()
                            if showingSidebar {
                                showingSidebar = false
                            } else {
                                sidebarTab = .pages
                                sidebarFilter = .all
                                showingSidebar = true
                            }
                        }
                    },
                    onFind: {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            if showingFind {
                                closeFind()
                            } else {
                                showingSidebar = false
                                showingFind = true
                            }
                        }
                    },
                    onBookmarks: { showingBookmarks = true },
                    onOutlineAdd: {
                        outlineTitleDraft = (scrollPageID ?? model.currentPageID)
                            .flatMap { id in model.pages.first { $0.id == id }?.title } ?? ""
                        showingOutlineTitle = true
                    },
                    onOutlineView: {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            closeFind()
                            sidebarTab = .outline
                            showingSidebar = true
                        }
                    },
                    onInsertPhoto: choosePhoto,
                    onInsertCamera: chooseCamera,
                    onToggleBookmark: {
                        if let pageID = scrollPageID ?? model.currentPageID {
                            model.toggleBookmark(pageID)
                        }
                    },
                    onFocus: {
                        closeFind()
                        withAnimation { isFocusMode = true }
                    },
                    onSettings: { showingSettings = true },
                    onAddPage: { showingNewPage = true },
                    onPencilTestTrigger: { handlePencilSqueeze(at: nil) },
                    onPencilTapTestTrigger: { handlePencilTap(.switchPrevious) },
                    onRepeatPenTap: { penPopoverRequest &+= 1 },
                    onStudyFlashcards: notebook.kind == .flashcards ? {
                        model.saveNow()
                        showingFlashcardStudy = true
                    } : nil,
                    sharePopoverContent: { sharePopoverContent },
                    moreMenuContent: { moreMenuContent }
                )
            }

            GeometryReader { geometry in
                let panelWidth = min(290, geometry.size.width * 0.42)
                let aiPanelWidth = clampedAISidebarWidth
                let showsDockedAISidebar = aiSidebarCanDock(in: geometry.size.width,
                                                            aiWidth: aiPanelWidth)
                let showsFloatingAISidebar = showingAISidebar && !isFocusMode
                    && !model.loadFailed && !showsDockedAISidebar
                ZStack(alignment: .trailing) {
                    HStack(spacing: 0) {
                        if showingSidebar && !isFocusMode {
                            EditorSidebarView(
                                model: model,
                                tab: $sidebarTab,
                                filter: $sidebarFilter,
                                currentPageID: model.currentPageID ?? scrollPageID,
                                onSelectPage: { pageID in
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        scrollPageID = pageID
                                    }
                                },
                                onSelectPDFOutlinePage: { pageID in
                                    performPDFJump(to: pageID)
                                },
                                onClose: {
                                    withAnimation(.easeInOut(duration: 0.22)) {
                                        showingSidebar = false
                                    }
                                },
                                onAddPage: {
                                    guard !isReadOnlyMode else { return }
                                    showingNewPage = true
                                },
                                onAddOutline: { pageID in
                                    guard !isReadOnlyMode else { return }
                                    outlineTitleDraft = model.pages.first { $0.id == pageID }?.title ?? ""
                                    showingOutlineTitle = true
                                }
                            )
                            .frame(width: panelWidth)
                            .frame(maxHeight: .infinity, alignment: .top)
                            .clipped()
                            .transition(.move(edge: .leading))
                        }

                        if showingFind && !isFocusMode {
                            EditorSearchSidebarView(
                                model: model,
                                query: $findQuery,
                                matches: findMatches,
                                matchIndex: findIndex,
                                pdfURL: model.pdfURL(assetID:),
                                onQueryChange: { updateFind() },
                                onSelectMatch: { index in
                                    selectFindMatch(index)
                                },
                                onStep: { stepFind($0) },
                                onSelectPage: { pageID in
                                    findHighlight = nil
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        scrollPageID = pageID
                                    }
                                },
                                onSelectPDFOutlinePage: { pageID in
                                    findHighlight = nil
                                    performPDFJump(to: pageID)
                                },
                                onClose: { closeFind() }
                            )
                            .frame(width: panelWidth)
                            .frame(maxHeight: .infinity, alignment: .top)
                            .clipped()
                            .transition(.move(edge: .leading))
                        }

                        if model.loadFailed {
                            VStack(spacing: 8) {
                                Text(model.lastError ?? "无法打开笔记本")
                                    .font(.headline)
                                    .accessibilityIdentifier("editor.error")
                                Text("原有文件未被修改。可以返回书架或切换标签，再重新打开。")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .multilineTextAlignment(.center)
                            .padding(24)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(uiColor: .systemBackground))
                        } else {
                            pagesScrollView
                                .ignoresSafeArea(.container, edges: .bottom)
                                .overlay(alignment: .top) {
                                    if !isFocusMode && !isReadOnlyMode { editorToolOptions }
                                }
                                .overlay(alignment: .bottom) {
                                    if showsTextPreset && !isFocusMode && !textGuideDismissed {
                                        TextGuideCapsule { textGuideDismissed = true }
                                            .padding(.bottom, 14)
                                    }
                                }
                        }

                        if showsDockedAISidebar {
                            aiSidebarDocked(width: aiPanelWidth)
                                .transition(.move(edge: .trailing))
                        }
                    }
                    .clipped()

                    if showsFloatingAISidebar {
                        aiSidebarFloating(width: aiPanelWidth,
                                          containerWidth: geometry.size.width)
                            .transition(.move(edge: .trailing))
                            .zIndex(30)
                    }
                }
                .clipped()
                .animation(.easeInOut(duration: 0.22), value: showingSidebar)
                .animation(.easeInOut(duration: 0.22), value: showingFind)
                .animation(.easeInOut(duration: 0.22), value: showingAISidebar)
                .animation(.easeInOut(duration: 0.22), value: isFocusMode)
            }
        }
        .background(
            Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 20.0 / 255, green: 21.0 / 255, blue: 24.0 / 255, alpha: 1)
                    : UIColor(red: 28.0 / 255, green: 29.0 / 255, blue: 32.0 / 255, alpha: 1)
            }).ignoresSafeArea()
        )
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .top) {
            if let pencilHUD {
                PencilActionHUD(text: pencilHUD.text, systemImage: pencilHUD.icon)
                    .id(pencilHUD.id)
                    .padding(.top, (isFocusMode ? 0 : GoodNotesChromeMetrics.totalHeight + 60) + 10)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            if let aiToastMessage {
                Text(aiToastMessage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(.black.opacity(0.78), in: Capsule())
                    .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
                    .padding(.bottom, isFocusMode ? 30 : 88)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .accessibilityIdentifier("editor.aiToast")
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if showingSqueezePalette {
                PencilSqueezePaletteView(
                    tools: tools,
                    controller: controller,
                    settings: settings,
                    anchor: squeezePalettePoint,
                    onDismiss: {
                        withAnimation { showingSqueezePalette = false }
                    },
                    onToolSelected: { text, icon in
                        showPencilHUD(text, icon: icon)
                    },
                    onShowMoreColors: {
                        withAnimation { showingSqueezePalette = false }
                        showingPalette = true
                    }
                )
                .transition(.opacity)
                .zIndex(40)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isFocusMode {
                Button {
                    withAnimation { isFocusMode = false }
                } label: {
                    Label("退出全屏", systemImage: "arrow.down.right.and.arrow.up.left")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 17))
                        .padding(12)
                        .background(.thinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .padding(16)
                .accessibilityIdentifier("editor.focus.exit")
                .accessibilityHint("也可以三指下滑退出全屏")
            }
        }
        .photosPicker(isPresented: $showingPhotoPicker, selection: $selectedPhoto,
                      matching: .images, preferredItemEncoding: .current)
        .task(id: selectedPhoto) {
            if let selectedPhoto, let imageTarget {
                await importPhoto(selectedPhoto, target: imageTarget)
            }
        }
        .fullScreenCover(isPresented: $showingCamera) {
            CameraPhotoPicker { image in
                showingCamera = false
                capturedPhoto = image
                if image == nil { imageError = "无法读取拍摄的照片。" }
            } onCancel: {
                showingCamera = false
            }
            .ignoresSafeArea()
        }
        .task(id: capturedPhoto) {
            if let capturedPhoto, let imageTarget {
                await importCapture(capturedPhoto, target: imageTarget)
            }
        }
        .task(id: imageDrop?.data == nil ? nil : imageDrop?.id) {
            if let imageDrop, let data = imageDrop.data {
                await insertImage(data, target: imageDrop.target)
                if self.imageDrop?.id == imageDrop.id { self.imageDrop = nil }
            }
        }
        .alert("无法插入图片", isPresented: Binding(get: { imageError != nil }, set: { presented in
            if !presented { imageError = nil }
        }), presenting: imageError) { _ in
            Button("好", role: .cancel) {}
        } message: { message in
            Text(message)
        }
        .alert("套索操作失败", isPresented: Binding(get: { selectionError != nil }, set: { presented in
            if !presented { selectionError = nil }
        }), presenting: selectionError) { _ in
            Button("好", role: .cancel) {}
        } message: { message in
            Text(message)
        }

        .popover(isPresented: $showingNewPage,
                 attachmentAnchor: .point(UnitPoint(x: 0.86, y: 0.07)),
                 arrowEdge: .top) {
            NewPageSheet(
                onConfirm: { template, position in
                    let page: Page
                    switch position {
                    case .before:
                        page = model.addPage(before: model.currentPageID, template: template)
                    case .afterCurrent:
                        page = model.addPage(after: model.currentPageID, template: template)
                    case .end:
                        page = model.addPage(after: nil, template: template, atEnd: true)
                    }
                    scrollPageID = page.id
                },
                onImportPDF: { position in
                    pendingPDFImportPosition = position
                    showingNewPage = false
                }
            )
            .onDisappear(perform: beginPendingPDFImport)
        }
        .fileImporter(isPresented: $showingPDFImporter, allowedContentTypes: [.pdf]) { result in
            switch result {
            case .success(let url):
                pdfPickerItem = PDFImportPickerItem(url: url)
            case .failure(let error):
                pdfImportError = "无法读取 PDF：\(error.localizedDescription)"
            }
        }
        .sheet(item: $pdfPickerItem) { item in
            PDFPagePickerSheet(url: item.url) { pageIndices in
                insertPDFPages(from: item.url, pageIndices: pageIndices)
            }
        }
        .alert("无法导入 PDF", isPresented: Binding(get: { pdfImportError != nil }, set: { presented in
            if !presented { pdfImportError = nil }
        }), presenting: pdfImportError) { _ in
            Button("好", role: .cancel) {}
        } message: { message in
            Text(message)
        }
        .sheet(isPresented: $showingSettings) {
            WritingSettingsSheet(settings: settings)
        }
        .fullScreenCover(isPresented: $showingFlashcardStudy) {
            FlashcardStudySheet(notebookName: notebook.name, model: model)
        }
        .sheet(isPresented: $showingPalette) {
            ColorPalette(selected: tools.settings(for: tools.kind).color) { color in
                tools.update(color: color, for: tools.kind)
                showingPalette = false
            }
        }
        .sheet(item: $exportedFile) { file in
            ShareSheet(url: file.url)
        }
        .sheet(isPresented: $showingBookmarks) {
            BookmarksPanel(model: model) { pageID in
                withAnimation { scrollPageID = pageID }
            }
        }
        .sheet(isPresented: $showingOutlineTitle) {
            OutlineTitleSheet(title: outlineTitleDraft) { title in
                if let pageID = scrollPageID ?? model.currentPageID {
                    model.setTitle(title, for: pageID)
                }
            }
        }
        .sheet(item: $croppingImage) { target in
            ImageCropView(image: target.image, assetURL: model.imageURL(assetID: target.image.assetID)) { image in
                updateImage(image, on: target.pageID)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, !model.loadFailed {
                saveReadingPosition()
                finishText()
                model.saveNow()
            }
        }
        .onChange(of: [settings.lassoFilterHandwriting, settings.lassoFilterText, settings.lassoFilterImages]) {
            clearPageSelection()
        }
        .onChange(of: tools.mode) { _, mode in
            hasActivePDFTextSelection = false
            if case .overlay = mode { showingSqueezePalette = false }
            if mode != .lasso { clearPageSelection() }
            if mode != .image { imageSelection = nil }
            if mode != .text {
                finishText()
                textSelection = nil
            }
        }
        .onDisappear {
            findTask?.cancel()
            findTask = nil
            guard !model.loadFailed else { return }
            saveReadingPosition()
            imageDrop = nil
            pencilHUDTask?.cancel()
            aiToastTask?.cancel()
            showingSqueezePalette = false
            finishText()
            model.saveNow()
            let notebookID = model.notebookID
            let directory = NotebookStore(notebookID: notebookID).directory
            Task.detached(priority: .utility) {
                CloudSync.mirror(notebookDirectory: directory, to: CloudSync.ubiquityNotebooksURL())
            }
            scheduleSearchIndexUpdate(delayNanoseconds: 0, refreshSearch: false)
        }
        .onAppear {
            guard !model.loadFailed else { return }
            applyEraserSettings()
            if let pageID = scrollPageID { model.setCurrentPage(pageID) }
            model.pinActivePages(activePageIDs)
            if showingFind && !findQuery.isEmpty {
                updateFind(preferredPageID: initialSearchPageID)
            }
            scheduleSearchIndexUpdate(delayNanoseconds: 400_000_000)
        }
        .onChange(of: model.contentRevision) { _, _ in
            // 笔迹 / 文本框 / PDF 页或页面顺序变化：防抖后增量更新相关页。
            scheduleSearchIndexUpdate(delayNanoseconds: 1_500_000_000)
        }
        .onChange(of: settings.scrollDirection) { _, _ in
            prefetchNeighborPDFPages()
        }
        .onChange(of: settings.pageFitMode) { _, _ in
            prefetchNeighborPDFPages()
        }
        .onChange(of: settings.eraserSize) { _, _ in applyEraserSettings() }
        .onChange(of: settings.eraserMode) { _, _ in applyEraserSettings() }
        .onChange(of: settings.eraseHighlighterOnly) { _, _ in applyEraserSettings() }
        .overlay(alignment: .topLeading) {
            if PerformanceProbe.isEnabled {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(activePageIDs.count)")
                        .accessibilityIdentifier("perf.canvasCount")
                    Text(String(format: "%.1f", perfFootprintMB))
                        .accessibilityIdentifier("perf.memoryMB")
                    Text(String(format: "%.1f", perfPeakMB))
                        .accessibilityIdentifier("perf.peakMemoryMB")
                }
                .font(.system(size: 2))
                .frame(width: 80, height: 24, alignment: .topLeading)
                .opacity(0.01)
                .allowsHitTesting(false)
            }
        }
        .task {
            guard PerformanceProbe.isEnabled, !model.loadFailed else { return }
            while !Task.isCancelled {
                let footprint = PerformanceProbe.footprintMB()
                perfFootprintMB = footprint
                perfPeakMB = max(perfPeakMB, footprint)
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
        .overlay(alignment: .bottom) {
            if !model.loadFailed, let error = model.lastError {
                Text(error)
                    .font(.footnote)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.red.opacity(0.15), in: Capsule())
                    .padding(.bottom, 80)
                    .accessibilityIdentifier("editor.error")
            }
        }
    }

    // MARK: 查找

    private func updateFind(preferredPageID: UUID? = nil, navigate: Bool = true) {
        findTask?.cancel()
        findTask = nil
        let query = findQuery
        let width = currentFindPageWidth
        let notebookID = model.notebookID
        let pages = model.pages
        let immediate = FindIndexer.matches(
            query: query, pages: pages, pdfURL: model.pdfURL(assetID:), pageWidth: width
        )
        applyFindMatches(immediate, preferredPageID: preferredPageID, navigate: navigate)
        guard showingFind, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              pages.contains(where: { $0.pdfSource != nil }) else { return }

        // 输入、布局变化或关闭搜索时只取消当前读者，不打断同页选区或 AI 共用的 OCR。
        let needsFirstMatch = navigate && findMatches.isEmpty
        findTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(220))
                let matches = try await FindIndexer.resolveMatches(
                    query: query, pages: pages, pdfURL: model.pdfURL(assetID:), pageWidth: width
                )
                guard !Task.isCancelled, showingFind, model.notebookID == notebookID,
                      findQuery == query, currentFindPageWidth == width else { return }
                applyFindMatches(matches, preferredPageID: needsFirstMatch ? preferredPageID : nil,
                                 navigate: needsFirstMatch)
                findTask = nil
            } catch {
                // 查询已取消，保留下一次查询的结果。
            }
        }
    }

    private func applyFindMatches(_ textMatches: [FindMatch], preferredPageID: UUID?, navigate: Bool) {
        let previous = findMatches.indices.contains(findIndex) ? findMatches[findIndex] : nil
        let visiblePageID = currentPageID
        let handwriting = findQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? []
            : FindIndexer.handwritingMatches(
                query: findQuery,
                pages: model.pages,
                index: NotebookTextIndexStore.load(model.notebookID),
                drawings: model.drawings,
                excluding: Set(textMatches.map(\.pageID))
            )
        findMatches = textMatches + handwriting

        if let preferredPageID {
            // 从书架点中的可能是同一本的第二条结果。未索引完成时也留在用户点的页。
            if let picked = findMatches.firstIndex(where: { $0.pageID == preferredPageID }) {
                findIndex = picked
                jumpToFind()
            } else {
                findIndex = 0
                findHighlight = nil
            }
        } else if navigate {
            findIndex = 0
            jumpToFind()
        } else {
            let retained = previous.flatMap { old in
                findMatches.firstIndex { $0.pageID == old.pageID && $0.kind == old.kind && $0.rect == old.rect }
            }
            let onScreen = findMatches.firstIndex { $0.pageID == visiblePageID }
            findIndex = retained ?? onScreen ?? 0
            let match = findMatches.indices.contains(findIndex) ? findMatches[findIndex] : nil
            findHighlight = match?.pageID == visiblePageID && match?.kind == .precise ? match : nil
        }
    }

    /// 防抖后的增量索引：只重认笔迹有变化的页面，并在完成后刷新打开的搜索边栏。
    private func scheduleSearchIndexUpdate(
        delayNanoseconds: UInt64,
        refreshSearch: Bool = true
    ) {
        guard !model.loadFailed else { return }
        let store = NotebookStore(notebookID: model.notebookID)
        searchIndexCoordinator.schedule(
            notebookID: model.notebookID,
            document: model.document,
            drawings: model.drawings,
            directory: store.directory,
            pdfURL: { store.pdfURL(assetID: $0) },
            delayNanoseconds: delayNanoseconds
        ) { [refreshSearch] in
            library.contentIndexDidUpdate()
            if refreshSearch, showingFind, !findQuery.isEmpty { updateFind(navigate: false) }
        }
    }

    /// 收起搜索边栏时同时清空命中与橙色高亮，避免画布留下旧标记。
    private func closeFind() {
        findTask?.cancel()
        findTask = nil
        showingFind = false
        findQuery = ""
        findMatches = []
        findIndex = 0
        findHighlight = nil
    }

    /// 点击左侧结果条目：右侧画布跳页并高亮，边栏与结果列表保持展开。
    private func selectFindMatch(_ index: Int) {
        guard findMatches.indices.contains(index) else { return }
        findIndex = index
        jumpToFind()
    }

    /// 当前页在编辑器中的渲染宽度，用于把 PDF 文字选区换算成准确的高亮矩形。
    private var currentFindPageWidth: CGFloat {
        guard let page = model.pages.first(where: { $0.id == (scrollPageID ?? model.currentPageID) })
        else { return 600 }
        return renderedWidth(for: page)
    }

    private func renderedWidth(for page: Page) -> CGFloat {
        renderedWidth(for: page, in: viewportSize)
    }

    private var activeTopFloatingInset: CGFloat {
        (!isFocusMode && !isReadOnlyMode) ? EditorCanvasMetrics.floatingToolbarInset : 0
    }

    private func renderedWidth(for page: Page, in size: CGSize) -> CGFloat {
        guard size.width > 1 else { return 600 }
        switch settings.scrollDirection {
        case .vertical:
            return max(1, size.width - EditorCanvasMetrics.verticalHorizontalMargin * 2)
        case .horizontal:
            return horizontalPageWidth(for: page, in: size)
        }
    }

    private func stepFind(_ delta: Int) {
        guard !findMatches.isEmpty else { return }
        findIndex = (findIndex + delta + findMatches.count) % findMatches.count
        jumpToFind()
    }

    private func jumpToFind() {
        guard findMatches.indices.contains(findIndex) else {
            findHighlight = nil
            return
        }
        let match = findMatches[findIndex]
        scrollPageID = match.pageID
        // 手写命中没有可靠坐标，只跳页，不画伪造的精确高亮。
        findHighlight = match.kind == .precise ? match : nil
    }

    // MARK: 分享和导出

    @ViewBuilder
    private var sharePopoverContent: some View {
        let pageID = scrollPageID ?? model.currentPageID
        let index = pageID.flatMap { model.index(of: $0) } ?? 0
        EditorSharePopoverView(
            notebookName: notebook.name,
            pageNumber: index + 1,
            pageCount: model.pages.count,
            onExportPDFCurrent: { exportPDF(allPages: false) },
            onExportImageCurrent: { exportImage() },
            onExportPDFAll: { exportPDF(allPages: true) },
            onExportNative: { exportNative() },
            onPrint: { exportPDF(allPages: true) }
        )
    }

    // MARK: 更多菜单

    private var currentMorePageID: UUID? {
        scrollPageID ?? model.currentPageID
    }

    private var currentPageID: UUID? {
        scrollPageID ?? model.currentPageID
    }

    private var currentPage: Page? {
        guard let id = currentPageID, let index = model.index(of: id) else { return nil }
        return model.pages[index]
    }

    private var currentPaperDescription: String {
        guard let page = currentPage else { return "—" }
        if page.pdfSource != nil { return "PDF" }
        return [page.template.title, page.paperFormat.color.title, page.paperFormat.size.title]
            .joined(separator: " · ")
    }

    private var currentPageNumber: Int? {
        guard let pageID = currentPageID, let index = model.index(of: pageID) else { return nil }
        return index + 1
    }

    // MARK: - #157 sourceURL Wiring Hook
    private var resolvedSourceURL: URL? {
        if let sourceURL = model.document.sourceURL ?? notebook.sourceURL {
            return sourceURL
        }
        return WebImportSourceURLHook.testSourceURLOverride()
    }

    @ViewBuilder
    private var moreMenuContent: some View {
        if let pageID = currentMorePageID, let index = model.index(of: pageID) {
            EditorMoreMenuView(
                model: model,
                pageID: pageID,
                pageNumber: index + 1,
                pageCount: model.pages.count,
                settings: settings,
                sourceURL: resolvedSourceURL,
                onOpenSourceURL: { url in
                    closeMoreMenuThen {
                        openURL(url)
                    }
                },
                onToggleBookmark: { model.toggleBookmark(pageID) },
                onDuplicatePage: {
                    guard !isReadOnlyMode else { return }
                    duplicateCurrentPage()
                    showingMoreMenu = false
                },
                onRotatePage: { clockwise in
                    guard !isReadOnlyMode else { return }
                    model.rotatePage(pageID, clockwise: clockwise)
                    showingMoreMenu = false
                },
                onAddToOutline: {
                    guard !isReadOnlyMode else { return }
                    closeMoreMenuThen {
                        outlineTitleDraft = model.pages.indices.contains(index)
                            ? (model.pages[index].title ?? "")
                            : ""
                        showingOutlineTitle = true
                    }
                },
                onScrollDirectionChange: { settings.scrollDirection = $0 },
                onPageFitModeChange: {
                    settings.pageFitMode = $0
                    resetCurrentZoom()
                },
                onResetZoom: {
                    showingMoreMenu = false
                    resetCurrentZoom()
                },
                onFocus: {
                    closeMoreMenuThen {
                        closeFind()
                        withAnimation { isFocusMode = true }
                    }
                },
                onOpenSettings: {
                    closeMoreMenuThen { showingSettings = true }
                },
                onChangeTemplate: { template in
                    guard !isReadOnlyMode else { return }
                    model.setTemplate(template, for: pageID)
                },
                onJumpToPageNumber: { number in
                    showingMoreMenu = false
                    jumpToPageNumber(number)
                },
                onClearPage: {
                    guard !isReadOnlyMode else { return }
                    clearCurrentPageInk()
                    showingMoreMenu = false
                },
                onDeletePage: {
                    guard !isReadOnlyMode else { return }
                    deleteCurrentPage()
                    showingMoreMenu = false
                }
            )
        }
    }

    private func closeMoreMenuThen(_ action: @escaping () -> Void) {
        showingMoreMenu = false
        DispatchQueue.main.async(execute: action)
    }

    private func duplicateCurrentPage() {
        guard let pageID = currentMorePageID, let copy = model.duplicatePage(pageID) else { return }
        scrollPageID = copy.id
    }

    private func deleteCurrentPage() {
        guard model.pages.count > 1, let pageID = currentMorePageID else { return }
        model.deletePage(pageID)
        if let newPageID = model.currentPageID {
            scrollPageID = newPageID
        }
    }

    /// 清空当前页笔迹；同时直接更新活跃 PKCanvasView，让屏幕上的墨迹立即消失。
    private func clearCurrentPageInk() {
        guard let pageID = currentMorePageID else { return }
        model.clearPageInk(pageID)
        if let canvas = canvasViewport.canvas(for: pageID) {
            canvas.drawing = PKDrawing()
            controller.canvas = canvas
            controller.bump()
        }
    }

    private func jumpToPageNumber(_ number: Int) {
        guard model.pages.indices.contains(number - 1) else { return }
        withAnimation { scrollPageID = model.pages[number - 1].id }
    }

    // MARK: 导出

    private func currentExportPages() -> [Page] {
        let id = scrollPageID ?? model.currentPageID
        return model.pages.filter { $0.id == id }
    }

    private func exportPDF(allPages: Bool) {
        let pages = allPages ? model.pages : currentExportPages()
        guard !pages.isEmpty else { return }
        let drawings = model.drawingsForExport(pageIDs: pages.map(\.id))
        let items = pages.map { (page: $0, drawing: drawings[$0.id] ?? PKDrawing(), elements: $0.elements) }
        let data = PageExporter.pdfData(pages: items, imageURL: model.imageURL(assetID:), width: 1240,
                                        pdfURL: model.pdfURL(assetID:))
        let name = notebook.name.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).pdf")
        try? data.write(to: url, options: .atomic)
        exportedFile = ExportedFile(url: url)
    }

    private func exportNative() {
        let source = NotebookStore(notebookID: model.notebookID).directory
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        let name = notebook.name.replacingOccurrences(of: "/", with: "-")
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name).inkleaf", isDirectory: true)
        try? FileManager.default.removeItem(at: destination)
        try? FileManager.default.copyItem(at: source, to: destination)
        exportedFile = ExportedFile(url: destination)
    }

    private func exportImage() {
        guard let page = currentExportPages().first,
              let data = PageExporter.pngData(
                page: page,
                drawing: model.drawingsForExport(pageIDs: [page.id])[page.id] ?? PKDrawing(),
                elements: page.elements,
                imageURL: model.imageURL(assetID:),
                width: 1240,
                pdfURL: model.pdfURL(assetID:)
              )
        else { return }
        let name = notebook.name.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-第\(model.index(of: page.id).map { $0 + 1 } ?? 1)页.png")
        try? data.write(to: url, options: .atomic)
        exportedFile = ExportedFile(url: url)
    }

    /// 把设置里的橡皮擦选项同步到画布工具状态。
    private func applyEraserSettings() {
        tools.eraserWidth = settings.eraserSize.width
        tools.eraserMode = settings.eraserMode
        tools.eraseHighlighterOnly = settings.eraseHighlighterOnly
    }

    /// Apple Pencil 双击动作；同时给出短暂 HUD 反馈。
    private func handlePencilTap(_ preferredAction: UIPencilPreferredAction) {
        guard !isReadOnlyMode else { return }
        switch settings.pencilDoubleTap.perform(preferredAction: preferredAction, on: tools) {
        case .toolChanged:
            showCurrentToolHUD()
        case .showPalette:
            showingPalette.toggle()
            if showingPalette { showPencilHUD("颜色面板", icon: "paintpalette") }
        case .showInkAttributes:
            if tools.mode == .ink { penPopoverRequest &+= 1 }
        case .showToolPalette:
            togglePencilPalette(at: nil)
        case .none:
            break
        }
    }

    /// Apple Pencil Pro 捏压 / 深按动作。
    private func handlePencilSqueeze(at point: CGPoint?) {
        guard isEditingCanvas else { return }
        switch settings.pencilSqueeze {
        case .toggleEraser:
            tools.toggleEraser()
            showCurrentToolHUD()
        case .showToolPalette:
            togglePencilPalette(at: point)
        case .toggleLastTool:
            tools.selectPreviousPen()
            showCurrentToolHUD()
        case .showPalette:
            showingPalette = true
        case .undo:
            controller.undo()
            showPencilHUD("已撤销", icon: "arrow.uturn.backward")
        case .none:
            break
        }
    }

    private func togglePencilPalette(at point: CGPoint?) {
        if !showingSqueezePalette { squeezePalettePoint = point }
        withAnimation { showingSqueezePalette.toggle() }
    }

    private var pencilTestTriggerEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-pencilTestTrigger")
    }

    private func showCurrentToolHUD() {
        let (text, icon) = currentToolHUD
        showPencilHUD(text, icon: icon)
    }

    private var currentToolHUD: (String, String) {
        switch tools.mode {
        case .ink: return (tools.kind.title, tools.kind.systemImage)
        case .eraser: return ("橡皮擦", "eraser")
        case .lasso: return ("套索", "lasso")
        case .transform: return ("调整选区", "arrow.up.left.and.arrow.down.right")
        case .shape:
            return tools.isAutoShape ? ("智能识形", "square.on.circle") : (tools.shapeKind.title, tools.shapeKind.systemImage)
        case .text: return ("文本工具", "character.textbox")
        case .image: return ("选取图片", "photo.on.rectangle")
        case .pdfText: return ("PDF 文字选择", "character.cursor.ibeam")
        case .overlay(.laser): return ("激光笔", "wand.and.rays")
        case .overlay(.tape): return ("遮挡胶带", "bandage")
        }
    }

    private func showPencilHUD(_ text: String, icon: String) {
        pencilHUDTask?.cancel()
        let message = PencilHUDMessage(text: text, icon: icon)
        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
            pencilHUD = message
        }
        pencilHUDTask = Task { @MainActor in
            // 自动化测试通过工具栏触发时，把展示时间放宽，便于 XCUITest 稳定读取；
            // 正常使用时严格保持约 1.2 秒。
            let duration: UInt64 = pencilTestTriggerEnabled ? 4_000_000_000 : 1_200_000_000
            try? await Task.sleep(nanoseconds: duration)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                if pencilHUD?.id == message.id { pencilHUD = nil }
            }
        }
    }

    // MARK: Reading mode and page tools

    private var overlayTool: PageOverlayTool? {
        if case .overlay(let tool) = tools.mode { return tool }
        return nil
    }

    private var isEditingCanvas: Bool { !isReadOnlyMode && overlayTool == nil }

    private var showsTextPreset: Bool {
        isEditingCanvas && tools.mode == .text && textDraft == nil
    }

    private var textPreset: TextStylePreset {
        (try? JSONDecoder().decode(TextStylePreset.self, from: storedTextPreset)) ?? TextStylePreset()
    }

    private func clearEditingIntermediates() {
        finishText()
        clearPageSelection()
        textSelection = nil
        imageSelection = nil
        showingSqueezePalette = false
    }

    private func toggleReadOnlyMode() {
        hasActivePDFTextSelection = false
        if !isReadOnlyMode {
            clearEditingIntermediates()
            // 进入阅读模式时不自动切到 PDF 划词，保护页内链接点击与翻页滚动；
            // 用户随后仍可点顶栏的 PDF 文字选择按钮主动划词。
            if tools.mode != .ink { tools.select(.ink) }
        }
        isReadOnlyMode.toggle()
    }

    // MARK: AI 侧边栏与快捷动作

    @MainActor
    private func toggleAISidebar() {
        if showingAISidebar {
            withAnimation(.easeInOut(duration: 0.22)) { showingAISidebar = false }
        } else {
            openAISidebar()
        }
    }

    @MainActor
    private func openAISidebar() {
        withAnimation(.easeInOut(duration: 0.22)) {
            // 先收起左侧面板，把宽度留给画布；屏幕不够宽时侧栏会自动改为悬浮抽屉。
            showingSidebar = false
            closeFind()
            showingAISidebar = true
        }
    }

    /// 停靠需要 8pt 拖拽手柄与画布最小宽度同时满足；否则改用悬浮抽屉覆盖。
    private func aiSidebarCanDock(in totalWidth: CGFloat, aiWidth: CGFloat) -> Bool {
        guard showingAISidebar, !isFocusMode, !model.loadFailed, totalWidth > 1 else { return false }
        let leftWidth = (showingSidebar || showingFind) ? min(290, totalWidth * 0.42) : 0
        return totalWidth - leftWidth - aiWidth - 8 >= AISidebarMetrics.minCanvasWidth
    }

    @MainActor
    private var clampedAISidebarWidth: CGFloat {
        CGFloat(min(max(storedAISidebarWidth, Double(AISidebarMetrics.minWidth)),
                   Double(AISidebarMetrics.maxWidth)))
    }

    @MainActor
    @ViewBuilder
    private func aiSidebarDocked(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            aiSidebarResizeHandle
                .zIndex(1)
            aiSidebarContent
                .frame(width: width)
                .clipped()
        }
        .frame(maxHeight: .infinity)
        .background(
            Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.094, green: 0.102, blue: 0.118, alpha: 1)
                    : UIColor(red: 0.976, green: 0.978, blue: 0.984, alpha: 1)
            })
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor.aiSidebar.docked")
    }

    @MainActor
    private var aiSidebarResizeHandle: some View {
        ZStack(alignment: .leading) {
            Color.clear
            Rectangle()
                .fill(Color.primary.opacity(0.10))
                .frame(width: 0.5)
            Capsule()
                .fill(Color.primary.opacity(0.16))
                .frame(width: 2, height: 24)
                .frame(maxWidth: .infinity)
        }
        .frame(width: 8)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    if aiResizeStartWidth == nil { aiResizeStartWidth = clampedAISidebarWidth }
                    let proposed = (aiResizeStartWidth ?? clampedAISidebarWidth) - value.translation.width
                    storedAISidebarWidth = Double(
                        min(max(proposed, AISidebarMetrics.minWidth), AISidebarMetrics.maxWidth)
                    )
                }
                .onEnded { _ in aiResizeStartWidth = nil }
        )
        .accessibilityLabel("调整 AI 侧边栏宽度")
        .accessibilityIdentifier("editor.aiSidebar.resizeHandle")
    }

    @MainActor
    @ViewBuilder
    private func aiSidebarFloating(width: CGFloat, containerWidth: CGFloat) -> some View {
        ZStack(alignment: .trailing) {
            Color.black.opacity(0.18)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.22)) { showingAISidebar = false }
                }
                .accessibilityLabel("关闭 AI 侧边栏")
                .accessibilityIdentifier("editor.aiSidebar.scrim")

            aiSidebarContent
                .frame(width: min(width, max(1, containerWidth - 24)))
                .clipped()
                .frame(maxHeight: .infinity)
                .background(Color(uiColor: .systemBackground))
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(.black.opacity(0.18))
                        .frame(width: 1)
                }
                .shadow(color: .black.opacity(0.24), radius: 18, x: -4)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("editor.aiSidebar.drawer")
        }
    }

    @MainActor
    private var aiSidebarContent: some View {
        AIModuleHooks.makeSidebarView(
            model.notebookID,
            notebook.name,
            model.loadFailed,
            aiNotebookCallbacks
        )
    }

    private var aiNotebookCallbacks: AINotebookActionCallbacks {
        AINotebookActionCallbacks(
            onInsertTextNote: { text in
                insertAINote(text)
            },
            onInsertFlashcard: { draft in
                insertAIFlashcard(draft)
            },
            onRequestPageContext: { includeScreenshot in
                await requestAIPageContext(includeScreenshot: includeScreenshot)
            },
            onCloseSidebar: {
                withAnimation(.easeInOut(duration: 0.22)) { showingAISidebar = false }
            },
            onRequestPageMaterial: { includeScreenshot in
                await requestAIPageMaterial(includeScreenshot: includeScreenshot)
            },
            currentPageIDProvider: { currentPageID },
            currentPageNumberProvider: { currentPageID.flatMap(model.index(of:)).map { $0 + 1 } },
            onJumpToPage: { pageID in
                guard model.index(of: pageID) != nil else {
                    showAIToast("原页面已移除")
                    return
                }
                withAnimation(.easeInOut(duration: 0.22)) { scrollPageID = pageID }
            },
            onPinMarginNote: { request in
                pinAIMarginNote(request)
            },
            isMessagePinnedAsMarginNote: { messageID in
                model.findMarginNote(byAssistantMessageID: messageID) != nil
            },
            onFocusMarginNoteInEditor: { messageID in
                focusMarginNoteInEditor(assistantMessageID: messageID)
            }
        )
    }

    @MainActor
    private func pinAIMarginNote(_ request: AIMarginNotePinRequest, keepLiveSession: Bool = false) -> Bool {
        let aiController = AIModuleBootstrap.activeController
        if let existing = model.findMarginNote(byAssistantMessageID: request.assistantMessageID) {
            if currentPageID != existing.pageID {
                withAnimation(.easeInOut(duration: 0.22)) { scrollPageID = existing.pageID }
            }
            if keepLiveSession {
                aiController.markActiveMarginSessionSaved(noteID: existing.note.id)
            } else {
                aiController.openSavedMarginNote(existing.note, on: existing.pageID)
            }
            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                expandedMarginNoteID = existing.note.id
            }
            return true
        }

        let targetPageID: UUID?
        if let anchorPageID = request.anchor?.pageID, model.index(of: anchorPageID) != nil {
            targetPageID = anchorPageID
        } else {
            targetPageID = currentPageID
        }
        guard let pageID = targetPageID, let pageIndex = model.index(of: pageID) else {
            showAIToast("无法固定页边批注")
            return false
        }

        let existingCount = model.document.pages[pageIndex].aiMarginNotes.count
        let tint = AIMarginNoteTint.allCases[existingCount % AIMarginNoteTint.allCases.count]
        let lineRects = request.anchor?.linePDFRects ?? []
        let fallbackRect: AIMarginCodableRect?
        if let explicitFallback = request.anchor?.normalizedFallbackRect {
            fallbackRect = explicitFallback
        } else if lineRects.isEmpty {
            let yOffset = min(0.75, 0.14 + Double(existingCount % 6) * 0.11)
            fallbackRect = AIMarginCodableRect(CGRect(x: 0.72, y: yOffset, width: 0.22, height: 0.06))
        } else {
            fallbackRect = nil
        }

        let now = Date()
        let note = AIMarginNote(
            id: UUID(),
            quotedText: request.quotedText,
            contentMarkdown: request.contentMarkdown,
            linePDFRects: lineRects,
            textSource: request.anchor?.textSource,
            normalizedFallbackRect: fallbackRect,
            preferredSide: .trailing,
            tint: tint,
            isCollapsed: true,
            conversationID: request.conversationID,
            assistantMessageID: request.assistantMessageID,
            modelName: request.modelName,
            createdAt: now,
            modifiedAt: now
        )
        let canvas = canvasViewport.canvas(for: pageID)
        model.addMarginNote(note, to: pageID, undoManager: canvas?.undoManager)
        if currentPageID != pageID {
            withAnimation(.easeInOut(duration: 0.22)) { scrollPageID = pageID }
        }
        if keepLiveSession {
            aiController.markActiveMarginSessionSaved(noteID: note.id)
        } else {
            aiController.openSavedMarginNote(note, on: pageID)
        }
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            expandedMarginNoteID = note.id
        }
        showAIToast("已保留为页边批注")
        return true
    }

    @MainActor
    private func focusMarginNoteInEditor(assistantMessageID: UUID) {
        guard let match = model.findMarginNote(byAssistantMessageID: assistantMessageID) else {
            showAIToast("未找到对应页边批注")
            return
        }
        if currentPageID != match.pageID {
            withAnimation(.easeInOut(duration: 0.22)) { scrollPageID = match.pageID }
        }
        AIModuleBootstrap.activeController.openSavedMarginNote(match.note, on: match.pageID)
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            expandedMarginNoteID = match.note.id
        }
    }

    @MainActor
    private func insertAINote(_ text: String) -> Bool {
        guard let pageID = currentPageID, let page = currentPage else {
            showAIToast("无法插入 AI 回复")
            return false
        }
        let width = renderedWidth(for: page)
        let pageSize = CGSize(width: width, height: page.height(forWidth: width))
        let canvas = canvasViewport.canvas(for: pageID)
        guard AINotebookBridge.insertTextNote(
            text,
            on: pageID,
            pageSize: pageSize,
            model: model,
            undoManager: canvas?.undoManager
        ) != nil else {
            showAIToast("无法插入 AI 回复")
            return false
        }
        controller.canvas = canvas
        controller.bump()
        showAIToast("AI 回复已插入当前页")
        return true
    }

    @MainActor
    private func insertAIFlashcard(_ draft: AIFlashcardDraft) -> Bool {
        guard let pageID = currentPageID, let page = currentPage else {
            showAIToast("无法生成闪卡页")
            return false
        }
        let width = renderedWidth(for: page)
        let referenceSize = CGSize(width: width, height: page.height(forWidth: width))
        guard let flashcard = AINotebookBridge.insertFlashcardPage(
            draft,
            after: pageID,
            referencePageSize: referenceSize,
            model: model
        ) else {
            showAIToast("无法生成闪卡页")
            return false
        }
        withAnimation(.easeInOut(duration: 0.28)) { scrollPageID = flashcard.id }
        showAIToast("已生成问答闪卡页")
        return true
    }

    @MainActor
    private func requestAIPageContext(includeScreenshot: Bool) async -> AIPageContextSnapshot? {
        await requestAIPageMaterial(includeScreenshot: includeScreenshot).snapshot
    }

    @MainActor
    private func requestAIPageMaterial(includeScreenshot: Bool) async -> AIPageMaterialExtractionResult {
        guard let pageID = currentPageID, let page = currentPage else {
            return .unreadable("当前页不存在，请重新选择页面。")
        }
        let width = renderedWidth(for: page)
        let pageSize = CGSize(width: width, height: page.height(forWidth: width))
        return await AINotebookBridge.extractPageMaterial(
            model: model,
            pageID: pageID,
            notebookName: notebook.name,
            pageSize: pageSize,
            includeScreenshot: includeScreenshot
        )
    }

    @MainActor
    private func ensureAIControllerReady() -> AIChatController {
        let aiController = AIModuleBootstrap.activeController
        aiController.loadNotebook(
            id: model.notebookID,
            name: notebook.name,
            isReadOnlyDocument: model.loadFailed
        )
        aiController.bindPageActions(aiNotebookCallbacks)
        return aiController
    }

    @MainActor
    private func triggerInlineMarginAction(_ action: AIQuickAction, quote: AIQuoteContext, customPrompt: String? = nil) {
        let aiController = ensureAIControllerReady()
        if action == .ask, customPrompt == nil {
            aiController.dismissActiveMarginSession()
            expandedMarginNoteID = nil
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                pendingInlineAskQuote = quote
            }
            refreshMeasuredPaperFrame()
            return
        }
        pendingInlineAskQuote = nil
        expandedMarginNoteID = nil
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            aiController.startInlineMarginAction(action, quote: quote, customPrompt: customPrompt)
        }
        refreshMeasuredPaperFrame()
    }

    @MainActor
    private func handlePDFTextAIAction(_ action: AIQuickAction, _ text: String) {
        let pageID = currentPageID ?? model.pages.first?.id
        let pageNumber = (pageID.flatMap(model.index(of:)) ?? 0) + 1
        let anchor = pageID.map {
            AIQuotedSelectionAnchor(
                pageID: $0,
                linePDFRects: [],
                normalizedFallbackRect: AIMarginCodableRect(CGRect(x: 0.16, y: 0.32, width: 0.68, height: 0.06))
            )
        }
        let quote = AIQuoteContext(
            text: text,
            notebookName: notebook.name,
            pageNumber: pageNumber,
            sourceKind: .pdfSelection,
            anchor: anchor
        )
        triggerInlineMarginAction(action, quote: quote)
    }

    @MainActor
    private func handlePDFTextAIActionWithPayload(
        _ action: AIQuickAction,
        _ payload: PDFTextSelectionPayload,
        on page: Page
    ) {
        let pageNumber = (model.index(of: page.id) ?? 0) + 1
        let anchor = AIQuotedSelectionAnchor(
            pageID: page.id,
            pdfAssetID: page.pdfSource?.assetID,
            pdfPageIndex: page.pdfSource?.pageIndex,
            linePDFRects: payload.linePDFRects.map(AIMarginCodableRect.init),
            textSource: payload.source,
            normalizedFallbackRect: nil
        )
        let quote = AIQuoteContext(
            text: payload.text,
            notebookName: notebook.name,
            pageNumber: pageNumber,
            sourceKind: .pdfSelection,
            anchor: anchor
        )
        triggerInlineMarginAction(action, quote: quote)
    }

    @MainActor
    private func showAIToast(_ message: String) {
        aiToastTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) { aiToastMessage = message }
        aiToastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) {
                if aiToastMessage == message { aiToastMessage = nil }
            }
        }
    }

    @ViewBuilder
    private var editorToolOptions: some View {
        Group {
            switch overlayTool {
            case .laser:
                PageToolCapsules(controller: controller) {
                    LaserToolOptions(style: $laserStyle, hue: $laserHue)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            case .tape:
                PageToolCapsules(controller: controller) {
                    TapeToolOptions(thickness: $tapeThickness, hue: $tapeHue)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            case nil:
                if showsTextPreset {
                    PageToolCapsules(controller: controller) {
                        TextPresetBarView(preset: Binding(
                            get: { textPreset },
                            set: { if let data = try? JSONEncoder().encode($0) { storedTextPreset = data } }
                        ), paper: currentPage?.paperFormat.color ?? .white,
                           onDelete: activeSelectedText == nil ? nil : deleteActiveText)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else {
                    FloatingToolBar(
                        tools: tools, controller: controller, settings: settings,
                        showPaletteRequest: paletteRequest,
                        showPenPopoverRequest: penPopoverRequest,
                        onShapeFill: canFillSelection ? fillSelectedShapes : nil,
                        onCopyMixedSelection: activeMixedSelection == nil ? nil : copyMixedSelection,
                        onConvertToText: activeMixedSelection?.strokes.isEmpty == false ? convertSelectionToText : nil,
                        onDeleteMixedSelection: activeMixedSelection == nil ? nil : deleteMixedSelection,
                        textFormatting: textDraft == nil ? nil : textFormatting,
                        onDeleteText: textDraft == nil ? nil : deleteActiveText,
                        onCropImage: selectedImage == nil ? nil : { croppingImage = selectedImage },
                        onDeleteImage: selectedImage == nil ? nil : deleteSelectedImage,
                        onInsertPhoto: choosePhoto,
                        onInsertCamera: chooseCamera,
                        onClearPage: clearCurrentPageInk,
                        onOpenAIWritingAssist: { openAISidebar() }
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: tools.mode)
    }

    /// 单指手势用于画布元素（如套索选区拖拽、几何形状、胶带、激光笔、PDF 选字、已选中文本/图片）时，
    /// 页面平移改为要求双指，同时始终保留双指捏合缩放与双指滚动（对齐 GoodNotes 全工具模式体验）。
    private var singleFingerOverlayActive: Bool {
        PDFTextPointerPolicy.requiresTwoFingerPan(
            isReadOnlyMode: isReadOnlyMode,
            hasOverlayTool: overlayTool != nil,
            toolMode: tools.mode,
            hasActivePDFTextSelection: hasActivePDFTextSelection,
            hasTextSelection: textSelection != nil,
            hasSelectedImage: selectedImage != nil,
            hasMixedSelection: activeMixedSelection != nil
        )
    }

    private func lastHorizontalPaperSize(in size: CGSize) -> CGSize? {
        guard settings.scrollDirection == .horizontal, let last = model.pages.last else { return nil }
        let width = horizontalPageWidth(for: last, in: size)
        return CGSize(width: width, height: last.height(forWidth: width))
    }

    /// 根据页面布局预计算每一页在视口文档坐标系中的精确矩形，避免 `LazyVStack`/`LazyHStack`
    /// 暂未实例化远页或在侧栏开合/旋转重布局期间回收页时导致跳页与锚点失效。
    private func expectedPageFrames(in size: CGSize) -> [UUID: CGRect] {
        guard size.width > 1, size.height > 1 else { return [:] }
        var frames: [UUID: CGRect] = [:]
        frames.reserveCapacity(model.pages.count)
        switch settings.scrollDirection {
        case .vertical:
            let paperWidth = max(1, size.width - EditorCanvasMetrics.verticalHorizontalMargin * 2)
            var y: CGFloat = activeTopFloatingInset > 0
                ? activeTopFloatingInset
                : EditorCanvasMetrics.verticalOuterPadding
            for page in model.pages {
                let height = page.height(forWidth: paperWidth)
                frames[page.id] = CGRect(x: 0, y: y, width: size.width, height: height)
                y += height + EditorCanvasMetrics.verticalPageSpacing
            }
        case .horizontal:
            for (index, page) in model.pages.enumerated() {
                frames[page.id] = CGRect(
                    x: CGFloat(index) * size.width,
                    y: 0,
                    width: size.width,
                    height: size.height
                )
            }
        }
        return frames
    }

    private var activePageMarginSession: AIMarginLiveSession? {
        guard let pageID = currentPage?.id else { return nil }
        guard let session = AIModuleBootstrap.activeController.activeMarginSession,
              session.pageID == pageID else { return nil }
        return session
    }

    private var activePageInlineAskQuote: AIQuoteContext? {
        guard let pageID = currentPage?.id,
              let quote = pendingInlineAskQuote,
              quote.anchor?.pageID == pageID else { return nil }
        return quote
    }

    private var hasActiveMarginPanel: Bool {
        activePageMarginSession != nil || activePageInlineAskQuote != nil
    }

    private var currentPageHasMarginContent: Bool {
        guard let page = currentPage else { return false }
        return !page.aiMarginNotes.isEmpty || hasActiveMarginPanel
    }

    /// 横屏且处于铺满宽度（`.fitWidth` / 纵向滚动）时，仅在有活跃纸外页边回答/提问时预留右侧纸外空间；
    /// 收起态不预留 64pt 空边，保证书页居中舒展；`.fitPage` 模式由 `recommendedPaperHorizontalShift` 微左移。
    private func externalMarginTrailingReserve(in fullViewportSize: CGSize) -> CGFloat {
        guard fullViewportSize.width > fullViewportSize.height,
              fullViewportSize.width >= 760,
              zoom <= 1.35,
              !showingAISidebar,
              hasActiveMarginPanel,
              let page = currentPage,
              page.paperFormat.size != .whiteboard,
              notebook.kind != .whiteboard else { return 0 }
        let fillsWidth = settings.scrollDirection == .vertical || settings.pageFitMode == .fitWidth
        guard fillsWidth else { return 0 }
        return min(308, max(256, fullViewportSize.width * 0.27))
    }

    private func externalMarginPaperShift(in fullViewportSize: CGSize, trailingReserve: CGFloat) -> CGFloat {
        guard trailingReserve == 0,
              hasActiveMarginPanel,
              !showingAISidebar,
              zoom <= 1.35,
              fullViewportSize.width > fullViewportSize.height else { return 0 }
        let rawPaper = resolvedPaperFrameInViewport(in: fullViewportSize, trailingReserve: 0, appliedShift: 0)
        return AIMarginNoteLayoutEngine.recommendedPaperHorizontalShift(
            viewportSize: fullViewportSize,
            naturalPaperFrame: rawPaper,
            hasActiveMarginAnswer: true
        )
    }

    private func estimatedPaperFrameInViewport(
        in fullViewportSize: CGSize,
        trailingReserve: CGFloat,
        appliedShift: CGFloat
    ) -> CGRect {
        guard let page = currentPage else { return .zero }
        let contentSize = CGSize(
            width: max(1, fullViewportSize.width - trailingReserve),
            height: fullViewportSize.height
        )
        let pageWidth: CGFloat = settings.scrollDirection == .vertical
            ? max(1, contentSize.width - EditorCanvasMetrics.verticalHorizontalMargin * 2)
            : horizontalPageWidth(for: page, in: contentSize)
        let pageHeight = page.height(forWidth: pageWidth)
        let x = max(0, (contentSize.width - pageWidth) / 2) + appliedShift
        let topInset = max(activeTopFloatingInset, EditorCanvasMetrics.horizontalFitPageMargin)
        let y: CGFloat = pageHeight < contentSize.height - topInset
            ? topInset + (contentSize.height - topInset - pageHeight) / 2
            : topInset
        return CGRect(x: x, y: y, width: pageWidth, height: pageHeight)
    }

    private func resolvedPaperFrameInViewport(
        in fullViewportSize: CGSize,
        trailingReserve: CGFloat,
        appliedShift: CGFloat
    ) -> CGRect {
        let estimated = estimatedPaperFrameInViewport(
            in: fullViewportSize,
            trailingReserve: trailingReserve,
            appliedShift: appliedShift
        )
        if measuredPaperFrameInViewport.width > 1,
           measuredPaperFrameInViewport.height > 1,
           (zoom > 1.02 || abs(measuredPaperFrameInViewport.width - estimated.width) <= 40) {
            return measuredPaperFrameInViewport
        }
        return estimated
    }

    @MainActor
    private func refreshMeasuredPaperFrame() {
        guard hasActiveMarginPanel, let pageID = currentPage?.id else { return }
        guard let globalRect = canvasViewport.paperFrameInGlobalCoordinates(for: pageID) else { return }
        let localRect = CGRect(
            x: globalRect.minX - viewportGlobalOrigin.x,
            y: globalRect.minY - viewportGlobalOrigin.y,
            width: globalRect.width,
            height: globalRect.height
        )
        guard localRect.width > 1, localRect.height > 1 else { return }
        let prev = measuredPaperFrameInViewport
        let changed = abs(localRect.minX - prev.minX) > 0.5
            || abs(localRect.minY - prev.minY) > 0.5
            || abs(localRect.width - prev.width) > 0.5
            || abs(localRect.height - prev.height) > 0.5
        if changed {
            measuredPaperFrameInViewport = localRect
        }
    }

    private var pagesScrollView: some View {
        GeometryReader { geometry in
            let fullViewportSize = geometry.size
            let trailingReserve = externalMarginTrailingReserve(in: fullViewportSize)
            let contentSize = CGSize(
                width: max(1, fullViewportSize.width - trailingReserve),
                height: fullViewportSize.height
            )
            let paperShift = externalMarginPaperShift(
                in: fullViewportSize,
                trailingReserve: trailingReserve
            )
            let globalOrigin = geometry.frame(in: .global).origin

            ZStack(alignment: .topLeading) {
                EditorViewport(pageID: $scrollPageID, zoom: $zoom, canvasViewport: canvasViewport,
                               historyController: !isReadOnlyMode && textDraft == nil ? controller : nil,
                               scrollDirection: settings.scrollDirection,
                               requiresTwoFingerPan: singleFingerOverlayActive,
                               fingerDrawingEnabled: isEditingCanvas && settings.fingerDrawingEnabled,
                               lastPagePaperSize: lastHorizontalPaperSize(in: contentSize),
                               pageCount: model.pages.count,
                               currentPageNumber: currentPageIndex + 1,
                               positionBridge: positionBridge,
                               expectedPageFrames: expectedPageFrames(in: contentSize),
                               restoreRequest: restoreRequest,
                               onRestoreCompleted: completeRestoreRequest,
                               onPencilTap: handlePencilTap,
                               onPencilSqueeze: handlePencilSqueeze(at:),
                               onThreeFingerSwipeDown: {
                                   if isFocusMode { withAnimation { isFocusMode = false } }
                               },
                               onPullPastEndAddPage: isReadOnlyMode ? nil : {
                                   let page = model.addDefaultPage(atEnd: true)
                                   scrollPageID = page.id
                               }) {
                    pagesContent(in: contentSize)
                }
                .frame(width: contentSize.width, height: contentSize.height)
                .offset(x: paperShift)
                .animation(.spring(response: 0.34, dampingFraction: 0.86), value: trailingReserve)
                .animation(.spring(response: 0.34, dampingFraction: 0.86), value: paperShift)

                if hasActiveMarginPanel, let page = currentPage {
                    let pageWidth: CGFloat = settings.scrollDirection == .vertical
                        ? max(1, contentSize.width - EditorCanvasMetrics.verticalHorizontalMargin * 2)
                        : horizontalPageWidth(for: page, in: contentSize)
                    let pageSize = CGSize(width: pageWidth, height: page.height(forWidth: pageWidth))
                    let paperFrame = resolvedPaperFrameInViewport(
                        in: fullViewportSize,
                        trailingReserve: trailingReserve,
                        appliedShift: paperShift
                    )
                    let pdfPage = page.pdfSource.flatMap { source in
                        PDFDocumentCache.shared.page(
                            at: model.pdfURL(assetID: source.assetID),
                            index: source.pageIndex
                        )
                    }
                    AIMarginExternalOverlayView(
                        notes: page.aiMarginNotes,
                        activeLiveSession: activePageMarginSession,
                        pendingAskQuote: activePageInlineAskQuote,
                        expandedNoteID: expandedMarginNoteID,
                        pdfPage: pdfPage,
                        pageSize: pageSize,
                        paperFrameInViewport: paperFrame,
                        viewportSize: fullViewportSize,
                        extraRotation: page.rotationDegrees,
                        viewportZoom: zoom,
                        onToggleSaveSession: { session in
                            toggleSaveMarginSession(session, on: page.id)
                        },
                        onUpdateNote: { updated in
                            let canvas = canvasViewport.canvas(for: page.id)
                            model.updateMarginNote(updated, on: page.id, undoManager: canvas?.undoManager)
                            AIModuleBootstrap.activeController.openSavedMarginNote(updated, on: page.id)
                        },
                        onDeleteNote: { noteID in
                            let canvas = canvasViewport.canvas(for: page.id)
                            model.removeMarginNote(noteID, on: page.id, undoManager: canvas?.undoManager)
                            if expandedMarginNoteID == noteID {
                                expandedMarginNoteID = nil
                            }
                            if AIModuleBootstrap.activeController.activeMarginSession?.savedNoteID == noteID {
                                AIModuleBootstrap.activeController.dismissActiveMarginSession()
                            }
                        },
                        onContinueInSidebar: { session in
                            continueMarginSessionInSidebar(session)
                        },
                        onDismissSession: {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                                expandedMarginNoteID = nil
                                AIModuleBootstrap.activeController.dismissActiveMarginSession()
                            }
                        },
                        onRetrySession: { session in
                            let quote = AIQuoteContext(
                                text: session.quotedText,
                                notebookName: notebook.name,
                                pageNumber: (model.index(of: page.id) ?? 0) + 1,
                                sourceKind: .pdfSelection,
                                anchor: session.anchor
                            )
                            let custom = session.action == .ask ? session.questionTitle : nil
                            triggerInlineMarginAction(session.action, quote: quote, customPrompt: custom)
                        },
                        onSubmitInlineAsk: { quote, prompt in
                            triggerInlineMarginAction(.ask, quote: quote, customPrompt: prompt)
                        },
                        onOpenSidebarForAsk: { quote in
                            pendingInlineAskQuote = nil
                            openAISidebar()
                            AIModuleHooks.dispatchQuickAction(
                                model.notebookID,
                                notebook.name,
                                model.loadFailed,
                                .ask,
                                quote,
                                nil
                            )
                        },
                        onDismissInlineAsk: {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                                pendingInlineAskQuote = nil
                            }
                        }
                    )
                    .zIndex(25)
                }
            }
            .coordinateSpace(name: "editorViewport")
            .onAppear {
                viewportGlobalOrigin = globalOrigin
                updateViewportSize(fullViewportSize)
                canvasViewport.onViewportGeometryChanged = {
                    DispatchQueue.main.async {
                        refreshMeasuredPaperFrame()
                    }
                }
                DispatchQueue.main.async { refreshMeasuredPaperFrame() }
            }
            .onChange(of: globalOrigin) { _, origin in
                viewportGlobalOrigin = origin
                refreshMeasuredPaperFrame()
            }
            .onChange(of: fullViewportSize) { _, size in
                updateViewportSize(size)
                DispatchQueue.main.async { refreshMeasuredPaperFrame() }
            }
            .onChange(of: trailingReserve) { _, _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { refreshMeasuredPaperFrame() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { refreshMeasuredPaperFrame() }
            }
            .onChange(of: paperShift) { _, _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { refreshMeasuredPaperFrame() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { refreshMeasuredPaperFrame() }
            }
            .onChange(of: activePageMarginSession?.id) { _, _ in
                DispatchQueue.main.async { refreshMeasuredPaperFrame() }
            }
        }
        .task(id: activePDFTextKey) {
            await resolveActivePDFText()
        }
        .onChange(of: currentFindPageWidth) { _, _ in
            if showingFind, !findQuery.isEmpty { updateFind(navigate: false) }
        }
        .onChange(of: scrollPageID) { _, pageID in
            hasActivePDFTextSelection = false
            if let pageID { model.setCurrentPage(pageID) }
            if pageID != restoreRequest?.position.pageID { restoreRequest = nil }
            model.pinActivePages(activePageIDs)
            prefetchNeighborPDFPages(around: pageID)
            if pageID != shapeSelection?.pageID { shapeSelection = nil }
            if pageID != mixedSelection?.pageID { mixedSelection = nil }
            if pageID != textSelection?.pageID { textSelection = nil }
            if pageID != imageSelection?.pageID { imageSelection = nil }
            if AIModuleBootstrap.activeController.activeMarginSession?.pageID != pageID {
                AIModuleBootstrap.activeController.dismissActiveMarginSession()
            }
            if pendingInlineAskQuote?.anchor?.pageID != pageID {
                pendingInlineAskQuote = nil
            }
            expandedMarginNoteID = nil
            measuredPaperFrameInViewport = .zero
            DispatchQueue.main.async { refreshMeasuredPaperFrame() }
        }
    }

    @MainActor
    private func toggleSaveMarginSession(_ session: AIMarginLiveSession, on pageID: UUID) {
        let aiController = AIModuleBootstrap.activeController
        if session.isSavedAsNote, let savedID = session.savedNoteID {
            let canvas = canvasViewport.canvas(for: pageID)
            model.removeMarginNote(savedID, on: pageID, undoManager: canvas?.undoManager)
            aiController.markActiveMarginSessionSaved(noteID: nil)
            if expandedMarginNoteID == savedID { expandedMarginNoteID = nil }
            showAIToast("已取消保留批注")
        } else if let request = session.pinRequest {
            _ = pinAIMarginNote(request, keepLiveSession: true)
        }
    }

    @MainActor
    private func continueMarginSessionInSidebar(_ session: AIMarginLiveSession) {
        let aiController = ensureAIControllerReady()
        openAISidebar()
        if let messageID = session.assistantMessageID {
            aiController.focusMessage(conversationID: session.conversationID, messageID: messageID)
        } else {
            let quote = AIQuoteContext(
                text: session.quotedText,
                notebookName: notebook.name,
                pageNumber: (model.index(of: session.pageID) ?? 0) + 1,
                sourceKind: .pdfSelection,
                anchor: session.anchor
            )
            aiController.pendingQuote = quote
        }
    }

    /// 记录视口尺寸；从书架带着搜索词进入时，等布局完成后再按准确页宽重算高亮，并预渲染邻近 PDF 页。
    private func updateViewportSize(_ size: CGSize) {
        guard size.width > 1, size.height > 1, size != viewportSize else { return }
        viewportSize = size
        prefetchNeighborPDFPages(in: size)
    }

    /// 后台预渲染当前页及 ±2 邻页的屏幕适配高清位图，保证滑动切页直接命中内存缓存。
    private func prefetchNeighborPDFPages(around pageID: UUID? = nil, in size: CGSize? = nil) {
        let targetSize = size ?? viewportSize
        guard targetSize.width > 1, targetSize.height > 1, !model.pages.isEmpty else { return }
        let centerIndex = (pageID ?? scrollPageID ?? model.currentPageID).flatMap(model.index(of:)) ?? 0
        let displayScale = UIScreen.main.scale
        let offsets = [0, 1, -1, 2, -2]
        var requests: [PDFPageRenderRequest] = []
        requests.reserveCapacity(offsets.count)
        for offset in offsets {
            let idx = centerIndex + offset
            guard model.pages.indices.contains(idx) else { continue }
            let page = model.pages[idx]
            guard let source = page.pdfSource else { continue }
            let width = renderedWidth(for: page, in: targetSize)
            let pageSize = CGSize(width: width, height: page.height(forWidth: width))
            requests.append(PDFPageRenderRequest(
                url: model.pdfURL(assetID: source.assetID),
                pageIndex: source.pageIndex,
                size: pageSize,
                scale: displayScale,
                extraRotation: page.rotationDegrees
            ))
        }
        guard !requests.isEmpty else { return }
        PDFDocumentCache.shared.prefetchPages(requests)
    }

    @ViewBuilder
    private func pagesContent(in size: CGSize) -> some View {
        switch settings.scrollDirection {
        case .vertical:
            let verticalWidth = max(1, size.width - EditorCanvasMetrics.verticalHorizontalMargin * 2)
            let topPad = activeTopFloatingInset > 0
                ? activeTopFloatingInset
                : EditorCanvasMetrics.verticalOuterPadding
            LazyVStack(spacing: EditorCanvasMetrics.verticalPageSpacing) {
                ForEach(Array(model.pages.enumerated()), id: \.element.id) { index, page in
                    pageView(page: page, index: index, width: verticalWidth)
                        .reportEditorPageFrame(page.id)
                }

                if !isReadOnlyMode {
                    Button {
                        showingNewPage = true
                    } label: {
                        Label("添加页面", systemImage: "plus")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 22)
                            .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .padding(.horizontal, EditorCanvasMetrics.verticalHorizontalMargin)
                    .accessibilityIdentifier("editor.addPageInline")
                }
            }
            .padding(.top, topPad)
            .padding(.bottom, EditorCanvasMetrics.verticalOuterPadding)
        case .horizontal:
            let activePageID = scrollPageID ?? model.currentPageID
            let floatingInset = activeTopFloatingInset
            LazyHStack(spacing: 0) {
                ForEach(Array(model.pages.enumerated()), id: \.element.id) { index, page in
                    let isBoard = page.paperFormat.size == .whiteboard || notebook.kind == .whiteboard
                    let paperWidth = horizontalPageWidth(for: page, in: size)
                    let paperSize = CGSize(width: paperWidth, height: page.height(forWidth: paperWidth))
                    HorizontalPageZoomContainer(
                        pageID: page.id,
                        isCurrentPage: activePageID == page.id,
                        paperSize: paperSize,
                        isWhiteboard: isBoard,
                        topFloatingInset: floatingInset,
                        requiresTwoFingerPan: singleFingerOverlayActive,
                        fingerDrawingEnabled: isEditingCanvas && settings.fingerDrawingEnabled,
                        canvasViewport: canvasViewport,
                        positionBridge: positionBridge,
                        restoreRequest: restoreRequest?.position.pageID == page.id ? restoreRequest : nil,
                        onRestoreCompleted: completeRestoreRequest,
                        pagingZoom: zoom,
                        onZoomChanged: { scale in
                            if (scrollPageID ?? model.currentPageID) == page.id, zoom != scale {
                                zoom = scale
                            }
                        }
                    ) {
                        pageView(page: page, index: index, width: paperWidth)
                    }
                    .frame(width: max(1, size.width), height: max(1, size.height))
                    .reportEditorPageFrame(page.id)
                }
            }
        }
    }

    /// 横向翻页页面宽度计算：
    /// - `fitWidth`（默认）：铺满 iPad 视口宽度（左右仅留 6pt GoodNotes 级窄边框），消除竖屏与横屏下文献四周的大片空边；
    /// - `fitPage`：整页缩放至完全可见（四边仅留 4pt 窄边框），方便一屏总览；
    /// - 无限白板继续提供宽幅自由二维画布。
    static func horizontalPageWidth(
        for page: Page,
        in size: CGSize,
        isWhiteboard: Bool = false,
        fitMode: PageFitMode = .fitWidth,
        topFloatingInset: CGFloat = 0
    ) -> CGFloat {
        if isWhiteboard || page.paperFormat.size == .whiteboard {
            return max(2200, size.width * 2.2)
        }
        switch fitMode {
        case .fitWidth:
            return max(1, size.width - EditorCanvasMetrics.horizontalFitWidthMargin * 2)
        case .fitPage:
            let margin = EditorCanvasMetrics.horizontalFitPageMargin * 2
            let maximumWidth = max(1, size.width - margin)
            let maximumHeight = max(1, size.height - max(0, topFloatingInset) - margin)
            let aspectRatio = page.effectiveAspectRatio
            return max(1, min(maximumWidth, maximumHeight * aspectRatio))
        }
    }

    private func horizontalPageWidth(for page: Page, in size: CGSize) -> CGFloat {
        Self.horizontalPageWidth(
            for: page,
            in: size,
            isWhiteboard: page.paperFormat.size == .whiteboard || notebook.kind == .whiteboard,
            fitMode: settings.pageFitMode,
            topFloatingInset: activeTopFloatingInset
        )
    }

    private var currentPageIndex: Int {
        scrollPageID.flatMap(model.index(of:)) ?? 0
    }

    private func isActivePage(index: Int) -> Bool {
        abs(index - currentPageIndex) <= 1
    }

    private var activePageIDs: Set<UUID> {
        let count = model.pages.count
        guard count > 0 else { return [] }
        let lower = max(0, currentPageIndex - 1)
        let upper = min(count - 1, currentPageIndex + 1)
        return Set(model.pages[lower...upper].map(\.id))
    }

    /// 测试专用：直接指定 PDF 路径，跳过不可控的系统“文件”面板。
    private var testPDFImportPath: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-testImportPDFPath"),
              arguments.indices.contains(index + 1)
        else { return nil }
        return arguments[index + 1]
    }

    /// “添加页面”面板关闭后再弹出文件选择或选页面板，避免两个 sheet 互相抢占。
    private func beginPendingPDFImport() {
        guard let position = pendingPDFImportPosition else { return }
        pendingPDFImportPosition = nil
        pendingPDFInsertAtEnd = position == .end

        if let path = testPDFImportPath {
            pdfPickerItem = PDFImportPickerItem(url: URL(fileURLWithPath: path))
        } else {
            showingPDFImporter = true
        }
    }

    private func insertPDFPages(from url: URL, pageIndices: [Int]) {
        do {
            let inserted = try model.insertPDFPages(
                from: url,
                pageIndices: pageIndices,
                after: model.currentPageID,
                atEnd: pendingPDFInsertAtEnd
            )
            pendingPDFInsertAtEnd = false
            if let first = inserted.first {
                withAnimation { scrollPageID = first.id }
            }
        } catch {
            pendingPDFInsertAtEnd = false
            pdfImportError = (error as? LocalizedError)?.errorDescription
                ?? "无法导入 PDF：\(error.localizedDescription)"
        }
    }

    /// 套索、形状、文本、图片、PDF 选字等编辑模式下，链接不应抢走画布手势。
    private var pdfLinkClicksEnabled: Bool {
        if isReadOnlyMode { return true }
        switch tools.mode {
        case .lasso, .transform, .shape, .text, .image, .pdfText, .overlay:
            return false
        case .ink, .eraser:
            return true
        }
    }

    private func pageView(page: Page, index: Int, width: CGFloat) -> some View {
        let currentIndex = scrollPageID.flatMap(model.index(of:)) ?? 0
        let renderingZoom = abs(currentIndex - index) <= 1 ? zoom : 1
        let isActive = abs(currentIndex - index) <= 1
        let pageSize = CGSize(width: width, height: page.height(forWidth: width))
        let transformedImage = imageTransform?.pageID == page.id ? imageTransform?.image : nil
        let lassoSelectedIDs: Set<UUID> = activeMixedSelection?.pageID == page.id
            ? Set(activeMixedSelection?.elements.map(\.id) ?? [])
            : []
        let activeLassoTransform = lassoTransform?.pageID == page.id ? lassoTransform?.transform : nil
        let previewedElements: [PageElement] = activeLassoTransform == nil
            ? page.elements
            : page.elements.map { lassoSelectedIDs.contains($0.id) ? $0.transformed(by: activeLassoTransform!) : $0 }
        let editingID = textDraft?.pageID == page.id ? textDraft?.element.id : nil
        let hasText = page.elements.contains {
            if case .text = $0 { return true }
            return false
        }
        // 活跃页的 PDF 内链只提取一次：命中 LRU 缓存，既用于链接覆盖层，也让长按划词组避开链接矩形。
        let pdfLinks: [PDFLinkTarget] = {
            guard isActive, page.pdfSource != nil else { return [] }
            return PDFLinkExtractor.links(
                for: page,
                in: model.pages,
                pageSize: pageSize,
                extraRotation: page.rotationDegrees,
                mappingRevision: (notebookID: model.notebookID, revision: model.structureRevision),
                pdfURL: { model.pdfURL(assetID: $0) }
            )
        }()
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6)
                .fill(page.paperFormat.color.surface)
                .shadow(color: .black.opacity(0.36), radius: 9, y: 3)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("第 \(index + 1) 页")
                .accessibilityValue(page.template.title)
                .accessibilityIdentifier("editor.page.\(index + 1)")

            if let source = page.pdfSource {
                let pdfURL = model.pdfURL(assetID: source.assetID)
                if isActive {
                    // 活跃页：100% 命中高清位图底图零闪白，放大 >1.05x 时叠加 CATiledLayer 矢量瓦片。
                    PDFPageView(url: pdfURL, pageIndex: source.pageIndex, zoom: renderingZoom,
                                reportOpenTiming: isActive && source.pageIndex == 0,
                                extraRotation: page.rotationDegrees,
                                pageSize: pageSize)
                        .frame(width: pageSize.width, height: pageSize.height)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .accessibilityIdentifier("editor.pdf.page.\(index + 1)")
                } else {
                    // 非活跃页：只显示轻量缩略图；不在 200 页上挂载 200 个 PDFPageView。
                    PDFThumbnailView(url: pdfURL, pageIndex: source.pageIndex, size: pageSize,
                                     extraRotation: page.rotationDegrees)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    if let preview = model.previewImage(for: page.id) {
                        Image(uiImage: preview)
                            .resizable()
                            .frame(width: pageSize.width, height: pageSize.height)
                            .clipped()
                    }
                }
            } else if page.isCoverPage {
                let customImg = page.customCoverAssetID.flatMap {
                    UIImage(contentsOfFile: model.imageURL(assetID: $0).path)
                }
                CoverView(cover: page.coverStyle ?? notebook.cover, customImage: customImg, showsBookPagesEdge: false)
                    .frame(width: pageSize.width, height: pageSize.height)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .accessibilityIdentifier("editor.coverPage.\(index + 1)")
                if !isActive, let preview = model.previewImage(for: page.id) {
                    Image(uiImage: preview)
                        .resizable()
                        .frame(width: pageSize.width, height: pageSize.height)
                        .clipped()
                }
            } else if isActive {
                PaperBackground(template: page.template, color: page.paperFormat.color, paperSize: page.paperFormat.size)
            } else if let preview = model.previewImage(for: page.id) {
                Image(uiImage: preview)
                    .resizable()
                    .frame(width: pageSize.width, height: pageSize.height)
                    .clipped()
            }

            PageElementsView(elements: previewedElements, imageURL: model.imageURL(assetID:),
                             selectedIDs: shapeSelection?.pageID == page.id ? shapeSelection?.ids ?? [] : [],
                             hiddenTextID: editingID ?? selectedText(on: page)?.id,
                             imagePreview: transformedImage, showsTape: false)
                .clipShape(RoundedRectangle(cornerRadius: 6))

            if isActive {
                DrawingCanvas(
                    pageID: page.id,
                    initialDrawing: model.drawing(for: page.id),
                    drawingLoaded: model.isDrawingLoaded(page.id),
                    tool: tools.tool(on: page.paperFormat.color),
                    adjustsSelection: isEditingCanvas && tools.mode == .transform,
                    viewportZoom: renderingZoom,
                    viewport: canvasViewport,
                    isRoll: page.paperFormat.size == .roll,
                    fingerDrawingEnabled: isEditingCanvas && settings.fingerDrawingEnabled,
                    controller: controller,
                    onRecognizedShape: tools.mode == .ink ? { addShape($0, to: page.id) } : nil,
                    onLassoTrace: tools.mode == .lasso ? { selectPageContent(on: page.id, enclosedBy: $0) } : nil,
                    textAtPoint: tools.mode == .ink && hasText ? { textBox(on: page, at: $0) } : nil,
                    onEditText: { editText($0, on: page.id) },
                    onPasteSelection: tools.mode == .ink || tools.mode == .lasso ? {
                        pastePageSelection(on: page.id, at: $0, pageSize: pageSize)
                    } : nil,
                    highlightEraserActive: tools.mode == .eraser && settings.eraseHighlighterOnly,
                    eraserWidth: tools.eraserWidth,
                    activeStrokeStyle: (tools.mode == .ink && tools.kind.isWritingFamily)
                        ? settings.penStyleSlots[min(max(0, settings.activePenWidthSlot), settings.penStyleSlots.count - 1)]
                        : .solid,
                    penParameters: tools.penParameters(for: tools.kind)
                ) { drawing in
                    model.updateDrawing(drawing, pageID: page.id, pageWidth: width)
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                // `A|` 划词模式下关闭画布命中测试，避免 PKCanvasView 拦截或干扰
                // Apple Pencil / 手指在 PDF 文字上的划选；其余编辑模式保持原行为。
                .allowsHitTesting(isEditingCanvas && tools.mode != .pdfText)
                .onAppear { model.ensureDrawingLoadedAsync(page.id) }
                .onDisappear {
                    model.capturePreviewAsync(for: page.id, pageSize: pageSize)
                }

                // PDF 自带的内部 / 外部链接覆盖在页面之上；空白区域不参与命中，
                // 因此不影响书写与滚动。
                if !pdfLinks.isEmpty {
                    PDFLinkOverlayView(
                        links: pdfLinks,
                        pageSize: pageSize,
                        isEnabled: pdfLinkClicksEnabled,
                        onJumpToPage: { target in
                            performPDFJump(to: target)
                        }
                    )
                }
            }

            if isActive, isEditingCanvas, tools.mode == .shape {
                let pen = tools.settings(for: tools.kind)
                ShapeDrawingSurface(kind: tools.shapeKind, isAutoShape: tools.isAutoShape,
                                    elements: page.elements,
                                    pen: PenSettings(color: pen.inkColor(on: page.paperFormat.color), width: pen.width),
                                    onUpdate: { shape in
                    let canvas = canvasViewport.canvas(for: page.id)
                    model.updateElement(.shape(shape), on: page.id, undoManager: canvas?.undoManager)
                    controller.canvas = canvas
                    controller.bump()
                }) { shape in
                    addShape(shape, to: page.id)
                }
            }

            if isActive, isEditingCanvas, tools.mode == .text {
                textLayer(on: page, width: width)
            }

            if isActive, isEditingCanvas, tools.mode == .image {
                imageLayer(on: page, size: pageSize, transformed: transformedImage)
            }

            // 纸面同坐标系蓝色虚线下划线与轻点命中层（位于画布与链接之上、文字选择层之下）。
            marginUnderlineLayer(on: page, isActive: isActive, pageSize: pageSize,
                                 renderingZoom: renderingZoom)

            // `A|` 模式：直接拖选；画笔/阅读模式：常驻手指长按划选（Pencil 书写与翻页滚动零干扰）。
            pdfTextSelectionLayer(on: page, isActive: isActive, pageSize: pageSize,
                                  renderingZoom: renderingZoom, pdfLinks: pdfLinks)

            if let findHighlight, findHighlight.kind == .precise,
               findHighlight.pageID == page.id,
               findHighlight.rect.width > 0.5, findHighlight.rect.height > 0.5 {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(Color.orange, lineWidth: 2)
                    .frame(width: findHighlight.rect.width, height: findHighlight.rect.height)
                    .position(x: findHighlight.rect.midX, y: findHighlight.rect.midY)
                    .allowsHitTesting(false)
            }

            if isEditingCanvas, mixedSelection?.pageID == page.id, let selection = activeMixedSelection {
                PageLassoMoveSurface(selection: selection, externalPreview: $lassoTransform,
                                     onTransform: { editSelection(selection, .transform($0)) },
                                     onColor: { editSelection(selection, .recolor($0)) }, onConvert: convertSelectionToText,
                                     onCopy: copyMixedSelection, onDelete: { editSelection(selection, .delete) })
            }
            pageOverlay(on: page, elements: previewedElements, isActive: isActive)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .frame(width: pageSize.width, height: pageSize.height)
        .overlay(alignment: .topTrailing) {
            if model.isBookmarked(page.id) {
                Image(systemName: "bookmark.fill")
                    .font(.title3)
                    .foregroundStyle(.orange)
                    .padding(10)
                    .allowsHitTesting(false)
                    .accessibilityLabel("书签")
                    .accessibilityIdentifier("editor.bookmark.marker.\(index + 1)")
            }
        }
        .coordinateSpace(name: page.id)
        .onDrop(of: [.image, .fileURL], isTargeted: nil) { providers, location in
            let bounds = CGRect(origin: .zero, size: pageSize)
            return receiveImageDrop(providers, on: page.id, at: location, pageBounds: bounds)
        }
        .frame(maxWidth: settings.scrollDirection == .vertical ? .infinity : nil)
    }

    private var activePDFTextKey: PDFPageTextCacheKey? {
        guard let source = currentPage?.pdfSource else { return nil }
        return PDFPageOCRService.cacheKey(for: model.pdfURL(assetID: source.assetID), pageIndex: source.pageIndex)
    }

    /// SwiftUI 在翻页、更换笔记本和关闭时取消旧任务。只有当前页主动解析，邻页仅使用缓存。
    @MainActor
    private func resolveActivePDFText() async {
        let provider = PDFPageOCRService.shared
        let key = activePDFTextKey
        activePDFText = key.flatMap { provider.cachedDocument(for: $0.fingerprint.url, pageIndex: $0.pageIndex) }
        guard let key, activePDFText == nil else { return }
        guard let resolved = try? await provider.resolveDocument(for: key.fingerprint.url, pageIndex: key.pageIndex),
              !Task.isCancelled, activePDFTextKey == key, resolved.cacheKey == key else { return }
        activePDFText = resolved
    }

    /// 纸面同坐标系蓝色虚线下划线层：与 PDF 渲染共享坐标系，50%–400% 缩放与四向旋转下 0 像素漂移。
    @ViewBuilder
    private func marginUnderlineLayer(on page: Page, isActive: Bool, pageSize: CGSize,
                                      renderingZoom: CGFloat) -> some View {
        let pageSession = activePageMarginSession?.pageID == page.id ? activePageMarginSession : nil
        let pageAskQuote = activePageInlineAskQuote?.anchor?.pageID == page.id ? activePageInlineAskQuote : nil
        if !page.aiMarginNotes.isEmpty || pageSession != nil || pageAskQuote != nil {
            let pdfPage = page.pdfSource.flatMap { source in
                PDFDocumentCache.shared.page(
                    at: model.pdfURL(assetID: source.assetID),
                    index: source.pageIndex
                )
            }
            AIMarginPageUnderlineOverlayView(
                notes: page.aiMarginNotes,
                activeLiveSession: pageSession,
                pendingAskQuote: pageAskQuote,
                expandedNoteID: isActive ? expandedMarginNoteID : nil,
                pdfPage: pdfPage,
                pageSize: pageSize,
                extraRotation: page.rotationDegrees,
                renderingZoom: renderingZoom,
                isTapEnabled: marginUnderlineTapEnabled(on: page, isActive: isActive),
                onTapNote: { note in
                    toggleMarginNote(note, on: page.id)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private func marginUnderlineTapEnabled(on page: Page, isActive: Bool) -> Bool {
        guard isActive, overlayTool == nil, !page.aiMarginNotes.isEmpty else { return false }
        guard !hasActivePDFTextSelection else { return false }
        // `A|` 模式由 PDFTextSelectionView.onTapMarginAnnotation 统一分流轻点，不重复抢手势。
        guard tools.mode != .pdfText else { return false }
        guard isReadOnlyMode || tools.mode == .ink else { return false }
        if textDraft != nil || textSelection != nil || mixedSelection != nil
            || imageSelection != nil || selectedImage != nil {
            return false
        }
        if isEditingCanvas && settings.fingerDrawingEnabled {
            return false
        }
        return true
    }

    private func toggleMarginNote(_ note: AIMarginNote, on pageID: UUID) {
        let currentExpandedID = activePageMarginSession?.savedNoteID
            ?? activePageMarginSession?.id
            ?? expandedMarginNoteID
        if currentExpandedID == note.id {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                expandedMarginNoteID = nil
                pendingInlineAskQuote = nil
                AIModuleBootstrap.activeController.dismissActiveMarginSession()
            }
            return
        }
        pendingInlineAskQuote = nil
        let aiController = ensureAIControllerReady()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            expandedMarginNoteID = note.id
            aiController.openSavedMarginNote(note, on: pageID)
        }
        DispatchQueue.main.async { refreshMeasuredPaperFrame() }
    }

    /// PDF 文字选择层：`A|` 模式直接拖选；画笔/阅读模式常驻手指长按划选。
    @ViewBuilder
    private func pdfTextSelectionLayer(on page: Page, isActive: Bool, pageSize: CGSize,
                                       renderingZoom: CGFloat,
                                       pdfLinks: [PDFLinkTarget]) -> some View {
        if isActive, overlayTool == nil, let source = page.pdfSource,
           let pdfPage = PDFDocumentCache.shared.page(
               at: model.pdfURL(assetID: source.assetID),
               index: source.pageIndex
           ) {
            let visibleRegion = canvasViewport.visibleRegion(for: page.id)
            let url = model.pdfURL(assetID: source.assetID)
            let key = PDFPageOCRService.cacheKey(for: url, pageIndex: source.pageIndex)
            let document = activePDFText?.cacheKey == key ? activePDFText
                : PDFPageOCRService.shared.cachedDocument(for: url, pageIndex: source.pageIndex)
            let direct = tools.mode == .pdfText
            let exclusionRects = direct ? [] : pdfLinks.map(\.rect)
            if direct || pdfPassiveTextSelectionEnabled(on: page) {
                PDFTextSelectionView(
                    page: pdfPage,
                    pageSize: pageSize,
                    extraRotation: page.rotationDegrees,
                    interactionMode: direct ? .directDrag : .longPressToSelect,
                    viewportZoom: renderingZoom,
                    visibleRegion: visibleRegion,
                    interactiveExclusionRects: exclusionRects,
                    onSelectionActiveChanged: { hasActivePDFTextSelection = $0 },
                    onTapMarginAnnotation: direct && !page.aiMarginNotes.isEmpty ? { point in
                        guard let hit = AIMarginNoteLayoutEngine.hitTestMarginNote(
                            at: point,
                            notes: page.aiMarginNotes,
                            pdfPage: pdfPage,
                            pageSize: pageSize,
                            extraRotation: page.rotationDegrees,
                            viewportZoom: renderingZoom
                        ) else {
                            return false
                        }
                        toggleMarginNote(hit, on: page.id)
                        return true
                    } : nil,
                    onAIAction: handlePDFTextAIAction,
                    onAIActionWithPayload: { action, payload in
                        handlePDFTextAIActionWithPayload(action, payload, on: page)
                    },
                    pageTextDocument: document,
                    selectionEngine: DefaultPDFUnifiedSelectionEngine()
                )
                .id(key)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    /// 画笔 / 阅读模式下是否启用「手指长按划选」：Pencil 落笔、链接单击与单指翻页都不受影响。
    private func pdfPassiveTextSelectionEnabled(on page: Page) -> Bool {
        guard overlayTool == nil, page.pdfSource != nil else { return false }
        guard tools.mode != .pdfText else { return false }
        guard isReadOnlyMode || tools.mode == .ink else { return false }
        // 文本框编辑、套索、图片选区进行中时不抢手势。
        if textDraft != nil || textSelection != nil || mixedSelection != nil
            || imageSelection != nil || selectedImage != nil {
            return false
        }
        // 开启手指绘图时，单指属于画布；仅阅读模式（画布不落笔）仍可长按划选。
        if isEditingCanvas && settings.fingerDrawingEnabled {
            return false
        }
        return true
    }

    private func pageOverlay(on page: Page, elements: [PageElement], isActive: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            if !isReadOnlyMode, page.id == currentPageID, overlayTool == .tape {
                TapeDrawingSurface(thickness: tapeThickness, hue: tapeHue) { tape in
                    addElement(.tape(tape), to: page.id)
                }
            }

            TapeElementsView(elements: elements,
                             isInteractive: isActive && (isReadOnlyMode || overlayTool != .laser),
                             onToggle: { tape in toggleTape(tape, on: page.id) },
                             onDelete: isReadOnlyMode ? nil : { id in deleteTape(id, on: page.id) })

            if !isReadOnlyMode, page.id == currentPageID, overlayTool == .laser {
                LaserDrawingSurface(style: laserStyle, hue: laserHue)
            }
        }
    }

    private func toggleTape(_ tape: TapeElement, on pageID: UUID) {
        var updated = tape
        updated.isRevealed.toggle()
        let canvas = canvasViewport.canvas(for: pageID)
        model.updateElement(.tape(updated), on: pageID, undoManager: isReadOnlyMode ? nil : canvas?.undoManager)
        controller.canvas = canvas
        controller.bump()
    }

    private func deleteTape(_ id: UUID, on pageID: UUID) {
        let canvas = canvasViewport.canvas(for: pageID)
        model.removeElement(id, on: pageID, undoManager: canvas?.undoManager)
        controller.canvas = canvas
        controller.bump()
    }

    private func receiveImageDrop(_ providers: [NSItemProvider], on pageID: UUID,
                                  at point: CGPoint, pageBounds: CGRect) -> Bool {
        guard !isReadOnlyMode, imageDrop == nil else { return false }
        let region = canvasViewport.visibleRegion(for: pageID) ?? pageBounds
        let target = ImageInsertionTarget(pageID: pageID, region: region, previousMode: tools.mode,
                                          drop: (point, pageBounds))
        let request = ImageDropRequest(target: target)
        imageDrop = request
        let started = DroppedImageData.load(from: providers) { data in
            Task { @MainActor in
                guard imageDrop?.id == request.id else { return }
                if let data {
                    imageDrop?.data = data
                } else {
                    imageDrop = nil
                    imageError = "无法读取拖入的图片。"
                }
            }
        }
        if !started { imageDrop = nil }
        return started
    }

    private func choosePhoto() {
        guard let target = imageInsertionTarget() else { return }
        finishText()
        imageTarget = target
        showingPhotoPicker = true
    }

    private func chooseCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            imageError = "此设备没有可用的相机。"
            return
        }
        guard let target = imageInsertionTarget() else { return }
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                imageError = "请在系统设置中允许 Inkleaf 使用相机。"
                return
            }
            finishText()
            imageTarget = target
            showingCamera = true
        }
    }

    private func imageInsertionTarget() -> ImageInsertionTarget? {
        guard let pageID = scrollPageID ?? model.currentPageID,
              let region = canvasViewport.visibleRegion(for: pageID) else { return nil }
        return ImageInsertionTarget(pageID: pageID, region: region, previousMode: tools.mode)
    }

    private func importPhoto(_ photo: PhotosPickerItem, target: ImageInsertionTarget) async {
        defer {
            if selectedPhoto == photo { selectedPhoto = nil }
        }
        do {
            guard let data = try await photo.loadTransferable(type: Data.self) else {
                if !Task.isCancelled { imageError = "无法读取选中的照片。" }
                return
            }
            await insertImage(data, target: target)
        } catch {
            if !Task.isCancelled { imageError = "无法读取选中的照片。" }
        }
    }

    private func importCapture(_ photo: UIImage, target: ImageInsertionTarget) async {
        defer { capturedPhoto = nil }
        let data = await Task.detached(priority: .userInitiated) { photo.jpegData(compressionQuality: 0.95) }.value
        guard !Task.isCancelled else { return }
        guard let data else {
            imageError = "无法读取拍摄的照片。"
            return
        }
        await insertImage(data, target: target)
    }

    private func insertImage(_ data: Data, target: ImageInsertionTarget) async {
        do {
            let size = await Task.detached(priority: .userInitiated) { () -> CGSize? in
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let preview = ImageElement.preview(from: source, maximumSize: 512) else { return nil }
                return CGSize(width: preview.width, height: preview.height)
            }.value
            try Task.checkCancellation()
            guard let size else {
                imageError = "无法读取这张图片。"
                return
            }
            let canvas = canvasViewport.canvas(for: target.pageID)
            guard let image = try model.insertImage(data, frame: target.frame(for: size), on: target.pageID,
                                                    undoManager: canvas?.undoManager) else { return }
            if (scrollPageID ?? model.currentPageID) == target.pageID {
                if tools.mode == target.previousMode && textDraft == nil {
                    tools.select(.image)
                    imageSelection = (target.pageID, image.id)
                }
                controller.canvas = canvas
                controller.bump()
            }
        } catch {
            if !Task.isCancelled { imageError = "无法保存这张图片。" }
        }
    }

    private var selectedImage: SelectedImage? {
        guard tools.mode == .image, let selection = imageSelection, let index = model.index(of: selection.pageID),
              let element = model.pages[index].elements.first(where: { $0.id == selection.id }),
              case .image(let image) = element else { return nil }
        return SelectedImage(pageID: selection.pageID, image: image)
    }

    private func updateImage(_ image: ImageElement, on pageID: UUID) {
        let canvas = canvasViewport.canvas(for: pageID)
        model.updateElement(.image(image), on: pageID, undoManager: canvas?.undoManager)
        controller.canvas = canvas
        controller.bump()
    }

    private func deleteSelectedImage() {
        guard let selection = selectedImage else { return }
        let canvas = canvasViewport.canvas(for: selection.pageID)
        model.removeElement(selection.id, on: selection.pageID, undoManager: canvas?.undoManager)
        imageSelection = nil
        controller.canvas = canvas
        controller.bump()
    }

    private func imageLayer(on page: Page, size: CGSize, transformed: ImageElement?) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle()).onTapGesture { imageSelection = nil }

            ForEach(page.elements) { element in
                if case .image(let image) = element {
                    let selected = imageSelection?.pageID == page.id && imageSelection?.id == image.id
                    ImageSelectionView(image: image, display: (transformed?.id == image.id ? transformed : nil) ?? image,
                                       pageID: page.id, pageSize: size, isSelected: selected, preview: $imageTransform) {
                        imageSelection = selected ? nil : (page.id, image.id)
                    } onChange: { updated in
                        updateImage(updated, on: page.id)
                    }
                    .zIndex(selected ? 1 : 0)
                }
            }
        }
    }

    private var activeSelectedText: (pageID: UUID, box: TextElement)? {
        guard tools.mode == .text, let selection = textSelection,
              let index = model.index(of: selection.pageID),
              let element = model.pages[index].elements.first(where: { $0.id == selection.id }),
              case .text(let box) = element else {
            return nil
        }
        return (selection.pageID, box)
    }

    private func deleteActiveText() {
        if let draft = textDraft {
            let pageID = draft.pageID
            let elementID = draft.element.id
            let replacesExisting = draft.replacesExisting
            textFormatting.view?.resignFirstResponder()
            textDraft = nil
            textSelection = nil
            if replacesExisting {
                let canvas = canvasViewport.canvas(for: pageID)
                model.removeElement(elementID, on: pageID, undoManager: canvas?.undoManager)
                controller.canvas = canvas
                controller.bump()
            }
            return
        }
        guard let selection = activeSelectedText else { return }
        deleteText(selection.box.id, on: selection.pageID)
    }

    private func deleteText(_ id: UUID, on pageID: UUID) {
        if textDraft?.element.id == id {
            textFormatting.view?.resignFirstResponder()
            textDraft = nil
        }
        if textSelection?.id == id {
            textSelection = nil
        }
        let canvas = canvasViewport.canvas(for: pageID)
        model.removeElement(id, on: pageID, undoManager: canvas?.undoManager)
        controller.canvas = canvas
        controller.bump()
    }

    private func selectedText(on page: Page) -> TextElement? {
        guard tools.mode == .text, let selection = textSelection, selection.pageID == page.id,
              let element = page.elements.first(where: { $0.id == selection.id }), case .text(let box) = element else {
            return nil
        }
        return box
    }

    private func textBox(on page: Page, at point: CGPoint) -> TextElement? {
        for element in page.elements.reversed() {
            if case .text(let box) = element,
               CGRect(origin: box.origin, size: CGSize(width: box.width, height: box.displayHeight)).contains(point) {
                return box
            }
        }
        return nil
    }

    private func textLayer(on page: Page, width: CGFloat) -> some View {
        let selected = selectedText(on: page)
        return ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    if textDraft != nil { finishText() }
                    else if textSelection != nil { textSelection = nil }
                    else { startText(on: page, at: tap.location, pageWidth: width) }
                })

            ForEach(page.elements) { element in
                if case .text(let box) = element, box.id != selected?.id, box.id != textDraft?.element.id {
                    Color.clear
                        .frame(width: box.width, height: box.displayHeight)
                        .contentShape(Rectangle())
                        .gesture(TapGesture(count: 2).exclusively(before: TapGesture()).onEnded { taps in
                            switch taps {
                            case .first: editText(box, on: page.id)
                            case .second:
                                finishText()
                                textSelection = (page.id, box.id)
                            }
                        })
                        .contextMenu {
                            Button("编辑文本", systemImage: "pencil") { editText(box, on: page.id) }
                            Button("删除文本框", systemImage: "trash", role: .destructive) { deleteText(box.id, on: page.id) }
                                .accessibilityIdentifier("editor.text.contextDelete")
                        }
                        .offset(x: box.origin.x, y: box.origin.y)
                }
            }

            if let selected {
                TextBoxSelection(box: selected, pageID: page.id,
                                 pageSize: CGSize(width: width, height: page.height(forWidth: width)), onChange: { box in
                    let canvas = canvasViewport.canvas(for: page.id)
                    model.updateElement(.text(box), on: page.id, undoManager: canvas?.undoManager)
                    controller.canvas = canvas
                    controller.bump()
                }, onEdit: { editText(selected, on: page.id) },
                   onDelete: { deleteText(selected.id, on: page.id) })
            }

            if let draft = textDraft, draft.pageID == page.id {
                PresetTextDraftEditor(box: Binding(get: { textDraft?.element ?? draft.element }, set: { updated in
                    var updated = updated
                    if draft.preset != nil, updated.text.isEmpty, updated.richText == nil { updated.richText = Data() }
                    textDraft?.element = updated
                }), formatting: textFormatting, preset: draft.preset, paper: page.paperFormat.color)
                    .frame(width: draft.element.width)
                    .background(page.paperFormat.color.surface, in: RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.tint))
                    .offset(x: draft.element.origin.x, y: draft.element.origin.y)
                    .id(draft.element.id)
            }
        }
        .coordinateSpace(name: page.id)
    }

    private func startText(on page: Page, at point: CGPoint, pageWidth: CGFloat) {
        let width = min(260, max(1, pageWidth - 20))
        let origin = CGPoint(x: min(max(0, point.x), pageWidth - width),
                             y: min(max(0, point.y), max(0, page.height(forWidth: pageWidth) - 72)))
        let preset = textPreset
        let element = preset.makeElement(origin: origin, width: width, on: page.paperFormat.color)
        textDraft = TextDraft(pageID: page.id, element: element, preset: preset)
    }

    private func editText(_ box: TextElement, on pageID: UUID) {
        finishText()
        tools.select(.text)
        textSelection = nil
        textDraft = TextDraft(pageID: pageID, element: box, replacesExisting: true)
    }

    private func finishText() {
        guard let draft = textDraft else { return }
        textDraft = nil
        let empty = draft.element.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if draft.replacesExisting {
            let canvas = canvasViewport.canvas(for: draft.pageID)
            if empty {
                model.removeElement(draft.element.id, on: draft.pageID, undoManager: canvas?.undoManager)
            } else {
                model.updateElement(.text(draft.element), on: draft.pageID, undoManager: canvas?.undoManager)
            }
            controller.canvas = canvas
            controller.bump()
        } else if !empty {
            addElement(.text(draft.element), to: draft.pageID)
        }
    }

    private func addShape(_ shape: ShapeElement, to pageID: UUID) {
        var shape = shape
        shape.applyAutoFill(settings.shapeAutoFill)
        addElement(.shape(shape), to: pageID)
    }

    private func addElement(_ element: PageElement, to pageID: UUID) {
        let canvas = canvasViewport.canvas(for: pageID)
        model.addElement(element, to: pageID, undoManager: canvas?.undoManager)
        controller.canvas = canvas
        controller.bump()
    }

    private var canFillSelection: Bool {
        guard tools.mode == .lasso, let selection = shapeSelection, let index = model.index(of: selection.pageID) else {
            return false
        }
        return model.pages[index].elements.contains { selection.ids.contains($0.id) }
    }

    private var activeMixedSelection: PageLassoSelection? {
        guard tools.mode == .lasso, let selection = mixedSelection, let index = model.index(of: selection.pageID),
              selection.drawing == model.drawing(for: selection.pageID),
              selection.elements.allSatisfy({ model.pages[index].elements.contains($0) }) else { return nil }
        return selection
    }

    /// 把套索选中的手写笔迹识别为文本，替换为文本框。
    private func convertSelectionToText() {
        guard let selection = activeMixedSelection, !selection.strokes.isEmpty else { return }
        let strokes = selection.strokes.map { selection.drawing.strokes[$0] }
        let ink = PKDrawing(strokes: strokes)
        let bounds = ink.bounds.insetBy(dx: -12, dy: -12)
        guard bounds.width >= 4, bounds.height >= 4 else { return }
        let image = ink.literalImage(from: bounds, scale: 2)

        HandwritingRecognizer.recognize(in: image) { text in
            guard let text else {
                selectionError = "没有识别到文字"
                return
            }
            guard activeMixedSelection == selection, let page = canvasViewport.page(for: selection.pageID),
                  page.canvas.drawing == selection.drawing else { return }
            let box = TextElement(
                origin: CGPoint(x: bounds.minX, y: bounds.minY),
                width: max(bounds.width, 200),
                text: text,
                color: ElementColor(Color.black.resolve(in: EnvironmentValues()))
            )

            var drawing = selection.drawing
            drawing.strokes = drawing.strokes.enumerated()
                .filter { !selection.strokes.contains($0.offset) }
                .map(\.element)
            let undo = page.canvas.undoManager
            undo?.beginUndoGrouping()
            defer { undo?.endUndoGrouping() }
            page.applyAdjustment(drawing, actionName: "转为文本")
            addElement(.text(box), to: selection.pageID)
            clearPageSelection()
        }
    }

    private func clearPageSelection() {
        shapeSelection = nil
        mixedSelection = nil
    }

    private func selectPageContent(on pageID: UUID, enclosedBy trace: [CGPoint]) {
        guard trace.count >= 4, let first = trace.first, let last = trace.last,
              let index = model.index(of: pageID) else {
            clearPageSelection()
            return
        }
        let loop = Path { path in
            path.addLines(trace)
            path.closeSubpath()
        }
        let bounds = loop.boundingRect
        let gap = hypot(last.x - first.x, last.y - first.y)
        guard min(bounds.width, bounds.height) >= 12, gap <= hypot(bounds.width, bounds.height) * 0.3 else {
            clearPageSelection()
            return
        }
        mixedSelection = PageLassoSelection.enclosed(on: pageID, by: loop, elements: model.pages[index].elements,
                                                    drawing: model.drawing(for: pageID), settings: settings)
        let ids = Set(mixedSelection?.elements.compactMap { element -> UUID? in
            guard case .shape(let shape) = element, shape.kind.isClosed else { return nil }
            return shape.id
        } ?? [])
        shapeSelection = ids.isEmpty ? nil : (pageID, ids)
    }

    private enum SelectionEdit {
        case transform(CGAffineTransform), recolor(Color), delete
    }

    private func editSelection(_ selection: PageLassoSelection, _ edit: SelectionEdit) {
        guard let page = canvasViewport.page(for: selection.pageID), page.canvas.drawing == selection.drawing,
              activeMixedSelection == selection, let index = model.index(of: selection.pageID) else {
            clearPageSelection()
            return
        }
        let undo = page.canvas.undoManager
        undo?.beginUndoGrouping()
        defer { undo?.endUndoGrouping() }
        let updated: [PageElement]
        switch edit {
        case .transform(let transform):
            updated = selection.elements.map { $0.transformed(by: transform) }
            page.transformLassoStrokes(selection.strokes, by: transform)
        case .recolor(let color):
            let elementColor = ElementColor(color.resolve(in: EnvironmentValues()))
            updated = selection.elements.map { $0.recolored(elementColor) }
            page.recolorSelection(selection.strokes, with: UIColor(color))
        case .delete:
            updated = []
            if !selection.strokes.isEmpty {
                var drawing = page.canvas.drawing
                drawing.strokes = drawing.strokes.enumerated().compactMap { selection.strokes.contains($0.offset) ? nil : $0.element }
                page.applyAdjustment(drawing, actionName: "删除选区")
            }
        }
        let ids = Set(selection.elements.map(\.id))
        let replacements = Dictionary(uniqueKeysWithValues: updated.map { ($0.id, $0) })
        let elements = model.pages[index].elements.compactMap { ids.contains($0.id) ? replacements[$0.id] : $0 }
        model.replaceElements(elements, on: selection.pageID, undoManager: undo)
        if case .delete = edit { clearPageSelection() } else {
            mixedSelection = PageLassoSelection(pageID: selection.pageID, elements: updated,
                                                strokes: selection.strokes, drawing: page.canvas.drawing)
        }
        controller.canvas = page.canvas
        controller.bump()
    }

    private func copyMixedSelection() {
        guard let selection = activeMixedSelection else { return }
        do {
            try PageSelectionClipboard.copy(selection, imageURL: model.imageURL(assetID:))
        } catch {
            selectionError = "无法复制选区。"
        }
    }

    private func deleteMixedSelection() {
        guard let selection = activeMixedSelection else { return }
        editSelection(selection, .delete)
    }

    private func pastePageSelection(on pageID: UUID, at point: CGPoint, pageSize: CGSize) {
        guard let page = canvasViewport.page(for: pageID) else { return }
        do {
            guard let clipboard = try PageSelectionClipboard.read() else { return }
            let ink = try PKDrawing(data: clipboard.drawing)
            let bounds = clipboard.bounds
            let marginX = min(bounds.width, pageSize.width) / 2
            let marginY = min(bounds.height, pageSize.height) / 2
            let x = min(max(marginX, point.x), pageSize.width - marginX)
            let y = min(max(marginY, point.y), pageSize.height - marginY)
            let distance = CGSize(width: x - bounds.midX, height: y - bounds.midY)
            let undo = page.canvas.undoManager
            undo?.beginUndoGrouping()
            defer { undo?.endUndoGrouping() }
            try model.pasteElements(clipboard, on: pageID, by: distance, undoManager: undo)
            page.pasteLassoStrokes(ink, by: distance)
            undo?.setActionName("粘贴套索选区")
            clearPageSelection()
            controller.canvas = page.canvas
            controller.bump()
        } catch {
            selectionError = "无法粘贴选区。"
        }
    }

    private func fillSelectedShapes(_ color: ElementColor?) {
        guard let selection = shapeSelection else { return }
        mixedSelection = nil
        let canvas = canvasViewport.canvas(for: selection.pageID)
        model.fillShapes(selection.ids, on: selection.pageID, with: color, undoManager: canvas?.undoManager)
        controller.canvas = canvas
        controller.bump()
    }

    // MARK: 阅读位置恢复与 PDF 跳转返回

    private var validPageIDs: Set<UUID> {
        Set(model.pages.map(\.id))
    }

    private var canJumpBack: Bool {
        openTabs.canJumpBack(for: notebook.id, validPageIDs: validPageIDs)
    }

    private var jumpBackCount: Int {
        openTabs.jumpBackCount(for: notebook.id, validPageIDs: validPageIDs)
    }

    private func captureCurrentReadingPosition() -> NotebookReadingPosition? {
        positionBridge.captureReadingPosition(
            scrollDirection: settings.scrollDirection,
            currentPageID: currentPageID,
            pendingRestore: restoreRequest
        )
    }

    private func saveReadingPosition() {
        guard !model.loadFailed,
              openTabs.openNotebooks.contains(where: { $0.id == notebook.id }),
              let position = captureCurrentReadingPosition(),
              model.index(of: position.pageID) != nil
        else { return }
        openTabs.saveReadingPosition(position, for: notebook.id)
    }

    private func performPDFJump(to targetPageID: UUID) {
        guard model.index(of: targetPageID) != nil else { return }
        let origin = captureCurrentReadingPosition()
        let samePageWillScroll = positionBridge.pageStartJumpWillMove(
            scrollDirection: settings.scrollDirection,
            to: targetPageID
        )
        if let origin,
           PDFJumpHistory.shouldRecordOrigin(
               origin,
               targetPageID: targetPageID,
               samePageWillScroll: samePageWillScroll
           ) {
            openTabs.pushJumpOrigin(origin, for: notebook.id)
        }
        scrollPageID = targetPageID
        restoreRequest = ViewportRestoreRequest(
            position: NotebookReadingPosition(pageID: targetPageID, zoomScale: origin?.zoomScale ?? zoom,
                                              minimum: NotebookReadingPosition.absoluteMinimumZoom),
            alignToPageStart: true
        )
    }

    private func resetCurrentZoom() {
        guard let pageID = currentPageID else { return }
        restoreRequest = ViewportRestoreRequest(position: NotebookReadingPosition(pageID: pageID), alignToPageStart: true)
    }

    private func jumpBackFromPDF() {
        guard let target = openTabs.popJumpOrigin(for: notebook.id, validPageIDs: validPageIDs) else {
            return
        }
        scrollPageID = target.pageID
        restoreRequest = ViewportRestoreRequest(position: target)
    }

    private func completeRestoreRequest(_ id: UUID) {
        if restoreRequest?.id == id {
            restoreRequest = nil
        }
    }
}

/// 底部工具栏：笔、橡皮擦、颜色、粗细。
struct ToolBar: View {
    @Bindable var tools: DrawingToolState
    let controller: CanvasController
    let settings: AppSettings
    var showPaletteRequest: Int = 0
    var onShapeFill: ((ElementColor?) -> Void)?
    var onCopyMixedSelection: (() -> Void)?
    var onConvertToText: (() -> Void)?
    var textFormatting: TextFormattingController?
    var onCropImage: (() -> Void)?
    var onDeleteImage: (() -> Void)?
    @Environment(\.self) private var environment
    @State private var showingColors = false

    private var current: PenSettings { tools.settings(for: tools.kind) }
    private var showsLassoControls: Bool { tools.mode == .lasso || tools.mode == .transform }
    private var lassoHint: String {
        if tools.mode == .transform { return "圈住要调整的笔迹。拖动手柄缩放或旋转，轻点“颜色”改色。" }
        if onCopyMixedSelection != nil { return "拖动选区可一起移动笔迹和页面元素，也可以复制选区。" }
        return "轻点选中的笔迹可剪切、复制或删除。轻点空白取消选区，再长按空白处粘贴。"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsLassoControls {
                Text(lassoHint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                buttons
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
        .background(.bar)
        .onChange(of: showPaletteRequest) { _, _ in
            showingColors = true
        }
    }

    private var buttons: some View {
        HStack(spacing: 6) {
            Button {
                controller.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .disabled(textFormatting != nil || !(controller.revision >= 0 && controller.canUndo))
            .accessibilityLabel("撤销")
            .accessibilityIdentifier("tool.undo")
            .keyboardShortcut("z", modifiers: .command)

            Button {
                controller.redo()
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .disabled(textFormatting != nil || !(controller.revision >= 0 && controller.canRedo))
            .accessibilityLabel("重做")
            .accessibilityIdentifier("tool.redo")
            .keyboardShortcut("z", modifiers: [.command, .shift])

            Divider().frame(height: 26)

            ForEach(PenKind.allCases) { kind in
                toolButton(
                    title: kind.title,
                    systemImage: kind.systemImage,
                    isSelected: tools.kind == kind && tools.mode == .ink,
                    identifier: "tool.\(kind.rawValue)"
                ) {
                    tools.select(kind)
                }
            }

            Divider().frame(height: 26)

            toolButton(
                title: "橡皮擦",
                systemImage: "eraser",
                isSelected: tools.mode == .eraser,
                identifier: "tool.eraser"
            ) {
                tools.select(.eraser)
            }

            toolButton(
                title: "套索",
                systemImage: "lasso",
                isSelected: tools.mode == .lasso,
                identifier: "tool.lasso"
            ) {
                tools.select(.lasso)
            }
            .accessibilityHint("圈住笔迹后，拖动可移动，轻点可打开编辑菜单")

            toolButton(
                title: "PDF 文字选择",
                systemImage: "character.cursor.ibeam",
                isSelected: tools.mode == .pdfText,
                identifier: "tool.pdfText"
            ) {
                tools.select(tools.mode == .pdfText ? .ink : .pdfText)
            }
            .accessibilityHint("在 PDF 文字上拖动选择文字，然后点“复制”")

            if showsLassoControls {
                toolButton(
                    title: "调整笔迹",
                    systemImage: "arrow.up.left.and.arrow.down.right",
                    isSelected: tools.mode == .transform,
                    identifier: "tool.transform"
                ) {
                    tools.select(tools.mode == .transform ? .lasso : .transform)
                }
                .accessibilityHint("缩放、旋转或更改所选笔迹的颜色")
            }

            if let onShapeFill {
                Menu {
                    Button("浅蓝色") {
                        let blue = Color(red: 0.63, green: 0.83, blue: 0.98)
                        onShapeFill(ElementColor(blue.resolve(in: environment)))
                    }
                    ForEach(InkPalette.presets, id: \.name) { preset in
                        Button(preset.name) { onShapeFill(ElementColor(preset.color.resolve(in: environment))) }
                    }
                    Button("无填充") { onShapeFill(nil) }
                } label: {
                    Label("填充", systemImage: "paintbrush.pointed.fill")
                        .frame(height: 36)
                }
                .accessibilityIdentifier("tool.shape.fill")
            }

            if let onCopyMixedSelection {
                Button(action: onCopyMixedSelection) {
                    Label("复制", systemImage: "doc.on.doc")
                        .frame(height: 36)
                }
                .accessibilityIdentifier("tool.lasso.copy")
            }

            if let onConvertToText {
                Button(action: onConvertToText) {
                    Label("转换为文本", systemImage: "textformat")
                        .frame(height: 36)
                }
                .accessibilityIdentifier("tool.lasso.toText")
            }

            Menu {
                ForEach(ShapeKind.allCases) { kind in
                    Button(kind.title, systemImage: kind.systemImage) { tools.selectShape(kind) }
                        .accessibilityIdentifier("tool.shape.\(kind.rawValue)")
                }
            } label: {
                Image(systemName: tools.mode == .shape ? tools.shapeKind.systemImage : "square.on.circle")
                    .frame(width: 40, height: 36)
                    .background {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(tools.mode == .shape ? Color.accentColor.opacity(0.18) : .clear)
                    }
            }
            .accessibilityLabel("形状工具")
            .accessibilityValue(tools.mode == .shape ? tools.shapeKind.title : "")
            .accessibilityIdentifier("tool.shape")

            toolButton(title: "文本工具", systemImage: "textformat", isSelected: tools.mode == .text,
                       identifier: "tool.text") { tools.select(.text) }

            toolButton(title: "选取图片", systemImage: "photo.on.rectangle", isSelected: tools.mode == .image,
                       identifier: "tool.image") { tools.select(.image) }

            if let onCropImage {
                Button(action: onCropImage) {
                    Label("裁剪", systemImage: "crop")
                        .labelStyle(.iconOnly)
                        .frame(width: 36, height: 36)
                }
                .accessibilityIdentifier("editor.image.crop")
            }

            if let onDeleteImage {
                Button(role: .destructive, action: onDeleteImage) {
                    Label("删除图片", systemImage: "trash")
                        .labelStyle(.iconOnly)
                        .frame(width: 36, height: 36)
                }
                .accessibilityIdentifier("editor.image.delete")
            }

            if let textFormatting {
                textFormatButtons(textFormatting)
            }

            Button {
                showingColors = true
            } label: {
                Circle()
                    .fill(current.color)
                    .frame(width: 26, height: 26)
                    .overlay(Circle().strokeBorder(.secondary, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(showsLassoControls)
            .accessibilityLabel("颜色")
            .accessibilityIdentifier("tool.color")
            .popover(isPresented: $showingColors) {
                ColorPalette(selected: current.color, recentColors: settings.recentColors) { color in
                    settings.addRecentColor(color)
                    tools.update(color: color, for: tools.kind)
                    showingColors = false
                }
            }

            Menu {
                if tools.mode == .eraser {
                    ForEach([10.0, 20.0, 40.0], id: \.self) { width in
                        Button("\(Int(width)) pt") { tools.eraserWidth = width }
                    }
                } else {
                    ForEach(PenSettings.presetWidths(for: tools.kind), id: \.self) { width in
                        Button("\(width, specifier: "%.1f") pt") {
                            tools.update(width: width, for: tools.kind)
                        }
                    }
                }
            } label: {
                Image(systemName: "lineweight")
                    .frame(width: 34, height: 34)
            }
            .disabled(showsLassoControls)
            .accessibilityLabel("粗细")
            .accessibilityIdentifier("tool.width")

            Divider().frame(height: 26)

            Button("添加到收藏笔", systemImage: "star") {
                settings.addFavoritePen(FavoritePen(kind: tools.kind, width: current.width,
                                                    color: current.color.resolve(in: environment)))
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .frame(width: 40, height: 36)
            .disabled(tools.mode != .ink)
            .accessibilityIdentifier("tool.favorite.add")

            ForEach(settings.favoritePens) { favorite in
                Button {
                    tools.select(favorite)
                } label: {
                    Image(systemName: favorite.kind.systemImage)
                        .frame(width: 40, height: 36)
                        .overlay(alignment: .bottomTrailing) {
                            Circle().fill(favorite.color)
                                .overlay(Circle().strokeBorder(.secondary, lineWidth: 1))
                                .frame(width: 11, height: 11)
                                .padding(3)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("收藏笔，\(favorite.kind.title)")
                .accessibilityValue("\(favorite.width, specifier: "%g") pt")
                .accessibilityIdentifier("tool.favorite.\(favorite.id.uuidString)")
                .contextMenu {
                    Button("取消收藏", role: .destructive) { settings.removeFavoritePen(favorite.id) }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func textFormatButtons(_ formatting: TextFormattingController) -> some View {
        Menu {
            ForEach(TextFont.allCases) { font in
                Button(font.title) { formatting.apply(.font(font)) }
            }
        } label: {
            Label("字体", systemImage: "textformat")
        }
        .labelStyle(.iconOnly)
        .accessibilityIdentifier("tool.text.font")

        Menu {
            ForEach([12, 18, 24, 32, 48], id: \.self) { size in
                Button("\(size) pt") { formatting.apply(.size(CGFloat(size))) }
            }
        } label: {
            Label("字号", systemImage: "textformat.size")
        }
        .labelStyle(.iconOnly)
        .accessibilityIdentifier("tool.text.size")

        Menu {
            ForEach(InkPalette.presets, id: \.name) { preset in
                Button(preset.name) { formatting.apply(.color(preset.color)) }
            }
        } label: {
            Label("文字颜色", systemImage: "paintpalette")
        }
        .labelStyle(.iconOnly)
        .accessibilityIdentifier("tool.text.color")

        toolButton(title: "粗体", systemImage: "bold", isSelected: false,
                   identifier: "tool.text.bold") { formatting.apply(.toggle(.traitBold)) }
        toolButton(title: "斜体", systemImage: "italic", isSelected: false,
                   identifier: "tool.text.italic") { formatting.apply(.toggle(.traitItalic)) }

        Menu {
            Button("左对齐") { formatting.apply(.alignment(.left)) }
            Button("居中") { formatting.apply(.alignment(.center)) }
            Button("右对齐") { formatting.apply(.alignment(.right)) }
        } label: {
            Label("段落对齐", systemImage: "text.alignleft")
        }
        .labelStyle(.iconOnly)
        .accessibilityIdentifier("tool.text.align")
    }

    @ViewBuilder
    private func toolButton(
        title: String,
        systemImage: String,
        isSelected: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 18))
                .frame(width: 40, height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
                )
                .foregroundStyle(isSelected ? .primary : .secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

/// 颜色选择：预设色 + 系统取色器。
struct ColorPalette: View {
    let selected: Color
    var recentColors: [RecentInkColor] = []
    var embedded: Bool = false
    let onPick: (Color) -> Void

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(embedded ? .flexible() : .fixed(34), spacing: 10), count: 6)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: gridColumns, spacing: 10) {
                ForEach(InkPalette.presets, id: \.name) { preset in
                    Button {
                        onPick(preset.color)
                    } label: {
                        Circle()
                            .fill(preset.color)
                            .frame(width: 30, height: 30)
                            .overlay(Circle().strokeBorder(.secondary.opacity(0.45), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(preset.name)
                    .accessibilityIdentifier("color.\(preset.color.description)")
                }
            }

            if !recentColors.isEmpty {
                Text("最近使用")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: gridColumns, spacing: 10) {
                    ForEach(recentColors) { entry in
                        Button {
                            onPick(entry.color)
                        } label: {
                            Circle()
                                .fill(entry.color)
                                .frame(width: 30, height: 30)
                                .overlay(Circle().strokeBorder(.secondary.opacity(0.45), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("color.recent.\(entry.id.uuidString)")
                    }
                }
            }

            ColorPicker("自定义颜色", selection: Binding(
                get: { selected },
                set: { onPick($0) }
            ), supportsOpacity: false)
                .accessibilityIdentifier("color.custom")
        }
        .padding(embedded ? 0 : 18)
        .frame(width: embedded ? nil : 300)
    }
}

/// 添加页面：GoodNotes 式气泡卡片，选择纸张与插入位置。
struct NewPageSheet: View {
    let onConfirm: (PaperTemplate, NewPagePosition) -> Void
    let onImportPDF: (NewPagePosition) -> Void

    var body: some View {
        NewPagePopoverView(onConfirm: onConfirm, onImportPDF: onImportPDF)
    }
}

/// 新页面的插入位置。
enum NewPagePosition: String, CaseIterable, Identifiable {
    case before
    case afterCurrent
    case end

    var id: String { rawValue }

    var title: String {
        switch self {
        case .before: return "在之前"
        case .afterCurrent: return "在之后"
        case .end: return "最后一页"
        }
    }
}

/// 书写相关设置。
struct WritingSettingsSheet: View {
    @Bindable var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("用手指绘图", isOn: $settings.fingerDrawingEnabled)
                        .accessibilityIdentifier("settings.fingerDrawing")
                } header: {
                    Text("输入")
                } footer: {
                    Text("关闭时，手指只用于滚动页面，只有 Apple Pencil 能留下笔迹。")
                }

                Section("Apple Pencil") {
                    Picker("双击动作", selection: $settings.pencilDoubleTap) {
                        ForEach(PencilDoubleTapAction.allCases) { action in
                            Text(action.title).tag(action)
                        }
                    }
                    .accessibilityIdentifier("settings.pencilDoubleTap")

                    Picker("捏压动作（Pencil Pro）", selection: $settings.pencilSqueeze) {
                        ForEach(PencilSqueezeAction.allCases) { action in
                            Text(action.title).tag(action)
                        }
                    }
                    .accessibilityIdentifier("settings.pencilSqueeze")
                }

                Section("阅读与翻页") {
                    Picker("滚动方向", selection: $settings.scrollDirection) {
                        ForEach(ScrollDirection.allCases) { direction in
                            Text(direction.title).tag(direction)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.scrollDirection")

                    Picker("横向页面适配", selection: $settings.pageFitMode) {
                        ForEach(PageFitMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.pageFitMode")
                }
            }
            .navigationTitle("书写设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
