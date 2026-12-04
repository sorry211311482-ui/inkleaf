import Foundation
import Observation
import PencilKit

/// 编辑器模型：加载笔记本文档、管理页面与笔迹、负责自动保存。
@Observable
final class EditorModel {
    let notebookID: UUID
    private let paperFormat: PaperFormat
    private(set) var document: NotebookDocument
    private(set) var drawings: [UUID: PKDrawing] = [:]
    private(set) var currentPageID: UUID?
    private(set) var lastError: String?
    /// 有未落盘的修改。
    private(set) var isDirty = false

    @ObservationIgnored private let store: NotebookStore
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var dirtyPages: Set<UUID> = []

    init(
        notebook: Notebook,
        store: NotebookStore? = nil,
        loadDrawings: Bool = true
    ) {
        self.notebookID = notebook.id
        self.paperFormat = notebook.paperFormat
        let resolvedStore = store ?? NotebookStore(notebookID: notebook.id)
        self.store = resolvedStore

        do {
            let document = try resolvedStore.loadOrCreate(
                name: notebook.name,
                defaultTemplate: notebook.paper,
                paperFormat: notebook.paperFormat
            )
            self.document = document
            self.currentPageID = document.lastOpenedPageID ?? document.pages.first?.id
            if loadDrawings {
                var loaded: [UUID: PKDrawing] = [:]
                for page in document.pages {
                    loaded[page.id] = resolvedStore.loadDrawing(pageID: page.id)
                }
                self.drawings = loaded
            }
        } catch {
            let fallback = NotebookDocument(
                id: notebook.id,
                name: notebook.name,
                pages: [Page(template: notebook.paper, paperFormat: notebook.paperFormat)]
            )
            self.document = fallback
            self.currentPageID = fallback.pages.first?.id
            self.lastError = "无法打开笔记本：\(error.localizedDescription)"
        }
    }

    var pages: [Page] { document.pages }

    func drawing(for pageID: UUID) -> PKDrawing {
        drawings[pageID] ?? PKDrawing()
    }

    func index(of pageID: UUID) -> Int? {
        document.pages.firstIndex(where: { $0.id == pageID })
    }

    func addElement(_ element: PageElement, to pageID: UUID, undoManager: UndoManager?) {
        guard let index = index(of: pageID) else { return }
        replaceElements(document.pages[index].elements + [element], on: pageID, undoManager: undoManager)
    }

    func imageURL(assetID: UUID) -> URL { store.imageURL(assetID: assetID) }

    func insertImage(_ data: Data, frame: CGRect, on pageID: UUID, undoManager: UndoManager?) throws -> ImageElement? {
        guard index(of: pageID) != nil else { return nil }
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
        guard let index = index(of: pageID), !clipboard.elements.isEmpty else { return }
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

    private func replaceElements(_ elements: [PageElement], on pageID: UUID, undoManager: UndoManager?) {
        guard let index = index(of: pageID) else { return }
        let previous = document.pages[index].elements
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] editor in
            editor.replaceElements(previous, on: pageID, undoManager: undoManager)
        }
        document.pages[index].elements = elements
        document.pages[index].modifiedAt = Date()
        markStructureChanged()
    }

    // MARK: 编辑

    func updateDrawing(_ drawing: PKDrawing, pageID: UUID, pageWidth: CGFloat? = nil) {
        drawings[pageID] = drawing
        if let index = index(of: pageID) {
            document.pages[index].modifiedAt = Date()
            if let pageWidth, document.pages[index].paperFormat.size == .roll, !drawing.bounds.isEmpty {
                let height = document.pages[index].height(forWidth: pageWidth)
                if drawing.bounds.maxY >= height - min(160, pageWidth / 6) {
                    let extensionHeight = pageWidth / PaperSize.roll.aspectRatio
                    document.pages[index].rollHeight = max(height, drawing.bounds.maxY) + extensionHeight
                }
            }
        }
        dirtyPages.insert(pageID)
        isDirty = true
        scheduleSave()
    }

    func setCurrentPage(_ pageID: UUID) {
        guard currentPageID != pageID else { return }
        currentPageID = pageID
        document.lastOpenedPageID = pageID
        scheduleSave()
    }

    // MARK: 书签

    func isBookmarked(_ pageID: UUID) -> Bool {
        document.bookmarks.contains(pageID)
    }

    /// 切换页面书签；返回切换后的状态。
    @discardableResult
    func toggleBookmark(_ pageID: UUID) -> Bool {
        guard index(of: pageID) != nil else { return false }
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
        guard let index = index(of: pageID) else { return }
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

    /// 在当前页之后插入新页；`atEnd` 为真时追加到末尾。
    @discardableResult
    func addPage(after pageID: UUID?, template: PaperTemplate, atEnd: Bool = false) -> Page {
        let page = Page(template: template, paperFormat: paperFormat)
        if !atEnd, let pageID, let index = index(of: pageID) {
            document.pages.insert(page, at: index + 1)
        } else {
            document.pages.append(page)
        }
        drawings[page.id] = PKDrawing()
        currentPageID = page.id
        document.lastOpenedPageID = page.id
        markStructureChanged()
        return page
    }

    /// 删除页面；至少保留一页。
    func deletePage(_ pageID: UUID) {
        guard document.pages.count > 1,
              let index = index(of: pageID)
        else { return }
        let resolvedStore = store
        document.pages.remove(at: index)
        document.bookmarks.removeAll { $0 == pageID }
        drawings[pageID] = nil
        try? FileManager.default.removeItem(at: resolvedStore.drawingURL(pageID: pageID))
        if currentPageID == pageID {
            currentPageID = document.pages[min(index, document.pages.count - 1)].id
        }
        document.lastOpenedPageID = currentPageID
        markStructureChanged()
    }

    /// 复制页面（连同笔迹）。
    @discardableResult
    func duplicatePage(_ pageID: UUID) -> Page? {
        guard let index = index(of: pageID) else { return nil }
        var copy = document.pages[index]
        copy.id = UUID()
        copy.createdAt = Date()
        copy.modifiedAt = copy.createdAt
        document.pages.insert(copy, at: index + 1)
        drawings[copy.id] = drawing(for: pageID)
        dirtyPages.insert(copy.id)
        currentPageID = copy.id
        document.lastOpenedPageID = copy.id
        markStructureChanged()
        return copy
    }

    /// 调整页面顺序。
    func movePage(from source: UUID, toIndex targetIndex: Int) {
        guard let from = index(of: source),
              document.pages.indices.contains(targetIndex),
              from != targetIndex
        else { return }
        let page = document.pages.remove(at: from)
        document.pages.insert(page, at: min(targetIndex, document.pages.count))
        markStructureChanged()
    }

    func setTemplate(_ template: PaperTemplate, for pageID: UUID) {
        guard let index = index(of: pageID) else { return }
        document.pages[index].template = template
        document.pages[index].modifiedAt = Date()
        markStructureChanged()
    }

    // MARK: 保存

    private func markStructureChanged() {
        isDirty = true
        scheduleSave()
    }

    /// 防抖：最后一次修改 1 秒后写盘。
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// 立即写盘（应用进入后台或离开编辑器时调用）。
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        do {
            try store.save(document)
            for pageID in dirtyPages {
                try store.saveDrawing(drawing(for: pageID), pageID: pageID)
            }
            dirtyPages.removeAll()
            isDirty = false
            lastError = nil
        } catch {
            lastError = "保存失败：\(error.localizedDescription)"
        }
    }
}
