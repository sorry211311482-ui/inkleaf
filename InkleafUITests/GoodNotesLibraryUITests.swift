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

    // MARK: - #166：新建文件夹弹窗对称性与书架大号文件夹卡片

    func testNewFolderSheetSymmetryAndEnlargedShelfFolderCard() throws {
        let app = launchApp()
        XCTAssertTrue(app.staticTexts["还没有笔记本"].waitForExistence(timeout: 10))

        // 先建一本笔记本，便于稍后与文件夹同框对比列宽与高度比例。
        createNotebook(named: "高数笔记", in: app)

        // 打开「+ 新建」→「新建文件夹」弹窗
        let newMenu = app.buttons["library.newMenu"]
        XCTAssertTrue(newMenu.waitForExistence(timeout: 5))
        newMenu.tap()
        let folderAction = app.buttons["library.newMenu.folder"]
        XCTAssertTrue(folderAction.waitForExistence(timeout: 5))
        folderAction.tap()

        let nameField = app.textFields["newFolderSheet.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5), "应打开新建文件夹弹窗")
        // 等待 sheet 弹出动画完全落位后再采集几何坐标。
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))

        // 校验 10 颗颜色严格 2×5 对称排布（禁止第 10 颗孤零零掉到下一行）
        let row1Colors = ["sky", "indigo", "teal", "emerald", "amber"].map {
            app.buttons["newFolderSheet.color.\($0)"]
        }
        let row2Colors = ["coral", "rose", "purple", "brown", "slate"].map {
            app.buttons["newFolderSheet.color.\($0)"]
        }
        for button in row1Colors + row2Colors {
            XCTAssertTrue(button.waitForExistence(timeout: 5), "应存在色板项 \(button.identifier)")
        }

        let row1MidY = row1Colors[0].frame.midY
        let row2MidY = row2Colors[0].frame.midY
        XCTAssertGreaterThan(row2MidY, row1MidY + 20, "色板应分为清晰的两行")
        for i in 0..<5 {
            XCTAssertEqual(row1Colors[i].frame.midY, row1MidY, accuracy: 3, "色板第 1 行应水平对齐")
            XCTAssertEqual(row2Colors[i].frame.midY, row2MidY, accuracy: 3, "色板第 2 行应水平对齐")
            XCTAssertEqual(
                row1Colors[i].frame.midX,
                row2Colors[i].frame.midX,
                accuracy: 4,
                "色板上下两行第 \(i + 1) 列应严格垂直对齐"
            )
        }

        // 校验 12 款图标 6×2 清爽排布且首尾图标立即可见
        let firstIcon = app.buttons["newFolderSheet.icon.none"]
        let sixthIcon = app.buttons["newFolderSheet.icon.code"]
        let seventhIcon = app.buttons["newFolderSheet.icon.graduation"]
        let lastIcon = app.buttons["newFolderSheet.icon.archive"]
        for iconBtn in [firstIcon, sixthIcon, seventhIcon, lastIcon] {
            XCTAssertTrue(iconBtn.waitForExistence(timeout: 5), "图标项应立即可见")
        }
        XCTAssertEqual(firstIcon.frame.midY, sixthIcon.frame.midY, accuracy: 3, "前 6 个图标应排在第一行")
        XCTAssertEqual(seventhIcon.frame.midY, lastIcon.frame.midY, accuracy: 3, "后 6 个图标应排在第二行")
        XCTAssertEqual(firstIcon.frame.midX, seventhIcon.frame.midX, accuracy: 4, "图标上下两行应列对齐")
        XCTAssertEqual(sixthIcon.frame.midX, lastIcon.frame.midX, accuracy: 4, "图标末列应上下对齐")

        // 选择配色与学科图标并输入名称，截取验收图 ①：新建文件夹弹窗
        row1Colors[1].tap() // indigo
        app.buttons["newFolderSheet.icon.function"].tap()
        nameField.tap()
        nameField.typeText("数学分析")

        let sheetShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        sheetShot.name = "feature-166-new-folder-sheet"
        sheetShot.lifetime = .keepAlways
        add(sheetShot)

        app.buttons["newFolderSheet.confirm"].tap()

        // 校验书架上生成的文件夹卡片尺寸显著放大并与笔记本封面同列宽协调
        let folderCard = app.buttons["library.folder.数学分析"]
        let notebookCard = element("library.notebook.高数笔记", in: app)
        XCTAssertTrue(folderCard.waitForExistence(timeout: 5), "创建后书架应显示新建文件夹")
        XCTAssertTrue(notebookCard.waitForExistence(timeout: 5), "书架应同时显示笔记本")

        XCTAssertGreaterThanOrEqual(folderCard.frame.width, 155, "书架文件夹卡片宽度应显著放大至与笔记本同列宽")
        XCTAssertGreaterThanOrEqual(folderCard.frame.height, 200, "书架文件夹卡片高度应大方舒展")
        XCTAssertEqual(
            folderCard.frame.width,
            notebookCard.frame.width,
            accuracy: 6,
            "书架文件夹卡片应与笔记本封面保持一致列宽"
        )

        let shelfShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shelfShot.name = "feature-166-shelf-folder-vs-notebook"
        shelfShot.lifetime = .keepAlways
        add(shelfShot)

        // 校验点击文件夹正常进入
        folderCard.tap()
        XCTAssertTrue(app.navigationBars["数学分析"].waitForExistence(timeout: 5), "点按大号文件夹卡片应正常进入")
    }
}
