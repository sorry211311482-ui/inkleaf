import XCTest
import PDFKit
import PencilKit
import UIKit
@testable import Inkleaf

/// PDF 核心能力测试：#76 #77 #78 #79 #106。
final class PDFCoreTests: XCTestCase {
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

    // MARK: - 工具

    private func makeStore() -> LibraryStore {
        LibraryStore(fileURL: tempDirectory.appendingPathComponent("library.json"))
    }

    private func makeModel() -> LibraryModel {
        LibraryModel(store: makeStore())
    }

    private func writePDF(
        pageCount: Int,
        size: CGSize = CGSize(width: 420, height: 595),
        name: String,
        draw: ((CGContext, Int, CGSize) -> Void)? = nil
    ) throws -> URL {
        let data = makePDFData(pageCount: pageCount, size: size, draw: draw)
        let url = tempDirectory.appendingPathComponent("\(name).pdf")
        try data.write(to: url, options: .atomic)
        return url
    }

    private func makePDFData(
        pageCount: Int,
        size: CGSize,
        draw: ((CGContext, Int, CGSize) -> Void)? = nil
    ) -> Data {
        let bounds = CGRect(origin: .zero, size: size)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        return renderer.pdfData { context in
            for index in 0..<pageCount {
                autoreleasepool {
                    context.beginPage()
                    let cg = context.cgContext
                    cg.setFillColor(UIColor.white.cgColor)
                    cg.fill(bounds)
                    if let draw {
                        draw(cg, index, size)
                    } else {
                        cg.setFillColor(UIColor(red: 0.10, green: 0.40, blue: 0.85, alpha: 1).cgColor)
                        cg.fill(CGRect(x: 30, y: 30, width: 160, height: 80))
                        UIGraphicsPushContext(cg)
                        ("Page \(index + 1) vector 0123456789" as NSString).draw(
                            at: CGPoint(x: 32, y: 128),
                            withAttributes: [
                                .font: UIFont.systemFont(ofSize: 10),
                                .foregroundColor: UIColor.black
                            ]
                        )
                        UIGraphicsPopContext()
                    }
                }
            }
        }
    }

    private func loadDocument(for notebook: Notebook) throws -> NotebookDocument {
        let store = NotebookStore(notebookID: notebook.id)
        let data = try Data(contentsOf: store.directory.appendingPathComponent("notebook.json"))
        return try JSONDecoder.library.decode(NotebookDocument.self, from: data)
    }

    private func annotationDrawing() -> PKDrawing {
        func stroke(from start: CGPoint, to end: CGPoint, ink: PKInk, width: CGFloat) -> PKStroke {
            let points = stride(from: 0.0, through: 1.0, by: 0.1).map { fraction -> PKStrokePoint in
                PKStrokePoint(
                    location: CGPoint(
                        x: start.x + (end.x - start.x) * CGFloat(fraction),
                        y: start.y + (end.y - start.y) * CGFloat(fraction)
                    ),
                    timeOffset: fraction,
                    size: CGSize(width: width, height: width),
                    opacity: 1,
                    force: 0.8,
                    azimuth: 0,
                    altitude: .pi / 2
                )
            }
            return PKStroke(ink: ink, path: PKStrokePath(controlPoints: points, creationDate: Date()))
        }

        return PKDrawing(strokes: [
            stroke(from: CGPoint(x: 60, y: 300), to: CGPoint(x: 540, y: 300),
                   ink: PKInk(.pen, color: .red), width: 10),
            stroke(from: CGPoint(x: 60, y: 360), to: CGPoint(x: 540, y: 360),
                   ink: PKInk(.marker, color: .yellow), width: 26)
        ])
    }

    private struct ColorCounts {
        var blue = 0
        var red = 0
        var yellow = 0
    }

    private func colorCounts(in image: UIImage) -> ColorCounts {
        guard let cg = image.cgImage else { return ColorCounts() }
        let width = cg.width
        let height = cg.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return ColorCounts() }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))

        var counts = ColorCounts()
        for offset in stride(from: 0, to: buffer.count, by: 4) {
            let red = Int(buffer[offset])
            let green = Int(buffer[offset + 1])
            let blue = Int(buffer[offset + 2])
            if blue > 140, blue > red + 50, blue > green + 20 {
                counts.blue += 1
            }
            if red > 170, red > green + 60, red > blue + 60 {
                counts.red += 1
            }
            if red > 180, green > 170, blue < 200, abs(red - green) < 70 {
                counts.yellow += 1
            }
        }
        return counts
    }

    private func renderPDFPage(_ data: Data, size: CGSize) -> UIImage? {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider),
              let page = document.page(at: 1)
        else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { rendererContext in
            let context = rendererContext.cgContext
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
            context.concatenate(
                page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size),
                                         rotate: 0, preserveAspectRatio: true)
            )
            context.drawPDFPage(page)
        }
    }

    private func edgeEnergy(in image: UIImage) -> Double {
        guard let cg = image.cgImage else { return 0 }
        let width = cg.width
        let height = cg.height
        guard width > 2, height > 2 else { return 0 }
        var buffer = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return 0 }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))

        var total = 0.0
        for y in 1..<(height - 1) {
            let row = y * width
            for x in 1..<(width - 1) {
                let horizontal = Double(buffer[row + x + 1]) - Double(buffer[row + x - 1])
                let vertical = Double(buffer[row + width + x]) - Double(buffer[row - width + x])
                total += horizontal * horizontal + vertical * vertical
            }
        }
        return total / Double(width * height)
    }

    private func stretch(_ image: UIImage, to targetSize: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: targetSize, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: targetSize))
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    // MARK: - #76 导入 PDF 生成新笔记本

    func testImportPDFCreatesNotebookWithMatchingPagesAndRatio() throws {
        let pdfURL = try writePDF(pageCount: 5, name: "五页讲义")
        let originalData = try Data(contentsOf: pdfURL)
        let model = makeModel()

        let notebook = try XCTUnwrap(model.importPDF(from: pdfURL))
        createdNotebookIDs.append(notebook.id)

        XCTAssertEqual(notebook.name, "五页讲义")
        XCTAssertEqual(notebook.pageCount, 5)
        XCTAssertEqual(model.notebooks.first?.id, notebook.id)

        let document = try loadDocument(for: notebook)
        XCTAssertEqual(document.pages.count, 5)
        let sources = try document.pages.map { try XCTUnwrap($0.pdfSource) }
        XCTAssertEqual(Set(sources.map(\.assetID)).count, 1, "同一本 PDF 应共用一份资源")
        let assetID = try XCTUnwrap(sources.first?.assetID)
        XCTAssertEqual(sources.map(\.pageIndex), Array(0..<5))

        let store = NotebookStore(notebookID: notebook.id)
        let pdfURLInNotebook = store.pdfURL(assetID: assetID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pdfURLInNotebook.path), "PDF 原件应保存到 assets/")
        XCTAssertEqual(try Data(contentsOf: pdfURLInNotebook), originalData, "导入不应修改原 PDF")

        for page in document.pages {
            XCTAssertEqual(page.pdfSource?.pageWidth ?? 0, 420, accuracy: 0.01)
            XCTAssertEqual(page.pdfSource?.pageHeight ?? 0, 595, accuracy: 0.01)
            XCTAssertEqual(page.height(forWidth: 600), 600 * 595 / 420, accuracy: 0.5,
                           "PDF 页应保持原文档宽高比")
        }
        XCTAssertEqual(document.pages[0].height(forWidth: 300), 425, accuracy: 0.5)
    }

    func testImportedPDFPersistsAcrossLibraryReload() throws {
        let pdfURL = try writePDF(pageCount: 3, name: "持久化")
        let store = makeStore()
        let model = LibraryModel(store: store)
        let notebook = try XCTUnwrap(model.importPDF(from: pdfURL))
        createdNotebookIDs.append(notebook.id)

        let reloaded = LibraryModel(store: store)

        XCTAssertEqual(reloaded.notebooks.count, 1)
        XCTAssertEqual(reloaded.notebooks[0].id, notebook.id)
        XCTAssertEqual(reloaded.notebooks[0].pageCount, 3)
        let document = try loadDocument(for: reloaded.notebooks[0])
        XCTAssertEqual(document.pages.compactMap(\.pdfSource).count, 3)
        XCTAssertEqual(document.pages.map { $0.pdfSource?.pageIndex }, [0, 1, 2])
    }

    func testInvalidPDFFailsGracefully() throws {
        let url = tempDirectory.appendingPathComponent("broken.pdf")
        try Data("这 不是 PDF".utf8).write(to: url)
        let model = makeModel()

        XCTAssertNil(model.importPDF(from: url))
        XCTAssertTrue(model.notebooks.isEmpty, "失败时不应留下半成品笔记本")
        XCTAssertNotNil(model.lastError)
    }

    func testLegacyPageWithoutPDFSourceStillDecodes() throws {
        let json = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "template": "lined",
          "createdAt": "2026-01-01T00:00:00Z",
          "modifiedAt": "2026-01-01T00:00:00Z"
        }
        """
        let page = try JSONDecoder.library.decode(Page.self, from: Data(json.utf8))
        XCTAssertNil(page.pdfSource)
        XCTAssertEqual(page.height(forWidth: 210), 297, accuracy: 0.5)
    }

    // MARK: - #77 共享 / 打开 PDF

    func testInfoPlistDeclaresPDFDocumentType() throws {
        let types = try XCTUnwrap(
            Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]],
            "Info.plist 应声明 CFBundleDocumentTypes"
        )
        let pdfType = try XCTUnwrap(types.first { type in
            ((type["LSItemContentTypes"] as? [String]) ?? []).contains("com.adobe.pdf")
        }, "应支持 com.adobe.pdf")
        XCTAssertEqual(pdfType["CFBundleTypeName"] as? String, "PDF Document")
        XCTAssertEqual(pdfType["CFBundleTypeRole"] as? String, "Viewer")
        XCTAssertEqual(pdfType["LSHandlerRank"] as? String, "Alternate")
    }

    func testExternalSharedPDFURLRoutesToPDFImport() throws {
        // 模拟系统通过 onOpenURL / 文件选择器传入的临时 PDF。
        let pdfURL = try writePDF(pageCount: 2, name: "共享文档")
        let model = makeModel()

        let notebook = try XCTUnwrap(model.importNotebook(from: pdfURL))

        createdNotebookIDs.append(notebook.id)
        XCTAssertEqual(notebook.name, "共享文档")
        XCTAssertEqual(notebook.pageCount, 2)
        XCTAssertEqual(model.notebooks.first?.id, notebook.id)
        let document = try loadDocument(for: notebook)
        XCTAssertEqual(document.pages.compactMap(\.pdfSource).count, 2)
    }

    // MARK: - #78 PDF 批注与导出

    func testAnnotationsOnPDFPersistAndExportBothLayers() throws {
        let pdfURL = try writePDF(pageCount: 1, name: "批注页") { cg, _, _ in
            cg.setFillColor(UIColor(red: 0, green: 0.35, blue: 0.85, alpha: 1).cgColor)
            cg.fill(CGRect(x: 30, y: 30, width: 180, height: 90))
            UIGraphicsPushContext(cg)
            ("PDF 矢量文字" as NSString).draw(
                at: CGPoint(x: 30, y: 140),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 12),
                    .foregroundColor: UIColor.black
                ]
            )
            UIGraphicsPopContext()
        }
        let model = makeModel()
        let notebook = try XCTUnwrap(model.importPDF(from: pdfURL))
        createdNotebookIDs.append(notebook.id)
        let page = try XCTUnwrap(try loadDocument(for: notebook).pages.first)
        let source = try XCTUnwrap(page.pdfSource)
        let store = NotebookStore(notebookID: notebook.id)

        let drawing = annotationDrawing()
        try store.saveDrawing(drawing, pageID: page.id)

        // 重新打开：笔迹应从 pages/<id>.drawing 恢复。
        let reopenedStore = NotebookStore(notebookID: notebook.id)
        let reloadedDrawing = reopenedStore.loadDrawing(pageID: page.id)
        XCTAssertEqual(reloadedDrawing.strokes.count, 2, "钢笔与荧光笔笔迹都应持久化")
        XCTAssertEqual(reloadedDrawing.strokes.first?.ink.inkType, .pen)
        XCTAssertEqual(reloadedDrawing.strokes.last?.ink.inkType, .marker)

        // PNG：同时包含蓝色 PDF 背景与红/黄批注像素。
        let pngData = try XCTUnwrap(PageExporter.pngData(
            page: page,
            drawing: reloadedDrawing,
            elements: [],
            imageURL: { _ in nil },
            width: 600,
            pdfURL: { _ in store.pdfURL(assetID: source.assetID) }
        ))
        let pngCounts = colorCounts(in: try XCTUnwrap(UIImage(data: pngData)))
        XCTAssertGreaterThan(pngCounts.blue, 1000, "导出图片应包含 PDF 内容")
        XCTAssertGreaterThan(pngCounts.red, 200, "导出图片应包含钢笔批注")
        XCTAssertGreaterThan(pngCounts.yellow, 200, "导出图片应包含荧光笔批注")

        // PDF：渲染导出的 PDF 页面，同样应同时包含 PDF 背景与批注。
        let pdfData = PageExporter.pdfData(
            pages: [(page: page, drawing: reloadedDrawing, elements: [])],
            imageURL: { _ in nil },
            width: 600,
            pdfURL: { _ in store.pdfURL(assetID: source.assetID) }
        )
        let exportSize = CGSize(width: 600, height: page.height(forWidth: 600))
        let renderedExport = try XCTUnwrap(renderPDFPage(pdfData, size: exportSize))
        let pdfCounts = colorCounts(in: renderedExport)
        XCTAssertGreaterThan(pdfCounts.blue, 500, "导出 PDF 应保留 PDF 背景")
        XCTAssertGreaterThan(pdfCounts.red, 100, "导出 PDF 应保留钢笔批注")
        XCTAssertGreaterThan(pdfCounts.yellow, 100, "导出 PDF 应保留荧光笔批注")
    }

    // MARK: - #79 200 页 PDF 与缓存上限

    func testLargePDFImportAndBoundedCaches() throws {
        let pageCount = 200
        let pdfURL = try writePDF(pageCount: pageCount, name: "大型文档")
        let model = makeModel()

        let start = CFAbsoluteTimeGetCurrent()
        let notebook = try XCTUnwrap(model.importPDF(from: pdfURL))
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        createdNotebookIDs.append(notebook.id)
        print("INKLEAF_PDF import200Seconds=\(String(format: "%.3f", elapsed))")
        XCTAssertLessThan(elapsed, 20, "导入 200 页 PDF 不应超时（实际 \(elapsed) 秒）")

        XCTAssertEqual(notebook.pageCount, pageCount)
        let document = try loadDocument(for: notebook)
        XCTAssertEqual(document.pages.count, pageCount)
        XCTAssertEqual(document.pages.compactMap(\.pdfSource).count, pageCount)
        XCTAssertEqual(document.pages.last?.pdfSource?.pageIndex, pageCount - 1)

        let store = NotebookStore(notebookID: notebook.id)
        let assetID = try XCTUnwrap(document.pages.first?.pdfSource?.assetID)
        let url = store.pdfURL(assetID: assetID)

        // 缓存按需读取：命中 0/50/100/150/199，越界返回 nil。
        let cache = PDFDocumentCache(documentLimit: 4, thumbnailLimit: 16)
        for index in [0, 50, 100, 150, 199] {
            XCTAssertNotNil(cache.page(at: url, index: index), "第 \(index) 页应可读取")
        }
        XCTAssertNil(cache.page(at: url, index: pageCount), "越界页码不应崩溃")
        XCTAssertNil(cache.page(at: url, index: -1))
        XCTAssertEqual(cache.cachedDocumentCount, 1, "同一 URL 只解析一份 PDFDocument")

        // 文档 LRU 上限为 4。
        let smallPDF = try writePDF(pageCount: 1, name: "缓存样本")
        let smallData = try Data(contentsOf: smallPDF)
        for index in 0..<5 {
            let copy = tempDirectory.appendingPathComponent("cache-\(index).pdf")
            try smallData.write(to: copy)
            XCTAssertNotNil(cache.document(at: copy))
        }
        XCTAssertEqual(cache.cachedDocumentCount, 4, "PDFDocument 缓存应限制为 4 本")

        // 缩略图 LRU 上限为 16。
        for index in 0..<20 {
            XCTAssertNotNil(
                cache.thumbnail(for: url, pageIndex: index, size: CGSize(width: 80, height: 113)),
                "第 \(index) 页缩略图应生成"
            )
        }
        XCTAssertLessThanOrEqual(cache.cachedThumbnailCount, 16, "缩略图缓存应限制为 16 张")

        // EditorModel 只预读当前页 ±1，200 页不会一次性加载全部笔迹。
        let editor = EditorModel(notebook: notebook, store: store, loadDrawings: false)
        XCTAssertEqual(editor.pages.count, pageCount)
        XCTAssertLessThanOrEqual(editor.drawings.count, 3, "初始只应加载当前页及邻页")
        XCTAssertTrue(editor.pdfURL(assetID: assetID).lastPathComponent.hasSuffix(".pdf"))
    }

    // MARK: - #106 400% 矢量清晰度

    func testPDFBackgroundUsesVectorTiledLayerConfiguration() throws {
        let view = PDFPageView.TiledPDFView()
        let layer: CATiledLayer = view.vectorTiledLayer
        XCTAssertEqual(layer.levelsOfDetail, 4)
        XCTAssertEqual(layer.levelsOfDetailBias, 3)
        XCTAssertEqual(layer.tileSize, CGSize(width: 512, height: 512))
        XCTAssertFalse(view.isUserInteractionEnabled, "PDF 背景不应拦截 PencilKit 书写")
        XCTAssertTrue(view.isTiledOverlayHidden, "100% 默认浏览时应隐藏 CATiledLayer 避免翻页瓦片风暴")

        let pdfURL = try writePDF(pageCount: 1, name: "zoom-tile-check")
        view.configure(url: pdfURL, pageIndex: 0, zoom: 1.0, reportOpenTiming: false, extraRotation: 0)
        XCTAssertTrue(view.isTiledOverlayHidden, "zoom=1.0 时保持底图模式，隐藏瓦片叠加层")

        view.configure(url: pdfURL, pageIndex: 0, zoom: 2.0, reportOpenTiming: false, extraRotation: 0)
        XCTAssertFalse(view.isTiledOverlayHidden, "zoom=2.0 时应激活矢量瓦片叠加层")
    }

    func testVectorRenderAt400PercentIsSharperThanUpscaledBitmap() throws {
        let pageSize = CGSize(width: 420, height: 595)
        let pdfData = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize)).pdfData { context in
            context.beginPage()
            let cg = context.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(origin: .zero, size: pageSize))
            UIGraphicsPushContext(cg)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 6.5),
                .foregroundColor: UIColor.black
            ]
            for line in 0..<8 {
                ("Vector clarity line \(line) 0123456789 abcdef" as NSString).draw(
                    at: CGPoint(x: 30, y: CGFloat(40 + line * 12)),
                    withAttributes: attributes
                )
            }
            UIGraphicsPopContext()
            cg.setStrokeColor(UIColor.black.cgColor)
            cg.setLineWidth(0.75)
            cg.move(to: CGPoint(x: 30, y: 160))
            cg.addLine(to: CGPoint(x: 390, y: 160))
            cg.strokePath()
        }
        let document = try XCTUnwrap(PDFDocument(data: pdfData))
        let page = try XCTUnwrap(document.page(at: 0))

        let displaySize = CGSize(width: 600, height: 850)
        let vector400 = try XCTUnwrap(PDFPageRenderer.render(page: page, size: displaySize, scale: 4))
        let bitmap100 = try XCTUnwrap(PDFPageRenderer.render(page: page, size: displaySize, scale: 1))
        XCTAssertEqual(vector400.cgImage?.width, 2400)
        XCTAssertEqual(bitmap100.cgImage?.width, 600)

        let upscaled = stretch(bitmap100, to: CGSize(width: 2400, height: 3400))
        let vectorEnergy = edgeEnergy(in: vector400)
        let bitmapEnergy = edgeEnergy(in: upscaled)
        let ratio = bitmapEnergy > 0 ? vectorEnergy / bitmapEnergy : .greatestFiniteMagnitude
        print("INKLEAF_PDF sharpnessVector=\(String(format: "%.2f", vectorEnergy)) "
              + "upscaled=\(String(format: "%.2f", bitmapEnergy)) ratio=\(String(format: "%.2f", ratio))")

        XCTAssertGreaterThan(vectorEnergy, 0.01, "矢量渲染应有清晰的文字边缘")
        XCTAssertGreaterThan(ratio, 1.2, "400% 矢量重绘应明显比 100% 位图放大清晰（实际 \(ratio)x）")
    }
}
