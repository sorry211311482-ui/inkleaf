import XCTest

/// #120：更多菜单内联前往页码，以及 GoodNotes 风格分组「分享和导出」气泡卡片。
final class MoreAndSharePopoverUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resetLibrary", "-settings.fingerDrawing", "NO"]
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

    private func openMoreMenu(in app: XCUIApplication) {
        let more = app.buttons["editor.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10), "编辑器右上角应有更多按钮")
        more.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.more.pageHeader"].waitForExistence(timeout: 5),
            "更多菜单应以气泡卡片弹出并显示页眉"
        )
    }

    private func duplicatePage(in app: XCUIApplication, expecting label: String) {
        openMoreMenu(in: app)
        let duplicate = app.buttons["editor.more.duplicate"]
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5))
        duplicate.tap()
        waitForPageIndicator(label, in: app)
    }

    // MARK: - 内联前往页码

    func testMoreMenuInlineGoToPageJumpsAndDismissesPopover() throws {
        let app = launchApp()
        createNotebook(named: "InlineGoto", in: app)
        openNotebook(named: "InlineGoto", in: app)
        waitForPageIndicator("第 1 页，共 1 页", in: app)

        duplicatePage(in: app, expecting: "第 2 页，共 2 页")
        duplicatePage(in: app, expecting: "第 3 页，共 3 页")

        openMoreMenu(in: app)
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
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 3), .completed,
                       "输入合法页码后跳转按钮应可用")

        // iPad 的 numberPad 是浮动键盘，其全屏消失区会先吃掉外部点击；
        // 先收起键盘，再点击行内“跳转”按钮。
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

        waitForPageIndicator("第 1 页，共 3 页", in: app)
        XCTAssertFalse(
            app.descendants(matching: .any)["editor.more.pageHeader"].waitForExistence(timeout: 1),
            "行内跳转后更多气泡应自动收起"
        )
    }

    // MARK: - 分享和导出气泡卡片

    func testSharePopoverListsExportGroupsAndOpensShareSheet() throws {
        let app = launchApp()
        createNotebook(named: "SharePanel", in: app)
        openNotebook(named: "SharePanel", in: app)

        let share = app.buttons["editor.share"]
        XCTAssertTrue(share.waitForExistence(timeout: 10))
        share.tap()

        XCTAssertTrue(app.staticTexts["分享和导出"].waitForExistence(timeout: 5),
                      "分享按钮应弹出「分享和导出」气泡卡片")
        XCTAssertTrue(app.staticTexts["导出当前页"].exists)
        XCTAssertTrue(app.staticTexts["全部导出"].exists)
        XCTAssertTrue(app.staticTexts["打印"].exists)

        let identifiers = [
            "editor.export.pdfCurrent",
            "editor.export.imageCurrent",
            "editor.export.pdfAll",
            "editor.export.native",
            "editor.export.print"
        ]
        for identifier in identifiers {
            XCTAssertTrue(app.buttons[identifier].waitForExistence(timeout: 3),
                          "分享气泡应包含导出项 \(identifier)")
        }

        app.buttons["editor.export.pdfAll"].tap()
        XCTAssertTrue(
            app.otherElements["ActivityListView"].waitForExistence(timeout: 8),
            "点击导出后应弹出系统分享面板"
        )
        XCTAssertFalse(
            app.staticTexts["分享和导出"].exists,
            "触发导出后分享气泡应先收起"
        )
    }
}
