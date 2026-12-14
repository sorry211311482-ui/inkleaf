import XCTest

/// #99 滚动方向：横向整页翻页，并可切回纵向连续滚动。
final class ScrollDirectionUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        // 让手指用于滚动，便于在画布上做整页滑动。
        app.launchArguments = ["-resetLibrary", "-settings.fingerDrawing", "NO"]
        app.launch()
        return app
    }

    private func createNotebook(named name: String, in app: XCUIApplication) {
        let createButton = app.buttons["library.emptyState.create"].exists
            ? app.buttons["library.emptyState.create"]
            : app.buttons["library.newNotebook"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10), "书架应有新建笔记本按钮")
        createButton.tap()

        let nameField = app.textFields["newNotebook.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText(name)
        app.buttons["newNotebook.create"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["library.notebook.\(name)"].waitForExistence(timeout: 5),
            "创建后书架应出现笔记本"
        )
    }

    private func waitForPageIndicator(_ label: String, in app: XCUIApplication,
                                      timeout: TimeInterval = 10) {
        let indicator = app.staticTexts["editor.pageIndicator"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 5), "编辑器应显示页码指示")
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", label),
            object: indicator
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [expectation], timeout: timeout), .completed,
            "页码应变为“\(label)”，实际为“\(indicator.label)”"
        )
    }

    private func addPage(expecting index: Int, in app: XCUIApplication) {
        app.buttons["editor.addPage"].tap()
        app.buttons["newPage.add"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.\(index)"].waitForExistence(timeout: 5),
            "添加后应出现第 \(index) 页"
        )
    }

    func testHorizontalPagingAndBackToVertical() throws {
        let app = launchApp()

        // 书架设置：切成横向翻页。
        XCTAssertTrue(app.buttons["library.settings"].waitForExistence(timeout: 10))
        app.buttons["library.settings"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))

        // “阅读与翻页”在表单底部，先滚动露出分段选择器。
        let settingsForm = app.collectionViews.firstMatch
        XCTAssertTrue(settingsForm.waitForExistence(timeout: 5))
        settingsForm.swipeUp()

        let verticalOption = app.buttons["纵向连续滚动"].firstMatch
        XCTAssertTrue(verticalOption.waitForExistence(timeout: 5), "设置中应有纵向连续滚动选项")
        if !verticalOption.isSelected { verticalOption.tap() }

        let horizontalOption = app.buttons["横向翻页"].firstMatch
        XCTAssertTrue(horizontalOption.exists, "设置中应有横向翻页选项")
        horizontalOption.tap()
        XCTAssertTrue(horizontalOption.isSelected, "点击后应选中横向翻页")
        app.buttons["settings.done"].tap()

        createNotebook(named: "ScrollDirection", in: app)
        app.descendants(matching: .any)["library.notebook.ScrollDirection"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5),
                      "应进入编辑器")

        addPage(expecting: 2, in: app)
        addPage(expecting: 3, in: app)

        // 回到第 1 页。
        app.buttons["editor.pages"].tap()
        XCTAssertTrue(app.buttons["pages.page.1"].waitForExistence(timeout: 5))
        app.buttons["pages.page.1"].tap()
        waitForPageIndicator("第 1 页，共 3 页", in: app)

        let viewport = app.scrollViews["editor.viewport"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))

        // 横向模式：整页按宽高比完整落在当前视口内。
        let firstPage = app.descendants(matching: .any)["editor.page.1"]
        XCTAssertTrue(firstPage.waitForExistence(timeout: 5))
        XCTAssertTrue(
            viewport.frame.insetBy(dx: -1, dy: -1).contains(firstPage.frame),
            "第 1 页应完整位于视口内，页框 \(firstPage.frame)，视口 \(viewport.frame)"
        )
        XCTAssertLessThan(firstPage.frame.width, viewport.frame.width, "页纸两侧应留有边距")
        XCTAssertEqual(
            firstPage.frame.width / firstPage.frame.height, 210.0 / 297.0, accuracy: 0.02,
            "页纸应按 A4 宽高比完整显示"
        )

        viewport.swipeLeft()
        waitForPageIndicator("第 2 页，共 3 页", in: app)
        let secondPage = app.descendants(matching: .any)["editor.page.2"]
        XCTAssertTrue(
            viewport.frame.insetBy(dx: -1, dy: -1).contains(secondPage.frame),
            "翻页后第 2 页应完整位于视口内"
        )

        viewport.swipeLeft()
        waitForPageIndicator("第 3 页，共 3 页", in: app)

        viewport.swipeRight()
        waitForPageIndicator("第 2 页，共 3 页", in: app)

        // 编辑器更多菜单 → 书写与翻页设置：切回纵向连续滚动。
        app.buttons["editor.more"].tap()
        let settingsInMore = app.buttons["editor.more.settings"]
        XCTAssertTrue(settingsInMore.waitForExistence(timeout: 5), "更多菜单中应有书写与翻页设置入口")
        settingsInMore.tap()
        let verticalInSheet = app.buttons["纵向连续滚动"].firstMatch
        if !verticalInSheet.exists {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(verticalInSheet.waitForExistence(timeout: 5), "编辑器设置中应有纵向选项")
        verticalInSheet.tap()
        app.buttons["完成"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["editor.page.2"].waitForExistence(timeout: 5),
                      "纵向模式应正常显示当前页")
        XCTAssertEqual(app.staticTexts["editor.pageIndicator"].label, "第 2 页，共 3 页",
                       "切回纵向时应保持当前页")
    }
}
