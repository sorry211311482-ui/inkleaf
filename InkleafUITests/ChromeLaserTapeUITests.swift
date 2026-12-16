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

    func testDeleteNormalAndOversizedTextBoxFromTopBarAndUndo() throws {
        let app = createNotebook("TextBoxDelete")
        let firstPage = page(1, in: app)
        let undo = app.buttons["tool.undo"]
        let deleteButton = app.buttons["textBox.delete"]
        let selectedBox = app.descendants(matching: .any)["editor.text.selected"].firstMatch
        let textBoxes = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "page.text."))

        app.buttons["tool.text"].tap()
        XCTAssertTrue(app.buttons["tool.textPreset.size"].waitForExistence(timeout: 5))
        XCTAssertFalse(deleteButton.exists, "未选中文本框时顶部格式栏不应显示删除按钮")

        let closeGuide = app.buttons["editor.textGuide.close"]
        if closeGuide.exists { closeGuide.tap() }

        // 1. 插入普通文本框 → 选中 → 从顶部格式栏删除 → 撤销恢复
        firstPage.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: 0.22)).tap()
        let input = app.textViews["editor.text.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 3), "编辑态顶部格式栏应显示删除按钮")
        input.typeText("Short Note")
        firstPage.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.85)).tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
        XCTAssertEqual(textBoxes.count, 1)

        // 单击普通文本框进入选中态（顶部显示 24 pt | 系统字体 | B | I | 对齐 | 垃圾桶）
        firstPage.coordinate(withNormalizedOffset: CGVector(dx: 0.36, dy: 0.25)).tap()
        XCTAssertTrue(selectedBox.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tool.textPreset.size"].exists)
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 3), "选中态顶部格式栏应显示删除按钮")
        XCTAssertTrue(deleteButton.isHittable)

        deleteButton.tap()
        XCTAssertTrue(selectedBox.waitForNonExistence(timeout: 5))
        XCTAssertTrue(deleteButton.waitForNonExistence(timeout: 5))
        XCTAssertEqual(textBoxes.count, 0)

        XCTAssertTrue(undo.isEnabled)
        undo.tap()
        XCTAssertTrue(textBoxes.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(textBoxes.count, 1)

        // 2. 插入超大长文本文本框 → 选中 → 验证顶部格式栏删除按钮可见可点 → 删除 → 撤销恢复 → 编辑态也可一键删除
        firstPage.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.34)).tap()
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        let longText = (1...14).map { "Line \($0): Oversized text box content filling the page." }.joined(separator: "\n")
        input.typeText(longText)
        // 用工具切换提交超大文本框（防止页面几乎被占满点不到空白处）
        app.buttons["tool.pen"].tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
        XCTAssertEqual(textBoxes.count, 2)

        app.buttons["tool.text"].tap()
        XCTAssertTrue(app.buttons["tool.textPreset.size"].waitForExistence(timeout: 5))
        // 点击超大文本框内部选中它
        firstPage.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.55)).tap()
        XCTAssertTrue(selectedBox.waitForExistence(timeout: 5))
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 3), "超大文本框选中后顶部格式栏必须显示删除按钮")
        XCTAssertTrue(deleteButton.isHittable)

        if let screenshotDir = ProcessInfo.processInfo.environment["INKLEAF_SCREENSHOT_DIR"], !screenshotDir.isEmpty {
            let png = XCUIScreen.main.screenshot().pngRepresentation
            let outURL = URL(fileURLWithPath: screenshotDir).appendingPathComponent("textbox-selected-delete-topbar.png")
            try? png.write(to: outURL)
        }

        deleteButton.tap()
        XCTAssertTrue(selectedBox.waitForNonExistence(timeout: 5))
        XCTAssertTrue(deleteButton.waitForNonExistence(timeout: 5))
        XCTAssertEqual(textBoxes.count, 1, "超大文本框应已从页面彻底移除")

        XCTAssertTrue(undo.isEnabled)
        undo.tap()
        XCTAssertTrue(textBoxes.element(boundBy: 1).waitForExistence(timeout: 5))
        XCTAssertEqual(textBoxes.count, 2, "撤销后超大文本框应恢复")

        // 双击超大文本框进入编辑态，验证编辑态格式栏同样可以一键删除
        firstPage.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.55)).doubleTap()
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 3))
        if let screenshotDir = ProcessInfo.processInfo.environment["INKLEAF_SCREENSHOT_DIR"], !screenshotDir.isEmpty {
            let png = XCUIScreen.main.screenshot().pngRepresentation
            let outURL = URL(fileURLWithPath: screenshotDir).appendingPathComponent("textbox-editing-delete-topbar.png")
            try? png.write(to: outURL)
        }
        deleteButton.tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
        XCTAssertTrue(deleteButton.waitForNonExistence(timeout: 5))
        XCTAssertEqual(textBoxes.count, 1)
    }
}
