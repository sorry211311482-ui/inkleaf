import XCTest
import PencilKit
import UIKit
@testable import Inkleaf

/// #127 / #128：页面边栏批量操作与书架 PDF 首页封面。
final class SidebarBatchAndPDFCoverTests: XCTestCase {
    private var tempDirectory: URL!
    private var createdNotebookIDs: [UUID] = []

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for id in createdNotebookIDs {
            LibraryCoverSnapshotCache.shared.invalidate(notebookID: id)
            try? NotebookStore(notebookID: id).delete()
        }
        createdNotebookIDs.removeAll()
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    private func makeLibraryModel() -> LibraryModel {
        LibraryModel(store: LibraryStore(fileURL: tempDirectory.appendingPathComponent("library.json")))
    }

    private func makeEditorModel(pageCount: Int) throws -> EditorModel {
        let notebook = Notebook(name: "批量测试", cover: .forest, paper: .grid)
        let store = NotebookStore(
            directory: tempDirectory.appendingPathComponent("\(notebook.id.uuidString).inkleaf")
        )
        let pages = (0..<pageCount).map { _ in
            Page(template: .grid, paperFormat: notebook.paperFormat)
        }
        let document = NotebookDocument(id: notebook.id, name: notebook.name, pages: pages)
        try store.save(document)
        return EditorModel(notebook: notebook, store: store)
    }

    // MARK: - PDF 首页封面

    func testPDFFirstPageCoverIsDetectedAndRendersNonEmptyImage() throws {
        let library = makeLibraryModel()
        let pdfURL = tempDirectory.appendingPathComponent("封面测试.pdf")
        try PerformanceFixture.makePDFData(pageCount: 2).write(to: pdfURL, options: .atomic)

        let notebook = try XCTUnwrap(library.importPDF(from: pdfURL))
        createdNotebookIDs.append(notebook.id)

        let snapshot = try XCTUnwrap(
            LibraryCoverSnapshotCache.shared.snapshot(for: notebook.id),
            "应从磁盘读到笔记本首页信息"
        )
        let source = try XCTUnwrap(snapshot.page.pdfSource, "PDF 笔记本首页应带有 pdfSource")
        XCTAssertEqual(source.pageIndex, 0, "书架封面应使用 PDF 第 1 页")
        XCTAssertGreaterThan(source.pageWidth, 0)
        XCTAssertGreaterThan(source.pageHeight, 0)

        let size = CGSize(width: 240, height: 320)
        let image = try XCTUnwrap(
            LibraryCoverRenderer.render(
                snapshot: snapshot,
                notebookID: notebook.id,
                size: size,
                scale: 2
            ),
            "PDF 首页封面应渲染出非空图片，而不是灰色空白"
        )
        XCTAssertEqual(image.size.width, size.width, accuracy: 0.5)
        XCTAssertEqual(image.size.height, size.height, accuracy: 0.5)
        let cgImage = try XCTUnwrap(image.cgImage)
        XCTAssertGreaterThan(cgImage.width, 0)
        XCTAssertGreaterThan(cgImage.height, 0)

        // The fixture includes dark text and colored artwork on white paper.
        let histogramSample = try XCTUnwrap(CGContext(
            data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 40,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        histogramSample.draw(cgImage, in: CGRect(x: 0, y: 0, width: 40, height: 40))
        let pixels = try XCTUnwrap(histogramSample.data).assumingMemoryBound(to: UInt8.self)
        let sample = UnsafeBufferPointer(start: pixels, count: 40 * 40)
        XCTAssertLessThan(try XCTUnwrap(sample.min()), 170)
        XCTAssertGreaterThan(try XCTUnwrap(sample.max()), 245)

        let points = [CGPoint(x: 100, y: 100), CGPoint(x: 400, y: 100)].enumerated().map { index, location in
            PKStrokePoint(location: location, timeOffset: Double(index) * 0.1,
                          size: CGSize(width: 16, height: 16), opacity: 1,
                          force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: .red),
                              path: PKStrokePath(controlPoints: points, creationDate: Date()))
        let store = NotebookStore(notebookID: notebook.id)
        try store.saveDrawing(PKDrawing(strokes: [stroke]), pageID: snapshot.page.id)

        let annotatedSnapshot = try XCTUnwrap(LibraryCoverSnapshotCache.shared.snapshot(for: notebook.id))
        XCTAssertEqual(annotatedSnapshot.drawing?.strokes.count, 1)
        let annotatedCover = try XCTUnwrap(LibraryCoverRenderer.render(
            snapshot: annotatedSnapshot, notebookID: notebook.id, size: size, scale: 2
        ))
        XCTAssertNotEqual(try XCTUnwrap(annotatedCover.pngData()), try XCTUnwrap(image.pngData()))
    }

    // MARK: - 多选批量旋转 / 删除

    func testBatchRotationOnlyRotatesSelectedPages() throws {
        let model = try makeEditorModel(pageCount: 3)
        let pages = model.pages.map(\.id)

        SidebarBatchActions.rotate([pages[0], pages[1]], in: model, clockwise: true)

        XCTAssertEqual(model.pages.map(\.rotationDegrees), [90, 90, 0],
                       "只应旋转勾选的前两页")

        SidebarBatchActions.rotate([pages[2]], in: model, clockwise: false)

        XCTAssertEqual(model.pages.map(\.rotationDegrees), [90, 90, 270],
                       "逆时针旋转应累加到 270°")
    }

    func testBatchDeleteNeverEmptiesNotebook() throws {
        let model = try makeEditorModel(pageCount: 3)
        let all = Set(model.pages.map(\.id))

        XCTAssertEqual(SidebarBatchActions.delete(all, in: model), 0,
                       "全选整本笔记本时应拒绝删除，至少保留 1 页")
        XCTAssertEqual(model.pages.count, 3)

        let selected = Set(model.pages.prefix(2).map(\.id))
        XCTAssertEqual(SidebarBatchActions.delete(selected, in: model), 2)
        XCTAssertEqual(model.pages.count, 1, "删除所选页面后应剩 1 页")

        XCTAssertEqual(SidebarBatchActions.delete(Set(model.pages.map(\.id)), in: model), 0)
        XCTAssertEqual(model.pages.count, 1, "文档始终至少有 1 页")
    }
}
