import XCTest

/// 「更多（…）」气泡菜单：#110 快捷操作、#111 模板与跳页、#112 清除/删除页面。
final class EditorMoreMenuUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp(fingerDrawing: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-resetLibrary",
            "-settings.fingerDrawing", fingerDrawing ? "YES" : "NO"
        ]
        app.launch()
        return app
    }

    private func createNotebook(named name: String, paper: String? = nil, in app: XCUIApplication) {
        let createButton = app.buttons["library.emptyState.create"].exists
            ? app.buttons["library.emptyState.create"]
            : app.buttons["library.newNotebook"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10))
        createButton.tap()

        let field = app.textFields["newNotebook.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)

        if let paper {
            let paperButton = app.buttons["newNotebook.paper.\(paper)"]
            if !paperButton.exists { app.swipeUp() }
            XCTAssertTrue(paperButton.waitForExistence(timeout: 5))
            paperButton.tap()
        }
        app.buttons["newNotebook.create"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["library.notebook.\(name)"].waitForExistence(timeout: 5)
        )
    }

    private func openNotebook(named name: String, in app: XCUIApplication) {
        app.descendants(matching: .any)["library.notebook.\(name)"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 10)
        )
    }

    private func openMoreMenu(in app: XCUIApplication) {
        let more = app.buttons["editor.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10), "编辑器右上角应有更多按钮")
        more.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.more.pageHeader"].waitForExistence(timeout: 5),
            "更多菜单应以气泡卡片弹出并显示页眉"
        )
    }

    private func waitForPageIndicator(_ label: String, in app: XCUIApplication,
                                      timeout: TimeInterval = 8) {
        let indicator = app.staticTexts["editor.pageIndicator"]
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", label),
            object: indicator
        )
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed,
                       "页码应变为“\(label)”，实际“\(indicator.label)”")
    }

    private func duplicateCurrentPage(in app: XCUIApplication) {
        openMoreMenu(in: app)
        let duplicate = app.buttons["editor.more.duplicate"]
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5))
        duplicate.tap()
        waitForPageIndicator("第 2 页，共 2 页", in: app)
    }

    private func darkPixelCount(around coordinate: XCUICoordinate,
                                width: CGFloat = 150,
                                height: CGFloat = 100) -> Int {
        let image = XCUIScreen.main.screenshot().image
        let point = coordinate.screenPoint
        let region = CGRect(x: point.x - width / 2, y: point.y - height / 2,
                            width: width, height: height)
        let pixelRegion = region.applying(CGAffineTransform(scaleX: image.scale, y: image.scale))
        guard let crop = image.cgImage?.cropping(to: pixelRegion) else { return 0 }
        let pixelWidth = crop.width
        let pixelHeight = crop.height
        guard pixelWidth > 0, pixelHeight > 0 else { return 0 }
        var buffer = [UInt8](repeating: 0, count: pixelWidth * pixelHeight * 4)
        guard let context = CGContext(
            data: &buffer,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: pixelWidth * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0 }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        var count = 0
        for offset in stride(from: 0, to: buffer.count, by: 4) {
            let brightness = 0.299 * Double(buffer[offset])
                + 0.587 * Double(buffer[offset + 1])
                + 0.114 * Double(buffer[offset + 2])
            if brightness < 110 { count += 1 }
        }
        return count
    }

    // MARK: - #110 PDF 页页眉与模板禁用

    func testMoreMenuShowsPDFPageHeaderAndDisablesTemplate() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-resetLibrary", "-seedPerformancePDF", "5",
            "-settings.fingerDrawing", "NO"
        ]
        app.launch()

        let name = "PDF 性能测试 5 页"
        let cell = app.descendants(matching: .any)["library.notebook.\(name)"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 120), "应生成 PDF 测试笔记本")
        cell.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.pdf.page.1"].waitForExistence(timeout: 20)
        )

        openMoreMenu(in: app)
        let header = app.descendants(matching: .any)["editor.more.pageHeader"].firstMatch
        XCTAssertEqual(header.label, "页面 1 / 5")

        let template = app.buttons["editor.more.template"]
        XCTAssertTrue(template.waitForExistence(timeout: 5))
        XCTAssertFalse(template.isEnabled, "PDF 页面不可更改模板")
    }

    // MARK: - #110 页眉与快捷操作

    func testMoreMenuHeaderBookmarkAndDuplicate() throws {
        let app = launchApp()
        createNotebook(named: "MoreActions", in: app)
        openNotebook(named: "MoreActions", in: app)
        waitForPageIndicator("第 1 页，共 1 页", in: app)

        openMoreMenu(in: app)
        let header = app.descendants(matching: .any)["editor.more.pageHeader"].firstMatch
        XCTAssertEqual(header.label, "页面 1 / 1")

        let bookmark = app.buttons["editor.more.bookmark"]
        XCTAssertTrue(bookmark.waitForExistence(timeout: 5))
        XCTAssertEqual(bookmark.label, "添加到书签")
        bookmark.tap()
        let added = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "移除书签"),
            object: bookmark
        )
        XCTAssertEqual(XCTWaiter.wait(for: [added], timeout: 5), .completed,
                       "点击后应切换为移除书签")

        let duplicate = app.buttons["editor.more.duplicate"]
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5))
        duplicate.tap()
        waitForPageIndicator("第 2 页，共 2 页", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.2"].waitForExistence(timeout: 5),
                      "拷贝页面后应出现第 2 页")
    }

    // MARK: - #111 更改模板与前往页面

    func testMoreMenuChangesTemplateAndJumpsToPage() throws {
        let app = launchApp()
        createNotebook(named: "MorePageTools", in: app)
        openNotebook(named: "MorePageTools", in: app)
        waitForPageIndicator("第 1 页，共 1 页", in: app)
        duplicateCurrentPage(in: app)

        openMoreMenu(in: app)
        let template = app.buttons["editor.more.template"]
        XCTAssertTrue(template.waitForExistence(timeout: 5))
        template.tap()

        let grid = app.buttons["editor.more.template.grid"]
        XCTAssertTrue(grid.waitForExistence(timeout: 5), "应展开纸张模板选项")
        grid.tap()

        let page2 = app.descendants(matching: .any)["editor.page.2"].firstMatch
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "方格"),
            object: page2
        )
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed,
                       "当前页模板应实时变为方格")

        let field = app.textFields["editor.more.gotoPage.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "前往页面行应内置页码输入框")
        field.tap()
        field.typeText("1")

        let go = app.buttons["editor.more.gotoPage.go"].firstMatch
        XCTAssertTrue(go.waitForExistence(timeout: 5))
        let enabled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isEnabled == true"),
            object: go
        )
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 3), .completed)

        // iPad 的 numberPad 为浮动键盘，先收起键盘再点击行内“跳转”。
        let hideKeyboard = app.buttons["Hide keyboard"].firstMatch
        if hideKeyboard.waitForExistence(timeout: 2) {
            hideKeyboard.tap()
        }
        let hittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isHittable == true"),
            object: go
        )
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: 3), .completed)
        go.tap()
        waitForPageIndicator("第 1 页，共 2 页", in: app)
        XCTAssertFalse(
            app.descendants(matching: .any)["editor.more.pageHeader"].exists,
            "行内跳转后更多气泡应收起"
        )
    }

    // MARK: - #112 清除笔迹与删除页面

    func testMoreMenuClearsInkAndDeletesPage() throws {
        let app = launchApp(fingerDrawing: true)
        createNotebook(named: "MoreDanger", paper: "blank", in: app)
        openNotebook(named: "MoreDanger", in: app)
        waitForPageIndicator("第 1 页，共 1 页", in: app)
        duplicateCurrentPage(in: app)

        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        Thread.sleep(forTimeInterval: 2.5)
        let before = darkPixelCount(around: center)

        center.withOffset(CGVector(dx: -55, dy: 0))
            .press(forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: 55, dy: 8)))
        Thread.sleep(forTimeInterval: 0.8)
        let afterDraw = darkPixelCount(around: center)
        print("INKLEAF_MORE_UI darkBefore=\(before) darkAfterDraw=\(afterDraw)")
        XCTAssertGreaterThan(afterDraw, before, "第 2 页应能用手指画出笔迹")

        openMoreMenu(in: app)
        let clear = app.buttons["editor.more.clearPage"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        clear.tap()
        Thread.sleep(forTimeInterval: 0.8)
        let afterClear = darkPixelCount(around: center)
        print("INKLEAF_MORE_UI darkAfterClear=\(afterClear)")
        XCTAssertLessThan(afterClear, afterDraw, "清除页面后当前页笔迹应立即消失")
        XCTAssertLessThanOrEqual(afterClear, before + 8, "清除后应回到近乎空白")

        openMoreMenu(in: app)
        let delete = app.buttons["editor.more.deletePage"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        XCTAssertTrue(delete.isEnabled)
        delete.tap()
        waitForPageIndicator("第 1 页，共 1 页", in: app)

        openMoreMenu(in: app)
        let deleteAgain = app.buttons["editor.more.deletePage"]
        XCTAssertTrue(deleteAgain.waitForExistence(timeout: 5))
        XCTAssertFalse(deleteAgain.isEnabled, "仅剩一页时删除按钮应禁用")
    }
}
