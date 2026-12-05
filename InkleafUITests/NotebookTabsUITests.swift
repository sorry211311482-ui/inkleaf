import XCTest

/// #114 顶部多笔记本标签栏 + 默认横向整页翻页。
final class NotebookTabsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-resetLibrary", "-resetSettings",
            "-settings.fingerDrawing", "NO"
        ]
        app.launch()
        return app
    }

    private func createNotebook(named name: String, in app: XCUIApplication) {
        let createButton = app.buttons["library.emptyState.create"].exists
            ? app.buttons["library.emptyState.create"]
            : app.buttons["library.newNotebook"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10))
        createButton.tap()

        let field = app.textFields["newNotebook.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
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

    func testTabsSwitchCloseAndReturnToLibrary() throws {
        let app = launchApp()

        createNotebook(named: "Notebook A", in: app)
        openNotebook(named: "Notebook A", in: app)
        app.buttons["editor.addPage"].tap()
        XCTAssertTrue(app.buttons["newPage.add"].waitForExistence(timeout: 5))
        app.buttons["newPage.add"].tap()
        waitForPageIndicator("第 2 页，共 2 页", in: app)
        app.buttons["editor.backToLibrary"].tap()
        XCTAssertTrue(app.buttons["library.newNotebook"].waitForExistence(timeout: 5))

        createNotebook(named: "Notebook B", in: app)
        openNotebook(named: "Notebook B", in: app)

        let tabA = app.buttons["editor.tab.Notebook A"]
        let tabB = app.buttons["editor.tab.Notebook B"]
        XCTAssertTrue(tabA.waitForExistence(timeout: 5), "标签栏应显示 Notebook A")
        XCTAssertTrue(tabB.waitForExistence(timeout: 5), "标签栏应显示 Notebook B")
        XCTAssertTrue(app.buttons["editor.tab.close.Notebook B"].exists)

        tabA.tap()
        waitForPageIndicator("第 2 页，共 2 页", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.2"].waitForExistence(timeout: 5),
                      "切换回 Notebook A 应保留上次第 2 页")

        app.buttons["editor.tab.close.Notebook B"].tap()
        let removed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: tabB
        )
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 5), .completed,
                       "关闭后 Notebook B 标签应消失")

        app.buttons["editor.backToLibrary"].tap()
        XCTAssertTrue(app.buttons["library.newNotebook"].waitForExistence(timeout: 5),
                      "返回书架按钮应正常工作")
    }

    func testNewNotebookDefaultsToHorizontalAndLightPullAddsPage() throws {
        let app = launchApp()
        createNotebook(named: "Default Horizontal", in: app)
        openNotebook(named: "Default Horizontal", in: app)
        waitForPageIndicator("第 1 页，共 1 页", in: app)

        let viewport = app.scrollViews["editor.viewport"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        let page = app.descendants(matching: .any)["editor.page.1"].firstMatch
        XCTAssertTrue(
            viewport.frame.insetBy(dx: -1, dy: -1).contains(page.frame),
            "新笔记本默认应整页落在横向翻页视口内，页框 \(page.frame)，视口 \(viewport.frame)"
        )

        // 默认横向末页轻拉：距离明显小于旧阈值对应的手感，仍应触发加页。
        let start = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.5))
        let end = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
        start.press(forDuration: 0.15, thenDragTo: end,
                    withVelocity: .fast, thenHoldForDuration: 0.2)
        waitForPageIndicator("第 2 页，共 2 页", in: app)
    }
}
