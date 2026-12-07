import XCTest

final class CreationSuiteUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp(extraArgs: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resetLibrary"] + extraArgs
        app.launch()
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func testExpandedNewMenuCreatesQuickNoteWhiteboardStudySetAndCustomFolder() throws {
        let app = launchApp()
        let newMenu = app.buttons["library.newMenu"]
        XCTAssertTrue(newMenu.waitForExistence(timeout: 10))
        newMenu.tap()

        for id in [
            "library.newMenu.notebook",
            "library.newMenu.quickNote",
            "library.newMenu.whiteboard",
            "library.newMenu.studySet",
            "library.newMenu.folder",
            "library.newMenu.scan",
            "library.newMenu.photoNotebook",
            "library.newMenu.import"
        ] {
            XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 5), "新建菜单应展示 \(id)")
        }

        // 1. QuickNote 秒开直达编辑器
        app.buttons["library.newMenu.quickNote"].tap()
        XCTAssertTrue(element("editor.page.1", in: app).waitForExistence(timeout: 8), "QuickNote 应免弹窗直达画布")
        app.buttons["editor.backToLibrary"].tap()

        // 2. 新建彩色学科文件夹
        XCTAssertTrue(newMenu.waitForExistence(timeout: 5))
        newMenu.tap()
        app.buttons["library.newMenu.folder"].tap()
        let folderName = app.textFields["newFolderSheet.name"]
        XCTAssertTrue(folderName.waitForExistence(timeout: 5))
        app.buttons["newFolderSheet.color.indigo"].tap()
        app.buttons["newFolderSheet.icon.mathSum"].tap()
        folderName.tap()
        folderName.typeText("Algebra")
        app.buttons["newFolderSheet.confirm"].tap()
        XCTAssertTrue(app.buttons["library.folder.Algebra"].waitForExistence(timeout: 5))

        // 3. 新建学习闪卡组并开启遮盖自测练习
        newMenu.tap()
        app.buttons["library.newMenu.studySet"].tap()
        let studyName = app.textFields["newStudySet.name"]
        XCTAssertTrue(studyName.waitForExistence(timeout: 5))
        app.buttons["newStudySet.count.3"].tap()
        studyName.tap()
        studyName.typeText("Theorems")
        app.buttons["newStudySet.create"].tap()

        let studyBtn = app.buttons["editor.studyFlashcards"]
        XCTAssertTrue(studyBtn.waitForExistence(timeout: 8), "闪卡组编辑器顶栏应显示练习闪卡入口")
        studyBtn.tap()
        let revealBtn = app.buttons["flashcardStudy.showAnswerButton"]
        XCTAssertTrue(revealBtn.waitForExistence(timeout: 5))
        revealBtn.tap()
        XCTAssertTrue(app.buttons["flashcardStudy.rate.mastered"].waitForExistence(timeout: 5))
        app.buttons["flashcardStudy.close"].tap()
    }

    func testNewNotebookDualPreviewWithTrueCoverPageMode() throws {
        let app = launchApp(extraArgs: ["-enableDefaultCoverInTests"])
        app.buttons["library.newMenu"].tap()
        app.buttons["library.newMenu.notebook"].tap()

        let nameField = app.textFields["newNotebook.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 6))
        app.buttons["newNotebook.orientation.landscape"].tap()
        app.buttons["newNotebook.cover.kraftClassic"].tap()
        let twoCol = app.buttons["newNotebook.paper.twoColumn"]
        if !twoCol.exists { app.swipeUp() }
        XCTAssertTrue(twoCol.waitForExistence(timeout: 5))
        twoCol.tap()
        nameField.tap()
        nameField.typeText("Functional")
        app.buttons["newNotebook.create"].tap()

        let cell = element("library.notebook.Functional", in: app)
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        cell.tap()

        // 真封面页模式下默认打开第 2 页书写内页（共 2 页），第 1 页为可题字封面
        let indicator = app.staticTexts["editor.pageIndicator"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 6))
        let atInnerPage = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == '第 2 页，共 2 页'"),
            object: indicator
        )
        XCTAssertEqual(XCTWaiter.wait(for: [atInnerPage], timeout: 6), .completed)
    }
}
