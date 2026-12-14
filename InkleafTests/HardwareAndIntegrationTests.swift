import XCTest
import PDFKit
import PencilKit
import UIKit
@testable import Inkleaf

/// 跨特性集成与硬件交互逻辑测试：#47 #76 #80 #99。
final class HardwareAndIntegrationTests: XCTestCase {
    private var tempRoot: URL!
    private var notebook: Notebook!
    private var store: NotebookStore!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        notebook = Notebook(name: "硬件集成测试", cover: .forest, paper: .lined)
        store = NotebookStore(
            directory: tempRoot.appendingPathComponent("\(notebook.id.uuidString).inkleaf")
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
        tempRoot = nil
        notebook = nil
        store = nil
    }

    // MARK: - 工具

    private func makeModel() -> EditorModel {
        EditorModel(notebook: notebook, store: store)
    }

    private func makeDefaultsSuite() -> (name: String, defaults: UserDefaults) {
        let name = "HardwareAndIntegrationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (name, defaults)
    }

    private func inkDrawing(color: UIColor, width: CGFloat = 30) -> PKDrawing {
        let start = CGPoint(x: 50, y: 354)
        let end = CGPoint(x: 450, y: 354)
        let points = stride(from: 0.0, through: 1.0, by: 0.05).map { fraction -> PKStrokePoint in
            PKStrokePoint(
                location: CGPoint(
                    x: start.x + (end.x - start.x) * CGFloat(fraction),
                    y: start.y
                ),
                timeOffset: fraction,
                size: CGSize(width: width, height: width),
                opacity: 1,
                force: 1,
                azimuth: 0,
                altitude: .pi / 2
            )
        }
        return PKDrawing(strokes: [
            PKStroke(
                ink: PKInk(.pen, color: color),
                path: PKStrokePath(controlPoints: points, creationDate: Date())
            )
        ])
    }

    private func writePDF(fillColor: UIColor, size: CGSize, name: String) throws -> URL {
        let bounds = CGRect(origin: .zero, size: size)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        let data = renderer.pdfData { context in
            context.beginPage(withBounds: bounds, pageInfo: [:])
            let cg = context.cgContext
            cg.setFillColor(fillColor.cgColor)
            cg.fill(bounds)
        }
        let url = tempRoot.appendingPathComponent("\(name).pdf")
        try data.write(to: url, options: .atomic)
        return url
    }

    /// 3 页、两级目录的真实 PDF（PDFKit 写盘会丢失内部 GoTo 页引用，故直接写 PDF 结构）。
    private func writeOutlinePDF(name: String = "horizontal-outline") throws -> URL {
        func content(_ color: String, _ label: String) -> String {
            "\(color) rg 20 20 260 60 re f BT /F1 18 Tf 20 100 Td (\(label)) Tj ET"
        }
        let page1 = content("1 0 0", "Page 1")
        let page2 = content("0 0.7 0", "Page 2")
        let page3 = content("0 0 1", "Page 3")
        let objects: [String] = [
            "<< /Type /Catalog /Pages 2 0 R /Outlines 10 0 R /PageMode /UseOutlines >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] /Contents 6 0 R "
                + "/Resources << /Font << /F1 9 0 R >> >> >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] /Contents 7 0 R "
                + "/Resources << /Font << /F1 9 0 R >> >> >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] /Contents 8 0 R "
                + "/Resources << /Font << /F1 9 0 R >> >> >>",
            "<< /Length \(page1.utf8.count) >>\nstream\n\(page1)\nendstream",
            "<< /Length \(page2.utf8.count) >>\nstream\n\(page2)\nendstream",
            "<< /Length \(page3.utf8.count) >>\nstream\n\(page3)\nendstream",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            "<< /Type /Outlines /First 11 0 R /Last 14 0 R /Count 2 >>",
            "<< /Title (Chapter 1) /Parent 10 0 R /Next 14 0 R /First 15 0 R /Last 15 0 R "
                + "/Count 1 /Dest [4 0 R /Fit] >>",
            "<< /Type /Annot /Subtype /Link /Rect [20 240 140 276] /Border [0 0 0] "
                + "/Dest [5 0 R /Fit] >>",
            "<< /Type /Annot /Subtype /Link /Rect [20 180 140 216] /Border [0 0 0] "
                + "/A << /S /URI /URI (https://example.com/inkleaf) >> >>",
            "<< /Title (Chapter 2) /Parent 10 0 R /Prev 11 0 R /Dest [5 0 R /Fit] >>",
            "<< /Title (Section 1.1) /Parent 11 0 R /Dest [5 0 R /Fit] >>"
        ]

        var bytes = Data("%PDF-1.4\n%\u{00E2}\u{00E3}\u{00CF}\u{00D3}\n".data(using: .isoLatin1)!)
        var offsets: [Int] = [0]
        for (index, object) in objects.enumerated() {
            offsets.append(bytes.count)
            bytes.append("\(index + 1) 0 obj\n\(object)\nendobj\n".data(using: .isoLatin1)!)
        }
        let xrefOffset = bytes.count
        var trailer = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets.dropFirst() {
            trailer += String(format: "%010d 00000 n \n", offset)
        }
        trailer += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\n"
        trailer += "startxref\n\(xrefOffset)\n%%EOF\n"
        bytes.append(trailer.data(using: .isoLatin1)!)

        let url = tempRoot.appendingPathComponent("\(name).pdf")
        try bytes.write(to: url, options: .atomic)
        return url
    }

    private func makePDFBackedModel(from url: URL) throws -> EditorModel {
        let pdfDocument = try XCTUnwrap(PDFDocument(url: url))
        let assetID = UUID()
        let pages = PDFImporter.makePages(from: pdfDocument, assetID: assetID)
        try store.savePDF(from: url, assetID: assetID)
        try store.save(NotebookDocument(id: notebook.id, name: notebook.name, pages: pages))
        return makeModel()
    }

    /// 读取图片某点的 RGB（0...1）。PNG 解码后 scale 为 1，point 即像素坐标。
    private func pixelColor(in image: UIImage, at point: CGPoint) -> (red: CGFloat, green: CGFloat, blue: CGFloat)? {
        guard let cg = image.cgImage else { return nil }
        let scaleX = CGFloat(cg.width) / max(1, image.size.width)
        let scaleY = CGFloat(cg.height) / max(1, image.size.height)
        let x = min(max(0, Int(point.x * scaleX)), cg.width - 1)
        let y = min(max(0, Int(point.y * scaleY)), cg.height - 1)
        guard let crop = cg.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else {
            return nil
        }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (CGFloat(pixel[0]) / 255, CGFloat(pixel[1]) / 255, CGFloat(pixel[2]) / 255)
    }

    func testCorruptedNotebookJSONKeepsFallbackAndReportsError() throws {
        let store = NotebookStore(directory: tempRoot.appendingPathComponent("corrupted.inkleaf"))
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("{ 这不是有效的笔记本数据".utf8)
            .write(to: store.directory.appendingPathComponent("notebook.json"), options: .atomic)
        let corruptedNotebook = Notebook(name: "损坏", cover: .forest, paper: .lined)
        let model = EditorModel(notebook: corruptedNotebook, store: store)
        XCTAssertNotNil(model.lastError)
        XCTAssertEqual(model.pages.count, 1)
        XCTAssertEqual(model.currentPageID, model.pages.first?.id)

        // 画布挂载会触发一次自动保存；加载错误不能被保存成功清掉。
        model.saveNow()
        XCTAssertNotNil(model.lastError, "自动保存后仍应保留无法打开提示")
    }

    // MARK: - #47 工具切换与 Pencil 双击

    func testDrawingToolEraserAndPreviousPenRoundTrip() {
        let suite = makeDefaultsSuite()
        defer { suite.defaults.removePersistentDomain(forName: suite.name) }
        let tools = DrawingToolState(defaults: suite.defaults)

        tools.select(.marker)
        tools.select(.pencil)
        XCTAssertEqual(tools.mode, .ink)
        XCTAssertEqual(tools.kind, .pencil)

        tools.select(.eraser)
        XCTAssertEqual(tools.mode, .eraser)
        XCTAssertEqual(tools.kind, .pencil, "切到橡皮擦时不应丢失当前笔")

        tools.toggleEraser()
        XCTAssertEqual(tools.mode, .ink, "再次切换应回到进入橡皮擦前的模式")
        XCTAssertEqual(tools.kind, .pencil)

        tools.selectPreviousPen()
        XCTAssertEqual(tools.kind, .marker, "第一次切回应回到上一支笔")
        tools.selectPreviousPen()
        XCTAssertEqual(tools.kind, .pencil, "再次切回应在最近两支笔之间往返")

        tools.select(.eraser)
        tools.selectPreviousPen()
        XCTAssertEqual(tools.mode, .ink, "从橡皮擦切回应回到书写模式")
        XCTAssertEqual(tools.kind, .pencil)
    }

    func testPencilDoubleTapSettingPersists() {
        let suite = makeDefaultsSuite()
        defer { suite.defaults.removePersistentDomain(forName: suite.name) }
        let settings = AppSettings(defaults: suite.defaults)

        XCTAssertEqual(settings.pencilDoubleTap, .system, "未自行设置时应遵循 iPad 的双击动作")

        settings.pencilDoubleTap = .toggleLastTool
        XCTAssertEqual(suite.defaults.string(forKey: "settings.pencilDoubleTap"),
                       PencilDoubleTapAction.toggleLastTool.rawValue)
        XCTAssertEqual(AppSettings(defaults: suite.defaults).pencilDoubleTap, .toggleLastTool,
                       "重建设置实例后双击动作应保留")

        settings.pencilDoubleTap = .showPalette
        let reloaded = AppSettings(defaults: suite.defaults)
        XCTAssertEqual(reloaded.pencilDoubleTap, .showPalette)
        XCTAssertEqual(reloaded.pencilDoubleTap.title, "显示调色板")
    }

    // MARK: - #76 / #80 普通页 + PDF 页混合导出

    func testMixedPaperAndPDFPagesExportWithCorrectSizesAndContent() throws {
        let model = makeModel()
        let paperPage = model.pages[0]
        let redInk = inkDrawing(color: .red)
        model.updateDrawing(redInk, pageID: paperPage.id)

        let pdfURL = try writePDF(
            fillColor: UIColor(red: 0.1, green: 0.75, blue: 0.25, alpha: 1),
            size: CGSize(width: 400, height: 300),
            name: "green-landscape"
        )
        let inserted = try model.insertPDFPages(
            from: pdfURL,
            pageIndices: [0],
            after: paperPage.id
        )
        XCTAssertEqual(inserted.count, 1)
        XCTAssertEqual(model.pages.count, 2)
        let pdfPage = model.pages[1]
        XCTAssertEqual(pdfPage.pdfSource?.aspectRatio ?? 0, 4.0 / 3.0, accuracy: 0.001)

        let exportItems = model.pages.map { page in
            (page: page, drawing: model.drawing(for: page.id), elements: page.elements)
        }
        let data = PageExporter.pdfData(
            pages: exportItems,
            imageURL: { _ in nil },
            width: 500,
            pdfURL: { model.pdfURL(assetID: $0) }
        )
        let document = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(document.pageCount, 2, "混合笔记本导出的 PDF 应包含普通页与插入的 PDF 页")

        let paperBounds = try XCTUnwrap(document.page(at: 0)).bounds(for: .mediaBox)
        XCTAssertEqual(paperBounds.width, 500, accuracy: 1)
        XCTAssertEqual(paperBounds.height, 500 / PaperSize.a4.aspectRatio, accuracy: 1,
                       "普通页应保持 A4 宽高比")

        let pdfBounds = try XCTUnwrap(document.page(at: 1)).bounds(for: .mediaBox)
        XCTAssertEqual(pdfBounds.width, 500, accuracy: 1)
        XCTAssertEqual(pdfBounds.height, 375, accuracy: 1,
                       "插入的横版 PDF 页应保持 400:300 比例")
        XCTAssertGreaterThan(pdfBounds.width, pdfBounds.height)

        // PDF 导出的第 2 页应包含插入 PDF 的绿色背景。
        let pdfRaster = try XCTUnwrap(PDFPageRenderer.render(
            page: try XCTUnwrap(document.page(at: 1)),
            size: CGSize(width: 500, height: 375),
            scale: 1
        ))
        let pdfCenter = try XCTUnwrap(pixelColor(
            in: pdfRaster,
            at: CGPoint(x: 250, y: 187)
        ))
        XCTAssertGreaterThan(pdfCenter.green, 0.5)
        XCTAssertGreaterThan(pdfCenter.green, pdfCenter.red)
        XCTAssertGreaterThan(pdfCenter.green, pdfCenter.blue)

        // PDF 导出的第 1 页应包含普通页上的红色笔迹。
        let paperRaster = try XCTUnwrap(PDFPageRenderer.render(
            page: try XCTUnwrap(document.page(at: 0)),
            size: CGSize(width: 500, height: 500 / PaperSize.a4.aspectRatio),
            scale: 1
        ))
        let paperCenter = try XCTUnwrap(pixelColor(
            in: paperRaster,
            at: CGPoint(x: 250, y: 354)
        ))
        XCTAssertGreaterThan(paperCenter.red, 0.5, "普通页的红色笔迹应进入 PDF 导出")
        XCTAssertGreaterThan(paperCenter.red, paperCenter.green)

        // 单页 PNG 导出：PDF 页应保持横版比例且带绿色背景。
        let png = try XCTUnwrap(PageExporter.pngData(
            page: pdfPage,
            drawing: PKDrawing(),
            elements: [],
            imageURL: { _ in nil },
            width: 500,
            pdfURL: { model.pdfURL(assetID: $0) }
        ))
        let image = try XCTUnwrap(UIImage(data: png))
        XCTAssertEqual(image.size.width / image.size.height, 4.0 / 3.0, accuracy: 0.01)
        let pngCenter = try XCTUnwrap(pixelColor(
            in: image,
            at: CGPoint(x: image.size.width / 2, y: image.size.height / 2)
        ))
        XCTAssertGreaterThan(pngCenter.green, 0.5)
        XCTAssertGreaterThan(pngCenter.green, pngCenter.red)
        XCTAssertGreaterThan(pngCenter.green, pngCenter.blue)
    }

    // MARK: - #99 横向翻页 PDF 指标与目录跳转

    func testHorizontalPagingPDFMetricsAndOutlineJumpTargets() throws {
        let pdfURL = try writeOutlinePDF()
        let model = try makePDFBackedModel(from: pdfURL)
        XCTAssertEqual(model.pages.count, 3)

        // 横向整页翻页时，EditorView 以 (视口尺寸 - 40) 为上限按 PDF 比例缩放。
        let viewport = CGSize(width: 834, height: 1100)
        for page in model.pages {
            let source = try XCTUnwrap(page.pdfSource)
            XCTAssertEqual(source.aspectRatio, 300.0 / 400.0, accuracy: 0.001)
            let width = min(viewport.width - 40, (viewport.height - 40) * source.aspectRatio)
            let height = page.height(forWidth: width)
            XCTAssertLessThanOrEqual(width, viewport.width - 40 + 0.5)
            XCTAssertLessThanOrEqual(height, viewport.height - 40 + 0.5)
            XCTAssertEqual(width / height, source.aspectRatio, accuracy: 0.001,
                           "横向模式下 PDF 页应完整落在视口内且保持原始比例")
        }

        let entries = model.pdfOutlineEntries()
        XCTAssertEqual(entries.map(\.title), ["Chapter 1", "Section 1.1", "Chapter 2"])
        XCTAssertEqual(entries.map(\.pageNumber), [2, 3, 3])
        let firstTarget = entries[0].pageID
        let lastTarget = entries[2].pageID
        model.setCurrentPage(firstTarget)
        XCTAssertEqual(model.currentPageID, firstTarget)
        model.setCurrentPage(lastTarget)
        XCTAssertEqual(model.currentPageID, lastTarget)

        // 插入普通页后，目录仍按原 PDF 页映射，页码随页面位置更新。
        _ = model.addPage(after: model.pages[0].id, template: .lined)
        let afterInsert = model.pdfOutlineEntries()
        XCTAssertEqual(afterInsert.map(\.pageID), entries.map(\.pageID),
                       "插页后目录仍应跳到同一 PDF 页对应的笔记页")
        XCTAssertEqual(afterInsert.map(\.pageNumber), [3, 4, 4])
        model.setCurrentPage(try XCTUnwrap(afterInsert.last).pageID)
        XCTAssertEqual(model.currentPageID, lastTarget)
    }
}
