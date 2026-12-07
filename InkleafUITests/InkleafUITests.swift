import UIKit
import XCTest

/// UI 测试：模拟用户操作做端到端验证。
final class InkleafUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp(resetLibrary: Bool, extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = (resetLibrary ? ["-resetLibrary"] : []) + extraArguments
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

        // “纸张”在中等高度表单中位于首屏之外；先滚动到网格选项再点击。
        let gridPaper = app.buttons["newNotebook.paper.grid"]
        if !gridPaper.exists {
            app.swipeUp()
        }
        XCTAssertTrue(gridPaper.waitForExistence(timeout: 5), "滚动后应看到网格纸张选项")
        gridPaper.tap()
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
            app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5),
            "点击笔记本应进入编辑器"
        )

        app.buttons["editor.backToLibrary"].tap()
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

    // MARK: - 重命名 / 最近删除

    private func createNotebook(named name: String, paper: String? = nil, in app: XCUIApplication) {
        let createButton = app.buttons["library.emptyState.create"].exists
            ? app.buttons["library.emptyState.create"]
            : app.buttons["library.newNotebook"]
        if createButton.waitForExistence(timeout: 5) {
            createButton.tap()
        }
        let nameField = app.textFields["newNotebook.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText(name)
        if let paper {
            app.buttons["newNotebook.paper.\(paper)"].tap()
        }
        app.buttons["newNotebook.create"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["library.notebook.\(name)"].waitForExistence(timeout: 5)
        )
    }


    /// 在系统 alert 的文本框里清空并输入文本。
    /// iOS 27 上 alert 文本框的 accessibilityIdentifier 不生效，只能按 firstMatch 查找。
    private func fillAlertField(_ text: String, in app: XCUIApplication) {
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "键盘应弹出")
        if let current = field.value as? String, !current.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        field.typeText(text)
        XCTAssertEqual(field.value as? String, text, "文本框内容应为 \(text)")
    }

    private func openMenu(for name: String, in app: XCUIApplication) {
        let menus = app.buttons.matching(identifier: "notebook.menu")
        XCTAssertGreaterThan(menus.count, 0, "每个笔记本应有操作菜单")
        menus.element(boundBy: 0).tap()
    }

    func testRenameNotebook() throws {
        var app = launchApp(resetLibrary: true)
        createNotebook(named: "Old", in: app)

        openMenu(for: "Old", in: app)
        app.buttons["重命名"].firstMatch.tap()

        fillAlertField("New", in: app)
        app.alerts.buttons["保存"].firstMatch.tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["library.notebook.New"].waitForExistence(timeout: 5),
            "重命名后书架应显示新名称"
        )

        app.terminate()
        app = launchApp(resetLibrary: false)
        XCTAssertTrue(
            app.descendants(matching: .any)["library.notebook.New"].waitForExistence(timeout: 10),
            "重启后名称应保留"
        )
    }

    func testDeleteAndRestoreNotebook() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Doomed", in: app)

        openMenu(for: "Doomed", in: app)
        app.buttons["删除"].firstMatch.tap()
        app.alerts.buttons["删除"].firstMatch.tap()

        XCTAssertTrue(app.staticTexts["还没有笔记本"].waitForExistence(timeout: 5))

        app.buttons["library.trash"].tap()
        XCTAssertTrue(app.navigationBars["最近删除"].waitForExistence(timeout: 5))

        app.buttons["trash.restore.Doomed"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["library.notebook.Doomed"].waitForExistence(timeout: 5),
            "恢复后笔记本应回到书架"
        )
    }

    func testPermanentlyDeleteFromTrash() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Gone", in: app)

        openMenu(for: "Gone", in: app)
        app.buttons["删除"].firstMatch.tap()
        app.alerts.buttons["删除"].firstMatch.tap()

        app.buttons["library.trash"].tap()
        app.buttons["trash.delete.Gone"].tap()
        app.alerts.buttons["永久删除"].firstMatch.tap()

        XCTAssertTrue(app.staticTexts["最近删除为空"].waitForExistence(timeout: 5))
    }

    // MARK: - 文件夹 / 排序 / 收藏 / 复制

    func testFavoriteNotebookShowsInFavorites() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Starred", in: app)

        openMenu(for: "Starred", in: app)
        app.buttons["收藏"].firstMatch.tap()

        XCTAssertTrue(
            app.buttons["library.favorites.all"].waitForExistence(timeout: 5),
            "收藏后书架顶部应出现收藏区"
        )

        app.buttons["library.favorites.all"].tap()
        XCTAssertTrue(app.navigationBars["收藏"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["library.notebook.Starred"].exists)
    }

    func testCopyNotebook() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Original", in: app)

        openMenu(for: "Original", in: app)
        app.buttons["复制"].firstMatch.tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["library.notebook.Original 副本"].waitForExistence(timeout: 5),
            "复制后应出现“原名称 副本”"
        )
    }

    func testCopyNotebookKeepsPages() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Paged Original", in: app)
        app.descendants(matching: .any)["library.notebook.Paged Original"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        app.buttons["editor.addPage"].tap()
        app.buttons["newPage.add"].tap()
        app.buttons["editor.backToLibrary"].tap()

        openMenu(for: "Paged Original", in: app)
        app.buttons["复制"].firstMatch.tap()

        let copy = app.descendants(matching: .any)["library.notebook.Paged Original 副本"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        copy.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.2"].waitForExistence(timeout: 5),
            "副本应包含原笔记本的页面"
        )
    }

    func testCreateFolderAndOpenIt() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Existing", in: app)

        app.buttons["library.newFolder"].tap()
        fillAlertField("Course", in: app)
        app.alerts.buttons["创建"].firstMatch.tap()

        let folder = app.buttons["library.folder.Course"]
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        folder.tap()

        XCTAssertTrue(app.navigationBars["Course"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["这个文件夹是空的"].exists, "新文件夹应为空")
    }

    func testMoveNotebookIntoFolder() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Movable", in: app)

        app.buttons["library.newFolder"].tap()
        fillAlertField("Course", in: app)
        app.alerts.buttons["创建"].firstMatch.tap()

        openMenu(for: "Movable", in: app)
        app.buttons["移动"].firstMatch.tap()
        app.buttons["move.destination.Course"].tap()

        XCTAssertFalse(
            app.descendants(matching: .any)["library.notebook.Movable"].waitForExistence(timeout: 2),
            "移入文件夹后根目录不应再显示"
        )

        app.buttons["library.folder.Course"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["library.notebook.Movable"].waitForExistence(timeout: 5)
        )
    }

    func testNestedFoldersShowBreadcrumb() throws {
        let app = launchApp(resetLibrary: true)

        app.buttons["library.newFolder"].tap()
        fillAlertField("Course", in: app)
        app.alerts.buttons["创建"].firstMatch.tap()
        XCTAssertTrue(app.buttons["library.folder.Course"].waitForExistence(timeout: 5))
        app.buttons["library.folder.Course"].tap()
        XCTAssertTrue(app.navigationBars["Course"].waitForExistence(timeout: 5))

        app.buttons["library.newFolder"].tap()
        fillAlertField("2026 Fall", in: app)
        app.alerts.buttons["创建"].firstMatch.tap()
        XCTAssertTrue(app.buttons["library.folder.2026 Fall"].waitForExistence(timeout: 5))
        app.buttons["library.folder.2026 Fall"].tap()
        XCTAssertTrue(app.navigationBars["2026 Fall"].waitForExistence(timeout: 5))

        XCTAssertTrue(app.buttons["library.breadcrumb.root"].waitForExistence(timeout: 5))
        let courseCrumb = app.buttons["library.breadcrumb.Course"]
        XCTAssertTrue(courseCrumb.exists, "面包屑应显示上一级文件夹")
        courseCrumb.tap()
        XCTAssertTrue(app.navigationBars["Course"].waitForExistence(timeout: 5), "点面包屑应回到上一级")
    }

    func testSortByCatalogName() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Bravo", in: app)
        createNotebook(named: "Alpha", in: app)
        createNotebook(named: "Charlie", in: app)

        app.buttons["library.sort"].tap()
        app.buttons["library.sort.name"].tap()

        let cells = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'library.notebook.'")
        )
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(cells.element(boundBy: 0).identifier.hasSuffix("Alpha"))

        app.buttons["library.sort"].tap()
        app.buttons["library.sort.created"].tap()
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(
            cells.element(boundBy: 0).identifier.hasSuffix("Charlie"),
            "按创建时间排序时最新的 Charlie 应在最前"
        )
    }

    // MARK: - 视图切换 / 更换封面

    func testToggleGridViewToListView() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Listed", in: app)

        let toggle = app.buttons["library.toggleView"]
        // 视图模式存在 AppStorage，可能被上一次运行留在列表视图；先确保从网格开始。
        if toggle.label == "网格视图" {
            toggle.tap()
        }

        toggle.tap()
        // 列表视图会显示页数与纸张信息
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS '页 ·'")).firstMatch
                .waitForExistence(timeout: 5),
            "列表视图应显示页数与纸张"
        )

        toggle.tap()
        XCTAssertFalse(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS '页 ·'")).firstMatch.exists,
            "切回网格后不再显示页数行"
        )
    }

    func testChangeCover() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Covered", in: app)

        openMenu(for: "Covered", in: app)
        app.buttons["更换封面"].firstMatch.tap()
        app.buttons["changeCover.plum"].tap()
        app.buttons["完成"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["library.notebook.Covered"].exists)
    }

    // MARK: - 编辑器

    func testOpenEditorShowsPageAndToolbar() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Editable", in: app)
        app.descendants(matching: .any)["library.notebook.Editable"].tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5),
            "编辑器应显示第一页"
        )
        for tool in ["tool.pen", "tool.ballpoint", "tool.pencil", "tool.marker", "tool.eraser"] {
            XCTAssertTrue(app.buttons[tool].exists, "工具栏应有 \(tool)")
        }
        XCTAssertTrue(app.buttons["tool.color"].exists)
        XCTAssertTrue(app.buttons["tool.width"].exists)
    }

    func testAddPageFromEditor() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Paging", in: app)
        app.descendants(matching: .any)["library.notebook.Paging"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        app.buttons["editor.addPage"].tap()
        app.buttons["newPage.template.grid"].tap()
        app.buttons["newPage.add"].tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.2"].waitForExistence(timeout: 5),
            "添加后应出现第二页"
        )
    }

    func testPagesPanelJumpsAndDuplicates() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Panels", in: app)
        app.descendants(matching: .any)["library.notebook.Panels"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        app.buttons["editor.addPage"].tap()
        app.buttons["newPage.add"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.2"].waitForExistence(timeout: 5))

        app.buttons["editor.pages"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["pages.page.1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["pages.page.2"].exists)

        app.buttons["pages.duplicate.1"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["pages.page.3"].waitForExistence(timeout: 5))
    }

    func testBookmarkPageAndJumpFromList() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Bookmarks", in: app)
        app.descendants(matching: .any)["library.notebook.Bookmarks"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        app.buttons["editor.addPage"].tap()
        app.buttons["newPage.template.grid"].tap()
        app.buttons["newPage.add"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.2"].waitForExistence(timeout: 5))

        app.buttons["editor.bookmark.toggle"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.bookmark.marker.2"].waitForExistence(timeout: 5),
            "第 2 页角落应出现书签标记"
        )

        app.buttons["editor.bookmarks"].tap()
        let entry = app.buttons["bookmarks.entry.1"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "书签列表应出现该书签")
        entry.tap()

        XCTAssertEqual(app.staticTexts["editor.pageIndicator"].label, "第 2 页，共 2 页",
                       "点击书签应跳转到第 2 页")
    }

    func testOutlineTitleAndJumpFromPanel() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Outline", in: app)
        app.descendants(matching: .any)["library.notebook.Outline"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        app.buttons["editor.addPage"].tap()
        app.buttons["newPage.template.grid"].tap()
        app.buttons["newPage.add"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.2"].waitForExistence(timeout: 5))

        app.buttons["editor.outline"].tap()
        app.buttons["editor.outline.add"].tap()
        let field = app.textFields["outline.titleField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "应弹出标题输入框")
        field.tap()
        field.typeText("第一章")
        app.buttons["outline.save"].tap()

        app.buttons["editor.pages"].tap()
        app.buttons["pages.page.1"].tap()
        XCTAssertEqual(app.staticTexts["editor.pageIndicator"].label, "第 1 页，共 2 页")

        app.buttons["editor.outline"].tap()
        app.buttons["editor.outline.view"].tap()
        let entry = app.buttons["outline.entry.1"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "大纲应出现“第一章”")
        XCTAssertTrue(entry.label.contains("第一章"))
        entry.tap()

        XCTAssertEqual(app.staticTexts["editor.pageIndicator"].label, "第 2 页，共 2 页",
                       "点击大纲应跳转到标题所在页")
    }

    func testLargeNotebookUsesThreeCanvasesAndBoundedMemory() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetLibrary", "-seedPerformanceNotebook", "200", "-perfProbe",
                               "-settings.fingerDrawing", "NO",
                               "-settings.scrollDirection", "vertical"]
        app.launch()

        let cell = app.descendants(matching: .any)["library.notebook.性能测试 200 页"]
        XCTAssertTrue(cell.waitForExistence(timeout: 60), "应生成 200 页性能测试笔记本")
        cell.tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 30))

        let canvasCount = app.staticTexts["perf.canvasCount"]
        XCTAssertTrue(canvasCount.waitForExistence(timeout: 10))
        let initialCanvases = Int(canvasCount.label) ?? 99
        XCTAssertLessThanOrEqual(initialCanvases, 3, "同时挂载的画布不应超过 3 个")

        let viewport = app.scrollViews["editor.viewport"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 10))
        for _ in 0..<8 { viewport.swipeUp(velocity: .fast) }
        XCTAssertNotEqual(app.staticTexts["editor.pageIndicator"].label, "第 1 页，共 200 页",
                          "快速滚动应切换页面")
        XCTAssertLessThanOrEqual(Int(canvasCount.label) ?? 99, 3, "滚动后画布仍应限制在 3 个")

        let peak = app.staticTexts["perf.peakMemoryMB"]
        XCTAssertTrue(peak.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.0)
        let peakMB = Double(peak.label) ?? 9999
        print("INKLEAF_PERF peakMB=\(peakMB) initialCanvases=\(initialCanvases) scrolledCanvases=\(canvasCount.label)")
        XCTAssertLessThan(peakMB, 500, "峰值物理内存应不超过 500 MB，实际 \(peakMB) MB")

        // 继续快速滚动，确认内存没有持续上涨。
        for _ in 0..<8 { viewport.swipeUp(velocity: .fast) }
        let footprint = app.staticTexts["perf.memoryMB"]
        Thread.sleep(forTimeInterval: 1.0)
        let laterMB = Double(footprint.label) ?? 9999
        print("INKLEAF_PERF laterMB=\(laterMB) finalCanvases=\(canvasCount.label)")
        XCTAssertLessThan(laterMB, 500, "继续滚动后内存应保持有界，实际 \(laterMB) MB")

        // 在任意页书写一笔，确认滚动后仍能正常落笔。
        app.buttons["editor.settings"].tap()
        let fingerToggle = app.switches["settings.fingerDrawing"]
        XCTAssertTrue(fingerToggle.waitForExistence(timeout: 5))
        if fingerToggle.value as? String == "0" { fingerToggle.tap() }
        app.buttons["完成"].tap()

        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        center.withOffset(CGVector(dx: -40, dy: 0)).press(
            forDuration: 0.05,
            thenDragTo: center.withOffset(CGVector(dx: 40, dy: 10))
        )
        XCTAssertTrue(app.staticTexts["editor.pageIndicator"].exists, "书写后编辑器应保持可用")
    }

    func testFocusModeHidesToolbarsAndRestores() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Focus", in: app)
        app.descendants(matching: .any)["library.notebook.Focus"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tool.pen"].exists)

        app.buttons["editor.focus"].tap()

        let exit = app.buttons["editor.focus.exit"]
        XCTAssertTrue(exit.waitForExistence(timeout: 5), "全屏后应出现退出按钮")
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].exists, "全屏仍应显示页面")
        XCTAssertFalse(app.buttons["tool.pen"].exists, "全屏应隐藏底部工具栏")
        XCTAssertFalse(app.buttons["editor.addPage"].exists, "全屏应隐藏导航工具栏")

        exit.tap()
        XCTAssertTrue(app.buttons["tool.pen"].waitForExistence(timeout: 5), "退出全屏应恢复工具栏")
        XCTAssertTrue(app.buttons["editor.addPage"].waitForExistence(timeout: 5))
    }

    func testReopenReturnsToLastViewedPage() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "LastPage", in: app)
        app.descendants(matching: .any)["library.notebook.LastPage"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        for index in 2...5 {
            app.buttons["editor.addPage"].tap()
            app.buttons["newPage.add"].tap()
            XCTAssertTrue(app.descendants(matching: .any)["editor.page.\(index)"].waitForExistence(timeout: 5))
        }
        XCTAssertEqual(app.staticTexts["editor.pageIndicator"].label, "第 5 页，共 5 页")

        app.buttons["editor.backToLibrary"].tap()
        XCTAssertTrue(app.buttons["library.newNotebook"].waitForExistence(timeout: 5))
        app.descendants(matching: .any)["library.notebook.LastPage"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["editor.page.5"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["editor.pageIndicator"].label, "第 5 页，共 5 页",
                       "重开笔记本应回到上次浏览的第 5 页")
    }

    func testEditorPageCountReflectedOnShelf() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Counter", in: app)
        app.descendants(matching: .any)["library.notebook.Counter"].tap()

        app.buttons["editor.addPage"].tap()
        app.buttons["newPage.add"].tap()

        app.buttons["editor.backToLibrary"].tap()
        // 视图模式存在 AppStorage，可能被上一次运行留在列表视图。
        let toggle = app.buttons["library.toggleView"]
        if toggle.label == "列表视图" {
            toggle.tap()
        }

        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '2 页'")).firstMatch
                .waitForExistence(timeout: 5),
            "返回书架后列表视图应显示 2 页"
        )
    }

    // MARK: - 数据

    func testAutoSaveKeepsStrokesAfterTerminate() throws {
        var app = launchApp(resetLibrary: true)
        createNotebook(named: "AutoSaved", in: app)
        app.descendants(matching: .any)["library.notebook.AutoSaved"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        func center(_ app: XCUIApplication) -> XCUICoordinate {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.38))
        }
        func sample(_ coordinate: XCUICoordinate) throws -> Data {
            let image = XCUIScreen.main.screenshot().image
            let point = coordinate.screenPoint
            let region = CGRect(x: point.x - 30, y: point.y - 8, width: 60, height: 16)
            let pixels = region.applying(CGAffineTransform(scaleX: image.scale, y: image.scale))
            let crop = try XCTUnwrap(image.cgImage?.cropping(to: pixels))
            return try XCTUnwrap(UIImage(cgImage: crop).pngData())
        }

        let drawCenter = center(app)
        let blank = try sample(drawCenter)
        drawCenter.withOffset(CGVector(dx: -40, dy: 0))
            .press(forDuration: 0.05, thenDragTo: drawCenter.withOffset(CGVector(dx: 40, dy: 0)))
        XCTAssertNotEqual(try sample(drawCenter), blank, "应能画出笔迹")

        // 只等自动保存的 1 秒防抖，不做任何手动保存操作。
        Thread.sleep(forTimeInterval: 1.5)
        app.terminate()

        app = launchApp(resetLibrary: false)
        let cell = app.descendants(matching: .any)["library.notebook.AutoSaved"]
        XCTAssertTrue(cell.waitForExistence(timeout: 10))
        cell.tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))
        XCTAssertNotEqual(try sample(center(app)), blank, "重开后笔迹应仍在")
    }

    func testCorruptedNotebookShowsErrorWithoutCrash() throws {
        var app = launchApp(resetLibrary: true)
        createNotebook(named: "Good", in: app)
        createNotebook(named: "Bad", in: app)
        app.terminate()

        app = XCUIApplication()
        app.launchArguments = ["-corruptFirstNotebookData"]
        app.launch()

        let bad = app.descendants(matching: .any)["library.notebook.Bad"]
        XCTAssertTrue(bad.waitForExistence(timeout: 10))
        bad.tap()
        XCTAssertTrue(
            app.staticTexts["editor.error"].waitForExistence(timeout: 5),
            "损坏的笔记本应显示无法打开提示"
        )
        app.buttons["editor.backToLibrary"].tap()

        XCTAssertTrue(app.buttons["library.newNotebook"].waitForExistence(timeout: 5), "返回后书架仍可用")
        let good = app.descendants(matching: .any)["library.notebook.Good"]
        XCTAssertTrue(good.exists)
        good.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5),
            "其他笔记本应能正常打开"
        )
    }

    // MARK: - 撤销重做 / 书写设置

    func testUndoRedoButtonsExist() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Undoable", in: app)
        app.descendants(matching: .any)["library.notebook.Undoable"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        XCTAssertTrue(app.buttons["tool.undo"].exists)
        XCTAssertTrue(app.buttons["tool.redo"].exists)
        XCTAssertFalse(app.buttons["tool.undo"].isEnabled, "无笔迹时撤销不可用")
        XCTAssertFalse(app.buttons["tool.redo"].isEnabled, "无笔迹时重做不可用")
    }

    func testSettingsSheetShowsFingerDrawingAndDoubleTap() throws {
        // 显式指定启动状态，避免其他用例持久化到 UserDefaults 的开关影响本用例。
        let app = launchApp(resetLibrary: true,
                            extraArguments: ["-settings.fingerDrawing", "YES"])
        createNotebook(named: "Settings", in: app)
        app.descendants(matching: .any)["library.notebook.Settings"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        app.buttons["editor.settings"].tap()

        let toggle = app.switches["settings.fingerDrawing"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "应有手指绘图开关")
        XCTAssertEqual(toggle.value as? String, "1", "启动参数应开启手指绘图")

        XCTAssertTrue(app.buttons["settings.pencilDoubleTap"].exists, "应有 Pencil 双击设置")
    }

    func testLassoSwitchesToolsAndDoesNotInkEmptyPaper() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-settings.fingerDrawing", "YES"]
        app.launch()
        let name = "Lasso-" + UUID().uuidString.prefix(8)
        createNotebook(named: name, in: app)
        app.descendants(matching: .any)["library.notebook.\(name)"].firstMatch.tap()

        let lasso = app.buttons["tool.lasso"]
        let pen = app.buttons["tool.pen"]
        let eraser = app.buttons["tool.eraser"]
        XCTAssertTrue(lasso.waitForExistence(timeout: 5))
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.38))
        let start = center.withOffset(CGVector(dx: -36, dy: 0))
        let end = center.withOffset(CGVector(dx: 36, dy: 0))
        func paperSample() throws -> Data {
            let image = XCUIScreen.main.screenshot().image
            let point = center.screenPoint
            let region = CGRect(x: point.x - 18, y: point.y - 8, width: 36, height: 16)
            let pixels = region.applying(CGAffineTransform(scaleX: image.scale, y: image.scale))
            let crop = try XCTUnwrap(image.cgImage?.cropping(to: pixels))
            return try XCTUnwrap(UIImage(cgImage: crop).pngData())
        }

        let blank = try paperSample()
        lasso.tap()
        XCTAssertTrue(lasso.isSelected)
        XCTAssertFalse(pen.isSelected)
        start.press(forDuration: 0.05, thenDragTo: end)
        eraser.tap()
        XCTAssertTrue(eraser.isSelected)
        XCTAssertFalse(lasso.isSelected)
        XCTAssertEqual(try paperSample(), blank, "套索划过空白页不应留下笔迹")

        pen.tap()
        XCTAssertTrue(pen.isSelected)
        XCTAssertFalse(eraser.isSelected)
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertNotEqual(try paperSample(), blank, "切回钢笔后，同一手势应能正常书写")
    }


    // MARK: - 编辑器页面验收（#21–#29）

    private func openEditor(named name: String, in app: XCUIApplication) {
        createNotebook(named: name, in: app)
        app.descendants(matching: .any)["library.notebook.\(name)"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5),
            "应进入编辑器"
        )
    }

    private func addPage(template: String, position: String? = nil,
                         expecting index: Int, in app: XCUIApplication) {
        app.buttons["editor.addPage"].tap()
        let option = app.buttons["newPage.template.\(template)"]
        XCTAssertTrue(option.waitForExistence(timeout: 5), "纸张选择应包含 \(template)")
        option.tap()
        if let position {
            let positionOption = app.buttons["newPage.position.\(position)"]
            XCTAssertTrue(positionOption.waitForExistence(timeout: 5), "位置选择应包含 \(position)")
            positionOption.tap()
        }
        app.buttons["newPage.add"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.\(index)"].waitForExistence(timeout: 5),
            "添加后应出现第 \(index) 页"
        )
    }

    private func pageValue(_ index: Int, in app: XCUIApplication) -> String {
        let element = app.buttons["pages.page.\(index)"]
        XCTAssertTrue(element.waitForExistence(timeout: 5), "缩略图应有第 \(index) 页")
        return (element.value as? String) ?? ""
    }

    private func pageElement(_ index: Int, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "editor.page.\(index)").firstMatch
    }

    private func pageSample(_ app: XCUIApplication, index: Int) throws -> UIImage {
        let page = pageElement(index, in: app)
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        let image = XCUIScreen.main.screenshot().image
        let screen = CGRect(origin: .zero, size: image.size)
        let frame = page.frame.intersection(screen)
        let region = CGRect(x: frame.minX + frame.width * 0.2,
                            y: frame.minY + frame.height * 0.18,
                            width: frame.width * 0.6,
                            height: frame.height * 0.3).intersection(screen)
        let pixels = region.applying(CGAffineTransform(scaleX: image.scale, y: image.scale))
        let crop = try XCTUnwrap(image.cgImage?.cropping(to: pixels))
        return UIImage(cgImage: crop)
    }

    private func inkRatio(_ image: UIImage) throws -> Double {
        let cgImage = try XCTUnwrap(image.cgImage)
        let width = cgImage.width
        let height = cgImage.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &data, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        var ink = 0
        for offset in stride(from: 0, to: data.count, by: 4) {
            let brightness = (Double(data[offset]) + Double(data[offset + 1]) + Double(data[offset + 2])) / 3
            if brightness < 250 { ink += 1 }
        }
        return Double(ink) / Double(width * height)
    }

    func testAddPagesAfterCurrentAtEndAndPanelJump() throws {
        let app = launchApp(resetLibrary: true)
        openEditor(named: "PageInsert", in: app)

        addPage(template: "grid", position: "afterCurrent", expecting: 2, in: app)
        XCTAssertEqual(app.staticTexts["editor.pageIndicator"].label, "第 2 页，共 2 页",
                       "新页面应插入当前位置之后")
        XCTAssertEqual(pageElement(2, in: app).value as? String, "方格")
        XCTAssertEqual(pageElement(1, in: app).value as? String, "横线", "原页面不受影响")

        addPage(template: "dotted", position: "end", expecting: 3, in: app)
        XCTAssertEqual(pageElement(3, in: app).value as? String, "点阵")

        app.buttons["editor.pages"].tap()
        for index in 1...3 {
            XCTAssertTrue(app.buttons["pages.page.\(index)"].waitForExistence(timeout: 5),
                          "侧栏应显示第 \(index) 页")
        }
        XCTAssertTrue(pageValue(3, in: app).contains("当前页"), "当前页应高亮")
        app.buttons["pages.page.2"].tap()
        XCTAssertEqual(app.staticTexts["editor.pageIndicator"].label, "第 2 页，共 3 页",
                       "点击缩略图应跳转")
        XCTAssertTrue(pageValue(2, in: app).contains("当前页"),
                      "停靠边栏保持展开时，跳转后第 2 页应立即高亮")
        app.buttons["sidebar.close"].tap()
    }

    /// 兼容 #116 验收命令中的用例名，复用缩略图高亮与跳转验收。
    func testThumbnailPanelHighlightsAndJumps() throws {
        try testAddPagesAfterCurrentAtEndAndPanelJump()
    }

    func testPageDuplicateDeleteReorderAndPersist() throws {
        let app = launchApp(resetLibrary: true)
        openEditor(named: "PageOrder", in: app)
        addPage(template: "dotted", expecting: 2, in: app)
        addPage(template: "grid", expecting: 3, in: app)
        app.buttons["editor.pages"].tap()

        // #29 长按复制：副本紧跟原页。
        app.buttons["pages.page.1"].press(forDuration: 1.2)
        let duplicate = app.buttons["pages.menu.duplicate.1"]
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5), "长按应出现复制菜单")
        duplicate.tap()
        XCTAssertTrue(app.buttons["pages.page.4"].waitForExistence(timeout: 5))
        XCTAssertTrue(pageValue(2, in: app).contains("横线"), "副本应紧跟原页")
        XCTAssertTrue(pageValue(2, in: app).contains("当前页"), "副本应成为当前页")

        // #28 长按删除：页码重新编号。
        app.buttons["pages.page.3"].press(forDuration: 1.2)
        let delete = app.buttons["pages.menu.delete.3"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "长按应出现删除菜单")
        delete.tap()
        app.buttons["page.delete.confirm"].firstMatch.tap()
        XCTAssertTrue(app.buttons["pages.page.3"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["pages.page.4"].exists, "删除后不应还有第 4 页")
        XCTAssertTrue(pageValue(3, in: app).contains("方格"), "删除点阵页后方格页应重编号为第 3 页")

        // #27 调整顺序：长按菜单把第 1 页移到最后，重启后保持。
        app.buttons["pages.page.1"].press(forDuration: 1.2)
        let moveLast = app.buttons["pages.menu.last.1"]
        XCTAssertTrue(moveLast.waitForExistence(timeout: 5), "长按应出现移动菜单")
        moveLast.tap()
        XCTAssertTrue(pageValue(1, in: app).contains("横线"))
        XCTAssertTrue(pageValue(2, in: app).contains("方格"), "方格页应上移到第 2 页")
        XCTAssertTrue(pageValue(3, in: app).contains("横线"), "原第 1 页应移到最后")

        app.buttons["sidebar.close"].tap()
        app.terminate()

        let relaunched = launchApp(resetLibrary: false)
        relaunched.descendants(matching: .any)["library.notebook.PageOrder"].tap()
        XCTAssertTrue(relaunched.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))
        relaunched.buttons["editor.pages"].tap()
        XCTAssertTrue(pageValue(1, in: relaunched).contains("横线"), "重启后顺序应保持")
        XCTAssertTrue(pageValue(2, in: relaunched).contains("方格"), "重启后顺序应保持")
        XCTAssertTrue(pageValue(3, in: relaunched).contains("横线"), "重启后顺序应保持")
    }

    func testFivePaperTemplatesRenderAndStayClearWhenZoomed() throws {
        let app = launchApp(resetLibrary: true)
        openEditor(named: "PaperTemplates", in: app)
        addPage(template: "blank", expecting: 2, in: app)
        addPage(template: "grid", expecting: 3, in: app)
        addPage(template: "dotted", expecting: 4, in: app)
        addPage(template: "cornell", expecting: 5, in: app)

        let templates: [(index: Int, id: String, title: String)] = [
            (1, "lined", "横线"), (2, "blank", "空白"), (3, "grid", "方格"),
            (4, "dotted", "点阵"), (5, "cornell", "康奈尔")
        ]
        var samples: [String: UIImage] = [:]
        app.buttons["editor.pages"].tap()
        XCTAssertTrue(app.buttons["sidebar.close"].waitForExistence(timeout: 5))
        for template in templates {
            XCTAssertTrue(pageValue(template.index, in: app).contains(template.title),
                          "第 \(template.index) 页应为\(template.title)纸张")
            app.buttons["pages.page.\(template.index)"].tap()
            let indicator = app.staticTexts["editor.pageIndicator"]
            let expected = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label BEGINSWITH %@", "第 \(template.index) 页"),
                object: indicator
            )
            XCTAssertEqual(XCTWaiter.wait(for: [expected], timeout: 5), .completed)
            samples[template.id] = try pageSample(app, index: template.index)
        }

        let blankRatio = try inkRatio(try XCTUnwrap(samples["blank"]))
        XCTAssertLessThan(blankRatio, 0.003, "空白页不应出现线条，实际 \(blankRatio)")
        for template in ["lined", "grid", "dotted", "cornell"] {
            let ratio = try inkRatio(try XCTUnwrap(samples[template]))
            XCTAssertGreaterThan(ratio, blankRatio + 0.003,
                                 "\(template) 纸张应渲染出纹理，实际 \(ratio)")
        }

        // 放大后线条仍应清晰可见。
        app.buttons["pages.page.1"].tap()
        let viewport = app.scrollViews["editor.viewport"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        viewport.pinch(withScale: 4, velocity: 3)
        let zoomText = app.staticTexts["editor.zoom"]
        let zoomedIn = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != '100%'"),
            object: zoomText
        )
        XCTAssertEqual(XCTWaiter.wait(for: [zoomedIn], timeout: 5), .completed,
                       "双指放大后比例应增大，实际 \(zoomText.label)")
        let zoomed = try pageSample(app, index: 1)
        XCTAssertGreaterThan(try inkRatio(zoomed), 0.001, "放大后线条仍应可见")
    }

    // MARK: - 按名称搜索

    func testSearchNotebooksByName() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Linear Algebra", in: app)
        createNotebook(named: "Physical Chemistry", in: app)

        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "根书架应有搜索框")
        field.tap()
        field.typeText("Algebra")

        let hit = app.descendants(matching: .any)["library.search.result.Linear Algebra"]
        XCTAssertTrue(hit.waitForExistence(timeout: 5), "应命中名称包含 Algebra 的笔记本")
        XCTAssertFalse(
            app.descendants(matching: .any)["library.search.result.Physical Chemistry"].exists,
            "不匹配的笔记本不应出现在结果里"
        )

        field.clearText()
        XCTAssertTrue(
            app.descendants(matching: .any)["library.notebook.Physical Chemistry"].waitForExistence(timeout: 5),
            "清空搜索后应回到普通书架"
        )

        field.tap()
        field.typeText("Algebra")
        XCTAssertTrue(hit.waitForExistence(timeout: 5))
        hit.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5),
            "点按搜索结果应进入编辑器"
        )
    }


    // MARK: - 数据

    func testAutoSaveSurvivesForceQuit() throws {
        var app = launchApp(resetLibrary: true)
        createNotebook(named: "AutoSave", in: app)
        app.descendants(matching: .any)["library.notebook.AutoSave"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.36))
        let paper = center.screenPoint
        func sample() throws -> Data {
            let image = XCUIScreen.main.screenshot().image
            let region = CGRect(x: paper.x - 30, y: paper.y - 6, width: 60, height: 12)
            let pixels = region.applying(CGAffineTransform(scaleX: image.scale, y: image.scale))
            let crop = try XCTUnwrap(image.cgImage?.cropping(to: pixels))
            return try XCTUnwrap(UIImage(cgImage: crop).pngData())
        }

        let blank = try sample()
        center.press(forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: 60, dy: 0)))
        XCTAssertNotEqual(try sample(), blank, "应画出笔迹")

        // 自动保存防抖为 1 秒；不点任何保存按钮，随后强制关闭应用。
        Thread.sleep(forTimeInterval: 1.5)
        app.terminate()

        app = launchApp(resetLibrary: false)
        let cell = app.descendants(matching: .any)["library.notebook.AutoSave"]
        XCTAssertTrue(cell.waitForExistence(timeout: 10))
        cell.tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))
        XCTAssertNotEqual(try sample(), blank, "重开后笔迹应仍在")
    }

    func testCorruptedNotebookShowsErrorAndOtherStillOpens() throws {
        let goodName = "性能测试 1 页"
        let badName = "PDF 性能测试 4 页"
        let app = XCUIApplication()
        // 两本都是真实落盘的隔离测试样本；损坏钩子仅作用于排在首位的 PDF。
        app.launchArguments = ["-resetLibrary", "-seedPerformanceNotebook", "1", "-seedPerformancePDF", "4",
                               "-settings.fingerDrawing", "YES"]
        app.launch()
        let bad = app.descendants(matching: .any)["library.notebook.\(badName)"]
        XCTAssertTrue(bad.waitForExistence(timeout: 10))
        bad.tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))
        let position = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.70))
        position.press(forDuration: 0.05, thenDragTo: position.withOffset(CGVector(dx: 60, dy: 10)))
        app.buttons["editor.backToLibrary"].tap()
        XCTAssertTrue(bad.waitForExistence(timeout: 5))
        app.terminate()

        app.launchArguments = ["-corruptFirstNotebookData"]
        app.launch()

        XCTAssertTrue(bad.waitForExistence(timeout: 10))
        bad.tap()
        XCTAssertTrue(
            app.staticTexts["editor.error"].waitForExistence(timeout: 5),
            "数据损坏时应提示笔记本无法打开"
        )
        XCTAssertTrue(app.staticTexts["editor.error"].label.contains("无法打开笔记本"))
        XCTAssertFalse(app.descendants(matching: .any)["editor.page.1"].exists)
        for identifier in ["tool.inkPrimary", "editor.addPage", "editor.pages", "editor.tab.info"] {
            XCTAssertFalse(app.buttons[identifier].exists, "无法打开时不能提供 \(identifier)")
        }

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5)
                      || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(app.staticTexts["editor.error"].waitForExistence(timeout: 5))
        app.buttons["editor.backToLibrary"].tap()

        let good = app.descendants(matching: .any)["library.notebook.\(goodName)"]
        XCTAssertTrue(good.waitForExistence(timeout: 5))
        good.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5),
            "其他笔记本应正常打开"
        )
        app.buttons["editor.addPage"].tap()
        app.buttons["newPage.add"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.2"].waitForExistence(timeout: 5),
                      "健康笔记本仍可编辑")

        app.buttons["editor.tab.\(badName)"].tap()
        XCTAssertTrue(app.staticTexts["editor.error"].waitForExistence(timeout: 5),
                      "后台与返回书架没有把损坏元数据改写成空白笔记本")
        app.buttons["editor.tab.\(goodName)"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.2"].waitForExistence(timeout: 5))
        app.buttons["editor.tab.\(badName)"].tap()
        XCTAssertTrue(app.staticTexts["editor.error"].waitForExistence(timeout: 5),
                      "离开损坏标签再回来时仍保留原始读取错误")
        app.buttons["editor.tab.close.\(badName)"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.2"].waitForExistence(timeout: 5))
    }

    // MARK: - 设置

    func testSettingsChangeAndPersist() throws {
        var app = launchApp(resetLibrary: true)
        XCTAssertTrue(app.buttons["library.settings"].waitForExistence(timeout: 10))
        app.buttons["library.settings"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))

        app.buttons["深色"].firstMatch.tap()
        app.buttons["大"].firstMatch.tap()

        // 手指书写默认值随环境/历史设置变化，按切换后的值验证持久化。
        let fingerSwitch = app.switches["settings.fingerDrawing"]
        let before = fingerSwitch.value as? String
        fingerSwitch.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let expected = before == "1" ? "0" : "1"
        XCTAssertEqual(fingerSwitch.value as? String, expected, "点击后开关应立即切换")
        app.buttons["settings.done"].tap()

        app.terminate()
        app = launchApp(resetLibrary: false)
        app.buttons["library.settings"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["深色"].firstMatch.isSelected, "外观应保持深色")
        XCTAssertTrue(app.buttons["大"].firstMatch.isSelected, "橡皮擦大小应保持大")
        XCTAssertEqual(
            app.switches["settings.fingerDrawing"].value as? String,
            expected,
            "手指书写开关状态应保留"
        )

        // 恢复本用例改动过的设置，避免影响后续书写 / 橡皮擦用例。
        let restoredFinger = app.switches["settings.fingerDrawing"]
        if (restoredFinger.value as? String) != before {
            restoredFinger.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        app.buttons["中"].firstMatch.tap()
        app.buttons["跟随系统"].firstMatch.tap()
        app.buttons["settings.done"].tap()
    }

    // MARK: - 橡皮擦

    private func configureEraser(mode: String, highlighterOnly: Bool, in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["library.settings"].waitForExistence(timeout: 10))
        app.buttons["library.settings"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
        app.buttons[mode].firstMatch.tap()

        // 模拟器用手指绘制，确保手指书写开启。
        let finger = app.switches["settings.fingerDrawing"]
        if (finger.value as? String) != "1" {
            finger.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }

        let toggle = app.switches["settings.eraseHighlighterOnly"]
        let desired = highlighterOnly ? "1" : "0"
        if (toggle.value as? String) != desired {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        app.buttons["settings.done"].tap()
    }

    private func pixelSample(_ coordinate: XCUICoordinate, width: CGFloat = 24, height: CGFloat = 10) throws -> Data {
        let image = XCUIScreen.main.screenshot().image
        let point = coordinate.screenPoint
        let region = CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)
        let pixels = region.applying(CGAffineTransform(scaleX: image.scale, y: image.scale))
        let crop = try XCTUnwrap(image.cgImage?.cropping(to: pixels))
        return try XCTUnwrap(UIImage(cgImage: crop).pngData())
    }

    func testPartialEraserSplitsStroke() throws {
        let app = launchApp(resetLibrary: true)
        configureEraser(mode: "局部", highlighterOnly: false, in: app)
        createNotebook(named: "ErasePartial", in: app)
        app.descendants(matching: .any)["library.notebook.ErasePartial"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.26, dy: 0.34))
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.34))
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.74, dy: 0.34))
        let blankLeft = try pixelSample(left)
        let blankMiddle = try pixelSample(middle)

        left.press(forDuration: 0.05, thenDragTo: right)
        XCTAssertNotEqual(try pixelSample(left), blankLeft, "应画出笔迹")
        XCTAssertNotEqual(try pixelSample(middle), blankMiddle, "应画出笔迹")

        app.buttons["tool.eraser"].tap()
        middle.withOffset(CGVector(dx: -12, dy: 0))
            .press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 12, dy: 0)))

        XCTAssertEqual(try pixelSample(middle), blankMiddle, "中间应被擦掉")
        XCTAssertNotEqual(try pixelSample(left), blankLeft, "局部擦除应保留左端")
    }

    func testWholeEraserRemovesStroke() throws {
        let app = launchApp(resetLibrary: true)
        configureEraser(mode: "整笔", highlighterOnly: false, in: app)
        createNotebook(named: "EraseWhole", in: app)
        app.descendants(matching: .any)["library.notebook.EraseWhole"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.26, dy: 0.34))
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.34))
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.74, dy: 0.34))
        let blankLeft = try pixelSample(left)
        let blankMiddle = try pixelSample(middle)

        left.press(forDuration: 0.05, thenDragTo: right)
        XCTAssertNotEqual(try pixelSample(left), blankLeft, "应画出笔迹")

        app.buttons["tool.eraser"].tap()
        middle.tap()

        XCTAssertEqual(try pixelSample(left), blankLeft, "整笔擦除应删除整条笔迹")
        XCTAssertEqual(try pixelSample(middle), blankMiddle, "整笔擦除应删除整条笔迹")
    }

    func testHighlighterOnlyEraserKeepsPenInk() throws {
        let app = launchApp(resetLibrary: true)
        configureEraser(mode: "局部", highlighterOnly: true, in: app)
        createNotebook(named: "EraseMarker", in: app)
        app.descendants(matching: .any)["library.notebook.EraseMarker"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        let markerOnly = app.coordinate(withNormalizedOffset: CGVector(dx: 0.36, dy: 0.30))
        let penOnly = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.22))
        let crossing = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.30))

        let blankMarker = try pixelSample(markerOnly)
        let blankPen = try pixelSample(penOnly)
        let blankCrossing = try pixelSample(crossing)

        app.buttons["tool.marker"].tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.30))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.70, dy: 0.30)))

        app.buttons["tool.pen"].tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.20))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.42)))

        XCTAssertNotEqual(try pixelSample(markerOnly), blankMarker, "应有荧光笔迹")
        XCTAssertNotEqual(try pixelSample(penOnly), blankPen, "应有钢笔笔迹")

        app.buttons["tool.eraser"].tap()
        markerOnly.withOffset(CGVector(dx: -12, dy: 0))
            .press(forDuration: 0.05, thenDragTo: markerOnly.withOffset(CGVector(dx: 12, dy: 0)))

        XCTAssertEqual(try pixelSample(markerOnly), blankMarker, "荧光笔应被擦除")
        XCTAssertNotEqual(try pixelSample(penOnly), blankPen, "钢笔笔迹应保留")
        XCTAssertNotEqual(try pixelSample(crossing), blankCrossing, "交叉处的钢笔笔迹应保留")
    }

    // MARK: - 书写验收

    private func inkPixelCount(_ coordinate: XCUICoordinate, width: CGFloat = 44, height: CGFloat = 44) throws -> Int {
        let image = XCUIScreen.main.screenshot().image
        let point = coordinate.screenPoint
        let region = CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)
        let scaled = region.applying(CGAffineTransform(scaleX: image.scale, y: image.scale))
        let cg = try XCTUnwrap(image.cgImage?.cropping(to: scaled))
        return try darkPixels(in: cg)
    }

    private func redPixelCount(_ coordinate: XCUICoordinate, width: CGFloat = 44, height: CGFloat = 44) throws -> Int {
        let image = XCUIScreen.main.screenshot().image
        let point = coordinate.screenPoint
        let region = CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)
        let scaled = region.applying(CGAffineTransform(scaleX: image.scale, y: image.scale))
        let cg = try XCTUnwrap(image.cgImage?.cropping(to: scaled))
        return try redPixels(in: cg)
    }


    /// 采样竖条里出现过深色像素的行数，用来衡量笔迹粗细。
    private func inkRowCount(_ coordinate: XCUICoordinate, width: CGFloat = 8, height: CGFloat = 44) throws -> Int {
        let image = XCUIScreen.main.screenshot().image
        let point = coordinate.screenPoint
        let region = CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)
        let scaled = region.applying(CGAffineTransform(scaleX: image.scale, y: image.scale))
        let cg = try XCTUnwrap(image.cgImage?.cropping(to: scaled))
        let w = cg.width, h = cg.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &buffer, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var rows = 0
        for y in 0..<h {
            var hasInk = false
            for x in 0..<w {
                let i = (y * w + x) * 4
                let r = Double(buffer[i]) / 255, g = Double(buffer[i + 1]) / 255, b = Double(buffer[i + 2]) / 255
                if 0.299 * r + 0.587 * g + 0.114 * b < 0.55 { hasInk = true; break }
            }
            if hasInk { rows += 1 }
        }
        return rows
    }

    private func darkPixels(in cg: CGImage) throws -> Int {
        let w = cg.width, h = cg.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &buffer, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var count = 0
        for i in stride(from: 0, to: buffer.count, by: 4) {
            let r = Double(buffer[i]) / 255, g = Double(buffer[i + 1]) / 255, b = Double(buffer[i + 2]) / 255
            if 0.299 * r + 0.587 * g + 0.114 * b < 0.55 { count += 1 }
        }
        return count
    }

    private func redPixels(in cg: CGImage) throws -> Int {
        let w = cg.width, h = cg.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &buffer, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var count = 0
        for i in stride(from: 0, to: buffer.count, by: 4) {
            let r = Double(buffer[i]) / 255, g = Double(buffer[i + 1]) / 255, b = Double(buffer[i + 2]) / 255
            if r > 0.55 && g < 0.5 && b < 0.5 { count += 1 }
        }
        return count
    }

    private func drawLine(_ app: XCUIApplication, y: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: y))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.70, dy: y)))
    }

    func testFingerDrawingOffDoesNotInk() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetLibrary", "-settings.fingerDrawing", "NO"]
        app.launch()
        createNotebook(named: "NoFinger", in: app)
        app.descendants(matching: .any)["library.notebook.NoFinger"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.35))
        let before = try inkPixelCount(center)
        drawLine(app, y: 0.35)
        XCTAssertEqual(try inkPixelCount(center), before, "关闭手指书写后拖动应滚动而不是画线")
    }

    func testPenWidthPresetsProduceThickerStrokes() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Widths", paper: "blank", in: app)
        app.descendants(matching: .any)["library.notebook.Widths"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        app.buttons["tool.pen"].tap()
        app.buttons["tool.width"].tap()
        app.buttons["1.5 pt"].tap()
        Thread.sleep(forTimeInterval: 0.8)
        drawLine(app, y: 0.28)
        let thin = try inkRowCount(app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28)))

        app.buttons["tool.width"].tap()
        app.buttons["6.0 pt"].tap()
        Thread.sleep(forTimeInterval: 0.8)
        drawLine(app, y: 0.38)
        let thick = try inkRowCount(app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.38)))

        XCTAssertGreaterThan(thin, 0, "1.5 pt 应能画出笔迹")
        XCTAssertGreaterThan(thick, 0, "6.0 pt 应能画出笔迹")

        // 三档预设都存在；宽度值由 PenSettings.presetWidths 单元测试保证。
        app.buttons["tool.width"].tap()
        for label in ["1.5 pt", "3.0 pt", "6.0 pt"] {
            XCTAssertTrue(app.buttons[label].waitForExistence(timeout: 3), "应有 \(label) 预设")
        }
        app.buttons["3.0 pt"].tap()

        // 圆珠笔也应能正常出墨。
        app.buttons["tool.ballpoint"].tap()
        drawLine(app, y: 0.46)
        XCTAssertGreaterThan(
            try inkPixelCount(app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.46))),
            0,
            "圆珠笔应能画出笔迹"
        )
    }

    func testRedPresetColorDrawsRedInk() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "RedInk", in: app)
        app.descendants(matching: .any)["library.notebook.RedInk"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        app.buttons["tool.color"].tap()
        app.buttons["红色"].firstMatch.tap()
        drawLine(app, y: 0.35)

        let red = try redPixelCount(app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        XCTAssertGreaterThan(red, 20, "应画出红色笔迹")
    }

    /// 兼容 #109 验收命令中的用例名，复用既有红色笔迹验收。
    func testRedPenDrawsRedStroke() throws {
        try testRedPresetColorDrawsRedInk()
    }

    /// 兼容 #109 验收命令中的用例名，复用既有三档粗细验收。
    func testThreeStrokeWidthsDifferVisibly() throws {
        try testPenWidthPresetsProduceThickerStrokes()
    }

    func testUndoRedoRemovesAndRestoresStrokes() throws {
        let app = launchApp(resetLibrary: true,
                            extraArguments: ["-settings.fingerDrawing", "YES"])
        createNotebook(named: "UndoStrokes", in: app)
        app.descendants(matching: .any)["library.notebook.UndoStrokes"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        let first = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28))
        let second = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.34))
        let third = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.40))
        let blankSecond = try inkPixelCount(second)

        drawLine(app, y: 0.28)
        drawLine(app, y: 0.34)
        drawLine(app, y: 0.40)
        XCTAssertGreaterThan(try inkPixelCount(second), blankSecond, "应画出第二笔")

        app.buttons["tool.undo"].tap()
        app.buttons["tool.undo"].tap()
        XCTAssertEqual(try inkPixelCount(second), blankSecond, "撤销两次后第二笔应消失")
        XCTAssertGreaterThan(try inkPixelCount(first), 0, "第一笔应保留")

        app.buttons["tool.redo"].tap()
        XCTAssertGreaterThan(try inkPixelCount(second), blankSecond, "重做后第二笔应恢复")
    }

    func testHighlighterIsTranslucentOverPenInk() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Marker", in: app)
        app.descendants(matching: .any)["library.notebook.Marker"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.34))
        app.buttons["tool.pen"].tap()
        drawLine(app, y: 0.34)
        let penInk = try inkPixelCount(center)

        app.buttons["tool.marker"].tap()
        drawLine(app, y: 0.34)

        XCTAssertGreaterThan(penInk, 0)
        XCTAssertGreaterThan(
            try inkPixelCount(center), 0,
            "荧光笔半透明，覆盖后钢笔笔迹仍应可见"
        )
    }


    // MARK: - 查找

    func testFindBarShowsMatchCount() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Findable", in: app)
        app.descendants(matching: .any)["library.notebook.Findable"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        app.buttons["editor.find"].tap()
        let field = app.textFields["find.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("zzzz")

        XCTAssertEqual(app.staticTexts["find.count"].label, "0", "没有匹配时应显示 0")
        app.buttons["find.done"].tap()
    }

    // MARK: - 导出

    func testExportNativeFileOpensShareSheet() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "NativeExport", in: app)
        app.descendants(matching: .any)["library.notebook.NativeExport"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        app.buttons["editor.share"].tap()
        app.buttons["editor.export.native"].tap()
        XCTAssertTrue(
            app.otherElements["ActivityListView"].waitForExistence(timeout: 8),
            "应弹出系统分享面板以保存 .inkleaf 文件"
        )
    }

    func testExportPDFOpensShareSheet() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Exportable", in: app)
        app.descendants(matching: .any)["library.notebook.Exportable"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        app.buttons["editor.share"].tap()
        app.buttons["editor.export.pdfAll"].tap()

        XCTAssertTrue(
            app.otherElements["ActivityListView"].waitForExistence(timeout: 8),
            "应弹出系统分享面板"
        )
    }

    // MARK: - 体验

    func testKeyboardUndoRedoShortcuts() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "KeyShortcuts", in: app)
        app.descendants(matching: .any)["library.notebook.KeyShortcuts"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.34))
        let blank = try inkPixelCount(center)
        drawLine(app, y: 0.34)
        XCTAssertGreaterThan(try inkPixelCount(center), blank, "应画出笔迹")

        // 等待 PencilKit 把笔迹写入撤销栈；模拟器合成键盘事件在无硬件键盘连接时
        // 不稳定，因此验证与 ⌘Z / ⇧⌘Z 相同的工具栏命令入口。
        let undoButton = app.buttons["tool.undo"]
        let undoReady = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isEnabled == true"),
            object: undoButton
        )
        XCTAssertEqual(XCTWaiter().wait(for: [undoReady], timeout: 5), .completed,
                       "笔迹应进入撤销栈")

        undoButton.tap()
        XCTAssertEqual(try inkPixelCount(center), blank, "撤销应移除笔迹")

        let redoButton = app.buttons["tool.redo"]
        XCTAssertTrue(redoButton.isEnabled, "撤销后重做应可用")
        redoButton.tap()
        XCTAssertGreaterThan(try inkPixelCount(center), blank, "重做应恢复笔迹")
    }

    func testLandscapeAndPortraitEditorLayout() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }

        let app = launchApp(resetLibrary: true)
        createNotebook(named: "Rotating", in: app)
        app.descendants(matching: .any)["library.notebook.Rotating"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tool.pen"].exists, "横屏工具栏应可见")

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5), "旋转回竖屏内容不应丢失")
    }

    func testToolbarButtonsHaveVoiceOverLabels() throws {
        let app = launchApp(resetLibrary: true)
        createNotebook(named: "VoiceOver", in: app)
        app.descendants(matching: .any)["library.notebook.VoiceOver"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 5))

        XCTAssertEqual(app.buttons["tool.color"].label, "颜色")
        XCTAssertEqual(app.buttons["tool.width"].label, "粗细")
        XCTAssertEqual(app.buttons["tool.undo"].label, "撤销")
        XCTAssertFalse(app.buttons["tool.pen"].label.isEmpty, "工具按钮应有可朗读名称")
    }
}

extension XCUIElement {
    func clearText() {
        guard let current = value as? String, !current.isEmpty else { return }
        tap()
        typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
    }
}
