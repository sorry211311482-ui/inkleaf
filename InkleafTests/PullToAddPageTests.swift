import XCTest
import PencilKit
import UIKit
@testable import Inkleaf

/// 末页超滚自动加页：默认纸张继承与清除页面笔迹。
final class PullToAddPageTests: XCTestCase {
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

    private func makeModel(paper: PaperTemplate,
                           format: PaperFormat) -> (Notebook, EditorModel, NotebookStore) {
        let notebook = Notebook(name: "自动加页", paper: paper, paperFormat: format)
        createdNotebookIDs.append(notebook.id)
        let store = NotebookStore(notebookID: notebook.id)
        let model = EditorModel(notebook: notebook, store: store)
        return (notebook, model, store)
    }

    private func makePDFData(size: CGSize = CGSize(width: 300, height: 400)) -> Data {
        let bounds = CGRect(origin: .zero, size: size)
        return UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            context.beginPage()
            let cg = context.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(bounds)
            UIGraphicsPushContext(cg)
            ("PDF page" as NSString).draw(
                at: CGPoint(x: 20, y: 30),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 14),
                    .foregroundColor: UIColor.black
                ]
            )
            UIGraphicsPopContext()
        }
    }

    private func makeStroke() -> PKStroke {
        let points = stride(from: 0.0, through: 1.0, by: 0.1).map { fraction -> PKStrokePoint in
            PKStrokePoint(
                location: CGPoint(x: 20 + fraction * 120, y: 40 + fraction * 30),
                timeOffset: fraction,
                size: CGSize(width: 4, height: 4),
                opacity: 1,
                force: 0.8,
                azimuth: 0,
                altitude: .pi / 2
            )
        }
        return PKStroke(ink: PKInk(.pen, color: .black),
                        path: PKStrokePath(controlPoints: points, creationDate: Date()))
    }

    // MARK: - 默认纸张继承

    func testAddDefaultPageUsesNotebookDefaultsInsteadOfModifiedOrPDFPage() throws {
        // 当前 PaperSize 没有 .b5；使用同样非默认的 Letter + 米黄验证格式继承。
        let format = PaperFormat(size: .letter, color: .cream)
        let (notebook, model, store) = makeModel(paper: .grid, format: format)
        XCTAssertEqual(model.defaultTemplate, .grid)
        XCTAssertEqual(model.paperFormat, format)

        // 第 1 页临时改成空白模板。
        let firstPage = try XCTUnwrap(model.pages.first)
        model.setTemplate(.blank, for: firstPage.id)
        XCTAssertEqual(model.pages[0].template, .blank)

        let textPage = model.addDefaultPage()
        XCTAssertEqual(textPage.template, .grid)
        XCTAssertEqual(textPage.paperFormat, format)
        XCTAssertEqual(model.currentPageID, textPage.id)
        XCTAssertEqual(model.document.lastOpenedPageID, textPage.id)

        // 再插入一页 PDF（模板为 .blank），自动加页仍应回到笔记本默认方格。
        let pdfURL = tempDirectory.appendingPathComponent("insert.pdf")
        try makePDFData().write(to: pdfURL, options: .atomic)
        let inserted = try model.insertPDFPages(from: pdfURL, pageIndices: [0],
                                                after: nil, atEnd: true)
        XCTAssertEqual(inserted.count, 1)
        XCTAssertNotNil(model.pages.last?.pdfSource)

        let afterPDF = model.addDefaultPage(atEnd: true)
        XCTAssertEqual(afterPDF.template, .grid, "PDF 页之后自动加页仍应使用笔记本默认模板")
        XCTAssertEqual(afterPDF.paperFormat, format)
        model.saveNow()

        // 重开验证默认模板与格式持久化，且回到最后打开的自动新增页。
        let reloaded = EditorModel(notebook: notebook, store: store)
        let persisted = try XCTUnwrap(reloaded.pages.first { $0.id == afterPDF.id })
        XCTAssertEqual(persisted.template, .grid)
        XCTAssertEqual(persisted.paperFormat, format)
        XCTAssertEqual(reloaded.currentPageID, afterPDF.id)
        XCTAssertEqual(reloaded.document.lastOpenedPageID, afterPDF.id)
    }

    func testAddDefaultPageAtEndIgnoresCurrentPagePosition() throws {
        let format = PaperFormat(size: .a4, color: .white)
        let (_, model, _) = makeModel(paper: .dotted, format: format)
        let firstPage = try XCTUnwrap(model.pages.first)
        let page2 = model.addPage(after: firstPage.id, template: .lined)
        model.setCurrentPage(firstPage.id)

        let appended = model.addDefaultPage(atEnd: true)
        XCTAssertEqual(model.pages.last?.id, appended.id)
        XCTAssertEqual(appended.template, .dotted)
        XCTAssertEqual(appended.paperFormat, format)
        XCTAssertNotEqual(page2.id, appended.id)
    }

    // MARK: - 清除页面笔迹

    func testClearPageInkPersistsAndLeavesOtherPagesUntouched() throws {
        let (notebook, model, store) = makeModel(paper: .lined, format: PaperFormat())
        let firstPage = try XCTUnwrap(model.pages.first)
        let secondPage = model.addDefaultPage()

        let firstDrawing = PKDrawing(strokes: [makeStroke()])
        let secondDrawing = PKDrawing(strokes: [makeStroke()])
        model.updateDrawing(firstDrawing, pageID: firstPage.id)
        model.updateDrawing(secondDrawing, pageID: secondPage.id)
        model.saveNow()
        XCTAssertFalse(model.drawing(for: firstPage.id).bounds.isEmpty)

        model.clearPageInk(firstPage.id)
        XCTAssertTrue(model.drawing(for: firstPage.id).bounds.isEmpty)
        XCTAssertFalse(model.drawing(for: secondPage.id).bounds.isEmpty,
                       "清除一页不应影响其他页面笔迹")
        model.saveNow()

        let reloaded = EditorModel(notebook: notebook, store: store)
        XCTAssertTrue(reloaded.drawing(for: firstPage.id).bounds.isEmpty,
                      "清除后的空笔迹应持久化")
        XCTAssertFalse(reloaded.drawing(for: secondPage.id).bounds.isEmpty)
    }

    // MARK: - 阈值常量

    func testPullToAddPageMetricsAreStable() {
        XCTAssertEqual(PullToAddPageMetrics.threshold, 84)
        XCTAssertEqual(PullToAddPageMetrics.revealOverscroll, 12)
        XCTAssertEqual(PullToAddPageMetrics.cooldown, 0.6)
    }
}
