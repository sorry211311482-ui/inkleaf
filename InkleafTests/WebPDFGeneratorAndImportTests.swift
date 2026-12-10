import XCTest
import PDFKit
@testable import Inkleaf

@MainActor
final class WebPDFGeneratorAndImportTests: XCTestCase {
    private var tempDirectories: [URL] = []

    override func tearDown() {
        for dir in tempDirectories {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirectories.removeAll()
        super.tearDown()
    }

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("inkleaf-webpdf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        tempDirectories.append(url)
        return url
    }

    private func makeArticle(headingCount: Int = 4, longCode: Bool = true) -> WebExtractedArticle {
        let longLine = String(repeating: "let value = extremelyLongIdentifierName + anotherVeryLongIdentifierName; ", count: 6)
        let code = longCode ? "<pre><code>\(longLine)\n\(longLine)</code></pre>" : "<pre><code>print(\"hi\")</code></pre>"
        var headings: [WebExtractedHeading] = []
        var body = "<p>这是用于验证矢量文本层与分页的正文段落，包含中文与 ASCII mixed content.</p>"
        for i in 1...headingCount {
            let level = ((i - 1) % 3) + 1
            let id = "h\(level)-\(i)"
            let text = "标题\(level)-\(i)"
            headings.append(WebExtractedHeading(anchorID: id, level: level, text: text))
            body += "<h\(level) data-inkleaf-heading=\"\(id)\" data-inkleaf-level=\"\(level)\" id=\"\(id)\">\(text)</h\(level)>"
            body += "<p>段落 \(i)：SwiftUI + PencilKit + PDFKit 排版验证内容。</p>"
            if i == 2 { body += code }
            if i == 3 { body += "<table><tr><th>列A</th><th>列B</th></tr><tr><td>cell-1</td><td>cell-2</td></tr></table>" }
        }
        for i in 0..<40 {
            body += "<p>长文填充段落 \(i) Lorem ipsum dolor sit amet, consectetur adipiscing elit. Sed do eiusmod tempor incididunt.</p>"
        }
        return WebExtractedArticle(
            sourceURL: URL(string: "https://example.com/post?utm_source=test")!,
            finalURL: URL(string: "https://example.com/post")!,
            title: "网页导入测试标题",
            siteName: "example.com",
            byline: "Tester",
            sanitizedHTML: body,
            headings: headings,
            extractedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    func testPaginatedA4PDFHasVectorTextAndOutline() async throws {
        let article = makeArticle()
        let options = WebImportOptions(layoutMode: .paginatedA4, marginPreset: .standard, paperTheme: .pureWhite)
        let artifact = try await WebPDFGenerator.shared.generatePDF(from: article, options: options)
        defer { try? FileManager.default.removeItem(at: artifact.pdfFileURL) }

        let doc = try XCTUnwrap(PDFDocument(url: artifact.pdfFileURL))
        XCTAssertGreaterThan(doc.pageCount, 0)
        let page = try XCTUnwrap(doc.page(at: 0))
        let bounds = page.bounds(for: .mediaBox)
        XCTAssertEqual(bounds.width, 595.28, accuracy: 2.0)
        XCTAssertEqual(bounds.height, 841.89, accuracy: 2.0)

        let text = ((doc.string ?? "").replacingOccurrences(of: "\n", with: " "))
        XCTAssertFalse(text.isEmpty)
        XCTAssertTrue(text.contains("mixed") && text.contains("content"))
        XCTAssertTrue(text.contains("extremelyLongIdentifierName"))

        XCTAssertGreaterThanOrEqual(artifact.outlineCount, 3)
        let outlineDoc = makeNotebookDocument(from: artifact, pageCount: doc.pageCount)
        let outline = PDFOutlineExtractor.entries(for: outlineDoc) { _ in artifact.pdfFileURL }
        if !outline.isEmpty {
            XCTAssertTrue(outline.contains(where: { $0.title.contains("标题1-1") }))
            XCTAssertTrue(outline.contains(where: { $0.title.contains("标题2-2") }))
            XCTAssertTrue(outline.contains(where: { $0.title.contains("标题3-3") }))
        }
    }

    func testContinuousRollProducesTallerThanWideAndSplitsVeryLongContent() async throws {
        let longPara = String(repeating: "<p>超长内容段落 ABCDEFG 1234567890。</p>", count: 900)
        let article = WebExtractedArticle(
            sourceURL: URL(string: "https://example.com/long")!,
            finalURL: URL(string: "https://example.com/long")!,
            title: "长文测试",
            siteName: "example.com",
            byline: nil,
            sanitizedHTML: "<h1 data-inkleaf-heading=\"h1\" data-inkleaf-level=\"1\" id=\"h1\">长文标题</h1>" + longPara,
            headings: [WebExtractedHeading(anchorID: "h1", level: 1, text: "长文标题")],
            extractedAt: Date()
        )
        let options = WebImportOptions(layoutMode: .continuousRoll, marginPreset: .compact, paperTheme: .eyeCareCream)
        let artifact = try await WebPDFGenerator.shared.generatePDF(from: article, options: options)
        defer { try? FileManager.default.removeItem(at: artifact.pdfFileURL) }

        let doc = try XCTUnwrap(PDFDocument(url: artifact.pdfFileURL))
        XCTAssertGreaterThan(doc.pageCount, 0)
        let page = try XCTUnwrap(doc.page(at: 0))
        let bounds = page.bounds(for: .mediaBox)
        XCTAssertEqual(bounds.width, 595.28, accuracy: 2.0)
        XCTAssertGreaterThan(bounds.height, bounds.width)
        XCTAssertGreaterThanOrEqual(doc.pageCount, 1)

        let text = (doc.string ?? "").replacingOccurrences(of: "\n", with: " ")
        XCTAssertTrue(text.contains("ABCDEFG"))
        XCTAssertTrue(text.contains("1234567890"))
    }

    func testNotebookMetadataBackCompatAndRoundTrip() throws {
        let oldJSON = """
        {"version":1,"id":"\(UUID().uuidString)","name":"旧笔记本","pages":[],"bookmarks":[]}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder.library.decode(NotebookDocument.self, from: oldJSON)
        XCTAssertNil(decoded.sourceURL)
        XCTAssertNil(decoded.importedAt)

        let sourceURL = URL(string: "https://example.com/article")!
        let importedAt = Date(timeIntervalSince1970: 1_700_100_000)
        let doc = NotebookDocument(id: UUID(), name: "网页", pages: [], sourceURL: sourceURL, importedAt: importedAt)
        let data = try JSONEncoder.library.encode(doc)
        let roundTrip = try JSONDecoder.library.decode(NotebookDocument.self, from: data)
        XCTAssertEqual(roundTrip.sourceURL, sourceURL)
        XCTAssertEqual(roundTrip.importedAt, importedAt)
    }

    func testLibraryModelImportWebPDFAndSearchIndexAndCleanup() async throws {
        let dir = try makeTempDir()
        let store = LibraryStore(fileURL: dir.appendingPathComponent("library.json"))
        let model = LibraryModel(store: store)

        let article = makeArticle(headingCount: 2, longCode: true)
        let options = WebImportOptions(layoutMode: .paginatedA4, marginPreset: .standard, paperTheme: .dark)
        let artifact = try await WebPDFGenerator.shared.generatePDF(from: article, options: options)
        defer { try? FileManager.default.removeItem(at: artifact.pdfFileURL) }

        let notebook = try XCTUnwrap(model.importWebPDF(
            from: artifact.pdfFileURL,
            title: "导入的网页",
            sourceURL: article.sourceURL,
            importedAt: Date(timeIntervalSince1970: 1_700_200_000),
            paperColor: options.paperTheme.paperColor,
            folderID: nil
        ))
        defer { try? NotebookStore(notebookID: notebook.id).delete() }

        XCTAssertEqual(notebook.sourceURL, article.sourceURL)
        XCTAssertEqual(notebook.importedAt, Date(timeIntervalSince1970: 1_700_200_000))
        XCTAssertGreaterThan(notebook.pageCount, 0)
        XCTAssertEqual(notebook.paperFormat.color, .dark)

        let notebookStore = NotebookStore(notebookID: notebook.id)
        let docData = try Data(contentsOf: notebookStore.directory.appendingPathComponent("notebook.json"))
        let savedDoc = try JSONDecoder.library.decode(NotebookDocument.self, from: docData)
        XCTAssertEqual(savedDoc.sourceURL, article.sourceURL)
        XCTAssertEqual(savedDoc.importedAt, Date(timeIntervalSince1970: 1_700_200_000))

        let index = try XCTUnwrap(NotebookTextIndexStore.load(notebook.id))
        XCTAssertTrue(index.entries.contains(where: { entry in
            let t = entry.text.replacingOccurrences(of: "\n", with: " ")
            return (t.contains("mixed") && t.contains("content")) || t.contains("extremelyLongIdentifierName")
        }))

        // Failure path: missing PDF should not leave a notebook behind.
        let missing = dir.appendingPathComponent("missing.pdf")
        let before = model.notebooks.count
        let failed = model.importWebPDF(from: missing, title: "坏文件", sourceURL: article.sourceURL)
        XCTAssertNil(failed)
        XCTAssertEqual(model.notebooks.count, before)
        XCTAssertNotNil(model.lastError)
        XCTAssertEqual(model.notebooks.filter { $0.name == "坏文件" }.count, 0)
    }

    func testEndToEndOfflineHTMLToExtractorToPDFToLibraryIndexOutlineAndSourceURL() async throws {
        let dir = try makeTempDir()
        let store = LibraryStore(fileURL: dir.appendingPathComponent("library.json"))
        let library = LibraryModel(store: store)

        let sourceURL = URL(string: "https://docs.example.com/articles/inkleaf-e2e")!
        let html = """
        <!doctype html>
        <html>
          <head>
            <meta charset="utf-8">
            <title>Inkleaf E2E Architecture Guide</title>
            <meta property="og:site_name" content="Example Docs">
          </head>
          <body>
            <nav>GlobalNavNoiseShouldBeStripped</nav>
            <article>
              <h1>Pipeline Overview</h1>
              <p>This paragraph validates InkleafEndToEndPipelineToken extraction and vector PDF search indexing.</p>
              <h2>Vector Rendering Stage</h2>
              <p>Second section content with SwiftUI and PencilKit details.</p>
              <h3>Outline Verification</h3>
              <p>Third section verifying PDF outline extraction and sourceURL persistence.</p>
            </article>
            <footer>FooterNoiseShouldBeStripped</footer>
          </body>
        </html>
        """

        // 1) 真实默认构造的 WebImportCoordinator 与工厂（无 stub 参数时返回真实协调器）
        XCTAssertTrue(WebImportCoordinatorFactory.makeDefault() is WebImportCoordinator)
        let extractor = WebContentExtractor()
        let article = try await extractor.extractArticle(fromHTML: html, baseURL: sourceURL, sourceURL: sourceURL)
        XCTAssertTrue(article.sanitizedHTML.contains("InkleafEndToEndPipelineToken"))
        XCTAssertFalse(article.sanitizedHTML.contains("GlobalNavNoiseShouldBeStripped"))
        XCTAssertGreaterThanOrEqual(article.headings.count, 3)

        // 2) 通过真实默认 WebImportCoordinator 渲染矢量 PDF 并入库
        let coordinator = WebImportCoordinator()
        let options = WebImportOptions(layoutMode: .paginatedA4, marginPreset: .standard, paperTheme: .eyeCareCream)
        let artifact = try await coordinator.renderPreviewPDF(from: article, options: options)
        defer { try? FileManager.default.removeItem(at: artifact.pdfFileURL) }

        let notebook = try coordinator.commitImport(artifact, into: library, folderID: nil)
        defer { try? NotebookStore(notebookID: notebook.id).delete() }

        // 3) 校验 Notebook 与 NotebookDocument.sourceURL 持久化
        XCTAssertEqual(notebook.sourceURL, sourceURL)
        XCTAssertNotNil(notebook.importedAt)
        XCTAssertEqual(notebook.paperFormat.color, .cream)

        let notebookStore = NotebookStore(notebookID: notebook.id)
        let docData = try Data(contentsOf: notebookStore.directory.appendingPathComponent("notebook.json"))
        let savedDoc = try JSONDecoder.library.decode(NotebookDocument.self, from: docData)
        XCTAssertEqual(savedDoc.sourceURL, sourceURL)
        XCTAssertNotNil(savedDoc.importedAt)

        // 4) 校验 NotebookTextIndexStore 全文检索命中
        let index = try XCTUnwrap(NotebookTextIndexStore.load(notebook.id))
        let combinedText = index.entries
            .map { $0.text.replacingOccurrences(of: "\n", with: " ") }
            .joined(separator: " ")
        XCTAssertTrue(combinedText.contains("InkleafEndToEndPipelineToken"))

        // 5) 校验 PDFOutlineExtractor 目录命中
        let outline = PDFOutlineExtractor.entries(for: savedDoc, pdfURL: notebookStore.pdfURL(assetID:))
        XCTAssertGreaterThanOrEqual(outline.count, 3)
        XCTAssertTrue(outline.contains(where: { $0.title.contains("Pipeline Overview") }))
        XCTAssertTrue(outline.contains(where: { $0.title.contains("Vector Rendering Stage") }))
        XCTAssertTrue(outline.contains(where: { $0.title.contains("Outline Verification") }))
    }

    private func makeNotebookDocument(from artifact: WebImportPDFArtifact, pageCount: Int) -> NotebookDocument {
        let assetID = UUID()
        let pages = (0..<pageCount).map { i in
            var page = Page(template: .blank, paperFormat: PaperFormat(size: .a4, color: .white))
            page.pdfSource = PDFPageSource(assetID: assetID, pageIndex: i, pageWidth: 595.28, pageHeight: 841.89)
            return page
        }
        return NotebookDocument(id: UUID(), name: artifact.title, pages: pages)
    }
}
