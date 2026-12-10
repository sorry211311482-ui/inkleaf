import XCTest

/// #116 GoodNotes 风格左侧停靠边栏。
final class EditorSidebarUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resetLibrary", "-settings.fingerDrawing", "NO"]
        app.launch()
        return app
    }

    private func createNotebook(named name: String, pages: Int, in app: XCUIApplication) {
        let createButton = app.buttons["library.emptyState.create"].exists
            ? app.buttons["library.emptyState.create"]
            : app.buttons["library.newNotebook"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10))
        createButton.tap()
        let nameField = app.textFields["newNotebook.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText(name)
        app.buttons["newNotebook.create"].tap()
        let cell = app.descendants(matching: .any)["library.notebook.\(name)"]
        XCTAssertTrue(cell.waitForExistence(timeout: 10))
        cell.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 10)
        )
        for index in 2...max(2, pages) where pages >= 2 {
            app.buttons["editor.addPage"].tap()
            app.buttons["newPage.add"].tap()
            XCTAssertTrue(
                app.descendants(matching: .any)["editor.page.\(index)"].waitForExistence(timeout: 5)
            )
            if index == pages { break }
        }
    }

    private func waitForPageIndicator(_ label: String, in app: XCUIApplication,
                                      timeout: TimeInterval = 10) {
        let indicator = app.staticTexts["editor.pageIndicator"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 5))
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", label),
            object: indicator
        )
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: timeout), .completed,
                       "页码应变为“\(label)”，实际“\(indicator.label)”")
    }

    func testSidebarDocksFiltersBookmarksAndSwitchesOutline() throws {
        let app = launchApp()
        createNotebook(named: "Sidebar", pages: 3, in: app)

        app.buttons["editor.pages"].tap()
        let close = app.buttons["sidebar.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5), "应展开左侧停靠边栏")
        let viewport = app.scrollViews["editor.viewport"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(
            app.buttons["sidebar.tab.outline"].frame.maxX, viewport.frame.minX + 4,
            "边栏应与画布并排，而不是覆盖画布的 modal；画布 \(viewport.frame)"
        )

        // 书签角标 -> 只筛选已加书签页面。
        XCTAssertTrue(app.buttons["pages.page.3"].exists)
        app.buttons["sidebar.bookmark.2"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.bookmark.marker.2"].waitForExistence(timeout: 5),
            "第 2 页应出现书签标记"
        )
        app.buttons["sidebar.filter.bookmarked"].tap()
        XCTAssertTrue(app.buttons["pages.page.2"].waitForExistence(timeout: 5),
                      "书签筛选应保留第 2 页")
        XCTAssertFalse(app.buttons["pages.page.1"].exists, "书签筛选应隐藏未加书签页面")
        XCTAssertFalse(app.buttons["pages.page.3"].exists, "书签筛选应隐藏未加书签页面")

        // 回到全部页面，点第 3 页跳转且边栏保持展开。
        app.buttons["sidebar.filter.all"].tap()
        XCTAssertTrue(app.buttons["pages.page.3"].waitForExistence(timeout: 5))
        app.buttons["pages.page.3"].tap()
        waitForPageIndicator("第 3 页，共 3 页", in: app)
        XCTAssertTrue(close.exists, "点击缩略图跳转后边栏应保持展开")

        // 大纲标签与添加当前页入口。
        app.buttons["sidebar.tab.outline"].tap()
        XCTAssertTrue(app.buttons["sidebar.addOutline"].waitForExistence(timeout: 5),
                      "大纲视图应提供添加当前页按钮")
        XCTAssertTrue(app.descendants(matching: .any)["outline.empty"].exists,
                      "无大纲内容时应显示空状态")

        // 关闭按钮收起边栏。
        close.tap()
        let hidden = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: close
        )
        XCTAssertEqual(XCTWaiter().wait(for: [hidden], timeout: 5), .completed,
                       "点击关闭后边栏应收起")

        // 左上角页面按钮可再次展开，再点一次收起。
        app.buttons["editor.pages"].tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5), "再次点击页面按钮应展开边栏")
        app.buttons["editor.pages"].tap()
        let hiddenAgain = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: close
        )
        XCTAssertEqual(XCTWaiter().wait(for: [hiddenAgain], timeout: 5), .completed,
                       "再次点击页面按钮应收起边栏")
    }

    func testSidebarOutlineAddsCurrentPageAndJumps() throws {
        let app = launchApp()
        createNotebook(named: "SidebarOutline", pages: 3, in: app)

        app.buttons["editor.pages"].tap()
        let close = app.buttons["sidebar.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        app.buttons["pages.page.3"].tap()
        waitForPageIndicator("第 3 页，共 3 页", in: app)

        app.buttons["sidebar.tab.outline"].tap()
        app.buttons["sidebar.addOutline"].tap()
        let title = app.textFields["outline.titleField"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("边栏大纲")
        app.buttons["outline.save"].tap()

        let entry = app.buttons["outline.entry.1"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "保存后侧栏大纲应出现条目")
        XCTAssertTrue(entry.label.contains("边栏大纲"))
        XCTAssertTrue(close.exists, "添加大纲后边栏应保持展开")
        entry.tap()
        waitForPageIndicator("第 3 页，共 3 页", in: app)
        XCTAssertTrue(close.exists, "点击大纲条目后边栏应保持展开")
    }

    /// #159：验证大纲为空时左侧边栏紧贴顶栏下缘并撑满编辑区全高，绝不塌缩或居中漂移。
    func testEmptyOutlineSidebarStaysDockedFullHeightBelowToolbar() throws {
        let app = launchApp()
        createNotebook(named: "EmptyOutline", pages: 2, in: app)

        app.buttons["editor.pages"].tap()
        let close = app.buttons["sidebar.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))

        let viewport = app.scrollViews["editor.viewport"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        let sidebar = app.descendants(matching: .any).matching(identifier: "editor.sidebar").firstMatch
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5))

        let pagesTabFrame = sidebar.frame

        app.buttons["sidebar.tab.outline"].tap()
        let emptyState = app.descendants(matching: .any).matching(identifier: "outline.empty").firstMatch
        XCTAssertTrue(emptyState.waitForExistence(timeout: 5), "无大纲时应显示空态")
        XCTAssertTrue(app.buttons["sidebar.addOutline"].exists)

        let outlineTabFrame = sidebar.frame
        let viewportFrame = viewport.frame

        XCTAssertEqual(
            outlineTabFrame.minY,
            viewportFrame.minY,
            accuracy: 6,
            "空大纲侧栏顶部应紧贴工具栏下缘（与视口顶对齐），不能漂移至屏幕中部；sidebar=\(outlineTabFrame), viewport=\(viewportFrame)"
        )
        XCTAssertGreaterThanOrEqual(
            outlineTabFrame.height,
            viewportFrame.height - 34,
            "空大纲侧栏应撑满编辑区全高（扣除底部安全区），不能塌缩；sidebar=\(outlineTabFrame), viewport=\(viewportFrame)"
        )
        XCTAssertEqual(
            outlineTabFrame.minY,
            pagesTabFrame.minY,
            accuracy: 2,
            "从页面切到大纲空态时侧栏顶部锚点应保持稳定"
        )
        XCTAssertEqual(
            outlineTabFrame.height,
            pagesTabFrame.height,
            accuracy: 2,
            "从页面切到大纲空态时侧栏高度应保持稳定"
        )
        XCTAssertLessThan(
            close.frame.minY - viewportFrame.minY,
            60,
            "侧栏顶部关闭按钮应保持在顶栏紧下方，不能随空态下移；close=\(close.frame)"
        )

        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "feature-159-empty-outline-sidebar"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
