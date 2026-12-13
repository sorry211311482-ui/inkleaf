import XCTest
import PDFKit
import PencilKit
import SwiftUI
import UIKit
@testable import Inkleaf

/// #82 PDF 文字选择与复制、#84 搜索文本框与 PDF 文字内容。
final class PDFTextAndSearchTests: XCTestCase {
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
        UIPasteboard.general.string = nil
    }

    // MARK: - 测试数据

    private func makeModel() -> LibraryModel {
        LibraryModel(store: LibraryStore(fileURL: tempDirectory.appendingPathComponent("library.json")))
    }

    private func makePDFData(
        pageCount: Int,
        size: CGSize = CGSize(width: 420, height: 595),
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
                        UIGraphicsPushContext(cg)
                        ("Inkleaf selectable PDF text on page \(index + 1)" as NSString).draw(
                            at: CGPoint(x: 40, y: 60),
                            withAttributes: [
                                .font: UIFont.systemFont(ofSize: 20, weight: .semibold),
                                .foregroundColor: UIColor.black
                            ]
                        )
                        let keyword = String(format: "UNIQUE_PDF_WORD_%03d", index + 1)
                        (keyword as NSString).draw(
                            at: CGPoint(x: 40, y: CGFloat(size.height - 70)),
                            withAttributes: [
                                .font: UIFont.monospacedSystemFont(ofSize: 16, weight: .bold),
                                .foregroundColor: UIColor(red: 0.12, green: 0.32, blue: 0.62, alpha: 1)
                            ]
                        )
                        UIGraphicsPopContext()
                    }
                }
            }
        }
    }

    private func writePDF(_ data: Data, name: String) throws -> URL {
        let url = tempDirectory.appendingPathComponent("\(name).pdf")
        try data.write(to: url, options: .atomic)
        return url
    }

    private func importNotebook(
        model: LibraryModel,
        pageCount: Int = 3,
        name: String,
        draw: ((CGContext, Int, CGSize) -> Void)? = nil
    ) throws -> (notebook: Notebook, document: NotebookDocument, store: NotebookStore) {
        let url = try writePDF(makePDFData(pageCount: pageCount, draw: draw), name: name)
        let notebook = try XCTUnwrap(model.importPDF(from: url))
        createdNotebookIDs.append(notebook.id)
        let store = NotebookStore(notebookID: notebook.id)
        let data = try Data(contentsOf: store.directory.appendingPathComponent("notebook.json"))
        let document = try JSONDecoder.library.decode(NotebookDocument.self, from: data)
        return (notebook, document, store)
    }

    private func loadDocument(for notebook: Notebook) throws -> NotebookDocument {
        let store = NotebookStore(notebookID: notebook.id)
        let data = try Data(contentsOf: store.directory.appendingPathComponent("notebook.json"))
        return try JSONDecoder.library.decode(NotebookDocument.self, from: data)
    }

    private func darkPixelCount(in image: UIImage, rect: CGRect) -> Int {
        guard let cg = image.cgImage else { return 0 }
        let width = cg.width
        let height = cg.height
        let scaleX = CGFloat(width) / image.size.width
        let scaleY = CGFloat(height) / image.size.height
        let pixelRect = CGRect(
            x: rect.minX * scaleX,
            y: rect.minY * scaleY,
            width: rect.width * scaleX,
            height: rect.height * scaleY
        ).integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard pixelRect.width > 1, pixelRect.height > 1,
              let crop = cg.cropping(to: pixelRect) else { return 0 }
        let bufferWidth = crop.width
        let bufferHeight = crop.height
        var buffer = [UInt8](repeating: 0, count: bufferWidth * bufferHeight * 4)
        guard let context = CGContext(
            data: &buffer,
            width: bufferWidth,
            height: bufferHeight,
            bitsPerComponent: 8,
            bytesPerRow: bufferWidth * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0 }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: bufferWidth, height: bufferHeight))
        var count = 0
        for offset in stride(from: 0, to: buffer.count, by: 4) {
            let brightness = 0.299 * Double(buffer[offset])
                + 0.587 * Double(buffer[offset + 1])
                + 0.114 * Double(buffer[offset + 2])
            if brightness < 140 { count += 1 }
        }
        return count
    }

    // MARK: - #82 坐标转换与选区

    func testPDFCoordinateConversionRoundTripsAndAlignsWithRenderer() throws {
        let data = makePDFData(pageCount: 1)
        let document = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(document.page(at: 0))
        let pageSize = CGSize(width: 600, height: 850)

        let word = try XCTUnwrap(document.findString("Inkleaf", withOptions: .caseInsensitive).first)
        XCTAssertTrue(word.pages.contains { $0 === page })
        let pdfRect = word.bounds(for: page)
        XCTAssertGreaterThan(pdfRect.width, 1)
        XCTAssertGreaterThan(pdfRect.height, 1)

        let viewRect = PDFTextSelectionView.pdfRectToViewRect(pdfRect, page: page, pageSize: pageSize)
        XCTAssertGreaterThan(viewRect.width, 1)
        XCTAssertGreaterThan(viewRect.height, 1)
        XCTAssertTrue(CGRect(origin: .zero, size: pageSize).insetBy(dx: -1, dy: -1).contains(viewRect),
                      "选区应落在页面范围内，实际 \(viewRect)")
        XCTAssertLessThan(viewRect.minY, pageSize.height * 0.25, "顶部文字应映射到视图上方")

        // 视图坐标 -> PDF 坐标往返。
        let topLeft = PDFTextSelectionView.viewPointToPDFPoint(
            CGPoint(x: viewRect.minX, y: viewRect.minY), page: page, pageSize: pageSize
        )
        let bottomRight = PDFTextSelectionView.viewPointToPDFPoint(
            CGPoint(x: viewRect.maxX, y: viewRect.maxY), page: page, pageSize: pageSize
        )
        XCTAssertEqual(topLeft.x, pdfRect.minX, accuracy: 0.5)
        XCTAssertEqual(topLeft.y, pdfRect.maxY, accuracy: 0.5)
        XCTAssertEqual(bottomRight.x, pdfRect.maxX, accuracy: 0.5)
        XCTAssertEqual(bottomRight.y, pdfRect.minY, accuracy: 0.5)

        // 坐标映射与 PDFPageRenderer.draw 对齐：选区裁剪图中应有深色文字像素。
        let rendered = try XCTUnwrap(PDFPageRenderer.render(page: page, size: pageSize, scale: 1))
        let inkPixels = darkPixelCount(in: rendered, rect: viewRect)
        XCTAssertGreaterThan(inkPixels, 10, "选区应覆盖渲染出的文字，实际深色像素 \(inkPixels)")

        // 选区之外的空白区域应没有文字。
        let blankRect = CGRect(x: pageSize.width - 60, y: 8, width: 40, height: 26)
        XCTAssertEqual(darkPixelCount(in: rendered, rect: blankRect), 0)
    }

    func testPerformanceFixtureKeywordIsSelectableUsingViewCoordinates() throws {
        let data = PerformanceFixture.makePDFData(pageCount: 1)
        let document = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(document.page(at: 0))
        let pageSize = CGSize(width: 780, height: 780 * 842 / 595)

        let keyword = try XCTUnwrap(document.findString("INKLEAF_PDF_PAGE_001", withOptions: []).first)
        let keywordRect = PDFTextSelectionView.pdfRectToViewRect(
            keyword.bounds(for: page), page: page, pageSize: pageSize
        )
        XCTAssertGreaterThan(keywordRect.width, 10)
        XCTAssertGreaterThan(keywordRect.height, 5)
        XCTAssertTrue(CGRect(origin: .zero, size: pageSize).contains(keywordRect))

        let start = PDFTextSelectionView.viewPointToPDFPoint(
            CGPoint(x: keywordRect.minX + 2, y: keywordRect.midY), page: page, pageSize: pageSize
        )
        let end = PDFTextSelectionView.viewPointToPDFPoint(
            CGPoint(x: keywordRect.maxX - 2, y: keywordRect.midY), page: page, pageSize: pageSize
        )
        let selection = try XCTUnwrap(page.selection(from: start, to: end))
        let text = try XCTUnwrap(selection.string)
        XCTAssertTrue(text.contains("INKLEAF_PDF_PAGE_001"), "实际选中：\(text)")

        // 同一映射下渲染出的页面，关键词矩形内应有文字像素。
        let rendered = try XCTUnwrap(PDFPageRenderer.render(page: page, size: pageSize, scale: 1))
        XCTAssertGreaterThan(darkPixelCount(in: rendered, rect: keywordRect), 10)
    }

    func testPDFSelectionFromPointsSelectsExpectedText() throws {        let data = makePDFData(pageCount: 1)
        let document = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(document.page(at: 0))
        let word = try XCTUnwrap(document.findString("Inkleaf", withOptions: .caseInsensitive).first)
        let bounds = word.bounds(for: page)

        let selection = try XCTUnwrap(page.selection(
            from: CGPoint(x: bounds.minX, y: bounds.midY),
            to: CGPoint(x: bounds.maxX, y: bounds.midY)
        ))
        let selected = try XCTUnwrap(selection.string)
        XCTAssertTrue(selected.contains("Inkleaf"), "拖动起点到终点应选中 Inkleaf，实际：\(selected)")

        // 单击选词也应命中同一段文字。
        let wordSelection = try XCTUnwrap(page.selectionForWord(
            at: CGPoint(x: bounds.midX, y: bounds.midY)
        ))
        let wordText = try XCTUnwrap(wordSelection.string)
        XCTAssertTrue(wordText.contains("Inkleaf"))

        // 复制到系统剪贴板后可原样读回。
        UIPasteboard.general.string = selection.string
        XCTAssertEqual(UIPasteboard.general.string, selected)
    }

    // MARK: - #84 索引与搜索

    func testIndexIncludesTextBoxAndPDFText() async throws {
        let model = makeModel()
        let imported = try importNotebook(model: model, pageCount: 3, name: "混合索引本")
        var document = imported.document
        let assetID = try XCTUnwrap(document.pages.first?.pdfSource?.assetID)

        document.pages[0].elements = [.text(TextElement(
            origin: CGPoint(x: 40, y: 120),
            width: 240,
            text: "文本框独有的 MAGENTA_QUILL 记号",
            color: ElementColor(Color.black.resolve(in: EnvironmentValues()))
        ))]
        try imported.store.save(document)

        let index = await NotebookTextIndexStore.build(
            document: document,
            drawings: [:],
            pdfURL: imported.store.pdfURL(assetID:)
        )

        let firstPage = try XCTUnwrap(index.entries.first { $0.pageID == document.pages[0].id })
        XCTAssertEqual(firstPage.pageNumber, 1)
        XCTAssertTrue(firstPage.text.contains("MAGENTA_QUILL"), "文本框文字应进入索引")
        XCTAssertTrue(firstPage.text.contains("UNIQUE_PDF_WORD_001"), "PDF 文字应进入索引")

        let thirdPage = try XCTUnwrap(index.entries.first { $0.pageID == document.pages[2].id })
        XCTAssertEqual(thirdPage.pageNumber, 3)
        XCTAssertTrue(thirdPage.text.contains("UNIQUE_PDF_WORD_003"))
    }

    func testImportPDFImmediatelyBuildsTextOnlyIndex() async throws {
        let model = makeModel()
        let imported = try importNotebook(model: model, pageCount: 3, name: "导入即索引")

        // importPDF 应同步写好轻量索引，无需先打开编辑器。
        let index = try XCTUnwrap(NotebookTextIndexStore.load(imported.notebook.id))
        XCTAssertEqual(index.entries.count, 3)
        XCTAssertEqual(index.entries.map(\.pageNumber), [1, 2, 3])
        XCTAssertTrue(index.entries[2].text.contains("UNIQUE_PDF_WORD_003"))

        // 轻量索引与完整重建结果一致（没有手写笔迹时）。
        let rebuilt = await NotebookTextIndexStore.build(
            document: imported.document,
            drawings: [:],
            pdfURL: imported.store.pdfURL(assetID:)
        )
        XCTAssertEqual(Set(rebuilt.entries.map(\.text)), Set(index.entries.map(\.text)))
    }

    func testLibraryContentSearchFindsTextBoxAndPDFWords() throws {
        let model = makeModel()
        let imported = try importNotebook(model: model, pageCount: 3, name: "PDF 内容本")

        // 添加一本只有文本框内容的普通笔记本。
        let textNotebook = model.createNotebook(name: "文本框内容本", cover: .forest, paper: .lined)
        var textPage = Page(template: .lined)
        textPage.elements = [.text(TextElement(
            origin: CGPoint(x: 40, y: 60),
            width: 220,
            text: "文本框独有的 MAGENTA_QUILL",
            color: ElementColor(Color.black.resolve(in: EnvironmentValues()))
        ))]
        let textDocument = NotebookDocument(id: textNotebook.id, name: textNotebook.name, pages: [textPage])
        let textStore = NotebookStore(notebookID: textNotebook.id)
        try textStore.save(textDocument)
        NotebookTextIndexStore.buildTextOnlyAndSave(
            notebookID: textNotebook.id,
            document: textDocument,
            pdfURL: textStore.pdfURL(assetID:)
        )
        createdNotebookIDs.append(textNotebook.id)

        // PDF 独有词：应列出 PDF 笔记本和第 3 页。
        let pdfResults = model.contentSearch(query: "UNIQUE_PDF_WORD_003")
        XCTAssertEqual(pdfResults.count, 1)
        XCTAssertEqual(pdfResults.first?.notebook.id, imported.notebook.id)
        XCTAssertEqual(pdfResults.first?.hits.map(\.pageNumber), [3])

        // 文本框独有词：应列出普通笔记本和第 1 页。
        let textResults = model.contentSearch(query: "MAGENTA_QUILL")
        XCTAssertEqual(textResults.count, 1)
        XCTAssertEqual(textResults.first?.notebook.id, textNotebook.id)
        XCTAssertEqual(textResults.first?.hits.map(\.pageNumber), [1])

        // 大小写不敏感。
        XCTAssertEqual(model.contentSearch(query: "unique_pdf_word_003").count, 1)
        XCTAssertEqual(pdfResults.first?.folderPathText, "书架")
    }

    func testFindIndexerReturnsAccuratePDFHighlightRect() throws {        let model = makeModel()
        let imported = try importNotebook(model: model, pageCount: 3, name: "PDF 高亮本")
        let pageWidth: CGFloat = 600
        let thirdPage = imported.document.pages[2]
        let source = try XCTUnwrap(thirdPage.pdfSource)
        let pageHeight = pageWidth * source.pageHeight / source.pageWidth

        let matches = FindIndexer.matches(
            query: "UNIQUE_PDF_WORD_003",
            pages: imported.document.pages,
            pdfURL: imported.store.pdfURL(assetID:),
            pageWidth: pageWidth
        )

        XCTAssertEqual(matches.count, 1)
        let match = try XCTUnwrap(matches.first)
        XCTAssertEqual(match.pageID, thirdPage.id)
        XCTAssertGreaterThan(match.rect.width, 1, "PDF 关键词应产生非空高亮矩形")
        XCTAssertGreaterThan(match.rect.height, 1)
        XCTAssertGreaterThanOrEqual(match.rect.minX, -0.5)
        XCTAssertLessThanOrEqual(match.rect.maxX, pageWidth + 0.5)
        XCTAssertGreaterThanOrEqual(match.rect.minY, -0.5)
        XCTAssertLessThanOrEqual(match.rect.maxY, pageHeight + 0.5)
        XCTAssertGreaterThan(match.rect.minY, pageHeight * 0.75,
                             "底部关键词应映射到页面下方")

        // 原有文本框查找逻辑保持兼容。
        var pageWithText = imported.document.pages[0]
        pageWithText.elements = [.text(TextElement(
            origin: CGPoint(x: 30, y: 40),
            width: 180,
            text: "FindMe",
            color: ElementColor(Color.black.resolve(in: EnvironmentValues()))
        ))]
        let textMatches = FindIndexer.matches(
            query: "findme",
            pages: [pageWithText],
            pdfURL: imported.store.pdfURL(assetID:),
            pageWidth: pageWidth
        )
        XCTAssertTrue(textMatches.contains { $0.pageID == pageWithText.id && $0.rect.width == 180 })
    }

    func test200PageFixtureContainsTextAndEmbeddedImage() throws {
        var start = CFAbsoluteTimeGetCurrent()
        let data = PerformanceFixture.makePDFData(pageCount: 200)
        let generation = CFAbsoluteTimeGetCurrent() - start
        print("INKLEAF_PDF_200 sizeBytes=\(data.count) generationSeconds=\(String(format: "%.3f", generation))")
        XCTAssertGreaterThan(data.count, 200_000, "200 页图文 PDF 应包含真实内容")

        start = CFAbsoluteTimeGetCurrent()
        let document = try XCTUnwrap(PDFDocument(data: data))
        let parse = CFAbsoluteTimeGetCurrent() - start
        print("INKLEAF_PDF_200 parseSeconds=\(String(format: "%.3f", parse)) pages=\(document.pageCount)")
        XCTAssertEqual(document.pageCount, 200)

        let firstPage = try XCTUnwrap(document.page(at: 0))
        XCTAssertTrue(try XCTUnwrap(firstPage.string).contains("INKLEAF_PDF_PAGE_001"))
        let lastPage = try XCTUnwrap(document.page(at: 199))
        XCTAssertTrue(try XCTUnwrap(lastPage.string).contains("INKLEAF_PDF_PAGE_200"))

        // 每页右下角有嵌入图片：渲染后该区域应有明显的非白色像素。
        let pageSize = CGSize(width: 595, height: 842)
        let rendered = try XCTUnwrap(PDFPageRenderer.render(page: firstPage, size: pageSize, scale: 1))
        let imageRect = CGRect(x: 595 - 210, y: 842 - 210, width: 168, height: 112)
        let imagePixels = darkPixelCount(in: rendered, rect: imageRect)
        print("INKLEAF_PDF_200 embeddedImageDarkPixels=\(imagePixels)")
        XCTAssertGreaterThan(imagePixels, 1_000, "测试 PDF 每页应包含嵌入图片")

        start = CFAbsoluteTimeGetCurrent()
        var totalText = 0
        for index in 0..<200 {
            totalText += document.page(at: index)?.string?.count ?? 0
        }
        let textExtraction = CFAbsoluteTimeGetCurrent() - start
        print("INKLEAF_PDF_200 fullTextSeconds=\(String(format: "%.3f", textExtraction)) chars=\(totalText)")
        XCTAssertGreaterThan(totalText, 5_000)
    }
}

extension PDFTextAndSearchTests {
    func testNotebookFindMatchesScannedWordWithExactBoxAndSeparateOverlays() async throws {
        let scan = PDFOCRFixture.scan([("Orchid archive", CGPoint(x: 40, y: 230))])
        let data = PDFOCRFixture.data { _, _ in scan.draw(at: .zero) }
        let url = try writePDF(data, name: "scan-find")
        let assetID = UUID()
        let pageSource = PDFPageSource(assetID: assetID, pageIndex: 0,
                                       pageWidth: PDFOCRFixture.size.width, pageHeight: PDFOCRFixture.size.height)
        var page = Page(template: .blank)
        page.pdfSource = pageSource
        page.rotationDegrees = 90
        page.elements = [.text(TextElement(
            origin: CGPoint(x: 155, y: 135),
            width: 180,
            text: "Overlayneedle",
            color: ElementColor(Color.black.resolve(in: EnvironmentValues()))
        ))]
        let provider = PDFPageOCRService.shared
        let lookup: (UUID) -> URL? = { $0 == assetID ? url : nil }
        let width: CGFloat = 840
        XCTAssertTrue(FindIndexer.matches(query: "Orchid", pages: [page], pdfURL: lookup,
                                          pageWidth: width, textProvider: provider).isEmpty)
        let matches = try await FindIndexer.resolveMatches(query: "orchid", pages: [page],
                                                           pdfURL: lookup, pageWidth: width, textProvider: provider)
        XCTAssertEqual(matches.count, 1)
        let match = try XCTUnwrap(matches.first)
        XCTAssertEqual(match.pageID, page.id)
        XCTAssertEqual(match.kind, .precise)
        XCTAssertEqual(match.contextText, "Orchid archive")
        let pdf = try XCTUnwrap(PDFDocumentCache.shared.page(at: url, index: 0))
        let document = try XCTUnwrap(provider.cachedDocument(for: url, pageIndex: 0))
        let token = try XCTUnwrap(document.tokens.first { $0.text == "Orchid" })
        let size = CGSize(width: width, height: width / page.effectiveAspectRatio)
        let expected = PDFTextSelectionView.pdfRectToViewRect(token.pdfRect, page: pdf, pageSize: size, extraRotation: 90)
        XCTAssertEqual(match.rect, expected)
        let rendered = try XCTUnwrap(PDFPageRenderer.render(page: pdf, size: size, extraRotation: 90))
        XCTAssertGreaterThan(darkPixelCount(in: rendered, rect: match.rect), 50)
        XCTAssertEqual(FindIndexer.matches(query: "orchid", pages: [page], pdfURL: lookup,
                                           pageWidth: width, textProvider: provider).first?.rect, match.rect)

        // Notebook layers travel through their own search paths and are absent from PDF OCR.
        XCTAssertFalse(document.fullText.contains("Overlayneedle"))
        XCTAssertFalse(document.fullText.contains("Inkneedle"))
        let points = [CGPoint(x: 50, y: 130), CGPoint(x: 135, y: 160)].enumerated().map { index, point in
            PKStrokePoint(location: point, timeOffset: Double(index) * 0.04,
                          size: CGSize(width: 4, height: 4), opacity: 1, force: 0.6,
                          azimuth: 0, altitude: .pi / 2)
        }
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        let drawing = PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: .black), path: path)])
        let inkData = drawing.dataRepresentation()
        let notebook = NotebookDocument(id: UUID(), name: "Scanned search", pages: [page])
        let drawings = [page.id: drawing]
        let handIndex = await NotebookTextIndexStore.build(document: notebook, drawings: drawings, pdfURL: lookup,
                                                          recognize: { _ in "Inkneedle" })
        XCTAssertTrue(handIndex.pages?.first?.text.contains("Orchid archive") == true)
        XCTAssertTrue(handIndex.pages?.first?.text.contains("Overlayneedle") == true)
        XCTAssertEqual(handIndex.pages?.first?.handwriting, "Inkneedle")
        let ink = FindIndexer.handwritingMatches(query: "inkneedle", pages: [page], index: handIndex, drawings: drawings)
        XCTAssertEqual(ink.first?.kind, .page)
        XCTAssertEqual(FindIndexer.matches(query: "overlayneedle", pages: [page], pdfURL: lookup,
                                           textProvider: provider).first?.contextText, "Overlayneedle")
        XCTAssertEqual(try Data(contentsOf: url), data)
        XCTAssertEqual(drawing.dataRepresentation(), inkData)
    }

    func testNotebookFindOnlyReturnsOneMatchForHybridOverlap() async throws {
        let url = try writePDF(PDFOCRFixture.mixedData(), name: "mixed-find")
        let source = PDFPageSource(assetID: UUID(), pageIndex: 0, pageWidth: 420, pageHeight: 595)
        var page = Page(template: .blank)
        page.pdfSource = source
        let provider = PDFPageOCRService()
        let matches = try await FindIndexer.resolveMatches(query: "reference", pages: [page], pdfURL: { _ in url },
                                                           textProvider: provider)
        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(matches.first?.kind, .precise)
        XCTAssertTrue(matches.first?.contextText?.contains("Orchid archive") == true)
    }
}
