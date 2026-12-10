import XCTest

/// #119：GoodNotes 风格书架左侧分类边栏与蓝色「+ 新建」气泡菜单验收。
final class GoodNotesLibraryUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - 启动与辅助

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resetLibrary"]
        app.launch()
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func createNotebook(named name: String, in app: XCUIApplication) {
        let createButton = app.buttons["library.emptyState.create"].exists
            ? app.buttons["library.emptyState.create"]
            : app.buttons["library.newNotebook"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10), "应能找到新建笔记本入口")
        createButton.tap()

        let nameField = app.textFields["newNotebook.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText(name)
        app.buttons["newNotebook.create"].tap()

        XCTAssertTrue(
            element("library.notebook.\(name)", in: app).waitForExistence(timeout: 5),
            "创建后书架应出现笔记本 \(name)"
        )
    }

    private func waitForDisappearance(_ element: XCUIElement, timeout: TimeInterval = 5) {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: element
        )
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed)
    }

    // MARK: - 左侧分类边栏

    func testSidebarShowsCategoriesLeftOfContent() throws {
        let app = launchApp()
        XCTAssertTrue(app.staticTexts["还没有笔记本"].waitForExistence(timeout: 10))

        for identifier in [
            "library.sidebar.documents",
            "library.sidebar.favorites",
            "library.sidebar.trash"
        ] {
            let item = app.buttons[identifier]
            XCTAssertTrue(item.waitForExistence(timeout: 5), "侧栏应包含 \(identifier)")
            XCTAssertTrue(item.isHittable, "\(identifier) 应可点击")
        }

        let sidebar = element("library.sidebar", in: app)
        let shelf = element("library.shelf", in: app)
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5), "宽屏 iPad 根书架应显示左侧分类栏")
        XCTAssertTrue(shelf.waitForExistence(timeout: 5), "右侧应显示书架内容区")

        XCTAssertGreaterThanOrEqual(sidebar.frame.width, 190, "分类栏应接近 210 pt 宽")
        XCTAssertLessThanOrEqual(
            sidebar.frame.maxX,
            shelf.frame.minX + 1,
            "分类栏应位于内容区左侧且不重叠"
        )
        XCTAssertGreaterThan(shelf.frame.width, sidebar.frame.width, "右侧内容区应占据剩余宽度")
    }

    // MARK: - 蓝色「+ 新建」气泡菜单

    func testNewMenuPopoverShowsGroupedActionsAndCreatesNotebook() throws {
        let app = launchApp()
        XCTAssertTrue(app.staticTexts["还没有笔记本"].waitForExistence(timeout: 10))

        let newMenu = app.buttons["library.newMenu"]
        XCTAssertTrue(newMenu.waitForExistence(timeout: 5), "顶部应有蓝色「+ 新建」按钮")
        newMenu.tap()

        for identifier in [
            "library.newMenu.notebook",
            "library.newMenu.quickNote",
            "library.newMenu.whiteboard",
            "library.newMenu.studySet",
            "library.newMenu.folder",
            "library.newMenu.scan",
            "library.newMenu.photoNotebook",
            "library.newMenu.importWebpage",
            "library.newMenu.import"
        ] {
            XCTAssertTrue(
                app.buttons[identifier].waitForExistence(timeout: 5),
                "气泡菜单应包含 \(identifier)"
            )
        }

        // #160：校验上半区 2×2 现代网格与下半区单行列表布局。
        let notebookTile = app.buttons["library.newMenu.notebook"]
        let quickNoteTile = app.buttons["library.newMenu.quickNote"]
        let whiteboardTile = app.buttons["library.newMenu.whiteboard"]
        let folderRow = app.buttons["library.newMenu.folder"]
        let importRow = app.buttons["library.newMenu.import"]

        XCTAssertEqual(
            notebookTile.frame.minY,
            quickNoteTile.frame.minY,
            accuracy: 4,
            "新建笔记本与 QuickNote 应并排在 2×2 网格第一行"
        )
        XCTAssertGreaterThan(
            quickNoteTile.frame.minX,
            notebookTile.frame.maxX - 2,
            "QuickNote 应位于新建笔记本右侧"
        )
        XCTAssertGreaterThan(
            whiteboardTile.frame.minY,
            notebookTile.frame.maxY - 2,
            "无限白板应位于 2×2 网格第二行"
        )
        XCTAssertGreaterThan(
            folderRow.frame.minY,
            whiteboardTile.frame.maxY,
            "新建文件夹单行入口应位于 2×2 网格下方"
        )
        XCTAssertGreaterThan(
            importRow.frame.minY,
            folderRow.frame.maxY,
            "导入文件单行入口应位于列表下方"
        )

        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "feature-160-library-new-menu-popover"
        attachment.lifetime = .keepAlways
        add(attachment)

        app.buttons["library.newMenu.notebook"].tap()

        let nameField = app.textFields["newNotebook.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 8), "点按新建笔记本后应打开新建弹窗")
        nameField.tap()
        nameField.typeText("GoodNotes")
        app.buttons["newNotebook.create"].tap()

        XCTAssertTrue(
            element("library.notebook.GoodNotes", in: app).waitForExistence(timeout: 5),
            "通过气泡菜单应成功新建笔记本"
        )
    }

    // MARK: - 快捷星标与分类切换

    func testQuickFavoriteToggleAcrossSidebarScopes() throws {
        let app = launchApp()
        XCTAssertTrue(app.staticTexts["还没有笔记本"].waitForExistence(timeout: 10))
        createNotebook(named: "Starred", in: app)

        let star = app.buttons["library.favorite.Starred"]
        XCTAssertTrue(star.waitForExistence(timeout: 5), "卡片右上角应有快捷星标")
        star.tap()

        app.buttons["library.sidebar.favorites"].tap()
        XCTAssertTrue(app.navigationBars["收藏"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            element("library.notebook.Starred", in: app).waitForExistence(timeout: 5),
            "收藏后应出现在收藏夹分类"
        )

        app.buttons["library.favorite.Starred"].tap()
        XCTAssertTrue(
            app.staticTexts["还没有收藏"].waitForExistence(timeout: 5),
            "取消收藏后应移出收藏夹并显示空态"
        )

        app.buttons["library.sidebar.documents"].tap()
        XCTAssertTrue(
            element("library.notebook.Starred", in: app).waitForExistence(timeout: 5),
            "切回文稿应仍能看到笔记本"
        )

        app.buttons["library.sidebar.trash"].tap()
        XCTAssertTrue(
            app.staticTexts["最近删除为空"].waitForExistence(timeout: 5),
            "最近删除分类应直接在主区显示回收站内容"
        )

        app.buttons["library.sidebar.documents"].tap()
        XCTAssertTrue(
            element("library.notebook.Starred", in: app).waitForExistence(timeout: 5),
            "再次切回文稿应恢复书架内容"
        )
    }

    // MARK: - 内嵌回收站

    func testSidebarTrashRestoresNotebook() throws {
        let app = launchApp()
        XCTAssertTrue(app.staticTexts["还没有笔记本"].waitForExistence(timeout: 10))
        createNotebook(named: "Recycle", in: app)

        app.buttons.matching(identifier: "notebook.menu").firstMatch.tap()
        app.buttons["删除"].firstMatch.tap()
        app.alerts.buttons["删除"].firstMatch.tap()

        XCTAssertFalse(
            element("library.notebook.Recycle", in: app).waitForExistence(timeout: 1),
            "删除后书架不应再显示该笔记本"
        )

        app.buttons["library.sidebar.trash"].tap()
        let restore = app.buttons["trash.restore.Recycle"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5), "右侧回收站应列出被删除的笔记本")
        restore.tap()

        app.buttons["library.sidebar.documents"].tap()
        XCTAssertTrue(
            element("library.notebook.Recycle", in: app).waitForExistence(timeout: 5),
            "恢复后笔记本应回到文稿分类"
        )
    }
}
