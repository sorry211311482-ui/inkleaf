import Foundation
import Observation
import PDFKit
import PencilKit
import UIKit

/// 编辑器模型：加载笔记本文档、管理页面与笔迹、负责自动保存。
@Observable
@preconcurrency @MainActor
final class EditorModel {
    /// 内存定额：最多保留多少页已解码笔迹；超出后优先回收屏外干净页。
    private static let drawingCacheLimit = 12
    private static let drawingCacheBytes = 24 * 1024 * 1024
    private static let previewLimit = 10

    let notebookID: UUID
    /// 笔记本创建时选择的默认纸张模板；自动加页始终使用它。
    let defaultTemplate: PaperTemplate
    /// 笔记本的纸张格式（尺寸 / 颜色），自动加页与 PDF 插入页共用。
    let paperFormat: PaperFormat
    private(set) var document: NotebookDocument
    private(set) var drawings: [UUID: PKDrawing] = [:]
    private(set) var currentPageID: UUID?
    private(set) var lastError: String?
    /// 有未落盘的修改。
    private(set) var isDirty = false
    /// 屏外页面的轻量预览图（按页缓存，数量有上限）。
    private(set) var previews: [UUID: UIImage] = [:]
    /// 页面列表、元素、旋转或书签等结构发生变化时递增（用于 O(1) 缓存指纹与失效判断）。
    private(set) var structureRevision: Int = 0
    /// 任意页面内容（含笔迹更新）或结构变化时递增，替代 O(N) 的 `[Page]` 全量对比。
    private(set) var contentRevision: Int = 0

    @ObservationIgnored private let store: NotebookStore
    @ObservationIgnored private let loadsLazily: Bool
    @ObservationIgnored private let saveQueue = DispatchQueue(label: "Inkleaf.EditorModel.save", qos: .utility)
    @ObservationIgnored private let writeDrawing: @Sendable (NotebookStore, PKDrawing, UUID) throws -> Int
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var dirtyPages: [UUID: Int] = [:]
    @ObservationIgnored private var saveNumber = 0
    @ObservationIgnored private var completedSaveNumber = 0
    @ObservationIgnored private var drawingBytes: [UUID: Int] = [:]
    @ObservationIgnored private var drawingLRU: [UUID] = []
    @ObservationIgnored private var previewLRU: [UUID] = []
    @ObservationIgnored private var pinnedPages: Set<UUID> = []
    @ObservationIgnored private var loadingDrawingPages: Set<UUID> = []
    @ObservationIgnored private var drawingLoadErrors: [UUID: String] = [:]
    /// 回退页面只用于报告打开失败，不能编辑或持久化。
    let loadFailed: Bool

    init(
        notebook: Notebook,
        store: NotebookStore? = nil,
        loadDrawings: Bool = true,
        writeDrawing: @escaping @Sendable (NotebookStore, PKDrawing, UUID) throws -> Int = {
            try $0.saveDrawing($1, pageID: $2)
        }
    ) {
        self.notebookID = notebook.id
        self.defaultTemplate = notebook.paper
        self.paperFormat = notebook.paperFormat
        self.loadsLazily = !loadDrawings
        let resolvedStore = store ?? NotebookStore(notebookID: notebook.id)
        self.store = resolvedStore
        self.writeDrawing = writeDrawing

        let loadedDocument: NotebookDocument
        do {
            loadedDocument = try resolvedStore.loadOrCreate(
                name: notebook.name,
                defaultTemplate: notebook.paper,
                paperFormat: notebook.paperFormat,
                hasCoverPage: notebook.hasCoverPage,
                coverStyle: notebook.cover,
                customCoverAssetID: notebook.customCoverAssetID
            )
        } catch {
            let fallback = NotebookDocument(
                id: notebook.id,
                name: notebook.name,
                pages: [Page(template: notebook.paper, paperFormat: notebook.paperFormat)]
            )
            self.document = fallback
            self.currentPageID = fallback.pages.first?.id
            self.lastError = "无法打开笔记本：\(error.localizedDescription)"
            self.loadFailed = true
            return
        }

        self.document = loadedDocument
        self.currentPageID = loadedDocument.lastOpenedPageID ?? loadedDocument.pages.first?.id
        self.loadFailed = false
        if loadDrawings {
            for page in loadedDocument.pages {
                loadDrawing(page.id)
            }
        } else if let current = currentPageID, let index = index(of: current) {
            // 只预读当前页及邻页，其余页面滚动到附近时再读。
            pinnedPages = [current]
            for offset in -1...1 where loadedDocument.pages.indices.contains(index + offset) {
                loadDrawing(loadedDocument.pages[index + offset].id)
            }
        }
    }

    var pages: [Page] { document.pages }

    func drawing(for pageID: UUID) -> PKDrawing {
        drawings[pageID] ?? PKDrawing()
    }

    func isDrawingLoaded(_ pageID: UUID) -> Bool {
        drawings[pageID] != nil
    }

    /// 按需读取页面笔迹；已加载时直接复用缓存。
    func ensureDrawingLoaded(_ pageID: UUID) {
        guard !loadFailed, drawings[pageID] == nil, index(of: pageID) != nil else { return }
        loadDrawing(pageID)
    }

    /// Cold pages remain non-editable until the background read succeeds.
    func ensureDrawingLoadedAsync(_ pageID: UUID) {
        guard !loadFailed, drawings[pageID] == nil, index(of: pageID) != nil else { return }
        guard loadingDrawingPages.insert(pageID).inserted else { return }
        let resolvedStore = store
        Task { [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) {
                Result { try resolvedStore.readDrawing(pageID: pageID) }
            }.value
            guard let self, self.loadingDrawingPages.remove(pageID) != nil,
                  self.drawings[pageID] == nil,
                  self.index(of: pageID) != nil else { return }
            self.applyDrawingLoad(loaded, pageID: pageID)
        }
    }

    private func loadDrawing(_ pageID: UUID) {
        applyDrawingLoad(Result { try store.readDrawing(pageID: pageID) }, pageID: pageID)
    }

    private func applyDrawingLoad(_ result: Result<(drawing: PKDrawing, byteCount: Int), Error>, pageID: UUID) {
        switch result {
        case .success(let loaded):
            if let old = drawingLoadErrors.removeValue(forKey: pageID), lastError == old {
                lastError = drawingLoadErrors.values.first
            }
            drawings[pageID] = loaded.drawing
            drawingBytes[pageID] = max(1, loaded.byteCount * 4)
            touchDrawing(pageID)
            evictDrawingsIfNeeded(keeping: pageID)
        case .failure(let error):
            let message = "无法读取页面笔迹：\(error.localizedDescription)"
            drawingLoadErrors[pageID] = message
            lastError = message
        }
    }

    private func touchDrawing(_ pageID: UUID) {
        drawingLRU.removeAll { $0 == pageID }
        drawingLRU.append(pageID)
    }

    /// 正在显示的页面不能被回收。
    func pinActivePages(_ pageIDs: Set<UUID>) {
        pinnedPages = pageIDs
        evictDrawingsIfNeeded()
    }

    private func evictDrawingsIfNeeded(keeping pageID: UUID? = nil) {
        guard loadsLazily else { return }
        var bytes = drawingBytes.values.reduce(0, +)
        while drawings.count > Self.drawingCacheLimit || bytes > Self.drawingCacheBytes {
            guard let victim = drawingLRU.first(where: {
                $0 != pageID && !pinnedPages.contains($0) && dirtyPages[$0] == nil
            }) else { break }
            bytes -= drawingBytes[victim] ?? 0
            drawings[victim] = nil
            drawingBytes[victim] = nil
            drawingLRU.removeAll { $0 == victim }
        }
    }

    /// 页面离开可视范围时缓存一张轻量预览图，避免回滚时重新挂载画布。
    func capturePreview(for pageID: UUID, pageSize: CGSize, scale: CGFloat = 0.35) {
        guard pageSize.width > 0, pageSize.height > 0,
              let drawing = drawings[pageID], !drawing.bounds.isEmpty else {
            if previews[pageID] != nil {
                previews[pageID] = nil
                previewLRU.removeAll { $0 == pageID }
            }
            return
        }
        let image = drawing.literalImage(from: CGRect(origin: .zero, size: pageSize), scale: scale)
        storePreview(image, for: pageID)
    }

    /// 异步渲染离屏笔迹预览图：无笔迹页面零开销立刻返回，有笔迹页面放到后台光栅化，
    /// 避免翻页离开瞬间卡顿主线程。
    func capturePreviewAsync(for pageID: UUID, pageSize: CGSize, scale: CGFloat = 0.35) {
        guard pageSize.width > 0, pageSize.height > 0,
              let drawing = drawings[pageID], !drawing.bounds.isEmpty else {
            if previews[pageID] != nil {
                previews[pageID] = nil
                previewLRU.removeAll { $0 == pageID }
            }
            return
        }
        let capturedBounds = drawing.bounds
        let rect = CGRect(origin: .zero, size: pageSize)
        Task { @MainActor [weak self] in
            let image = await Task.detached(priority: .utility) {
                drawing.literalImage(from: rect, scale: scale)
            }.value
            guard let self, self.index(of: pageID) != nil else { return }
            if let latest = self.drawings[pageID], latest.bounds != capturedBounds {
                return
            }
            self.storePreview(image, for: pageID)
        }
    }

    private func storePreview(_ image: UIImage, for pageID: UUID) {
        previews[pageID] = image
        previewLRU.removeAll { $0 == pageID }
        previewLRU.append(pageID)
        while previewLRU.count > Self.previewLimit {
            let victim = previewLRU.removeFirst()
            previews[victim] = nil
        }
    }

    func previewImage(for pageID: UUID) -> UIImage? {
        previews[pageID]
    }

    /// 导出等需要完整数据的场景：按需从磁盘补读未加载的笔迹，不改动内存缓存。
    func drawingsForExport(pageIDs: [UUID]) -> [UUID: PKDrawing] {
        var result = drawings
        for pageID in pageIDs where result[pageID] == nil {
            result[pageID] = store.loadDrawing(pageID: pageID)
        }
        return result
    }

    func index(of pageID: UUID) -> Int? {
        document.pages.firstIndex(where: { $0.id == pageID })
    }

    func addElement(_ element: PageElement, to pageID: UUID, undoManager: UndoManager?) {
        guard let index = index(of: pageID) else { return }
        replaceElements(document.pages[index].elements + [element], on: pageID, undoManager: undoManager)
    }

    func imageURL(assetID: UUID) -> URL { store.imageURL(assetID: assetID) }

    /// 页面 PDF 背景的原件路径。
    func pdfURL(assetID: UUID) -> URL { store.pdfURL(assetID: assetID) }

    func insertImage(_ data: Data, frame: CGRect, on pageID: UUID, undoManager: UndoManager?) throws -> ImageElement? {
        guard !loadFailed, index(of: pageID) != nil else { return nil }
        let image = ImageElement(assetID: UUID(), frame: frame)
        try store.saveImage(data, assetID: image.assetID)
        addElement(.image(image), to: pageID, undoManager: undoManager)
        return image
    }

    func updateElement(_ element: PageElement, on pageID: UUID, undoManager: UndoManager?) {
        guard let index = index(of: pageID) else { return }
        var elements = document.pages[index].elements
        guard let target = elements.firstIndex(where: { $0.id == element.id }), elements[target] != element else { return }
        elements[target] = element
        replaceElements(elements, on: pageID, undoManager: undoManager)
    }

    func removeElement(_ id: UUID, on pageID: UUID, undoManager: UndoManager?) {
        guard let index = index(of: pageID) else { return }
        let previous = document.pages[index].elements
        let updated = previous.filter { $0.id != id }
        if updated.count != previous.count { replaceElements(updated, on: pageID, undoManager: undoManager) }
    }

    func moveElements(_ ids: Set<UUID>, on pageID: UUID, by distance: CGSize, undoManager: UndoManager?) {
        guard let index = index(of: pageID) else { return }
        let updated = document.pages[index].elements.map { ids.contains($0.id) ? $0.translated(by: distance) : $0 }
        replaceElements(updated, on: pageID, undoManager: undoManager)
    }

    func pasteElements(_ clipboard: PageSelectionClipboard, on pageID: UUID, by distance: CGSize,
                       undoManager: UndoManager?) throws {
        guard !loadFailed, let index = index(of: pageID), !clipboard.elements.isEmpty else { return }
        var assetIDs: [UUID: UUID] = [:]
        do {
            let copied = try clipboard.elements.map { element -> PageElement in
                switch element.translated(by: distance) {
                case .shape(var shape):
                    shape.id = UUID()
                    return .shape(shape)
                case .text(var box):
                    box.id = UUID()
                    return .text(box)
                case .tape(var tape):
                    tape.id = UUID()
                    return .tape(tape)
                case .image(let image):
                    let assetID: UUID
                    if let existing = assetIDs[image.assetID] {
                        assetID = existing
                    } else {
                        guard let data = clipboard.assets[image.assetID] else { throw CocoaError(.fileNoSuchFile) }
                        assetID = UUID()
                        try store.saveImage(data, assetID: assetID)
                        assetIDs[image.assetID] = assetID
                    }
                    return .image(ImageElement(assetID: assetID, frame: image.frame,
                                               rotation: image.rotation, crop: image.crop))
                }
            }
            replaceElements(document.pages[index].elements + copied, on: pageID, undoManager: undoManager)
        } catch {
            for id in assetIDs.values {
                try? FileManager.default.removeItem(at: store.imageURL(assetID: id))
            }
            throw error
        }
    }

    func fillShapes(_ ids: Set<UUID>, on pageID: UUID, with color: ElementColor?, undoManager: UndoManager?) {
        guard let index = index(of: pageID) else { return }
        let previous = document.pages[index].elements
        let updated = previous.map { element in
            guard case .shape(var shape) = element, ids.contains(shape.id), shape.kind.isClosed else { return element }
            shape.fill = color
            return PageElement.shape(shape)
        }
        if previous != updated { replaceElements(updated, on: pageID, undoManager: undoManager) }
    }

    func replaceElements(_ elements: [PageElement], on pageID: UUID, undoManager: UndoManager?) {
        guard !loadFailed, let index = index(of: pageID) else { return }
        let previous = document.pages[index].elements
        guard previous != elements else { return }
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] editor in
            editor.replaceElements(previous, on: pageID, undoManager: undoManager)
        }
        document.pages[index].elements = elements
        document.pages[index].modifiedAt = Date()
        markStructureChanged()
    }

    // MARK: AI 页边批注

    func addMarginNote(_ note: AIMarginNote, to pageID: UUID, undoManager: UndoManager?) {
        guard let index = index(of: pageID),
              !document.pages.contains(where: { $0.aiMarginNotes.contains { $0.id == note.id } }) else { return }
        replaceMarginNotes(document.pages[index].aiMarginNotes + [note], on: pageID, undoManager: undoManager)
    }

    func updateMarginNote(_ note: AIMarginNote, on pageID: UUID, undoManager: UndoManager?) {
        guard let index = index(of: pageID) else { return }
        var notes = document.pages[index].aiMarginNotes
        guard let target = notes.firstIndex(where: { $0.id == note.id }) else { return }
        notes[target] = note
        replaceMarginNotes(notes, on: pageID, undoManager: undoManager)
    }

    func removeMarginNote(_ noteID: UUID, on pageID: UUID, undoManager: UndoManager?) {
        guard let index = index(of: pageID) else { return }
        let notes = document.pages[index].aiMarginNotes.filter { $0.id != noteID }
        replaceMarginNotes(notes, on: pageID, undoManager: undoManager)
    }

    func findMarginNote(byAssistantMessageID messageID: UUID) -> (pageID: UUID, note: AIMarginNote)? {
        for page in document.pages {
            if let note = page.aiMarginNotes.first(where: { $0.assistantMessageID == messageID }) {
                return (page.id, note)
            }
        }
        return nil
    }

    private func replaceMarginNotes(_ notes: [AIMarginNote], on pageID: UUID, undoManager: UndoManager?) {
        guard !loadFailed, let index = index(of: pageID) else { return }
        let previous = document.pages[index].aiMarginNotes
        guard previous != notes else { return }
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] editor in
            editor.replaceMarginNotes(previous, on: pageID, undoManager: undoManager)
        }
        document.pages[index].aiMarginNotes = notes
        document.pages[index].modifiedAt = Date()
        markStructureChanged()
    }

    // MARK: 编辑

    func updateDrawing(_ drawing: PKDrawing, pageID: UUID, pageWidth: CGFloat? = nil) {
        guard !loadFailed, drawings[pageID] != nil, let index = index(of: pageID) else { return }
        drawings[pageID] = drawing
        touchDrawing(pageID)
        document.pages[index].modifiedAt = Date()
        if let pageWidth, document.pages[index].usesRollHeight, !drawing.bounds.isEmpty {
            let height = document.pages[index].height(forWidth: pageWidth)
            if drawing.bounds.maxY >= height - min(160, pageWidth / 6) {
                let extensionHeight = pageWidth / PaperSize.roll.aspectRatio
                document.pages[index].rollHeight = max(height, drawing.bounds.maxY) + extensionHeight
            }
        }
        isDirty = true
        contentRevision &+= 1
        dirtyPages[pageID] = contentRevision
        scheduleSave()
    }

    /// 清空指定页的全部笔迹，并持久化到 `pages/<id>.drawing`。
    func clearPageInk(_ pageID: UUID) {
        guard !loadFailed, index(of: pageID) != nil else { return }
        ensureDrawingLoaded(pageID)
        guard isDrawingLoaded(pageID) else { return }
        if previews[pageID] != nil {
            previews[pageID] = nil
            previewLRU.removeAll { $0 == pageID }
        }
        updateDrawing(PKDrawing(), pageID: pageID)
    }

    func setCurrentPage(_ pageID: UUID) {
        guard !loadFailed, currentPageID != pageID else { return }
        // 不在此处修改 `@Observable document`，避免翻页时触发整棵编辑器视图第二次重算；
        // `lastOpenedPageID` 会在 `saveNow()` 写盘时同步落入 `notebook.json`。
        currentPageID = pageID
        scheduleSave(delayNanoseconds: 2_000_000_000)
    }

    // MARK: 书签

    func isBookmarked(_ pageID: UUID) -> Bool {
        document.bookmarks.contains(pageID)
    }

    /// 切换页面书签；返回切换后的状态。
    @discardableResult
    func toggleBookmark(_ pageID: UUID) -> Bool {
        guard !loadFailed, index(of: pageID) != nil else { return false }
        if let position = document.bookmarks.firstIndex(of: pageID) {
            document.bookmarks.remove(at: position)
        } else {
            document.bookmarks.append(pageID)
        }
        markStructureChanged()
        return isBookmarked(pageID)
    }

    func bookmarkedPages() -> [Page] {
        document.bookmarks.compactMap { id in document.pages.first { $0.id == id } }
    }

    // MARK: 大纲

    /// 设置页面大纲标题；空白字符串会移除标题。
    func setTitle(_ title: String?, for pageID: UUID) {
        guard !loadFailed, let index = index(of: pageID) else { return }
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (trimmed?.isEmpty ?? true) ? nil : trimmed
        guard document.pages[index].title != value else { return }
        document.pages[index].title = value
        document.pages[index].modifiedAt = Date()
        markStructureChanged()
    }

    /// 已加入大纲的页面，按页面顺序返回。
    func outlineEntries() -> [Page] {
        document.pages.filter { !($0.title ?? "").isEmpty }
    }

    /// 当前笔记本中所有 PDF 自带的目录，已映射到笔记页 ID 与页码。
    func pdfOutlineEntries() -> [PDFOutlineEntry] {
        PDFOutlineExtractor.entries(for: document) { [store] assetID in
            store.pdfURL(assetID: assetID)
        }
    }

    /// 从 PDF 中挑选若干页插入当前笔记本。
    ///
    /// 源 PDF 只复制一次到 `assets/<assetID>.pdf`，所有插入页共享该资源。
    /// - Parameters:
    ///   - url: 源 PDF；支持安全作用域 URL。
    ///   - pageIndices: PDF 中的 0-based 页码，允许乱序或重复，最终按升序插入。
    ///   - pageID: 插入位置参照页；为 nil 或找不到时追加到末尾。
    ///   - atEnd: 为真时忽略 `pageID`，直接追加到末尾。
    /// - Returns: 新插入的页面，按插入顺序（对应升序后的 `pageIndices`）。
    @discardableResult
    func insertPDFPages(
        from url: URL,
        pageIndices: [Int],
        after pageID: UUID?,
        atEnd: Bool = false
    ) throws -> [Page] {
        guard !loadFailed else { return [] }
        let requestedIndices = Array(Set(pageIndices)).sorted()
        guard !requestedIndices.isEmpty else { return [] }

        return try PDFImporter.withSecurityScope(url) {
            guard let pdfDocument = PDFDocument(url: url), pdfDocument.pageCount > 0 else {
                throw PDFImportError.unreadable
            }

            let assetID = UUID()
            var newPages: [Page] = []
            newPages.reserveCapacity(requestedIndices.count)
            for pageIndex in requestedIndices {
                guard pageIndex >= 0,
                      pageIndex < pdfDocument.pageCount,
                      let pdfPage = pdfDocument.page(at: pageIndex)
                else { continue }
                let size = PDFImporter.pageSize(of: pdfPage)
                guard size.width > 0, size.height > 0 else { continue }
                var page = Page(template: .blank, paperFormat: paperFormat)
                page.pdfSource = PDFPageSource(
                    assetID: assetID,
                    pageIndex: pageIndex,
                    pageWidth: size.width,
                    pageHeight: size.height
                )
                newPages.append(page)
            }
            guard !newPages.isEmpty else { throw PDFImportError.empty }

            // 校验完目标页后才复制，避免无效选择留下孤立资源。
            try store.savePDF(from: url, assetID: assetID)

            let insertionIndex: Int
            if !atEnd, let pageID, let referenceIndex = index(of: pageID) {
                insertionIndex = referenceIndex + 1
            } else {
                insertionIndex = document.pages.count
            }
            document.pages.insert(contentsOf: newPages, at: insertionIndex)
            for page in newPages {
                drawings[page.id] = PKDrawing()
            }
            let firstPageID = newPages[0].id
            currentPageID = firstPageID
            document.lastOpenedPageID = firstPageID
            markStructureChanged()
            saveNow()
            return newPages
        }
    }

    /// 在当前页之后插入新页；`atEnd` 为真时追加到末尾。
    @discardableResult
    func addPage(after pageID: UUID?, template: PaperTemplate, atEnd: Bool = false) -> Page {
        let referenceIndex = atEnd ? nil : pageID.flatMap(index(of:))
        return insertPaperPage(template: template, referenceIndex: referenceIndex,
                               at: referenceIndex.map { $0 + 1 } ?? document.pages.count)
    }

    /// 在指定页之前插入新页；找不到参考页时追加到末尾。
    @discardableResult
    func addPage(before pageID: UUID?, template: PaperTemplate) -> Page {
        let referenceIndex = pageID.flatMap(index(of:))
        return insertPaperPage(template: template, referenceIndex: referenceIndex,
                               at: referenceIndex ?? document.pages.count)
    }

    /// 使用笔记本默认模板新增页面。PDF 教材后的演算页沿用参考页的显示比例。
    @discardableResult
    func addDefaultPage(atEnd: Bool = true) -> Page {
        addPage(after: currentPageID, template: defaultTemplate, atEnd: atEnd)
    }

    private func insertPaperPage(template: PaperTemplate, referenceIndex: Int?, at index: Int) -> Page {
        // 读取失败的回退文档固定只有一页，调用加页也不改变它。
        guard !loadFailed else { return document.pages[0] }
        var page = Page(template: template, paperFormat: paperFormat)
        let reference = referenceIndex.map { document.pages[$0] } ?? document.pages.last
        if let reference, reference.pdfSource != nil || reference.customAspectRatio != nil {
            // 新纸张从 0° 开始，以参考页旋转后的显示比例作为新纸张的基准。
            page.customAspectRatio = reference.effectiveAspectRatio
        }
        document.pages.insert(page, at: index)
        drawings[page.id] = PKDrawing()
        drawingBytes[page.id] = 1
        touchDrawing(page.id)
        currentPageID = page.id
        document.lastOpenedPageID = page.id
        markStructureChanged()
        return page
    }

    /// 删除页面；至少保留一页。
    func deletePage(_ pageID: UUID) {
        guard !loadFailed, document.pages.count > 1,
              let index = index(of: pageID)
        else { return }
        let resolvedStore = store
        document.pages.remove(at: index)
        document.bookmarks.removeAll { $0 == pageID }
        drawings[pageID] = nil
        drawingBytes[pageID] = nil
        drawingLRU.removeAll { $0 == pageID }
        previews[pageID] = nil
        previewLRU.removeAll { $0 == pageID }
        pinnedPages.remove(pageID)
        loadingDrawingPages.remove(pageID)
        dirtyPages[pageID] = nil
        if let old = drawingLoadErrors.removeValue(forKey: pageID), lastError == old {
            lastError = drawingLoadErrors.values.first
        }
        // Wait for earlier snapshots so a pending write cannot recreate a deleted page.
        saveQueue.sync {
            try? FileManager.default.removeItem(at: resolvedStore.drawingURL(pageID: pageID))
        }
        if currentPageID == pageID {
            currentPageID = document.pages[min(index, document.pages.count - 1)].id
        }
        document.lastOpenedPageID = currentPageID
        markStructureChanged()
    }

    /// 复制页面（连同笔迹）。
    @discardableResult
    func duplicatePage(_ pageID: UUID) -> Page? {
        guard !loadFailed, let index = index(of: pageID) else { return nil }
        // 缓存包含尚未落盘的修改。冷页只补读原页，不加载整本或改动源页缓存。
        let loaded: (drawing: PKDrawing, byteCount: Int)
        if let drawing = drawings[pageID] {
            loaded = (drawing, 0)
        } else {
            do {
                loaded = try store.readDrawing(pageID: pageID)
            } catch {
                applyDrawingLoad(.failure(error), pageID: pageID)
                return nil
            }
        }
        var copy = document.pages[index]
        copy.id = UUID()
        for noteIndex in copy.aiMarginNotes.indices {
            copy.aiMarginNotes[noteIndex].id = UUID()
        }
        copy.createdAt = Date()
        copy.modifiedAt = copy.createdAt
        document.pages.insert(copy, at: index + 1)
        drawings[copy.id] = loaded.drawing
        drawingBytes[copy.id] = drawingBytes[pageID] ?? max(1, loaded.byteCount * 4)
        touchDrawing(copy.id)
        currentPageID = copy.id
        document.lastOpenedPageID = copy.id
        markStructureChanged()
        dirtyPages[copy.id] = contentRevision
        return copy
    }

    /// 调整页面顺序。
    func movePage(from source: UUID, toIndex targetIndex: Int) {
        guard !loadFailed, let from = index(of: source),
              document.pages.indices.contains(targetIndex),
              from != targetIndex
        else { return }
        let page = document.pages.remove(at: from)
        document.pages.insert(page, at: min(targetIndex, document.pages.count))
        markStructureChanged()
    }

    func setTemplate(_ template: PaperTemplate, for pageID: UUID) {
        guard !loadFailed, let index = index(of: pageID) else { return }
        document.pages[index].template = template
        document.pages[index].modifiedAt = Date()
        markStructureChanged()
    }

    /// 顺时针或逆时针旋转当前页 90°，清理预览缓存并持久化。
    func rotatePage(_ pageID: UUID, clockwise: Bool = true) {
        guard !loadFailed, let index = index(of: pageID) else { return }
        let delta = clockwise ? 90 : 270
        document.pages[index].rotationDegrees =
            (document.pages[index].rotationDegrees + delta) % 360
        document.pages[index].modifiedAt = Date()
        previews[pageID] = nil
        previewLRU.removeAll { $0 == pageID }
        markStructureChanged()
    }

    // MARK: 保存

    private func markStructureChanged() {
        isDirty = true
        structureRevision &+= 1
        contentRevision &+= 1
        scheduleSave()
    }

    /// 防抖：最后一次修改后写盘。
    private func scheduleSave(delayNanoseconds: UInt64 = 1_000_000_000) {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard !Task.isCancelled, let self else { return }
            self.saveTask = nil
            await self.savePendingChanges()
        }
    }

    private struct SaveSnapshot: Sendable {
        let number: Int
        let revision: Int
        let document: NotebookDocument
        let pages: [UUID: (drawing: PKDrawing, version: Int)]
    }

    private func snapshotForSave() -> SaveSnapshot {
        saveNumber &+= 1
        var snapshot = document
        snapshot.lastOpenedPageID = currentPageID ?? document.lastOpenedPageID
        let pages = dirtyPages.reduce(into: [UUID: (PKDrawing, Int)]()) { pages, entry in
            if let drawing = drawings[entry.key] {
                pages[entry.key] = (drawing, entry.value)
            }
        }
        return SaveSnapshot(number: saveNumber, revision: contentRevision, document: snapshot, pages: pages)
    }

    private nonisolated static func persist(
        _ snapshot: SaveSnapshot, to store: NotebookStore,
        writeDrawing: @Sendable (NotebookStore, PKDrawing, UUID) throws -> Int
    ) -> Result<[UUID: Int], Error> {
        Result {
            try store.save(snapshot.document)
            return try snapshot.pages.reduce(into: [UUID: Int]()) { sizes, entry in
                sizes[entry.key] = try writeDrawing(store, entry.value.drawing, entry.key)
            }
        }
    }

    private func completeSave(_ snapshot: SaveSnapshot, result: Result<[UUID: Int], Error>) {
        guard snapshot.number > completedSaveNumber else { return }
        completedSaveNumber = snapshot.number
        switch result {
        case .success(let sizes):
            for (id, page) in snapshot.pages where dirtyPages[id] == page.version {
                dirtyPages[id] = nil
                if let size = sizes[id] { drawingBytes[id] = max(1, size * 4) }
            }
            if snapshot.revision == contentRevision && dirtyPages.isEmpty { isDirty = false }
            lastError = drawingLoadErrors.values.first
            evictDrawingsIfNeeded()
        case .failure(let error):
            lastError = "保存失败：\(error.localizedDescription)"
        }
    }

    /// Capture values on the main actor, then encode and persist them on the ordered I/O queue.
    func savePendingChanges() async {
        guard !loadFailed else { return }
        let snapshot = snapshotForSave()
        let result = await withCheckedContinuation { continuation in
            saveQueue.async { [store, writeDrawing] in
                continuation.resume(returning: Self.persist(snapshot, to: store, writeDrawing: writeDrawing))
            }
        }
        completeSave(snapshot, result: result)
    }

    /// 立即写盘（应用进入后台或离开编辑器时调用）。
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        guard !loadFailed else { return }
        let snapshot = snapshotForSave()
        let result = saveQueue.sync { [store, writeDrawing] in
            Self.persist(snapshot, to: store, writeDrawing: writeDrawing)
        }
        completeSave(snapshot, result: result)
    }
}
