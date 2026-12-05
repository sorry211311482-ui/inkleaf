import XCTest
import UIKit

/// PDF 页面插入、PDF 目录与页面内链接的端到端 UI 测试：#80 #81。
final class PDFInsertAndLinksUITests: XCTestCase {
    private var fixtureDirectory: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        fixtureDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("inkleaf-pdf-fixtures-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let fixtureDirectory {
            try? FileManager.default.removeItem(at: fixtureDirectory)
        }
    }

    // MARK: - 启动与导航

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    private func createNotebook(named name: String, in app: XCUIApplication) {
        let createButton = app.buttons["library.emptyState.create"].exists
            ? app.buttons["library.emptyState.create"]
            : app.buttons["library.newNotebook"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10), "书架应提供新建入口")
        createButton.tap()
        let nameField = app.textFields["newNotebook.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText(name)
        app.buttons["newNotebook.create"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["library.notebook.\(name)"].waitForExistence(timeout: 10),
            "创建后书架应出现笔记本"
        )
    }

    private func openNotebook(named name: String, in app: XCUIApplication) {
        let cell = app.descendants(matching: .any)["library.notebook.\(name)"]
        XCTAssertTrue(cell.waitForExistence(timeout: 10))
        cell.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 15),
            "应进入编辑器"
        )
    }

    private func pageIndicator(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts["editor.pageIndicator"]
    }

    private func waitForPageIndicator(_ expected: String, in app: XCUIApplication,
                                      timeout: TimeInterval = 20) {
        let indicator = pageIndicator(app)
        XCTAssertTrue(indicator.waitForExistence(timeout: 10), "应显示页码指示")
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", expected),
            object: indicator
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation], timeout: timeout), .completed,
            "页码应变为“\(expected)”，实际为“\(indicator.label)”"
        )
    }

    /// 打开“添加页面”›“从 PDF 导入”，在选页面板中确认。
    private func openPDFPicker(in app: XCUIApplication) {
        app.buttons["editor.addPage"].tap()
        let importButton = app.buttons["newPage.importPDF"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 5), "添加页面面板应有“从 PDF 导入”")
        if !importButton.isHittable {
            app.swipeUp()
        }
        importButton.tap()
        XCTAssertTrue(
            app.buttons["pdfPicker.confirm"].waitForExistence(timeout: 15),
            "选择 PDF 后应弹出选页面板"
        )
    }

    // MARK: - 测试 PDF

    private func fixtureURL(name: String) -> URL {
        fixtureDirectory.appendingPathComponent("\(name).pdf")
    }

    private func writeSimplePDF(pageCount: Int, name: String) throws -> URL {
        let size = CGSize(width: 300, height: 400)
        let bounds = CGRect(origin: .zero, size: size)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        let data = renderer.pdfData { context in
            for index in 0..<pageCount {
                context.beginPage()
                let cg = context.cgContext
                cg.setFillColor(UIColor.white.cgColor)
                cg.fill(bounds)
                cg.setFillColor(UIColor(red: 0.15, green: 0.45, blue: 0.9, alpha: 1).cgColor)
                cg.fill(CGRect(x: 30, y: 40, width: 240, height: 120))
                UIGraphicsPushContext(cg)
                ("PDF Page \(index + 1)" as NSString).draw(
                    at: CGPoint(x: 30, y: 180),
                    withAttributes: [
                        .font: UIFont.systemFont(ofSize: 24),
                        .foregroundColor: UIColor.black
                    ]
                )
                UIGraphicsPopContext()
            }
        }
        let url = fixtureURL(name: name)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// 真实 PDF：3 页、两级目录、第 1 页带内部跳转链接与外部 URL 链接。
    private func writeOutlineAndLinkPDF(name: String) throws -> URL {
        let internalRect = "30 240 150 276"
        let externalRect = "30 180 150 216"

        func content(color: String, label: String) -> String {
            "\(color) rg 30 300 120 60 re f BT /F1 18 Tf 30 260 Td (\(label)) Tj ET"
        }

        let page1Content = content(color: "1 0 0", label: "Page 1")
        let page2Content = content(color: "0 0.7 0", label: "Page 2")
        let page3Content = content(color: "0 0 1", label: "Page 3")

        let objects: [String] = [
            "<< /Type /Catalog /Pages 2 0 R /Outlines 10 0 R /PageMode /UseOutlines >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] /Contents 6 0 R "
                + "/Resources << /Font << /F1 9 0 R >> >> /Annots [12 0 R 13 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] /Contents 7 0 R "
                + "/Resources << /Font << /F1 9 0 R >> >> >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] /Contents 8 0 R "
                + "/Resources << /Font << /F1 9 0 R >> >> >>",
            "<< /Length \(page1Content.utf8.count) >>\nstream\n\(page1Content)\nendstream",
            "<< /Length \(page2Content.utf8.count) >>\nstream\n\(page2Content)\nendstream",
            "<< /Length \(page3Content.utf8.count) >>\nstream\n\(page3Content)\nendstream",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            "<< /Type /Outlines /First 11 0 R /Last 14 0 R /Count 3 >>",
            "<< /Title (Chapter 1) /Parent 10 0 R /Next 14 0 R /First 15 0 R /Last 15 0 R "
                + "/Count 1 /Dest [4 0 R /Fit] >>",
            "<< /Type /Annot /Subtype /Link /Rect [\(internalRect)] /Border [0 0 0] "
                + "/Dest [5 0 R /Fit] >>",
            "<< /Type /Annot /Subtype /Link /Rect [\(externalRect)] /Border [0 0 0] "
                + "/A << /S /URI /URI (https://example.com/inkleaf) >> >>",
            "<< /Title (Chapter 2) /Parent 10 0 R /Prev 11 0 R /Dest [5 0 R /Fit] >>",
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

        let url = fixtureURL(name: name)
        try bytes.write(to: url, options: .atomic)
        return url
    }

    // MARK: - #80 插入 PDF 页面

    func testInsertSelectedPDFPagesIntoExistingNotebook() throws {
        let pdfURL = try writeSimplePDF(pageCount: 5, name: "insert-five")
        let app = launch([
            "-resetLibrary",
            "-settings.fingerDrawing", "NO",
            "-settings.scrollDirection", "vertical",
            "-testImportPDFPath", pdfURL.path
        ])
        createNotebook(named: "PDF 插入 UI", in: app)
        openNotebook(named: "PDF 插入 UI", in: app)
        waitForPageIndicator("第 1 页，共 1 页", in: app)

        openPDFPicker(in: app)

        // 默认全选；取消全选后只勾选第 2、4 页。
        let deselectAll = app.buttons["pdfPicker.deselectAll"]
        XCTAssertTrue(deselectAll.waitForExistence(timeout: 5))
        deselectAll.tap()

        let secondPage = app.buttons["pdfPicker.page.2"]
        let fourthPage = app.buttons["pdfPicker.page.4"]
        XCTAssertTrue(secondPage.waitForExistence(timeout: 5))
        XCTAssertTrue(fourthPage.waitForExistence(timeout: 5))
        secondPage.tap()
        fourthPage.tap()

        let confirm = app.buttons["pdfPicker.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "插入 2 页", "确认按钮应显示选中的页数")
        confirm.tap()

        waitForPageIndicator("第 2 页，共 3 页", in: app)
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.pdf.page.2"].waitForExistence(timeout: 20),
            "当前页应停在插入的第一页（PDF 第 2 页）"
        )
    }

    // MARK: - #81 PDF 目录与页面内链接

    func testPDFOutlineAndInPageLinkJumpToTargetPages() throws {
        let pdfURL = try writeOutlineAndLinkPDF(name: "outline-links")
        let app = launch([
            "-resetLibrary",
            "-settings.fingerDrawing", "NO",
            "-settings.scrollDirection", "vertical",
            "-testImportPDFPath", pdfURL.path
        ])
        createNotebook(named: "PDF 链接 UI", in: app)
        openNotebook(named: "PDF 链接 UI", in: app)
        waitForPageIndicator("第 1 页，共 1 页", in: app)

        openPDFPicker(in: app)
        let confirm = app.buttons["pdfPicker.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "插入 3 页")
        confirm.tap()
        waitForPageIndicator("第 2 页，共 4 页", in: app)

        // 打开大纲，点击多级目录中的“Section 1.1” → 原 PDF 第 3 页（笔记第 4 页）。
        app.buttons["editor.outline"].tap()
        let viewOutline = app.buttons["editor.outline.view"]
        XCTAssertTrue(viewOutline.waitForExistence(timeout: 5))
        viewOutline.tap()

        let chapter = app.buttons["outline.pdf.1"]
        let section = app.buttons["outline.pdf.2"]
        XCTAssertTrue(chapter.waitForExistence(timeout: 10), "大纲面板应展示 PDF 目录")
        XCTAssertTrue(section.waitForExistence(timeout: 10), "大纲面板应展示多级目录")
        section.tap()
        waitForPageIndicator("第 4 页，共 4 页", in: app)

        // 大纲侧栏仍展开，直接切回页面标签回到插入的 PDF 第 1 页。
        app.buttons["sidebar.tab.pages"].tap()
        let secondPage = app.buttons["pages.page.2"]
        XCTAssertTrue(secondPage.waitForExistence(timeout: 5))
        secondPage.tap()
        waitForPageIndicator("第 2 页，共 4 页", in: app)

        // 点击页面内内部链接 → 原 PDF 第 3 页（笔记第 4 页）。
        let link = app.buttons["editor.pdf.link.1"]
        XCTAssertTrue(link.waitForExistence(timeout: 10), "PDF 第 1 页应显示可点击的内部链接")
        XCTAssertTrue(link.isHittable, "内部链接应可点击")
        link.tap()
        waitForPageIndicator("第 4 页，共 4 页", in: app)
    }

    // MARK: - #99 横向翻页下的 PDF 页面与目录 / 链接

    func testHorizontalPagingKeepsPDFAspectRatioAndOutlineJump() throws {
        let pdfURL = try writeOutlineAndLinkPDF(name: "outline-horizontal")
        let app = launch([
            "-resetLibrary",
            "-settings.fingerDrawing", "NO",
            "-settings.scrollDirection", "horizontal",
            "-testImportPDFPath", pdfURL.path
        ])
        createNotebook(named: "PDF 横向 UI", in: app)
        openNotebook(named: "PDF 横向 UI", in: app)
        waitForPageIndicator("第 1 页，共 1 页", in: app)

        openPDFPicker(in: app)
        let confirm = app.buttons["pdfPicker.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "插入 3 页")
        confirm.tap()
        waitForPageIndicator("第 2 页，共 4 页", in: app)

        // 横向整页翻页时，插入的 PDF 页应完整位于视口内并保持 300:400 比例。
        let viewport = app.scrollViews["editor.viewport"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 10))
        let pdfPage = app.descendants(matching: .any)["editor.page.2"]
        XCTAssertTrue(pdfPage.waitForExistence(timeout: 10), "应显示插入的 PDF 第 1 页")
        XCTAssertTrue(
            viewport.frame.insetBy(dx: -1, dy: -1).contains(pdfPage.frame),
            "横向 PDF 页应完整位于视口内，页框 \(pdfPage.frame)，视口 \(viewport.frame)"
        )
        XCTAssertEqual(
            pdfPage.frame.width / pdfPage.frame.height, 300.0 / 400.0, accuracy: 0.02,
            "横向翻页应按 PDF 原始宽高比显示"
        )

        // 横向滑动翻到第 3 页。
        viewport.swipeLeft()
        waitForPageIndicator("第 3 页，共 4 页", in: app)

        // 目录跳转到第 4 页。
        app.buttons["editor.outline"].tap()
        let viewOutline = app.buttons["editor.outline.view"]
        XCTAssertTrue(viewOutline.waitForExistence(timeout: 5))
        viewOutline.tap()
        let section = app.buttons["outline.pdf.2"]
        XCTAssertTrue(section.waitForExistence(timeout: 10), "横向模式下也应展示 PDF 目录")
        section.tap()
        waitForPageIndicator("第 4 页，共 4 页", in: app)

        // 回到 PDF 第 1 页并点击页面内链接。
        app.buttons["sidebar.tab.pages"].tap()
        let secondPage = app.buttons["pages.page.2"]
        XCTAssertTrue(secondPage.waitForExistence(timeout: 5))
        secondPage.tap()
        waitForPageIndicator("第 2 页，共 4 页", in: app)

        let link = app.buttons["editor.pdf.link.1"]
        XCTAssertTrue(link.waitForExistence(timeout: 10), "横向模式下内部链接应可点击")
        XCTAssertTrue(link.isHittable)
        link.tap()
        waitForPageIndicator("第 4 页，共 4 页", in: app)
    }
}
