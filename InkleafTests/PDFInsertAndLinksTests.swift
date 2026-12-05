import XCTest
import PDFKit
import UIKit
@testable import Inkleaf

/// PDF 页面插入与目录 / 超链接跳转测试：#80 #81。
final class PDFInsertAndLinksTests: XCTestCase {
    private var tempRoot: URL!
    private var notebook: Notebook!
    private var store: NotebookStore!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        notebook = Notebook(name: "PDF 插入测试", cover: .slate, paper: .blank)
        store = NotebookStore(
            directory: tempRoot.appendingPathComponent("\(notebook.id.uuidString).inkleaf")
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    // MARK: - 工具

    private func makeModel() -> EditorModel {
        EditorModel(notebook: notebook, store: store)
    }

    private func writePDF(pageCount: Int, name: String) throws -> URL {
        let size = CGSize(width: 300, height: 400)
        let bounds = CGRect(origin: .zero, size: size)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        let data = renderer.pdfData { context in
            for index in 0..<pageCount {
                context.beginPage()
                let cg = context.cgContext
                cg.setFillColor(UIColor.white.cgColor)
                cg.fill(bounds)
                cg.setFillColor(UIColor(red: 0.12, green: 0.42, blue: 0.86, alpha: 1).cgColor)
                cg.fill(CGRect(x: 24, y: 24, width: 120, height: 60))
                UIGraphicsPushContext(cg)
                ("PDF Page \(index + 1)" as NSString).draw(
                    at: CGPoint(x: 24, y: 100),
                    withAttributes: [
                        .font: UIFont.systemFont(ofSize: 16),
                        .foregroundColor: UIColor.black
                    ]
                )
                UIGraphicsPopContext()
            }
        }
        let url = tempRoot.appendingPathComponent("\(name).pdf")
        try data.write(to: url, options: .atomic)
        return url
    }

    /// 生成带多级目录、内部跳转链接与外部 URL 链接的真实 PDF 文件。
    ///
    /// 说明：iOS 的 PDFKit 在重新写盘时会丢弃通过 `PDFAnnotation.destination`
    /// 设置的页内跳转页引用；因此这里直接写出带 `/Outlines` 与 `/Annots`
    /// 字典的 PDF 结构，再由 PDFKit 正常读取验证。
    private func writeOutlineAndLinkPDF(name: String = "带目录和链接") throws -> URL {
        let internalRect = "30 240 150 276"
        let externalRect = "30 180 150 216"

        func content(color: String, label: String) -> String {
            "\(color) rg 30 300 120 60 re f BT /F1 18 Tf 30 260 Td (\(label)) Tj ET"
        }

        let page1Content = content(color: "1 0 0", label: "Page 1")
        let page2Content = content(color: "0 0.7 0", label: "Page 2")
        let page3Content = content(color: "0 0 1", label: "Page 3")

        let objects: [String] = [
            // 1 Catalog
            "<< /Type /Catalog /Pages 2 0 R /Outlines 10 0 R /PageMode /UseOutlines >>",
            // 2 Pages
            "<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 >>",
            // 3 Page 1（带两个 Link 注释）
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] /Contents 6 0 R "
                + "/Resources << /Font << /F1 9 0 R >> >> /Annots [12 0 R 13 0 R] >>",
            // 4 Page 2
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] /Contents 7 0 R "
                + "/Resources << /Font << /F1 9 0 R >> >> >>",
            // 5 Page 3
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] /Contents 8 0 R "
                + "/Resources << /Font << /F1 9 0 R >> >> >>",
            // 6-8 页面内容
            "<< /Length \(page1Content.utf8.count) >>\nstream\n\(page1Content)\nendstream",
            "<< /Length \(page2Content.utf8.count) >>\nstream\n\(page2Content)\nendstream",
            "<< /Length \(page3Content.utf8.count) >>\nstream\n\(page3Content)\nendstream",
            // 9 Font
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            // 10 Outlines root
            "<< /Type /Outlines /First 11 0 R /Last 14 0 R /Count 3 >>",
            // 11 Chapter 1 → 第 2 页
            "<< /Title (Chapter 1) /Parent 10 0 R /Next 14 0 R /First 15 0 R /Last 15 0 R "
                + "/Count 1 /Dest [4 0 R /Fit] >>",
            // 12 内部链接 → 第 3 页
            "<< /Type /Annot /Subtype /Link /Rect [\(internalRect)] /Border [0 0 0] "
                + "/Dest [5 0 R /Fit] >>",
            // 13 外部链接
            "<< /Type /Annot /Subtype /Link /Rect [\(externalRect)] /Border [0 0 0] "
                + "/A << /S /URI /URI (https://example.com/inkleaf) >> >>",
            // 14 Chapter 2 → 第 3 页
            "<< /Title (Chapter 2) /Parent 10 0 R /Prev 11 0 R /Dest [5 0 R /Fit] >>",
            // 15 Section 1.1 → 第 3 页
            "<< /Title (Section 1.1) /Parent 11 0 R /Dest [5 0 R /Fit] >>"
        ]

        var bytes = Data("%PDF-1.4\n%\u{00E2}\u{00E3}\u{00CF}\u{00D3}\n".data(using: .isoLatin1)!)
        var offsets: [Int] = [0]
        for (index, object) in objects.enumerated() {
            offsets.append(bytes.count)
            let text = "\(index + 1) 0 obj\n\(object)\nendobj\n"
            bytes.append(text.data(using: .isoLatin1)!)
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

    /// 把 PDF 的所有页作为一本新笔记导入，并返回对应模型。
    private func makePDFBackedModel(from url: URL) throws -> EditorModel {
        let pdfDocument = try XCTUnwrap(PDFDocument(url: url))
        let assetID = UUID()
        let pages = PDFImporter.makePages(from: pdfDocument, assetID: assetID)
        XCTAssertEqual(pages.count, pdfDocument.pageCount)
        try store.savePDF(from: url, assetID: assetID)
        try store.save(NotebookDocument(id: notebook.id, name: notebook.name, pages: pages))
        return makeModel()
    }

    private func assertRect(
        _ actual: CGRect,
        _ expected: CGRect,
        accuracy: CGFloat = 0.5,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.origin.x, expected.origin.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.origin.y, expected.origin.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.width, expected.width, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.height, expected.height, accuracy: accuracy, file: file, line: line)
    }

    // MARK: - #80 插入 PDF 页面

    func testInsertSelectedPDFPagesAfterCurrentPageAndPersist() throws {
        let model = makeModel()
        let firstPage = model.pages[0]
        let originalSecond = model.addPage(after: firstPage.id, template: .lined)
        XCTAssertEqual(model.pages.count, 2)

        let pdfURL = try writePDF(pageCount: 5, name: "五页测试")
        let inserted = try model.insertPDFPages(
            from: pdfURL,
            pageIndices: [3, 1],
            after: firstPage.id
        )

        XCTAssertEqual(inserted.count, 2)
        XCTAssertEqual(inserted.map { $0.pdfSource?.pageIndex }, [1, 3], "乱序选择应按页码升序插入")
        XCTAssertEqual(model.pages.count, 4)
        XCTAssertEqual(model.pages[0].id, firstPage.id)
        XCTAssertEqual(model.pages[1].id, inserted[0].id)
        XCTAssertEqual(model.pages[2].id, inserted[1].id)
        XCTAssertEqual(model.pages[3].id, originalSecond.id, "原来的第 2 页应顺移到第 4 页")

        let source = try XCTUnwrap(model.pages[1].pdfSource)
        XCTAssertEqual(source.pageIndex, 1)
        XCTAssertEqual(model.pages[2].pdfSource?.assetID, source.assetID, "同一次插入应共享一份 PDF 资源")
        XCTAssertEqual(model.pages[2].pdfSource?.pageIndex, 3)
        XCTAssertGreaterThan(source.pageWidth, 0)
        XCTAssertGreaterThan(source.pageHeight, 0)
        XCTAssertEqual(model.currentPageID, inserted[0].id)
        XCTAssertEqual(model.document.lastOpenedPageID, inserted[0].id)

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: store.pdfURL(assetID: source.assetID).path),
            "PDF 原件应复制到 assets/<assetID>.pdf"
        )
        let assets = try FileManager.default.contentsOfDirectory(
            at: store.directory.appendingPathComponent("assets", isDirectory: true),
            includingPropertiesForKeys: nil
        )
        XCTAssertEqual(assets.filter { $0.pathExtension.lowercased() == "pdf" }.count, 1,
                       "一次插入只应复制一份 PDF")

        // 重启（新建模型重新读盘）后页面与顺序保持不变。
        let reopened = makeModel()
        XCTAssertEqual(reopened.pages.map(\.id), model.pages.map(\.id))
        XCTAssertEqual(reopened.pages.count, 4)
        XCTAssertEqual(reopened.pages[1].pdfSource, source)
        XCTAssertEqual(reopened.pages[2].pdfSource?.pageIndex, 3)
        XCTAssertEqual(reopened.pages[3].id, originalSecond.id)
        XCTAssertEqual(reopened.document.lastOpenedPageID, inserted[0].id)
    }

    func testInsertPDFPagesAtEndAppendsAllSelectedPages() throws {
        let model = makeModel()
        let firstPage = model.pages[0]
        let pdfURL = try writePDF(pageCount: 4, name: "四页测试")

        let inserted = try model.insertPDFPages(
            from: pdfURL,
            pageIndices: [2, 0],
            after: firstPage.id,
            atEnd: true
        )

        XCTAssertEqual(inserted.map { $0.pdfSource?.pageIndex }, [0, 2])
        XCTAssertEqual(model.pages.count, 3)
        XCTAssertEqual(model.pages[0].id, firstPage.id)
        XCTAssertEqual(model.pages[1].pdfSource?.pageIndex, 0)
        XCTAssertEqual(model.pages[2].pdfSource?.pageIndex, 2)
        XCTAssertEqual(model.currentPageID, inserted[0].id)
    }

    // MARK: - #81 PDF 目录

    func testPDFOutlineEntriesParseHierarchyAndMapPageIDs() throws {
        let pdfURL = try writeOutlineAndLinkPDF()
        let model = try makePDFBackedModel(from: pdfURL)
        let pages = model.pages
        XCTAssertEqual(pages.count, 3)

        let entries = model.pdfOutlineEntries()
        XCTAssertEqual(entries.map(\.title), ["Chapter 1", "Section 1.1", "Chapter 2"])
        XCTAssertEqual(entries.map(\.depth), [0, 1, 0])
        XCTAssertEqual(entries.map(\.pageID), [pages[1].id, pages[2].id, pages[2].id])
        XCTAssertEqual(entries.map(\.pageNumber), [2, 3, 3])
        XCTAssertEqual(Set(entries.map(\.id)).count, entries.count, "目录项 ID 应唯一")
    }

    func testPDFOutlineEntriesSurviveInsertionAndReordering() throws {
        let pdfURL = try writeOutlineAndLinkPDF(name: "目录重排")
        let model = try makePDFBackedModel(from: pdfURL)
        let pages = model.pages
        let originalPageIDs = model.pdfOutlineEntries().map(\.pageID)
        XCTAssertEqual(originalPageIDs, [pages[1].id, pages[2].id, pages[2].id])

        // 在第 1 页后插入空白页，原有 PDF 页整体顺移。
        _ = model.addPage(after: pages[0].id, template: .lined)
        let afterInsert = model.pdfOutlineEntries()
        XCTAssertEqual(afterInsert.map(\.pageID), originalPageIDs, "插页后目录仍应指向原笔记页")
        XCTAssertEqual(afterInsert.map(\.pageNumber), [3, 4, 4])

        // 再把 PDF 第 1 页移到末尾，确认映射不依赖固定索引。
        model.movePage(from: pages[0].id, toIndex: model.pages.count - 1)
        let afterMove = model.pdfOutlineEntries()
        XCTAssertEqual(afterMove.map(\.pageID), originalPageIDs, "重排后目录仍应指向原笔记页")
        XCTAssertEqual(afterMove.map(\.pageNumber), [2, 3, 3])
    }

    // MARK: - #81 页面内链接

    func testPDFLinkTargetsConvertRectsAndResolveDestinations() throws {
        let pdfURL = try writeOutlineAndLinkPDF(name: "链接坐标")
        let model = try makePDFBackedModel(from: pdfURL)
        let pages = model.pages

        let links = PDFLinkExtractor.links(
            for: pages[0],
            in: pages,
            pageSize: CGSize(width: 300, height: 400),
            pdfURL: { model.pdfURL(assetID: $0) }
        )
        XCTAssertEqual(links.count, 2, "应同时提取内部跳转与外部 URL 链接")

        // 内部链接在 PDF 中 y=240、高 36 → SwiftUI 页面 y=400-276=124。
        assertRect(links[0].rect, CGRect(x: 30, y: 124, width: 120, height: 36))
        guard case .page(let targetPageID) = links[0].destination else {
            return XCTFail("第一个链接应是内部页面跳转")
        }
        XCTAssertEqual(targetPageID, pages[2].id, "内部链接应映射到第 3 个笔记页")

        // 外部链接在 PDF 中 y=180 → SwiftUI 页面 y=184。
        assertRect(links[1].rect, CGRect(x: 30, y: 184, width: 120, height: 36))
        guard case .externalURL(let url) = links[1].destination else {
            return XCTFail("第二个链接应是外部 URL")
        }
        XCTAssertEqual(url.absoluteString, "https://example.com/inkleaf")

        // 大于 PDF 原始点尺寸时，PDFKit 的 getDrawingTransform 保持 1:1 并在
        // 页面内居中（与 PDFPageRenderer.draw 完全一致），链接矩形也随之平移。
        let enlarged = PDFLinkExtractor.links(
            for: pages[0],
            in: pages,
            pageSize: CGSize(width: 600, height: 800),
            pdfURL: { model.pdfURL(assetID: $0) }
        )
        assertRect(enlarged[0].rect, CGRect(x: 180, y: 324, width: 120, height: 36))
        assertRect(enlarged[1].rect, CGRect(x: 180, y: 384, width: 120, height: 36))

        // 缩小时按比例缩放。
        let shrunk = PDFLinkExtractor.links(
            for: pages[0],
            in: pages,
            pageSize: CGSize(width: 150, height: 200),
            pdfURL: { model.pdfURL(assetID: $0) }
        )
        assertRect(shrunk[0].rect, CGRect(x: 15, y: 62, width: 60, height: 18))
        assertRect(shrunk[1].rect, CGRect(x: 15, y: 92, width: 60, height: 18))
    }

    func testPDFLinkTargetStaysOnSameNotebookPageAfterReordering() throws {
        let pdfURL = try writeOutlineAndLinkPDF(name: "链接重排")
        let model = try makePDFBackedModel(from: pdfURL)
        let pages = model.pages
        let targetPageID = pages[2].id

        model.movePage(from: pages[2].id, toIndex: 0)
        let reorderedPages = model.pages
        XCTAssertEqual(reorderedPages[0].id, targetPageID)

        let links = PDFLinkExtractor.links(
            for: reorderedPages.first(where: { $0.pdfSource?.pageIndex == 0 })!,
            in: reorderedPages,
            pageSize: CGSize(width: 300, height: 400),
            pdfURL: { model.pdfURL(assetID: $0) }
        )
        guard case .page(let mappedID) = links[0].destination else {
            return XCTFail("内部链接应仍然可解析")
        }
        XCTAssertEqual(mappedID, targetPageID, "重排后链接仍应指向同一笔记页 ID")
    }
}
