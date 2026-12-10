import XCTest
import UIKit

/// #131 PDF 与演算本标签阅读位置恢复（横向 + 纵向）与 #132 PDF 内链/目录跳转返回 UI 测试。
final class PDFReadingPositionAndJumpBackUITests: XCTestCase {
    private var fixtureDirectory: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        if XCUIDevice.shared.orientation != .portrait {
            XCUIDevice.shared.orientation = .portrait
        }
        fixtureDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("inkleaf-pdf-reading-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if XCUIDevice.shared.orientation != .portrait {
            XCUIDevice.shared.orientation = .portrait
        }
        if let fixtureDirectory {
            try? FileManager.default.removeItem(at: fixtureDirectory)
        }
    }

    // MARK: - 隔离 PDF Fixture

    /// 3 页真实 PDF：带两级原生目录（Chapter 1 -> 第 2 页，Chapter 2 -> 第 3 页）、
    /// 第 1 页右下公式区带页内跳转链接（跳到第 3 页），左上角带外部 URL 链接（避开中央缩放手势）。
    private func writeTextbookFixturePDF(name: String) throws -> URL {
        // 内部链接放在右下公式区（x: 0.60...0.88, y: 0.65...0.75），排序为 editor.pdf.link.1。
        // 外部链接放在左下底角（x: 0.05...0.30, y: 0.90...0.96），排序为 editor.pdf.link.2，绝不被中央捏合误触。
        let internalRect = "180 100 264 140"
        let externalRect = "15 16 90 42"

        func content(color: String, label: String, cornerNote: String) -> String {
            "\(color) rg 30 320 120 50 re f "
                + "0.1 0.1 0.1 rg BT /F1 18 Tf 30 270 Td (\(label)) Tj ET "
                + "0.2 0.2 0.6 rg BT /F1 14 Tf 180 60 Td (\(cornerNote)) Tj ET"
        }

        let page1Content = content(color: "0.85 0.2 0.2", label: "Theorem 1.1", cornerNote: "Formula A")
        let page2Content = content(color: "0.15 0.65 0.25", label: "Lemma 2.1", cornerNote: "Proof B")
        let page3Content = content(color: "0.2 0.35 0.85", label: "Definition 3.1", cornerNote: "Ref C")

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
            "<< /Type /Outlines /First 11 0 R /Last 14 0 R /Count 2 >>",
            "<< /Title (Chapter 1) /Parent 10 0 R /Next 14 0 R /Dest [4 0 R /Fit] >>",
            "<< /Type /Annot /Subtype /Link /Rect [\(internalRect)] /Border [0 0 0] "
                + "/Dest [5 0 R /Fit] >>",
            "<< /Type /Annot /Subtype /Link /Rect [\(externalRect)] /Border [0 0 0] "
                + "/A << /S /URI /URI (https://example.com/inkleaf-reading) >> >>",
            "<< /Title (Chapter 2) /Parent 10 0 R /Prev 11 0 R /Dest [5 0 R /Fit] >>"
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

        let url = fixtureDirectory.appendingPathComponent("\(name).pdf")
        try bytes.write(to: url, options: .atomic)
        return url
    }

    // MARK: - 通用操作辅助

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    private func openNotebook(named name: String, in app: XCUIApplication) {
        let cell = app.descendants(matching: .any)["library.notebook.\(name)"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 10))
        cell.tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 15))
    }

    private func insertAllFixturePDFPages(in app: XCUIApplication) {
        app.buttons["editor.addPage"].tap()
        let importButton = app.buttons["newPage.importPDF"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 5))
        if !importButton.isHittable { app.swipeUp() }
        importButton.tap()
        let confirm = app.buttons["pdfPicker.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 15))
        confirm.tap()
        waitForPageIndicator("第 2 页，共 4 页", in: app)
    }

    private func waitForPageIndicator(_ expected: String, in app: XCUIApplication,
                                      timeout: TimeInterval = 12,
                                      file: StaticString = #filePath, line: UInt = #line) {
        let indicator = app.staticTexts["editor.pageIndicator"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 8), file: file, line: line)
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", expected),
            object: indicator
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [expectation], timeout: timeout), .completed,
            "页码应变为“\(expected)”，实际为“\(indicator.label)”",
            file: file, line: line
        )
    }

    private func zoomPercent(in app: XCUIApplication) -> Int {
        let label = app.staticTexts["editor.zoom"].label
        let digits = label.filter(\.isNumber)
        return Int(digits) ?? 100
    }

    private func waitForZoom(atLeast minimumPercent: Int, in app: XCUIApplication,
                             timeout: TimeInterval = 8) -> Int {
        let zoomText = app.staticTexts["editor.zoom"]
        XCTAssertTrue(zoomText.waitForExistence(timeout: 5))
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let current = zoomPercent(in: app)
            if current >= minimumPercent { return current }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return zoomPercent(in: app)
    }

    private func waitForZoom(near targetPercent: Int, tolerance: Int = 15,
                             in app: XCUIApplication, timeout: TimeInterval = 8,
                             file: StaticString = #filePath, line: UInt = #line) {
        let zoomText = app.staticTexts["editor.zoom"]
        XCTAssertTrue(zoomText.waitForExistence(timeout: 5), file: file, line: line)
        let deadline = Date().addingTimeInterval(timeout)
        var last = zoomPercent(in: app)
        while Date() < deadline {
            last = zoomPercent(in: app)
            if abs(last - targetPercent) <= tolerance { return }
            Thread.sleep(forTimeInterval: 0.15)
        }
        XCTFail("缩放应恢复到约 \(targetPercent)%（±\(tolerance)%），实际 \(last)%",
                file: file, line: line)
    }

    private func pinchZoomIn(viewport: XCUIElement, app: XCUIApplication, targetMinimum: Int = 220) -> Int {
        for _ in 0..<3 {
            viewport.pinch(withScale: 3.5, velocity: 3.0)
            Thread.sleep(forTimeInterval: 0.5)
            let current = zoomPercent(in: app)
            if current >= targetMinimum { return current }
        }
        return waitForZoom(atLeast: targetMinimum, in: app, timeout: 4)
    }

    private func panToBottomRight(in viewport: XCUIElement) {
        let start = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.76, dy: 0.74))
        let end = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: 0.28))
        start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.1)
        Thread.sleep(forTimeInterval: 0.45)
    }

    private func setFingerDrawing(_ enabled: Bool, in app: XCUIApplication) {
        app.buttons["editor.more"].tap()
        let settings = app.buttons["editor.more.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let toggle = app.switches["settings.fingerDrawing"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let expected = enabled ? "1" : "0"
        if (toggle.value as? String) != expected {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            XCTAssertEqual(toggle.value as? String, expected, "手指书写开关应切换为 \(expected)")
        }
        app.buttons["完成"].tap()
        Thread.sleep(forTimeInterval: 0.3)
    }

    private func openPDFOutline(in app: XCUIApplication) {
        app.buttons["editor.pages"].tap()
        let outline = app.buttons["sidebar.tab.outline"]
        XCTAssertTrue(outline.waitForExistence(timeout: 5))
        outline.tap()
    }

    private func drawStroke(in viewport: XCUIElement, avoiding links: [CGRect] = []) {
        let frame = viewport.frame
        // Pinch and pan move the link relative to the screen. Find a clear path on the currently visible paper.
        guard let y = [0.68, 0.54, 0.78, 0.42].first(where: { y in
            let path = CGRect(x: frame.minX + frame.width * 0.28, y: frame.minY + frame.height * y,
                              width: frame.width * 0.34, height: frame.height * 0.06).insetBy(dx: -8, dy: -8)
            return !links.contains { $0.intersects(path) }
        }) else {
            XCTFail("No visible path for writing outside the PDF link hit areas")
            return
        }
        let start = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: y))
        let end = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: y + 0.06))
        start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.05)
        Thread.sleep(forTimeInterval: 0.35)
    }

    private func assertActiveCanvasBudget(in app: XCUIApplication,
                                          file: StaticString = #filePath, line: UInt = #line) {
        let canvasCount = app.staticTexts["perf.canvasCount"]
        XCTAssertTrue(canvasCount.waitForExistence(timeout: 5), file: file, line: line)
        let count = Int(canvasCount.label) ?? 99
        XCTAssertLessThanOrEqual(count, 3, "活动画布数量不得超过 3 个，实际 \(count)",
                                 file: file, line: line)
    }

    private func assertViewportCenterInsidePage(_ page: XCUIElement, viewport: XCUIElement,
                                                file: StaticString = #filePath, line: UInt = #line) {
        let center = CGPoint(x: viewport.frame.midX, y: viewport.frame.midY)
        XCTAssertTrue(
            page.frame.insetBy(dx: -4, dy: -4).contains(center),
            "恢复位置应落在有效页内：视口中心 \(center)，页框 \(page.frame)",
            file: file, line: line
        )
    }

    // MARK: - #131 横向模式标签切换恢复

    func testHorizontalTabSwitchRestoresPDFZoomPanAndAllowsContinuedWriting() throws {
        let pdfURL = try writeTextbookFixturePDF(name: "tab-restore-horizontal")
        let reader = "PDF 性能测试 1 页"
        let scratch = "性能测试 1 页"
        let app = launch([
            "-resetLibrary", "-resetSettings", "-perfProbe",
            "-seedPerformancePDF", "1", "-seedPerformanceNotebook", "1",
            "-settings.fingerDrawing", "NO",
            "-settings.scrollDirection", "horizontal",
            "-testImportPDFPath", pdfURL.path
        ])

        openNotebook(named: reader, in: app)
        insertAllFixturePDFPages(in: app)

        let viewport = app.scrollViews["editor.viewport"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        let page2 = app.descendants(matching: .any)["editor.page.2"].firstMatch
        XCTAssertTrue(page2.waitForExistence(timeout: 5))

        let zoomedPercent = pinchZoomIn(viewport: viewport, app: app, targetMinimum: 220)
        XCTAssertGreaterThanOrEqual(zoomedPercent, 220, "教材应放大到接近 300%，实际 \(zoomedPercent)%")
        panToBottomRight(in: viewport)
        let frameBeforeSwitch = page2.frame
        XCTAssertLessThan(frameBeforeSwitch.midX, viewport.frame.midX - 15,
                          "平移到右下角后页面中心应左移，page=\(frameBeforeSwitch), viewport=\(viewport.frame)")
        XCTAssertLessThan(frameBeforeSwitch.midY, viewport.frame.midY - 15,
                          "平移到右下角后页面中心应上移，page=\(frameBeforeSwitch), viewport=\(viewport.frame)")

        // 开启手指书写，在放大的公式处写一笔。
        setFingerDrawing(true, in: app)
        drawStroke(in: viewport)
        XCTAssertTrue(app.buttons["tool.undo"].isEnabled, "在放大教材上写一笔后应可撤销")

        // 返回书架打开演算本，在新纸张页写一笔。
        app.buttons["editor.backToLibrary"].tap()
        openNotebook(named: scratch, in: app)
        app.buttons["editor.addPage"].tap()
        XCTAssertTrue(app.buttons["newPage.add"].waitForExistence(timeout: 5))
        app.buttons["newPage.add"].tap()
        waitForPageIndicator("第 2 页，共 2 页", in: app)
        drawStroke(in: viewport)
        XCTAssertTrue(app.buttons["tool.undo"].isEnabled, "在演算本写一笔后应可撤销")

        // 切回教材标签：恢复第 2 页、原缩放与原页内位置，且活动画布仍 <= 3。
        let pdfTab = app.buttons["editor.tab.\(reader)"]
        XCTAssertTrue(pdfTab.waitForExistence(timeout: 5))
        pdfTab.tap()

        waitForPageIndicator("第 2 页，共 4 页", in: app)
        waitForZoom(near: zoomedPercent, tolerance: 12, in: app)
        Thread.sleep(forTimeInterval: 0.4)
        let frameAfterSwitch = page2.frame
        XCTAssertEqual(frameAfterSwitch.width, frameBeforeSwitch.width, accuracy: 20,
                       "切回后缩放宽度应恢复，before=\(frameBeforeSwitch), after=\(frameAfterSwitch)")
        XCTAssertEqual(frameAfterSwitch.minX, frameBeforeSwitch.minX, accuracy: 24,
                       "切回后横向平移位置应恢复，before=\(frameBeforeSwitch), after=\(frameAfterSwitch)")
        XCTAssertEqual(frameAfterSwitch.minY, frameBeforeSwitch.minY, accuracy: 24,
                       "切回后纵向平移位置应恢复，before=\(frameBeforeSwitch), after=\(frameAfterSwitch)")
        assertActiveCanvasBudget(in: app)

        // 恢复后应可立即继续批注。
        drawStroke(in: viewport)
        XCTAssertTrue(app.buttons["tool.undo"].isEnabled, "切回放大位置后应可继续批注")

        // 两本笔记阅读位置独立：切回演算本仍是第 2 页 100%。
        app.buttons["editor.tab.\(scratch)"].tap()
        waitForPageIndicator("第 2 页，共 2 页", in: app)
        waitForZoom(near: 100, tolerance: 5, in: app)
        assertActiveCanvasBudget(in: app)

        // 再切回教材并开关侧栏与旋转屏幕，确认恢复位置落在有效页内。
        pdfTab.tap()
        waitForPageIndicator("第 2 页，共 4 页", in: app)
        waitForZoom(near: zoomedPercent, tolerance: 12, in: app)

        app.buttons["editor.pages"].tap()
        XCTAssertTrue(app.buttons["sidebar.close"].waitForExistence(timeout: 5))
        app.buttons["sidebar.close"].tap()
        Thread.sleep(forTimeInterval: 0.4)
        assertViewportCenterInsidePage(page2, viewport: viewport)

        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 0.9)
        assertViewportCenterInsidePage(page2, viewport: viewport)
        XCTAssertGreaterThanOrEqual(zoomPercent(in: app), zoomedPercent - 20)

        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 0.9)
        assertViewportCenterInsidePage(page2, viewport: viewport)
    }

    // MARK: - #131 纵向模式标签切换恢复

    func testVerticalTabSwitchRestoresPDFZoomPanAndAllowsContinuedWriting() throws {
        let pdfURL = try writeTextbookFixturePDF(name: "tab-restore-vertical")
        let reader = "PDF 性能测试 1 页"
        let scratch = "性能测试 1 页"
        let app = launch([
            "-resetLibrary", "-resetSettings", "-perfProbe",
            "-seedPerformancePDF", "1", "-seedPerformanceNotebook", "1",
            "-settings.fingerDrawing", "NO",
            "-settings.scrollDirection", "vertical",
            "-testImportPDFPath", pdfURL.path
        ])

        openNotebook(named: reader, in: app)
        insertAllFixturePDFPages(in: app)

        let viewport = app.scrollViews["editor.viewport"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        let page2 = app.descendants(matching: .any)["editor.page.2"].firstMatch
        XCTAssertTrue(page2.waitForExistence(timeout: 5))

        let zoomedPercent = pinchZoomIn(viewport: viewport, app: app, targetMinimum: 220)
        XCTAssertGreaterThanOrEqual(zoomedPercent, 220, "纵向模式教材应放大，实际 \(zoomedPercent)%")
        panToBottomRight(in: viewport)
        let frameBeforeSwitch = page2.frame
        XCTAssertLessThan(frameBeforeSwitch.midX, viewport.frame.midX - 10,
                          "纵向放大平移后应偏离居中，page=\(frameBeforeSwitch), viewport=\(viewport.frame)")

        setFingerDrawing(true, in: app)
        drawStroke(in: viewport)
        XCTAssertTrue(app.buttons["tool.undo"].isEnabled, "纵向放大后写一笔应可撤销")

        app.buttons["editor.backToLibrary"].tap()
        openNotebook(named: scratch, in: app)
        drawStroke(in: viewport)
        XCTAssertTrue(app.buttons["tool.undo"].isEnabled)

        let pdfTab = app.buttons["editor.tab.\(reader)"]
        XCTAssertTrue(pdfTab.waitForExistence(timeout: 5))
        pdfTab.tap()

        waitForPageIndicator("第 2 页，共 4 页", in: app)
        waitForZoom(near: zoomedPercent, tolerance: 12, in: app)
        Thread.sleep(forTimeInterval: 0.4)
        let frameAfterSwitch = page2.frame
        XCTAssertEqual(frameAfterSwitch.width, frameBeforeSwitch.width, accuracy: 20,
                       "纵向切回后缩放宽度应恢复，before=\(frameBeforeSwitch), after=\(frameAfterSwitch)")
        XCTAssertEqual(frameAfterSwitch.minX, frameBeforeSwitch.minX, accuracy: 28,
                       "纵向切回后横向平移位置应恢复，before=\(frameBeforeSwitch), after=\(frameAfterSwitch)")
        XCTAssertEqual(frameAfterSwitch.minY, frameBeforeSwitch.minY, accuracy: 28,
                       "纵向切回后纵向平移位置应恢复，before=\(frameBeforeSwitch), after=\(frameAfterSwitch)")
        assertActiveCanvasBudget(in: app)

        drawStroke(in: viewport)
        XCTAssertTrue(app.buttons["tool.undo"].isEnabled, "纵向切回后应可继续批注")

        // 收起侧栏与旋转屏幕后，视口中心仍在有效页内。
        app.buttons["editor.pages"].tap()
        XCTAssertTrue(app.buttons["sidebar.close"].waitForExistence(timeout: 5))
        app.buttons["sidebar.close"].tap()
        Thread.sleep(forTimeInterval: 0.4)
        assertViewportCenterInsidePage(page2, viewport: viewport)

        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 0.9)
        assertViewportCenterInsidePage(page2, viewport: viewport)
    }

    // MARK: - #132 横向模式：PDF 内链、多级目录、切标签保留、隐藏侧栏可触达与已删页跳过

    func testHorizontalPDFLinkAndOutlineJumpBackMultiLevelAndDeletedPageSkip() throws {
        let pdfURL = try writeTextbookFixturePDF(name: "jump-back-horizontal")
        let reader = "PDF 性能测试 1 页"
        let scratch = "性能测试 1 页"
        let app = launch([
            "-resetLibrary", "-resetSettings",
            "-seedPerformancePDF", "1", "-seedPerformanceNotebook", "1",
            "-settings.fingerDrawing", "NO",
            "-settings.scrollDirection", "horizontal",
            "-testImportPDFPath", pdfURL.path
        ])

        openNotebook(named: reader, in: app)
        insertAllFixturePDFPages(in: app)

        // 先开一个演算标签，便于后面验证切标签后跳转历史仍独立保留。
        app.buttons["editor.backToLibrary"].tap()
        openNotebook(named: scratch, in: app)
        app.buttons["editor.tab.\(reader)"].tap()
        waitForPageIndicator("第 2 页，共 4 页", in: app)

        let jumpBack = app.buttons["editor.pdf.jumpBack"]
        let viewport = app.scrollViews["editor.viewport"]
        let page2 = app.descendants(matching: .any)["editor.page.2"].firstMatch
        XCTAssertFalse(jumpBack.exists, "未触发 PDF 跳转前不应显示返回跳转前按钮")

        // 1. 普通翻页不加入跳转历史。
        viewport.swipeLeft()
        waitForPageIndicator("第 3 页，共 4 页", in: app)
        XCTAssertFalse(jumpBack.exists, "普通翻页不应生成 PDF 跳转历史")

        // 2. 给第 3 页加用户自定义大纲标题，回第 2 页后通过“我的大纲”跳转，也不应加入 PDF 跳转历史。
        app.buttons["editor.pages"].tap()
        XCTAssertTrue(app.buttons["sidebar.tab.outline"].waitForExistence(timeout: 5))
        app.buttons["sidebar.tab.outline"].tap()
        app.buttons["sidebar.addOutline"].tap()
        let titleField = app.textFields["outline.titleField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        titleField.tap()
        titleField.typeText("CustomOutline")
        app.buttons["outline.save"].tap()
        XCTAssertTrue(app.buttons["outline.entry.1"].waitForExistence(timeout: 5))

        app.buttons["sidebar.tab.pages"].tap()
        app.buttons["pages.page.2"].tap()
        waitForPageIndicator("第 2 页，共 4 页", in: app)
        app.buttons["sidebar.tab.outline"].tap()
        app.buttons["outline.entry.1"].tap()
        waitForPageIndicator("第 3 页，共 4 页", in: app)
        XCTAssertFalse(jumpBack.exists, "用户自定义大纲标题跳转不应混入 PDF 跳转历史")

        // 回到第 2 页并关闭侧栏。
        app.buttons["sidebar.tab.pages"].tap()
        app.buttons["pages.page.2"].tap()
        waitForPageIndicator("第 2 页，共 4 页", in: app)
        app.buttons["sidebar.close"].tap()
        Thread.sleep(forTimeInterval: 0.35)

        // 3. 在第 2 页放大并平移到右下角公式区，点击页内链接跳到定义（第 4 页），一键返回原页、原缩放、原位置并继续书写。
        let zoomedPercent = pinchZoomIn(viewport: viewport, app: app, targetMinimum: 200)
        XCTAssertGreaterThanOrEqual(zoomedPercent, 200)
        panToBottomRight(in: viewport)
        let link = app.buttons["editor.pdf.link.1"]
        XCTAssertTrue(link.waitForExistence(timeout: 8), "放大平移后应看到右下角 PDF 内部链接")
        let frameBeforeLink = page2.frame
        XCTAssertLessThan(frameBeforeLink.midX, viewport.frame.midX - 10, "跳前应处于平移后的右下角区域")
        XCTAssertLessThan(frameBeforeLink.midY, viewport.frame.midY - 10, "跳前应处于平移后的右下角区域")
        XCTAssertTrue(link.isHittable, "PDF 内部链接应可点击")
        link.tap()

        waitForPageIndicator("第 4 页，共 4 页", in: app)
        waitForZoom(near: zoomedPercent, tolerance: 2, in: app)
        XCTAssertTrue(jumpBack.waitForExistence(timeout: 5), "通过 PDF 内链跳走后应显示返回跳转前按钮")
        XCTAssertTrue(jumpBack.isHittable)

        jumpBack.tap()
        waitForPageIndicator("第 2 页，共 4 页", in: app)
        waitForZoom(near: zoomedPercent, tolerance: 12, in: app)
        Thread.sleep(forTimeInterval: 0.35)
        let frameAfterLinkBack = page2.frame
        XCTAssertEqual(frameAfterLinkBack.width, frameBeforeLink.width, accuracy: 20)
        XCTAssertEqual(frameAfterLinkBack.minX, frameBeforeLink.minX, accuracy: 24)
        XCTAssertEqual(frameAfterLinkBack.minY, frameBeforeLink.minY, accuracy: 24)
        XCTAssertTrue(jumpBack.waitForNonExistence(timeout: 5), "单级返回后历史清空，按钮应消失")

        // 返回后立即继续书写应正常落笔。
        setFingerDrawing(true, in: app)
        let externalLink = app.buttons["editor.pdf.link.2"]
        drawStroke(in: viewport, avoiding: [link, externalLink].filter(\.exists).map(\.frame))
        XCTAssertTrue(app.buttons["tool.undo"].isEnabled, "返回跳转前位置后应可继续书写")
        setFingerDrawing(false, in: app)

        // 4. 用 PDF 原生目录连续跳两次（第 2 页 -> 第 3 页 -> 第 4 页），收起侧栏并切标签再切回，按相反顺序逐步返回。
        openPDFOutline(in: app)

        let chapter1 = app.buttons["outline.pdf.1"]
        let chapter2 = app.buttons["outline.pdf.2"]
        XCTAssertTrue(chapter1.waitForExistence(timeout: 8))
        XCTAssertTrue(chapter2.waitForExistence(timeout: 8))

        chapter1.tap()
        waitForPageIndicator("第 3 页，共 4 页", in: app)
        XCTAssertTrue(jumpBack.waitForExistence(timeout: 5))

        chapter2.tap()
        waitForPageIndicator("第 4 页，共 4 页", in: app)
        waitForZoom(near: zoomedPercent, tolerance: 2, in: app)

        // 收起目录侧栏后当前页不得偏移，返回按钮仍可触达。
        app.buttons["sidebar.close"].tap()
        Thread.sleep(forTimeInterval: 0.45)
        waitForPageIndicator("第 4 页，共 4 页", in: app)
        XCTAssertTrue(jumpBack.exists && jumpBack.isHittable, "收起侧栏后返回跳转前按钮应保持可触达")

        // 顺带核对打开侧栏后点击最后一个缩略图与收起侧栏都不会落到前一页。
        app.buttons["editor.pages"].tap()
        XCTAssertTrue(app.buttons["sidebar.tab.pages"].waitForExistence(timeout: 5))
        app.buttons["sidebar.tab.pages"].tap()
        let lastThumb = app.buttons["pages.page.4"]
        XCTAssertTrue(lastThumb.waitForExistence(timeout: 5))
        lastThumb.tap()
        Thread.sleep(forTimeInterval: 0.35)
        waitForPageIndicator("第 4 页，共 4 页", in: app)
        app.buttons["sidebar.close"].tap()
        Thread.sleep(forTimeInterval: 0.45)
        waitForPageIndicator("第 4 页，共 4 页", in: app)

        // 切到演算标签：不显示教材的跳转历史；切回教材：同一多级历史仍在。
        app.buttons["editor.tab.\(scratch)"].tap()
        waitForPageIndicator("第 1 页，共 1 页", in: app)
        XCTAssertFalse(jumpBack.exists, "其他标签不应显示教材的返回跳转前按钮")

        app.buttons["editor.tab.\(reader)"].tap()
        waitForPageIndicator("第 4 页，共 4 页", in: app)
        XCTAssertTrue(jumpBack.waitForExistence(timeout: 5) && jumpBack.isHittable)

        // 逐步按相反顺序返回：第 4 页 -> 第 3 页 -> 第 2 页（带原缩放）。
        jumpBack.tap()
        waitForPageIndicator("第 3 页，共 4 页", in: app)
        XCTAssertTrue(jumpBack.exists, "还有上一级历史，按钮应继续显示")

        jumpBack.tap()
        waitForPageIndicator("第 2 页，共 4 页", in: app)
        waitForZoom(near: zoomedPercent, tolerance: 12, in: app)
        XCTAssertTrue(jumpBack.waitForNonExistence(timeout: 5), "全部返回后按钮应收起")

        // 5. 历史中的原页已删除时安全跳过：第 2 页 -> 第 3 页 -> 第 4 页，删除第 3 页后一键直接回到第 2 页。
        openPDFOutline(in: app)
        XCTAssertTrue(chapter1.waitForExistence(timeout: 8))
        chapter1.tap()
        waitForPageIndicator("第 3 页，共 4 页", in: app)
        chapter2.tap()
        waitForPageIndicator("第 4 页，共 4 页", in: app)

        app.buttons["sidebar.tab.pages"].tap()
        let deletePage3 = app.buttons["pages.delete.3"]
        XCTAssertTrue(deletePage3.waitForExistence(timeout: 5))
        deletePage3.tap()
        let confirmDelete = app.alerts.firstMatch.buttons["page.delete.confirm"].firstMatch
        XCTAssertTrue(confirmDelete.waitForExistence(timeout: 5))
        confirmDelete.tap()
        waitForPageIndicator("第 3 页，共 3 页", in: app)
        app.buttons["sidebar.close"].tap()
        Thread.sleep(forTimeInterval: 0.35)

        XCTAssertTrue(jumpBack.exists && jumpBack.isHittable)
        jumpBack.tap()
        waitForPageIndicator("第 2 页，共 3 页", in: app)
        XCTAssertTrue(jumpBack.waitForNonExistence(timeout: 5), "跳过已删页回到最初页后历史应为空")
    }

    // MARK: - #132 纵向模式：PDF 内链与目录返回

    func testVerticalPDFLinkAndOutlineJumpBackRestoresZoomAndPosition() throws {
        let pdfURL = try writeTextbookFixturePDF(name: "jump-back-vertical")
        let app = launch([
            "-resetLibrary", "-resetSettings",
            "-seedPerformancePDF", "1",
            "-settings.fingerDrawing", "NO",
            "-settings.scrollDirection", "vertical",
            "-testImportPDFPath", pdfURL.path
        ])

        openNotebook(named: "PDF 性能测试 1 页", in: app)
        insertAllFixturePDFPages(in: app)

        let viewport = app.scrollViews["editor.viewport"]
        let page2 = app.descendants(matching: .any)["editor.page.2"].firstMatch
        let jumpBack = app.buttons["editor.pdf.jumpBack"]
        XCTAssertTrue(page2.waitForExistence(timeout: 5))

        let zoomedPercent = pinchZoomIn(viewport: viewport, app: app, targetMinimum: 200)
        XCTAssertGreaterThanOrEqual(zoomedPercent, 200)
        panToBottomRight(in: viewport)
        let frameBeforeLink = page2.frame
        XCTAssertLessThan(frameBeforeLink.midX, viewport.frame.midX - 10)

        let link = app.buttons["editor.pdf.link.1"]
        XCTAssertTrue(link.waitForExistence(timeout: 8) && link.isHittable)
        link.tap()
        waitForPageIndicator("第 4 页，共 4 页", in: app)
        waitForZoom(near: zoomedPercent, tolerance: 2, in: app)
        XCTAssertTrue(jumpBack.waitForExistence(timeout: 5))

        jumpBack.tap()
        waitForPageIndicator("第 2 页，共 4 页", in: app)
        waitForZoom(near: zoomedPercent, tolerance: 12, in: app)
        Thread.sleep(forTimeInterval: 0.35)
        let frameAfterBack = page2.frame
        XCTAssertEqual(frameAfterBack.width, frameBeforeLink.width, accuracy: 20)
        XCTAssertEqual(frameAfterBack.minX, frameBeforeLink.minX, accuracy: 28)
        XCTAssertEqual(frameAfterBack.minY, frameBeforeLink.minY, accuracy: 28)
        XCTAssertTrue(jumpBack.waitForNonExistence(timeout: 5))

        // 纵向模式下通过 PDF 目录连续跳到第 3 页、末页第 4 页；收起侧栏不跳回第 3 页，再逐步返回至第 2 页。
        openPDFOutline(in: app)
        let chapter1 = app.buttons["outline.pdf.1"]
        let chapter2 = app.buttons["outline.pdf.2"]
        XCTAssertTrue(chapter1.waitForExistence(timeout: 8))
        XCTAssertTrue(chapter2.waitForExistence(timeout: 8))
        chapter1.tap()
        waitForPageIndicator("第 3 页，共 4 页", in: app)
        chapter2.tap()
        waitForPageIndicator("第 4 页，共 4 页", in: app)
        waitForZoom(near: zoomedPercent, tolerance: 2, in: app)

        app.buttons["sidebar.close"].tap()
        Thread.sleep(forTimeInterval: 0.45)
        waitForPageIndicator("第 4 页，共 4 页", in: app)
        XCTAssertTrue(jumpBack.exists && jumpBack.isHittable)

        jumpBack.tap()
        waitForPageIndicator("第 3 页，共 4 页", in: app)
        jumpBack.tap()
        waitForPageIndicator("第 2 页，共 4 页", in: app)
        waitForZoom(near: zoomedPercent, tolerance: 12, in: app)
        XCTAssertTrue(jumpBack.waitForNonExistence(timeout: 5))

        // 纵向模式下打开侧栏点击最后一个缩略图并收起侧栏，确认不落回前一页。
        app.buttons["editor.pages"].tap()
        XCTAssertTrue(app.buttons["sidebar.tab.pages"].waitForExistence(timeout: 5))
        app.buttons["sidebar.tab.pages"].tap()
        let lastThumb = app.buttons["pages.page.4"]
        XCTAssertTrue(lastThumb.waitForExistence(timeout: 5))
        lastThumb.tap()
        Thread.sleep(forTimeInterval: 0.4)
        waitForPageIndicator("第 4 页，共 4 页", in: app)
        app.buttons["sidebar.close"].tap()
        Thread.sleep(forTimeInterval: 0.45)
        waitForPageIndicator("第 4 页，共 4 页", in: app)
    }

    // MARK: - #131 书架搜索显式路由优先于旧阅读状态，随后标签切换恢复自身进度

    func testExplicitLibrarySearchRouteOverridesSavedPositionThenTabSwitchRestoresProgress() throws {
        let app = launch([
            "-resetLibrary", "-resetSettings", "-seedPerformancePDF", "5",
            "-seedPerformanceNotebook", "1",
            "-settings.fingerDrawing", "NO",
            "-settings.scrollDirection", "horizontal"
        ])

        let pdfName = "PDF 性能测试 5 页"
        let cell = app.descendants(matching: .any)["library.notebook.\(pdfName)"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 60))
        cell.tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.pdf.page.1"].waitForExistence(timeout: 20))
        waitForPageIndicator("第 1 页，共 5 页", in: app)

        // 先在第 1 页放大并保存标签阅读位置。
        let viewport = app.scrollViews["editor.viewport"]
        let zoomedPercent = pinchZoomIn(viewport: viewport, app: app, targetMinimum: 200)
        XCTAssertGreaterThanOrEqual(zoomedPercent, 200)

        // 返回书架，再用书架内容搜索显式跳到第 3 页。
        app.buttons["editor.backToLibrary"].tap()

        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("INKLEAF_PDF_PAGE_003")

        let hit = app.descendants(matching: .any)[
            "library.search.content.\(pdfName).3"
        ].firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 20))
        hit.tap()

        // 显式搜索路由必须进入第 3 页并带入搜索词，不被旧的第 1 页放大状态覆盖。
        waitForPageIndicator("第 3 页，共 5 页", in: app)
        waitForZoom(near: 100, tolerance: 5, in: app)
        let findField = app.textFields["find.field"]
        XCTAssertTrue(findField.waitForExistence(timeout: 10))
        XCTAssertEqual(findField.value as? String, "INKLEAF_PDF_PAGE_003")

        // 关闭搜索边栏，在第 3 页放大；去书架打开“检索演算”后通过标签切回，应恢复第 3 页放大状态而非回到搜索初始状态。
        app.buttons["searchSidebar.close"].tap()
        Thread.sleep(forTimeInterval: 0.35)
        let page3Zoom = pinchZoomIn(viewport: viewport, app: app, targetMinimum: 200)

        app.buttons["editor.backToLibrary"].tap()
        // 清空书架搜索框以回到列表打开“检索演算”。
        let clearButton = app.buttons["Clear text"].firstMatch
        if clearButton.exists { clearButton.tap() }
        let cancelSearch = app.buttons["Cancel"].firstMatch
        if cancelSearch.exists { cancelSearch.tap() }
        openNotebook(named: "性能测试 1 页", in: app)

        let pdfTab = app.buttons["editor.tab.\(pdfName)"]
        XCTAssertTrue(pdfTab.waitForExistence(timeout: 5))
        pdfTab.tap()

        waitForPageIndicator("第 3 页，共 5 页", in: app)
        waitForZoom(near: page3Zoom, tolerance: 12, in: app)
        XCTAssertFalse(app.textFields["find.field"].exists,
                       "普通标签切回不应重新触发旧书架搜索路由")
    }
}
