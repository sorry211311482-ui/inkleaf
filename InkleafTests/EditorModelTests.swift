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

    func testDuplicatePageCopiesTemplateAndDrawing() {
        let model = makeModel()
        model.setTemplate(.dotted, for: model.pages[0].id)
        let stroke = PKStroke(ink: PKInk(.pen, color: .red),
                              path: PKStrokePath(controlPoints: [PKStrokePoint(location: CGPoint(x: 10, y: 10),
                                                                               timeOffset: 0,
                                                                               size: CGSize(width: 3, height: 3),
                                                                               opacity: 1,
                                                                               force: 1,
                                                                               azimuth: 0,
                                                                               altitude: .pi / 2)],
                                                 creationDate: Date()))
        model.updateDrawing(PKDrawing(strokes: [stroke]), pageID: model.pages[0].id)

        let copy = model.duplicatePage(model.pages[0].id)

        XCTAssertEqual(model.pages.count, 2)
        XCTAssertEqual(copy?.template, .dotted)
        XCTAssertNotEqual(copy?.id, model.pages[0].id)
        XCTAssertEqual(copy.map { model.drawing(for: $0.id).strokes.count }, 1, "复制页应保留笔迹")
        XCTAssertEqual(model.drawing(for: model.pages[0].id).strokes.count, 1)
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
        _ = try store.loadOrCreate(name: "坏本", defaultTemplate: .lined)
        try Data("not json".utf8).write(
            to: store.directory.appendingPathComponent("notebook.json"),
            options: .atomic
        )

        let model = EditorModel(notebook: notebook, store: store)

        XCTAssertNotNil(model.lastError, "应提示笔记本无法打开")
        XCTAssertEqual(model.pages.count, 1, "应回退到一页而不是崩溃")
        XCTAssertEqual(model.pages[0].template, notebook.paper)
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

    func testToggleEraserReturnsToLasso() {
        let tools = DrawingToolState()
        tools.select(.lasso)
        tools.toggleEraser()
        XCTAssertEqual(tools.mode, .eraser)
        tools.toggleEraser()
        XCTAssertEqual(tools.mode, .lasso)
    }

    func testToolbarEraserRemembersLassoAndPenHistory() {
        let tools = DrawingToolState()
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
        XCTAssertEqual(settings.pencilDoubleTap, .toggleEraser)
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
        XCTAssertEqual(EraserSize.large.width, 36)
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
        XCTAssertEqual(reloaded.settings(for: .marker).width, 18, "荧光笔粗细互不影响")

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
