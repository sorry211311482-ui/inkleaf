import XCTest

/// 末页超滚自动加页：#105 之外的 GoodNotes 风格交互。
final class PullToAddPageUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resetLibrary", "-settings.fingerDrawing", "NO"]
        app.launch()
        return app
    }

    private func setScrollDirection(_ title: String, in app: XCUIApplication) {
        let settings = app.buttons["library.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "书架应有设置按钮")
        settings.tap()
        // “阅读与翻页”位于设置表单底部，先滚动露出选项。
        let form = app.collectionViews.firstMatch
        if form.waitForExistence(timeout: 5) { form.swipeUp() }
        let option = app.buttons[title].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), "设置中应有“\(title)”")
        if !option.isSelected { option.tap() }
        XCTAssertTrue(option.isSelected, "应选中“\(title)”")
        app.buttons["settings.done"].tap()
    }

    private func createNotebook(named name: String, paper: String, in app: XCUIApplication) {
        let createButton = app.buttons["library.emptyState.create"].exists
            ? app.buttons["library.emptyState.create"]
            : app.buttons["library.newNotebook"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10))
        createButton.tap()

        let field = app.textFields["newNotebook.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        let paperButton = app.buttons["newNotebook.paper.\(paper)"]
        if !paperButton.exists {
            // “纸张”在中等高度表单中位于首屏之外；先滚动到选项再点击。
            app.swipeUp()
        }
        XCTAssertTrue(paperButton.waitForExistence(timeout: 5))
        paperButton.tap()
        app.buttons["newNotebook.create"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["library.notebook.\(name)"].waitForExistence(timeout: 5)
        )
    }

    private func openNotebook(named name: String, in app: XCUIApplication) {
        app.descendants(matching: .any)["library.notebook.\(name)"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 10),
            "应进入编辑器并显示第 1 页"
        )
    }

    private func pageIndicator(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts["editor.pageIndicator"]
    }

    private func waitForPageCount(_ label: String, in app: XCUIApplication,
                                  timeout: TimeInterval = 8) -> Bool {
        let indicator = pageIndicator(app)
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", label),
            object: indicator
        )
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    @discardableResult
    private func pullPastEnd(in app: XCUIApplication, horizontal: Bool) -> Bool {
        let viewport = app.scrollViews["editor.viewport"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))

        for _ in 0..<3 {
            if waitForPageCount("第 2 页，共 2 页", in: app, timeout: 0.5) { return true }
            if horizontal {
                let start = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
                let end = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5))
                start.press(forDuration: 0.15, thenDragTo: end,
                            withVelocity: .fast, thenHoldForDuration: 0.2)
            } else {
                let start = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88))
                let end = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08))
                start.press(forDuration: 0.15, thenDragTo: end,
                            withVelocity: .fast, thenHoldForDuration: 0.2)
            }
            if waitForPageCount("第 2 页，共 2 页", in: app, timeout: 5) { return true }
        }
        return false
    }

    private func assertPageTemplate(_ index: Int, title: String, in app: XCUIApplication) {
        let page = app.descendants(matching: .any)["editor.page.\(index)"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10), "第 \(index) 页应存在")
        XCTAssertEqual(page.value as? String, title,
                       "第 \(index) 页应继承笔记本默认的\(title)纸张")
    }

    // MARK: - 横向翻页

    func testHorizontalPullPastLastPageAddsDefaultGridPage() throws {
        let app = launchApp()
        setScrollDirection("横向翻页", in: app)
        createNotebook(named: "PullHorizontal", paper: "grid", in: app)
        openNotebook(named: "PullHorizontal", in: app)
        XCTAssertTrue(waitForPageCount("第 1 页，共 1 页", in: app))

        XCTAssertTrue(pullPastEnd(in: app, horizontal: true),
                      "在横向末页继续向左拖动超过阈值应自动新增一页")
        XCTAssertTrue(waitForPageCount("第 2 页，共 2 页", in: app))
        assertPageTemplate(2, title: "方格", in: app)
        XCTAssertTrue(app.scrollViews["editor.viewport"].exists, "加页后编辑器应保持可用")
    }

    // MARK: - 纵向连续滚动

    func testVerticalPullPastLastPageAddsDefaultDottedPage() throws {
        let app = launchApp()
        setScrollDirection("纵向连续滚动", in: app)
        createNotebook(named: "PullVertical", paper: "dotted", in: app)
        openNotebook(named: "PullVertical", in: app)
        XCTAssertTrue(waitForPageCount("第 1 页，共 1 页", in: app))

        XCTAssertTrue(pullPastEnd(in: app, horizontal: false),
                      "在纵向末页底部继续上拉超过阈值应自动新增一页")
        XCTAssertTrue(waitForPageCount("第 2 页，共 2 页", in: app))
        assertPageTemplate(2, title: "点阵", in: app)
        XCTAssertTrue(app.scrollViews["editor.viewport"].exists, "加页后编辑器应保持可用")
    }
}
