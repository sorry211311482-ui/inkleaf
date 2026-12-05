import XCTest

/// #115 Apple Pencil Pro 捏压动作设置、HUD 与快捷工具盘。
final class PencilSqueezeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp(reset: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = (reset ? ["-resetLibrary"] : [])
            + ["-pencilTestTrigger", "-settings.fingerDrawing", "NO"]
        app.launch()
        return app
    }

    private func openSettings(in app: XCUIApplication) {
        let settings = app.buttons["library.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
    }

    private func squeezePicker(in app: XCUIApplication) -> XCUIElement {
        let button = app.buttons["settings.pencilSqueeze"].firstMatch
        if button.exists { return button }
        return app.descendants(matching: .any)["settings.pencilSqueeze"].firstMatch
    }

    private func setSqueezeAction(_ title: String, in app: XCUIApplication) {
        openSettings(in: app)
        let picker = squeezePicker(in: app)
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "设置中应有捏压动作")
        picker.tap()

        let option = app.buttons[title].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5),
                      "捏压动作菜单应包含“\(title)”")
        option.tap()
        app.buttons["settings.done"].tap()
    }

    private func currentSqueezeValue(in app: XCUIApplication) -> String {
        let picker = squeezePicker(in: app)
        if let value = picker.value as? String, !value.isEmpty { return value }
        return picker.label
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

    private func triggerSqueeze(in app: XCUIApplication) {
        let trigger = app.buttons["editor.test.pencilSqueeze"]
        XCTAssertTrue(trigger.waitForExistence(timeout: 5), "测试参数应显示捏压触发按钮")
        trigger.tap()
    }

    private func hud(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["editor.pencilHUD"].firstMatch
    }

    private func assertHUD(_ text: String, in app: XCUIApplication,
                           timeout: TimeInterval = 3) {
        let element = hud(in: app)
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", text),
            object: element
        )
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed,
                       "HUD 应显示“\(text)”，实际“\(element.label)”")
    }

    // MARK: - 设置持久化

    func testPencilSqueezeSettingPersistsAndUndoAction() throws {
        var app = launchApp(reset: true)
        createNotebook(named: "PencilPersist", in: app)
        setSqueezeAction("撤销上一笔", in: app)

        app.terminate()
        app = launchApp(reset: false)
        openSettings(in: app)
        XCTAssertTrue(currentSqueezeValue(in: app).contains("撤销上一笔"),
                      "捏压动作选择应在重启后保留，实际“\(currentSqueezeValue(in: app))”")
        app.buttons["settings.done"].tap()

        openNotebook(named: "PencilPersist", in: app)
        triggerSqueeze(in: app)
        assertHUD("已撤销", in: app)
    }

    // MARK: - 切换橡皮擦

    func testSqueezeTogglesEraserAndBackToPenWithHUD() throws {
        let app = launchApp(reset: true)
        createNotebook(named: "PencilToggle", in: app)
        setSqueezeAction("切换当前工具与橡皮擦", in: app)
        openNotebook(named: "PencilToggle", in: app)

        triggerSqueeze(in: app)
        assertHUD("橡皮擦", in: app)

        triggerSqueeze(in: app)
        assertHUD("钢笔", in: app)
    }

    // MARK: - 快捷工具盘

    func testSqueezeShowsToolPaletteAndSelectsEraser() throws {
        let app = launchApp(reset: true)
        createNotebook(named: "PencilPalette", in: app)
        setSqueezeAction("呼出快捷工具盘", in: app)
        openNotebook(named: "PencilPalette", in: app)

        triggerSqueeze(in: app)
        for identifier in ["pencilPalette.pen", "pencilPalette.marker",
                           "pencilPalette.eraser", "pencilPalette.lasso"] {
            XCTAssertTrue(app.buttons[identifier].waitForExistence(timeout: 3),
                          "快捷工具盘应显示 \(identifier)")
        }

        app.buttons["pencilPalette.eraser"].tap()
        let palette = app.buttons["pencilPalette.pen"]
        let closed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: palette
        )
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 5), .completed,
                       "选择工具后快捷工具盘应关闭")
        assertHUD("橡皮擦", in: app)
    }
}
