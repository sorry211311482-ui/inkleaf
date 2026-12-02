import XCTest

/// UI 测试：模拟用户操作做端到端验证。
final class InkleafUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp(resetLibrary: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = resetLibrary ? ["-resetLibrary"] : []
        app.launch()
        return app
    }

    func testAppLaunchesToLibrary() throws {
        let app = launchApp(resetLibrary: false)
        XCTAssertTrue(
            app.buttons["library.newNotebook"].waitForExistence(timeout: 10),
            "启动后应进入书架"
        )
    }

    func testEmptyLibraryShowsGuide() throws {
        let app = launchApp(resetLibrary: true)
        XCTAssertTrue(
            app.staticTexts["还没有笔记本"].waitForExistence(timeout: 10),
            "首次启动应显示空书架引导"
        )
    }

    func testCreateNotebookFromEmptyState() throws {
        let app = launchApp(resetLibrary: true)
        XCTAssertTrue(app.staticTexts["还没有笔记本"].waitForExistence(timeout: 10))

        app.buttons["library.emptyState.create"].tap()

        let nameField = app.textFields["newNotebook.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText("Math")

        app.buttons["newNotebook.cover.ocean"].tap()
        app.buttons["newNotebook.paper.grid"].tap()
        app.buttons["newNotebook.create"].tap()

        let cell = app.descendants(matching: .any)["library.notebook.Math"]
        XCTAssertTrue(cell.waitForExistence(timeout: 5), "创建后书架应出现笔记本")
        XCTAssertTrue(app.staticTexts["Math"].exists)
    }

    func testOpenNotebookFromShelf() throws {
        let app = launchApp(resetLibrary: true)
        XCTAssertTrue(app.staticTexts["还没有笔记本"].waitForExistence(timeout: 10))

        app.buttons["library.emptyState.create"].tap()
        let nameField = app.textFields["newNotebook.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText("Math")
        app.buttons["newNotebook.create"].tap()

        let cell = app.descendants(matching: .any)["library.notebook.Math"]
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        cell.tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["editor.placeholder"].waitForExistence(timeout: 5),
            "点击笔记本应进入编辑器"
        )

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(
            app.buttons["library.newNotebook"].waitForExistence(timeout: 5),
            "返回后应回到书架"
        )
    }

    func testNotebookSurvivesRelaunch() throws {
        var app = launchApp(resetLibrary: true)
        XCTAssertTrue(app.staticTexts["还没有笔记本"].waitForExistence(timeout: 10))
        app.buttons["library.emptyState.create"].tap()
        let nameField = app.textFields["newNotebook.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText("Persist")
        app.buttons["newNotebook.create"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["library.notebook.Persist"].waitForExistence(timeout: 5))

        app.terminate()
        app = launchApp(resetLibrary: false)

        XCTAssertTrue(
            app.descendants(matching: .any)["library.notebook.Persist"].waitForExistence(timeout: 10),
            "重启后笔记本应仍然存在"
        )
    }
}
