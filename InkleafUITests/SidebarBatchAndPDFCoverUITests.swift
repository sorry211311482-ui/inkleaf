import XCTest

/// #127 / #128：书架 PDF 首页封面、页面边栏 ⌄ 菜单与多选批量操作。
final class SidebarBatchAndPDFCoverUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp(forceGrid: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-resetLibrary",
            "-seedPerformancePDF", "3",
            "-settings.fingerDrawing", "NO"
        ]
        if forceGrid { app.launchArguments += ["-library.listView", "NO"] }
        app.launch()
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func testPDFCoverNewMenuAndSidebarBatchActions() throws {
        let app = launchApp(forceGrid: true)
        let notebookName = "PDF 性能测试 3 页"

        let cover = element("library.pdfCover.\(notebookName)", in: app)
        XCTAssertTrue(cover.waitForExistence(timeout: 20),
                      "书架网格卡片应渲染 PDF 第 1 页真实缩略图封面")
        XCTAssertGreaterThan(cover.frame.width, 100, "此用例应在网格中检查首页封面")

        let newMenu = app.buttons["library.newMenu"]
        XCTAssertTrue(newMenu.waitForExistence(timeout: 10),
                      "自定义头部应有「+ 新建」胶囊")
        XCTAssertTrue(newMenu.isHittable)
        XCTAssertGreaterThan(newMenu.frame.width, 60,
                             "「+ 新建」胶囊应完整显示图标与文字，不被系统裁切")
        XCTAssertTrue(newMenu.label.contains("新建"))
        attachScreenshot(named: "PDF 首页封面与书架头部")

        let notebook = element("library.notebook.\(notebookName)", in: app)
        XCTAssertTrue(notebook.waitForExistence(timeout: 10))
        notebook.tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 20),
                      "应打开 3 页 PDF 笔记本")

        app.buttons["editor.pages"].tap()
        XCTAssertTrue(app.buttons["sidebar.pageMenu.1"].waitForExistence(timeout: 10),
                      "第 1 页右下角应有 ⌄ 快捷菜单")
        attachScreenshot(named: "PDF 页面边栏与快捷菜单入口")

        app.buttons["sidebar.pageMenu.1"].tap()
        let duplicate = app.buttons["sidebar.pageAction.duplicate.1"]
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5), "⌄ 菜单应包含复制页面")
        duplicate.tap()
        XCTAssertTrue(app.buttons["pages.page.4"].waitForExistence(timeout: 5),
                      "复制第 1 页后应变成 4 页")

        app.buttons["sidebar.selectMode"].tap()
        XCTAssertTrue(app.buttons["sidebar.selectAll"].waitForExistence(timeout: 5),
                      "选择模式顶部应显示全选 / 取消全选")
        let delete = app.buttons["sidebar.batch.delete"]
        let selectAll = app.buttons["sidebar.selectAll"]
        selectAll.tap()
        XCTAssertFalse(delete.isEnabled, "全选时不能删空整本笔记")
        XCTAssertTrue(app.staticTexts["必须保留至少 1 页"].exists)
        selectAll.tap()

        app.buttons["pages.page.1"].tap()
        app.buttons["pages.page.2"].tap()

        let rotate = app.buttons["sidebar.batch.rotateCW"]
        XCTAssertTrue(rotate.waitForExistence(timeout: 5), "应显示批量旋转按钮")
        rotate.tap()
        attachScreenshot(named: "多选两页并顺时针旋转")

        XCTAssertTrue(delete.exists, "应显示批量删除按钮")
        XCTAssertTrue(delete.label.contains("2"), "批量删除应显示已选数量")
        delete.tap()

        XCTAssertTrue(app.buttons["pages.page.2"].waitForExistence(timeout: 5),
                      "删除勾选的第 1、2 页后应剩 2 页")
        XCTAssertFalse(app.buttons["pages.page.3"].exists, "不应还有第 3 页")
        XCTAssertFalse(app.buttons["sidebar.batch.delete"].exists, "批量删除后应退出选择模式")
        XCTAssertTrue(app.buttons["sidebar.addPage"].waitForExistence(timeout: 5),
                      "退出选择模式后应恢复添加新页入口")
    }

    func testDisplayMenuShowsPDFCoverInList() {
        let app = launchApp()
        let displayMenu = app.buttons["library.viewSortMenu"]
        XCTAssertTrue(displayMenu.waitForExistence(timeout: 10))
        displayMenu.tap()
        let list = app.buttons["library.viewSortMenu.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        list.tap()

        let cover = element("library.pdfCover.PDF 性能测试 3 页", in: app)
        XCTAssertTrue(cover.waitForExistence(timeout: 10))
        XCTAssertEqual(cover.frame.width, 44, accuracy: 1)
        attachScreenshot(named: "书架列表中的 PDF 首页封面")

        displayMenu.tap()
        app.buttons["library.viewSortMenu.grid"].tap()
        XCTAssertTrue(cover.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(cover.frame.width, 100)
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
