import XCTest
import SwiftUI
import PencilKit
import UIKit
@testable import Inkleaf

/// 编辑器与笔记本存储的单元测试。
final class EditorModelTests: XCTestCase {
    private var tempRoot: URL!
    private var notebook: Notebook!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        notebook = Notebook(name: "测试本", cover: .forest, paper: .lined)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    private func makeStore() -> NotebookStore {
        NotebookStore(directory: tempRoot.appendingPathComponent("\(notebook.id.uuidString).inkleaf"))
    }

    private func makeModel(loadDrawings: Bool = true) -> EditorModel {
        EditorModel(notebook: notebook, store: makeStore(), loadDrawings: loadDrawings)
    }

    // MARK: 存储

    func testLoadOrCreateMakesOnePage() throws {
        let store = makeStore()
        let document = try store.loadOrCreate(name: "新本", defaultTemplate: .grid)

        XCTAssertEqual(document.name, "新本")
        XCTAssertEqual(document.pages.count, 1)
        XCTAssertEqual(document.pages[0].template, .grid)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: store.directory.appendingPathComponent("notebook.json").path
        ))
    }

    func testLoadOrCreateIsIdempotent() throws {
        let store = makeStore()
        let first = try store.loadOrCreate(name: "本子", defaultTemplate: .lined)
        let second = try store.loadOrCreate(name: "别的名字", defaultTemplate: .grid)

        XCTAssertEqual(first.id, second.id)
        XCTAssertEqual(second.name, "本子", "已存在的文档不应被新名称覆盖")
        XCTAssertEqual(second.pages.count, 1)
    }

    func testDrawingRoundTrip() throws {
        let store = makeStore()
        let pageID = UUID()
        let drawing = PKDrawing(strokes: [])
        try store.saveDrawing(drawing, pageID: pageID)

        let loaded = store.loadDrawing(pageID: pageID)

        XCTAssertEqual(loaded.strokes.count, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.drawingURL(pageID: pageID).path))
    }

    func testMissingDrawingLoadsEmpty() {
        let store = makeStore()
        XCTAssertTrue(store.loadDrawing(pageID: UUID()).strokes.isEmpty)
    }

    func testDocumentDecodingFromVersion1WithoutLastOpenedPage() throws {
        let json = """
        {
          "version": 1,
          "id": "22222222-2222-2222-2222-222222222222",
          "name": "旧文档",
          "pages": [
            { "id": "33333333-3333-3333-3333-333333333333", "template": "dotted",
              "createdAt": "2026-01-01T00:00:00Z", "modifiedAt": "2026-01-01T00:00:00Z" }
          ]
        }
        """
        let document = try JSONDecoder.library.decode(NotebookDocument.self, from: Data(json.utf8))

        XCTAssertEqual(document.pages.count, 1)
        XCTAssertEqual(document.pages[0].template, .dotted)
        XCTAssertEqual(document.pages[0].paperFormat, PaperFormat())
        XCTAssertNil(document.pages[0].rollHeight)
        XCTAssertNil(document.lastOpenedPageID)
        XCTAssertTrue(document.bookmarks.isEmpty)
        XCTAssertNil(document.pages[0].title)
    }

    // MARK: 页面操作

    func testInitialModelHasOnePageAndSelectsIt() {
        let model = makeModel()

        XCTAssertEqual(model.pages.count, 1)
        XCTAssertEqual(model.currentPageID, model.pages[0].id)
        XCTAssertNil(model.lastError)
    }

    func testAddPageAfterCurrent() {
        let model = makeModel()
        let first = model.pages[0]

        let page = model.addPage(after: first.id, template: .cornell)

        XCTAssertEqual(model.pages.count, 2)
        XCTAssertEqual(model.pages[1].id, page.id)
        XCTAssertEqual(model.pages[1].template, .cornell)
        XCTAssertEqual(model.pages[1].paperFormat, notebook.paperFormat, "新页面应沿用笔记本纸张")
        XCTAssertEqual(model.currentPageID, page.id)
    }

    func testAddPageAtEnd() {
        let model = makeModel()
        let first = model.pages[0]
        let second = model.addPage(after: first.id, template: .grid)
        let third = model.addPage(after: first.id, template: .dotted, atEnd: true)

        XCTAssertEqual(model.pages.map(\.id), [first.id, second.id, third.id])
        XCTAssertEqual(model.pages.last?.template, .dotted)
    }

    func testDeletePageRemovesDrawingFile() {        let model = makeModel()
        let second = model.addPage(after: model.pages[0].id, template: .grid)
        let store = makeStore()
        try? store.saveDrawing(PKDrawing(), pageID: second.id)

        model.deletePage(second.id)

        XCTAssertEqual(model.pages.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.drawingURL(pageID: second.id).path))
    }

    func testCannotDeleteLastPage() {
        let model = makeModel()
        model.deletePage(model.pages[0].id)

        XCTAssertEqual(model.pages.count, 1, "笔记本至少保留一页")
    }

    func testDuplicatePageCopiesTemplateAndDrawing() throws {
        let model = makeModel()
        let sourceID = model.pages[0].id
        model.setTemplate(.dotted, for: sourceID)
        try makeStore().saveDrawing(PKDrawing(), pageID: sourceID)
        let stroke = PKStroke(ink: PKInk(.pen, color: .red),
                              path: PKStrokePath(controlPoints: [PKStrokePoint(location: CGPoint(x: 10, y: 10),
                                                                               timeOffset: 0,
                                                                               size: CGSize(width: 3, height: 3),
                                                                               opacity: 1,
                                                                               force: 1,
                                                                               azimuth: 0,
                                                                               altitude: .pi / 2)],
                                                 creationDate: Date()))
        model.updateDrawing(PKDrawing(strokes: [stroke]), pageID: sourceID)
        XCTAssertTrue(makeStore().loadDrawing(pageID: sourceID).strokes.isEmpty,
                      "复制前磁盘版本还不包含刚画的笔迹")

        let copy = model.duplicatePage(sourceID)

        XCTAssertEqual(model.pages.count, 2)
        XCTAssertEqual(copy?.template, .dotted)
        XCTAssertNotEqual(copy?.id, model.pages[0].id)
        XCTAssertEqual(copy.map { model.drawing(for: $0.id).strokes.count }, 1, "复制页应保留笔迹")
        XCTAssertEqual(model.drawing(for: sourceID).strokes.count, 1)
        model.saveNow()
        let reloaded = makeModel()
        XCTAssertEqual(reloaded.drawing(for: try XCTUnwrap(copy?.id)).strokes.count, 1)
    }

    func testDuplicateColdPDFPageKeepsInkBackgroundGeometryAndElementsAfterReopen() throws {
        let store = makeStore()
        let pdfData = PerformanceFixture.makePDFData(pageCount: 2)
        let pdfAssetID = UUID()
        try store.savePDF(pdfData, assetID: pdfAssetID)
        let imageData = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let image = ImageElement(assetID: UUID(), frame: CGRect(x: 36, y: 24, width: 64, height: 64),
                                 rotation: 0.25, crop: CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8))
        try store.saveImage(imageData, assetID: image.assetID)
        let text = TextElement(origin: CGPoint(x: 20, y: 140), width: 140, text: "PDF 批注",
                               color: ElementColor(Color.black.resolve(in: EnvironmentValues())))
        var pages = (0..<13).map { _ in Page(template: .grid, paperFormat: notebook.paperFormat) }
        let index = 8
        pages[index].pdfSource = PDFPageSource(assetID: pdfAssetID, pageIndex: 1, pageWidth: 595, pageHeight: 842)
        pages[index].rotationDegrees = 90
        pages[index].elements = [.text(text), .image(image)]
        let source = pages[index]
        let drawing = PKDrawing(strokes: [makeStroke(), makeStroke()])
        try store.saveDrawing(drawing, pageID: source.id)
        let sourceBytes = try Data(contentsOf: store.drawingURL(pageID: source.id))
        try store.save(NotebookDocument(id: notebook.id, name: notebook.name, pages: pages))

        let model = makeModel(loadDrawings: false)
        XCTAssertEqual(model.currentPageID, pages[0].id)
        XCTAssertFalse(model.isDrawingLoaded(source.id))
        let cachedPages = Set(model.drawings.keys)
        let copy = try XCTUnwrap(model.duplicatePage(source.id))

        var expectedOrder = pages.map(\.id)
        expectedOrder.insert(copy.id, at: index + 1)
        XCTAssertEqual(model.pages.map(\.id), expectedOrder)
        XCTAssertEqual(model.currentPageID, copy.id)
        XCTAssertEqual(Set(model.drawings.keys), cachedPages.union([copy.id]), "只解码复制所需的笔迹")
        XCTAssertEqual(copy.pdfSource, source.pdfSource)
        XCTAssertEqual(copy.rotationDegrees, source.rotationDegrees)
        XCTAssertEqual(copy.effectiveAspectRatio, source.effectiveAspectRatio)
        XCTAssertEqual(copy.elements, source.elements)
        XCTAssertEqual(model.drawing(for: copy.id).strokes.count, 2)
        XCTAssertEqual(model.drawing(for: copy.id).bounds, drawing.bounds)
        model.saveNow()

        let reloaded = makeModel(loadDrawings: false)
        XCTAssertEqual(reloaded.pages.map(\.id), expectedOrder)
        XCTAssertEqual(reloaded.pages[index + 1].pdfSource, source.pdfSource)
        XCTAssertEqual(reloaded.pages[index + 1].rotationDegrees, 90)
        XCTAssertEqual(reloaded.pages[index + 1].elements, source.elements)
        XCTAssertEqual(reloaded.drawing(for: copy.id).strokes.count, 2)
        reloaded.updateDrawing(PKDrawing(strokes: drawing.strokes + [makeStroke()]), pageID: copy.id)
        reloaded.saveNow()

        let finalModel = makeModel(loadDrawings: false)
        XCTAssertEqual(finalModel.pages.map(\.id), expectedOrder)
        XCTAssertEqual(finalModel.drawing(for: copy.id).strokes.count, 3)
        XCTAssertEqual(finalModel.drawing(for: source.id).strokes.count, 2)
        XCTAssertEqual(try Data(contentsOf: store.drawingURL(pageID: source.id)), sourceBytes)
        XCTAssertEqual(try Data(contentsOf: store.pdfURL(assetID: pdfAssetID)), pdfData)
        XCTAssertEqual(try Data(contentsOf: store.imageURL(assetID: image.assetID)), imageData)
    }

    func testDuplicateColdBlankPageWithoutDrawingFile() throws {
        let pages = (0..<5).map { _ in Page(template: .lined) }
        try makeStore().save(NotebookDocument(id: notebook.id, name: notebook.name, pages: pages))
        let model = makeModel(loadDrawings: false)
        let source = pages[3]
        XCTAssertFalse(model.isDrawingLoaded(source.id))

        let copy = try XCTUnwrap(model.duplicatePage(source.id))
        XCTAssertEqual(model.pages.map(\.id), [pages[0].id, pages[1].id, pages[2].id, source.id, copy.id, pages[4].id])
        XCTAssertEqual(copy.template, source.template)
        model.saveNow()
        XCTAssertTrue(makeModel().drawing(for: copy.id).strokes.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: makeStore().drawingURL(pageID: source.id).path))
    }

    func testBookmarkTogglePersistsAndDeleteClears() {
        let model = makeModel()
        let second = model.addPage(after: model.pages[0].id, template: .grid)

        XCTAssertFalse(model.isBookmarked(second.id))
        XCTAssertTrue(model.toggleBookmark(second.id))
        XCTAssertTrue(model.isBookmarked(second.id))
        XCTAssertEqual(model.bookmarkedPages().map(\.id), [second.id])
        model.saveNow()

        let reloaded = makeModel()
        XCTAssertTrue(reloaded.isBookmarked(second.id), "书签应随 notebook.json 保存")
        XCTAssertEqual(reloaded.bookmarkedPages().map(\.id), [second.id])

        XCTAssertFalse(reloaded.toggleBookmark(second.id))
        reloaded.saveNow()
        XCTAssertFalse(makeModel().isBookmarked(second.id), "取消书签后重启不应再出现")

        reloaded.toggleBookmark(second.id)
        reloaded.deletePage(second.id)
        XCTAssertFalse(reloaded.isBookmarked(second.id), "删除页面应同时移除书签")
        XCTAssertTrue(reloaded.bookmarkedPages().isEmpty)
    }

    func testOutlineTitlePersistsAndClears() {
        let model = makeModel()
        let second = model.addPage(after: model.pages[0].id, template: .grid)
        model.setTitle("第一章", for: second.id)
        model.setTitle("  ", for: model.pages[0].id)

        XCTAssertEqual(model.outlineEntries().map(\.title), ["第一章"])
        model.saveNow()

        let reloaded = makeModel()
        XCTAssertEqual(reloaded.outlineEntries().map(\.id), [second.id])
        XCTAssertEqual(reloaded.outlineEntries().first?.title, "第一章")

        reloaded.setTitle("", for: second.id)
        XCTAssertTrue(reloaded.outlineEntries().isEmpty, "空标题应移出大纲")
    }

    func testLazyLoadingLimitsDecodedDrawings() {
        let full = makeModel()
        var pages = [full.pages[0]]
        for _ in 0..<30 {
            pages.append(full.addPage(after: pages.last?.id, template: .grid))
        }
        full.saveNow()

        let lazy = EditorModel(notebook: notebook, store: makeStore(), loadDrawings: false)
        XCTAssertEqual(lazy.currentPageID, pages.last?.id)
        XCTAssertLessThanOrEqual(lazy.drawings.count, 3, "打开时只加载当前页及邻页")
        XCTAssertFalse(lazy.isDrawingLoaded(pages[0].id))

        lazy.pinActivePages([lazy.currentPageID!])
        for page in pages {
            lazy.ensureDrawingLoaded(page.id)
        }
        XCTAssertLessThanOrEqual(lazy.drawings.count, 12, "解码笔迹缓存应有上限")
        XCTAssertTrue(lazy.isDrawingLoaded(lazy.currentPageID!), "当前页不应被回收")
    }

    func testDirtyDrawingIsPinnedUntilSaved() {
        let full = makeModel()
        var pages = [full.pages[0]]
        for _ in 0..<30 {
            pages.append(full.addPage(after: pages.last?.id, template: .grid))
        }
        full.saveNow()

        let lazy = EditorModel(notebook: notebook, store: makeStore(), loadDrawings: false)
        let dirtyPage = pages[0]
        lazy.ensureDrawingLoaded(dirtyPage.id)
        lazy.pinActivePages([dirtyPage.id])
        lazy.updateDrawing(PKDrawing(strokes: [makeStroke()]), pageID: dirtyPage.id)

        for page in pages where page.id != dirtyPage.id {
            lazy.ensureDrawingLoaded(page.id)
        }
        XCTAssertTrue(lazy.isDrawingLoaded(dirtyPage.id), "未写盘的脏页不能回收")
        XCTAssertLessThanOrEqual(lazy.drawings.count, 13)

        lazy.saveNow()
        XCTAssertTrue(lazy.isDrawingLoaded(dirtyPage.id))
    }

    func testCapturePreviewCachesOffscreenPage() {
        let model = makeModel()
        let pageID = model.pages[0].id
        model.pinActivePages([pageID])
        model.updateDrawing(PKDrawing(strokes: [makeStroke()]), pageID: pageID)
        let size = CGSize(width: 300, height: 400)

        model.capturePreview(for: pageID, pageSize: size)
        XCTAssertNotNil(model.previewImage(for: pageID))

        for _ in 0..<15 {
            let page = model.addPage(after: model.pages.last?.id, template: .blank)
            model.pinActivePages([page.id])
            model.updateDrawing(PKDrawing(strokes: [makeStroke()]), pageID: page.id)
            model.capturePreview(for: page.id, pageSize: size)
        }
        XCTAssertLessThanOrEqual(model.previews.count, 10, "预览图缓存应有上限")
    }

    private func makeStroke() -> PKStroke {
        var points: [PKStrokePoint] = []
        for index in 0..<8 {
            let location = CGPoint(x: CGFloat(10 + index * 6), y: CGFloat(20 + index * 4))
            let point = PKStrokePoint(location: location,
                                      timeOffset: TimeInterval(index) * 0.01,
                                      size: CGSize(width: 2, height: 2),
                                      opacity: 1,
                                      force: 0.5,
                                      azimuth: 0,
                                      altitude: CGFloat.pi / 2)
            points.append(point)
        }
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        return PKStroke(ink: PKInk(.pen, color: .black), path: path)
    }

    func testMovePageReorders() {
        let model = makeModel()
        let first = model.pages[0]
        let second = model.addPage(after: first.id, template: .grid)
        let third = model.addPage(after: second.id, template: .blank)

        model.movePage(from: third.id, toIndex: 0)

        XCTAssertEqual(model.pages.map(\.id), [third.id, first.id, second.id])
    }

    // MARK: 保存

    @MainActor
    func testColdPageRejectsEditsUntilItsOriginalDrawingLoads() async throws {
        let store = makeStore()
        let pages = (0..<4).map { _ in Page(template: .blank) }
        try store.save(NotebookDocument(id: notebook.id, name: notebook.name, pages: pages))
        let cold = pages[3].id
        try store.saveDrawing(PKDrawing(strokes: [makeStroke(), makeStroke()]), pageID: cold)
        let originalBytes = try Data(contentsOf: store.drawingURL(pageID: cold))
        let model = makeModel(loadDrawings: false)
        model.ensureDrawingLoadedAsync(cold)
        XCTAssertFalse(model.isDrawingLoaded(cold))
        model.updateDrawing(PKDrawing(strokes: [makeStroke()]), pageID: cold)
        model.saveNow()
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(try Data(contentsOf: store.drawingURL(pageID: cold)), originalBytes)

        let deadline = ContinuousClock.now + .seconds(2)
        while !model.isDrawingLoaded(cold), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(model.isDrawingLoaded(cold))
        XCTAssertEqual(model.drawing(for: cold).strokes.count, 2)
        XCTAssertFalse(model.isDirty)
    }

    @MainActor
    func testDrawingReadFailureKeepsOriginalFileAndBlocksEdits() throws {
        let store = makeStore()
        let model = makeModel()
        let page = try XCTUnwrap(model.pages.first?.id)
        try store.saveDrawing(PKDrawing(), pageID: page)
        let corrupt = Data("invalid PencilKit data".utf8)
        try corrupt.write(to: store.drawingURL(pageID: page))

        let reopen = makeModel()
        XCTAssertFalse(reopen.isDrawingLoaded(page))
        XCTAssertNotNil(reopen.lastError)
        reopen.updateDrawing(PKDrawing(strokes: [makeStroke()]), pageID: page)
        reopen.clearPageInk(page)
        reopen.saveNow()
        XCTAssertEqual(try Data(contentsOf: store.drawingURL(pageID: page)), corrupt)
        XCTAssertNotNil(reopen.lastError)
        XCTAssertFalse(reopen.isDirty)
    }

    @MainActor
    func testOlderAutosaveKeepsNewDrawingDirtyUntilItsVersionIsSaved() async throws {
        let store = makeStore()
        let oldWriteStarted = expectation(description: "The older snapshot reached disk I/O")
        let unblockWrite = DispatchSemaphore(value: 0)
        let model = EditorModel(notebook: notebook, store: store) { store, drawing, id in
            if drawing.strokes.count == 1 {
                oldWriteStarted.fulfill()
                _ = unblockWrite.wait(timeout: .now() + 3)
            }
            return try store.saveDrawing(drawing, pageID: id)
        }
        let page = try XCTUnwrap(model.pages.first?.id)
        let olderDrawing = PKDrawing(strokes: [makeStroke()])
        let newerDrawing = PKDrawing(strokes: olderDrawing.strokes + [makeStroke()])
        model.updateDrawing(olderDrawing, pageID: page)
        let autosave = Task { await model.savePendingChanges() }
        await fulfillment(of: [oldWriteStarted], timeout: 2)
        model.updateDrawing(newerDrawing, pageID: page)
        unblockWrite.signal()
        await autosave.value

        XCTAssertTrue(model.isDirty)
        XCTAssertEqual(store.loadDrawing(pageID: page).strokes.count, 1)
        XCTAssertEqual(model.drawing(for: page).strokes.count, 2)
        model.saveNow()
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(store.loadDrawing(pageID: page).strokes.count, 2)
    }

    func testSaveNowWritesDocumentAndDrawings() {
        let model = makeModel()
        let pageID = model.pages[0].id
        model.updateDrawing(PKDrawing(), pageID: pageID)

        model.saveNow()

        let store = makeStore()
        XCTAssertFalse(model.isDirty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.drawingURL(pageID: pageID).path))

        let reloaded = makeModel()
        XCTAssertEqual(reloaded.pages.count, 1)
    }

    func testCorruptedNotebookFileShowsErrorWithoutCrashing() throws {
        let store = makeStore()
        let pdfAssetID = UUID()
        let pages = (0..<3).map { index -> Page in
            var page = Page(template: .blank)
            page.pdfSource = PDFPageSource(assetID: pdfAssetID, pageIndex: index, pageWidth: 595, pageHeight: 842)
            return page
        }
        try store.save(NotebookDocument(id: notebook.id, name: notebook.name, pages: pages))
        try store.savePDF(PerformanceFixture.makePDFData(pageCount: 3), assetID: pdfAssetID)
        for page in pages {
            try store.saveDrawing(PKDrawing(strokes: [makeStroke()]), pageID: page.id)
        }
        let index = NotebookTextIndex(entries: [.init(pageID: pages[0].id, pageNumber: 1, text: "已有索引")])
        try JSONEncoder.library.encode(index).write(to: store.directory.appendingPathComponent("search-index.json"))
        let validSnapshot = try snapshotFiles(in: store.directory)
        let metadataURL = store.directory.appendingPathComponent("notebook.json")
        try Data("not json".utf8).write(to: metadataURL, options: .atomic)
        let corruptSnapshot = try snapshotFiles(in: store.directory)

        let model = EditorModel(notebook: notebook, store: store)

        XCTAssertNotNil(model.lastError, "应提示笔记本无法打开")
        XCTAssertEqual(model.pages.count, 1, "应回退到一页而不是崩溃")
        XCTAssertEqual(model.pages[0].template, notebook.paper)
        XCTAssertTrue(model.loadFailed)
        let fallback = model.pages[0]

        // 未编辑直接离开或进入后台也会请求立即保存。
        model.saveNow()
        XCTAssertEqual(try snapshotFiles(in: store.directory), corruptSnapshot)

        model.updateDrawing(PKDrawing(strokes: [makeStroke()]), pageID: fallback.id)
        model.setTitle("不能编辑", for: fallback.id)
        model.rotatePage(fallback.id)
        model.setTemplate(.grid, for: fallback.id)
        model.setCurrentPage(UUID())
        model.addDefaultPage()
        XCTAssertFalse(model.toggleBookmark(fallback.id))
        XCTAssertNil(model.duplicatePage(fallback.id))
        XCTAssertNil(try model.insertImage(Data([1]), frame: .zero, on: fallback.id, undoManager: nil))
        XCTAssertTrue(try model.insertPDFPages(from: store.pdfURL(assetID: pdfAssetID), pageIndices: [0],
                                               after: fallback.id).isEmpty)
        model.saveNow()
        XCTAssertNotNil(model.lastError)
        XCTAssertEqual(model.pages, [fallback])
        XCTAssertEqual(model.currentPageID, fallback.id)
        XCTAssertTrue(model.drawings.isEmpty)
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(try snapshotFiles(in: store.directory), corruptSnapshot)

        try XCTUnwrap(validSnapshot["notebook.json"]).write(to: metadataURL, options: .atomic)
        let recovered = makeModel()
        XCTAssertFalse(recovered.loadFailed)
        XCTAssertNil(recovered.lastError)
        XCTAssertEqual(recovered.pages.map(\.id), pages.map(\.id))
        XCTAssertEqual(recovered.pages.map(\.pdfSource), pages.map(\.pdfSource))
        XCTAssertEqual(try snapshotFiles(in: store.directory), validSnapshot)
        let pageID = pages[1].id
        let originalDrawing = recovered.drawing(for: pageID)
        XCTAssertEqual(originalDrawing.strokes.count, 1)
        recovered.updateDrawing(PKDrawing(strokes: originalDrawing.strokes + [makeStroke()]), pageID: pageID)
        recovered.saveNow()
        XCTAssertEqual(makeModel().drawing(for: pageID).strokes.count, 2)
    }

    func testMissingMetadataInExistingNotebookDoesNotCreateBlankDocument() throws {
        let store = makeStore()
        try store.saveDrawing(PKDrawing(strokes: [makeStroke()]), pageID: UUID())
        let before = try snapshotFiles(in: store.directory)
        let model = makeModel()

        XCTAssertTrue(model.loadFailed)
        model.saveNow()
        XCTAssertEqual(try snapshotFiles(in: store.directory), before)
    }

    private func snapshotFiles(in directory: URL) throws -> [String: Data] {
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: directory,
                                                                       includingPropertiesForKeys: [.isRegularFileKey]))
        var files: [String: Data] = [:]
        for case let url as URL in enumerator {
            if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                files[String(url.path.dropFirst(directory.path.count + 1))] = try Data(contentsOf: url)
            }
        }
        return files
    }

    func testLastOpenedPagePersists() {
        let model = makeModel()
        let second = model.addPage(after: model.pages[0].id, template: .grid)
        model.saveNow()

        let reloaded = makeModel()

        XCTAssertEqual(reloaded.currentPageID, second.id, "重开应回到上次浏览的页面")
    }

    func testPageOrderPersists() {
        let model = makeModel()
        let second = model.addPage(after: model.pages[0].id, template: .grid)
        model.saveNow()

        let reloaded = makeModel()

        XCTAssertEqual(reloaded.pages.map(\.id), model.pages.map(\.id))
        XCTAssertEqual(reloaded.pages[1].id, second.id)
    }

    // MARK: 工具切换

    private func makeTools() -> DrawingToolState {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return DrawingToolState(defaults: defaults)
    }

    func testToggleEraserReturnsToLasso() {
        let tools = makeTools()
        tools.select(.lasso)
        tools.toggleEraser()
        XCTAssertEqual(tools.mode, .eraser)
        tools.toggleEraser()
        XCTAssertEqual(tools.mode, .lasso)
    }

    func testToolbarEraserRemembersLassoAndPenHistory() {
        let tools = makeTools()
        tools.select(.marker)
        tools.select(.pencil)
        tools.select(.lasso)
        tools.select(.eraser)
        tools.select(.eraser)
        tools.toggleEraser()
        XCTAssertEqual(tools.mode, .lasso)

        tools.selectPreviousPen()
        XCTAssertEqual(tools.mode, .ink)
        XCTAssertEqual(tools.kind, .pencil)
        tools.selectPreviousPen()
        XCTAssertEqual(tools.kind, .marker)
        tools.selectPreviousPen()
        XCTAssertEqual(tools.kind, .pencil)
    }

    // MARK: 设置

    func testSettingsDefaultsPerEnvironment() {
        let suite = UserDefaults(suiteName: "test.\(UUID().uuidString)")!
        let settings = AppSettings(defaults: suite)

        XCTAssertEqual(
            settings.fingerDrawingEnabled,
            RuntimeEnvironment.isSimulator,
            "模拟器默认允许手指绘图，真机默认仅 Pencil"
        )
        XCTAssertEqual(settings.pencilDoubleTap, .system)
    }

    func testSettingsPersist() {
        let suite = UserDefaults(suiteName: "test.\(UUID().uuidString)")!
        let settings = AppSettings(defaults: suite)

        settings.fingerDrawingEnabled.toggle()
        settings.pencilDoubleTap = .toggleLastTool

        let reloaded = AppSettings(defaults: suite)

        XCTAssertEqual(reloaded.fingerDrawingEnabled, settings.fingerDrawingEnabled)
        XCTAssertEqual(reloaded.pencilDoubleTap, .toggleLastTool)
    }

    func testAppearanceAndEraserSizePersist() {
        let suite = UserDefaults(suiteName: "test.\(UUID().uuidString)")!
        let settings = AppSettings(defaults: suite)

        XCTAssertEqual(settings.appearance, .system, "默认跟随系统")
        XCTAssertEqual(settings.eraserSize, .medium, "橡皮擦默认中号")

        settings.appearance = .dark
        settings.eraserSize = .large
        settings.eraserMode = .whole
        settings.eraseHighlighterOnly = true

        let reloaded = AppSettings(defaults: suite)

        XCTAssertEqual(reloaded.appearance, .dark)
        XCTAssertEqual(reloaded.eraserSize, .large)
        XCTAssertEqual(reloaded.eraserMode, .whole)
        XCTAssertTrue(reloaded.eraseHighlighterOnly)
        XCTAssertEqual(EraserSize.large.width, 72)
    }

    func testPerToolPenSettingsPersistAcrossInstances() {
        let suite = UserDefaults(suiteName: "test.\(UUID().uuidString)")!
        let tools = DrawingToolState(defaults: suite)
        let custom = Color(.sRGB, red: 0.2, green: 0.4, blue: 0.6, opacity: 1)

        tools.update(color: custom, for: .pen)
        tools.update(width: 6, for: .pen)
        tools.update(color: .yellow, for: .marker)

        let reloaded = DrawingToolState(defaults: suite)
        XCTAssertEqual(reloaded.settings(for: .pen).width, 6, "钢笔粗细应保留")
        XCTAssertEqual(reloaded.settings(for: .marker).width, 16, "荧光笔粗细互不影响")

        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(reloaded.settings(for: .pen).color).getRed(&r, green: &g, blue: &b, alpha: &a)
        XCTAssertEqual(r, 0.2, accuracy: 0.03, "钢笔颜色应保留")
        XCTAssertEqual(g, 0.4, accuracy: 0.03)
        XCTAssertEqual(b, 0.6, accuracy: 0.03)
    }

    func testRecentColorsDedupeAndPersist() {
        let suite = UserDefaults(suiteName: "test.\(UUID().uuidString)")!
        let settings = AppSettings(defaults: suite)

        settings.addRecentColor(.red)
        settings.addRecentColor(.blue)
        settings.addRecentColor(.red)

        XCTAssertEqual(settings.recentColors.count, 2, "相同颜色应去重")
        XCTAssertEqual(settings.recentColors.first?.red ?? 0, 1, accuracy: 0.05, "最近使用的应排在最前")

        let reloaded = AppSettings(defaults: suite)
        XCTAssertEqual(reloaded.recentColors.count, 2, "最近使用颜色应持久化")
    }
}
