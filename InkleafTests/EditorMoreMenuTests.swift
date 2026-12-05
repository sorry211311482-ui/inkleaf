import XCTest
import PencilKit
import UIKit
@testable import Inkleaf

/// 「更多」菜单背后的页面模型能力：模板、拷贝、删除与清除笔迹。
final class EditorMoreMenuTests: XCTestCase {
    private var tempDirectory: URL!
    private var createdNotebookIDs: [UUID] = []

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for id in createdNotebookIDs {
            try? NotebookStore(notebookID: id).delete()
        }
        createdNotebookIDs.removeAll()
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    private func makeModel() -> (Notebook, EditorModel, NotebookStore) {
        let notebook = Notebook(name: "更多菜单", paper: .lined,
                                paperFormat: PaperFormat(size: .a4, color: .cream))
        createdNotebookIDs.append(notebook.id)
        let store = NotebookStore(notebookID: notebook.id)
        let model = EditorModel(notebook: notebook, store: store)
        return (notebook, model, store)
    }

    private func makeStroke() -> PKStroke {
        let points = stride(from: 0.0, through: 1.0, by: 0.25).map { fraction -> PKStrokePoint in
            PKStrokePoint(
                location: CGPoint(x: 30 + fraction * 100, y: 50 + fraction * 20),
                timeOffset: fraction,
                size: CGSize(width: 5, height: 5),
                opacity: 1,
                force: 0.8,
                azimuth: 0,
                altitude: .pi / 2
            )
        }
        return PKStroke(ink: PKInk(.pen, color: .black),
                        path: PKStrokePath(controlPoints: points, creationDate: Date()))
    }

    func testTemplateChangeOnlyAffectsCurrentPageAndPersists() throws {
        let (notebook, model, store) = makeModel()
        let firstPage = try XCTUnwrap(model.pages.first)
        let secondPage = model.addDefaultPage()
        XCTAssertEqual(firstPage.template, .lined)
        XCTAssertEqual(secondPage.template, .lined)

        model.setTemplate(.grid, for: secondPage.id)
        XCTAssertEqual(model.pages[0].template, .lined, "其他页模板不应被改动")
        XCTAssertEqual(model.pages[1].template, .grid)
        model.saveNow()

        let reloaded = EditorModel(notebook: notebook, store: store)
        XCTAssertEqual(reloaded.pages[0].template, .lined)
        XCTAssertEqual(reloaded.pages[1].template, .grid, "模板变更应持久化")
    }

    func testDuplicatePageAddsOnePageAndCopiesContent() throws {
        let (notebook, model, store) = makeModel()
        let firstPage = try XCTUnwrap(model.pages.first)
        model.updateDrawing(PKDrawing(strokes: [makeStroke()]), pageID: firstPage.id)
        model.setTemplate(.dotted, for: firstPage.id)
        let before = model.pages.count

        let copy = try XCTUnwrap(model.duplicatePage(firstPage.id))
        XCTAssertEqual(model.pages.count, before + 1)
        XCTAssertEqual(copy.template, .dotted)
        XCTAssertEqual(copy.paperFormat, firstPage.paperFormat)
        XCTAssertEqual(model.currentPageID, copy.id)
        XCTAssertFalse(model.drawing(for: copy.id).bounds.isEmpty, "拷贝页面应带笔迹")
        model.saveNow()

        let reloaded = EditorModel(notebook: notebook, store: store)
        XCTAssertEqual(reloaded.pages.count, before + 1)
        XCTAssertEqual(reloaded.pages[1].id, copy.id)
        XCTAssertEqual(reloaded.pages[1].template, .dotted)
    }

    func testDeletePageRemovesOnePageAndLastPageCannotBeDeleted() throws {
        let (notebook, model, store) = makeModel()
        let firstPage = try XCTUnwrap(model.pages.first)
        let secondPage = model.addDefaultPage()
        XCTAssertEqual(model.pages.count, 2)

        model.deletePage(firstPage.id)
        XCTAssertEqual(model.pages.count, 1)
        XCTAssertEqual(model.pages.first?.id, secondPage.id)
        XCTAssertEqual(model.currentPageID, secondPage.id)

        // 只剩一页时再次删除应无效果。
        model.deletePage(secondPage.id)
        XCTAssertEqual(model.pages.count, 1)
        XCTAssertEqual(model.pages.first?.id, secondPage.id)
        model.saveNow()

        let reloaded = EditorModel(notebook: notebook, store: store)
        XCTAssertEqual(reloaded.pages.count, 1)
        XCTAssertEqual(reloaded.pages.first?.id, secondPage.id)
    }

    func testClearCurrentPageInkLeavesOtherPagesUntouchedAndPersists() throws {
        let (notebook, model, store) = makeModel()
        let firstPage = try XCTUnwrap(model.pages.first)
        let secondPage = model.addDefaultPage()
        model.updateDrawing(PKDrawing(strokes: [makeStroke()]), pageID: firstPage.id)
        model.updateDrawing(PKDrawing(strokes: [makeStroke()]), pageID: secondPage.id)
        model.saveNow()

        model.clearPageInk(firstPage.id)
        XCTAssertTrue(model.drawing(for: firstPage.id).bounds.isEmpty)
        XCTAssertFalse(model.drawing(for: secondPage.id).bounds.isEmpty)
        model.saveNow()

        let reloaded = EditorModel(notebook: notebook, store: store)
        XCTAssertTrue(reloaded.drawing(for: firstPage.id).bounds.isEmpty,
                      "清除后的当前页笔迹应保持为空")
        XCTAssertFalse(reloaded.drawing(for: secondPage.id).bounds.isEmpty,
                       "其他页笔迹不应被清除")
    }
}
