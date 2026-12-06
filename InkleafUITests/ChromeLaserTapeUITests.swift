import XCTest

final class ChromeLaserTapeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func createNotebook(_ name: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-resetLibrary", "-resetSettings",
            "-settings.fingerDrawing", "YES"
        ]
        app.launch()
        let create = app.buttons["library.emptyState.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        create.tap()
        let nameField = app.textFields["newNotebook.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText(name)
        app.buttons["newNotebook.create"].tap()
        openNotebook(name, in: app)
        return app
    }

    private func openNotebook(_ name: String, in app: XCUIApplication) {
        let notebook = app.descendants(matching: .any)["library.notebook.\(name)"].firstMatch
        XCTAssertTrue(notebook.waitForExistence(timeout: 10))
        notebook.tap()
        XCTAssertTrue(page(1, in: app).waitForExistence(timeout: 10))
    }

    private func page(_ number: Int, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["editor.page.\(number)"].firstMatch
    }

    private func indicator(_ label: String, in app: XCUIApplication) {
        let indicator = app.staticTexts["editor.pageIndicator"]
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label),
                                                       object: indicator)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 8), .completed)
    }

    private func stroke(on page: XCUIElement, from x: CGFloat, to endX: CGFloat, y: CGFloat) {
        let start = page.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        let end = page.coordinate(withNormalizedOffset: CGVector(dx: endX, dy: y))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0.05)
    }

    func testReadOnlyHidesOptionsAndSingleFingerTurnsPageWithoutDrawing() {
        let app = createNotebook("Reading")
        let undo = app.buttons["tool.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        app.buttons["editor.addPage"].tap()
        let confirm = app.buttons["newPage.add"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        indicator("第 2 页，共 2 页", in: app)
        let toggle = app.buttons["editor.readOnlyToggle"]
        toggle.tap()
        XCTAssertTrue(toggle.isSelected)
        XCTAssertTrue(undo.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["tool.quickColor.blue"].exists)

        stroke(on: page(2, in: app), from: 0.20, to: 0.84, y: 0.54)
        indicator("第 1 页，共 2 页", in: app)
        toggle.tap()
        XCTAssertFalse(toggle.isSelected)
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertFalse(undo.isEnabled, "阅读翻页不应写入笔迹")
        XCTAssertTrue(app.buttons["tool.quickColor.blue"].exists)
    }

    func testActiveTabInfoRenamesLibraryAndTab() {
        let app = createNotebook("Algebra")
        app.buttons["editor.tab.info"].tap()
        let name = app.textFields["editor.tab.info.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Algebra")
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Algebra".count) + "Proofs")
        app.buttons["editor.tab.info.done"].tap()
        XCTAssertTrue(app.buttons["editor.tab.Proofs"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["editor.tab.Algebra"].exists)
        app.buttons["editor.backToLibrary"].tap()
        openNotebook("Proofs", in: app)
        XCTAssertTrue(app.buttons["editor.tab.Proofs"].exists)
    }

    func testTextPresetAndDismissibleGuideBeforeTyping() {
        let app = createNotebook("Text style")
        app.buttons["tool.text"].tap()
        let size = app.buttons["tool.textPreset.size"]
        XCTAssertTrue(size.waitForExistence(timeout: 5))
        for id in ["color", "font", "bold", "italic", "align"] {
            XCTAssertTrue(app.descendants(matching: .any)["tool.textPreset.\(id)"].firstMatch.exists, id)
        }
        size.tap()
        app.buttons["tool.textPreset.size.40"].tap()
        XCTAssertEqual(size.value as? String, "40 pt")
        let bold = app.buttons["tool.textPreset.bold"]
        let initialBold = bold.isSelected
        bold.tap()
        XCTAssertNotEqual(bold.isSelected, initialBold)

        let close = app.buttons["editor.textGuide.close"]
        XCTAssertTrue(close.exists)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        page(1, in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.36, dy: 0.32)).tap()
        let input = app.textViews["editor.text.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertFalse(size.exists)
        input.typeText("Premise")
        app.buttons["tool.pen"].tap()

        app.buttons["editor.backToLibrary"].tap()
        openNotebook("Text style", in: app)
        app.buttons["tool.text"].tap()
        XCTAssertTrue(size.waitForExistence(timeout: 5))
        XCTAssertEqual(size.value as? String, "40 pt")
        XCTAssertNotEqual(bold.isSelected, initialBold)
    }

    func testLaserDoesNotAddUndoAndTapeCanRevealUndoDeleteAndReopen() {
        let app = createNotebook("Recall")
        let firstPage = page(1, in: app)
        let undo = app.buttons["tool.undo"]
        let strips = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "editor.tape.strip."))
        app.buttons["tool.laser"].tap()
        XCTAssertTrue(app.buttons["tool.laser.style.trail"].isSelected)
        XCTAssertTrue(app.buttons["tool.laser.color.red"].isSelected)
        stroke(on: firstPage, from: 0.25, to: 0.68, y: 0.40)
        let trace = app.descendants(matching: .any)["editor.laser.trace"].firstMatch
        XCTAssertTrue(trace.waitForExistence(timeout: 1), "滑动应先显示激光")
        XCTAssertTrue(trace.waitForNonExistence(timeout: 5), "激光必须自动淡出")
        XCTAssertFalse(undo.isEnabled, "激光滑动不能进入撤销栈")
        XCTAssertEqual(strips.count, 0)

        app.buttons["tool.tape"].tap()
        app.buttons["tool.tape.width.38"].tap()
        XCTAssertTrue(app.buttons["tool.tape.width.38"].isSelected)
        stroke(on: firstPage, from: 0.25, to: 0.68, y: 0.48)
        let strip = strips.firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        XCTAssertEqual(strip.value as? String, "已遮挡")
        XCTAssertTrue(undo.isEnabled)
        undo.tap()
        XCTAssertTrue(strip.waitForNonExistence(timeout: 5))
        app.buttons["tool.redo"].tap()
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        strip.tap()
        XCTAssertEqual(strip.value as? String, "已揭开")

        app.buttons["editor.readOnlyToggle"].tap()
        strip.tap()
        XCTAssertEqual(strip.value as? String, "已遮挡")
        strip.tap()
        XCTAssertEqual(strip.value as? String, "已揭开")
        app.buttons["editor.backToLibrary"].tap()
        openNotebook("Recall", in: app)
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        XCTAssertEqual(strips.count, 1)
        XCTAssertEqual(strip.value as? String, "已揭开")
        XCTAssertFalse(undo.isEnabled)

        strip.press(forDuration: 1)
        let delete = app.buttons["editor.tape.delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertTrue(strip.waitForNonExistence(timeout: 5))
        undo.tap()
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        XCTAssertEqual(strip.value as? String, "已揭开")
    }
}
