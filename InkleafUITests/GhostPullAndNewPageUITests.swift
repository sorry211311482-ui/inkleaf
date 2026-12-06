import XCTest

/// #126：末页虚影页拉动加页、关闭开关后不再加页、添加页面气泡与「在之前」插入。
final class GhostPullAndNewPageUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-resetLibrary",
            "-settings.fingerDrawing", "NO",
            "-settings.scrollDirection", "horizontal",
            "-settings.pullToAddPage", "YES"
        ]
        app.launch()
        return app
    }

    private func createNotebook(named name: String, paper: String = "grid",
                                in app: XCUIApplication) {
        let createButton = app.buttons["library.emptyState.create"].exists
            ? app.buttons["library.emptyState.create"]
            : app.buttons["library.newNotebook"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10))
        createButton.tap()

        let field = app.textFields["newNotebook.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        let paperButton = app.buttons["newNotebook.paper.\(paper)"]
        if !paperButton.exists { app.swipeUp() }
        XCTAssertTrue(paperButton.waitForExistence(timeout: 5))
        paperButton.tap()
        app.buttons["newNotebook.create"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["library.notebook.\(name)"].waitForExistence(timeout: 5)
        )
    }

    private func openNotebook(named name: String, in app: XCUIApplication) {
        app.descendants(matching: .any)["library.notebook.\(name)"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 10),
            "应进入编辑器并显示第 1 页"
        )
    }

    private func waitForPageCount(_ label: String, in app: XCUIApplication,
                                  timeout: TimeInterval = 8) -> Bool {
        let indicator = app.staticTexts["editor.pageIndicator"]
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", label),
            object: indicator
        )
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    private func dragPastEnd(in app: XCUIApplication) {
        let viewport = app.scrollViews["editor.viewport"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        let start = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5))
        let end = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.5))
        start.press(forDuration: 0.15, thenDragTo: end,
                    withVelocity: .fast, thenHoldForDuration: 0.25)
    }

    private func menuIsOpen(in app: XCUIApplication) -> Bool {
        app.descendants(matching: .any)["editor.more.pageHeader"].exists
    }

    private func openMoreMenu(in app: XCUIApplication) {
        let more = app.buttons["editor.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        if !menuIsOpen(in: app) { more.tap() }
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.more.pageHeader"].waitForExistence(timeout: 5)
        )
    }

    private func dismissPopover(in app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.94)).tap()
        _ = app.descendants(matching: .any)["editor.more.pageHeader"]
            .waitForNonExistence(timeout: 3)
    }

    private func pullToggle(in app: XCUIApplication) -> XCUIElement {
        let toggle = app.switches["editor.more.pullToAddToggle"].firstMatch
        if toggle.exists { return toggle }
        return app.descendants(matching: .any)["editor.more.pullToAddToggle"].firstMatch
    }

    private func isOn(_ toggle: XCUIElement) -> Bool {
        let value = toggle.value as? String
        return value == "1" || value == "On" || value == "开"
    }

    /// 测试失败时也把全局开关恢复为默认开启，避免影响后续 UI 测试。
    private func restorePullToggle(in app: XCUIApplication) {
        guard app.state == .runningForeground else { return }
        guard app.buttons["editor.more"].exists || menuIsOpen(in: app) else { return }
        if !menuIsOpen(in: app) { app.buttons["editor.more"].tap() }
        let toggle = pullToggle(in: app)
        guard toggle.waitForExistence(timeout: 3) else { return }
        if !isOn(toggle) { toggle.tap() }
        dismissPopover(in: app)
    }

    // MARK: - 虚影页拉动加页

    func testPullShowsGhostPageAndAddsPageUntilDisabled() throws {
        let app = launchApp()
        createNotebook(named: "GhostPull", paper: "grid", in: app)
        openNotebook(named: "GhostPull", in: app)
        XCTAssertTrue(waitForPageCount("第 1 页，共 1 页", in: app))

        let viewport = app.scrollViews["editor.viewport"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        let start = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5))
        let end = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.5))
        let ghost = app.descendants(matching: .any)["editor.pullToAddPage"].firstMatch
        let badge = app.descendants(matching: .any)["editor.floatingPageBadge"].firstMatch
        let ready = expectation(description: "拖动中显示已就绪的虚影纸和浮动页码")
        // 主线程驱动手势，无障碍查询在按住时读取虚影和页码。
        DispatchQueue.global(qos: .userInitiated).async {
            let visible = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND value == %@", "已就绪"),
                object: ghost
            )
            if XCTWaiter.wait(for: [visible], timeout: 7) == .completed,
               badge.exists, badge.value as? String == "1 / 1" {
                ready.fulfill()
            }
        }
        start.press(forDuration: 0.15, thenDragTo: end,
                    withVelocity: .fast, thenHoldForDuration: 5)
        wait(for: [ready], timeout: 8)

        XCTAssertTrue(waitForPageCount("第 2 页，共 2 页", in: app),
                      "松手后应自动新增第 2 页")
        XCTAssertTrue(badge.waitForNonExistence(timeout: 3), "停止滚动后浮动页码应淡出")

        openMoreMenu(in: app)
        let toggle = pullToggle(in: app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "更多菜单应有拉动加页开关")
        XCTAssertTrue(isOn(toggle), "默认应开启")
        defer { restorePullToggle(in: app) }
        toggle.tap()
        XCTAssertFalse(isOn(toggle), "关闭后开关应为关")
        dismissPopover(in: app)

        for _ in 0..<3 {
            dragPastEnd(in: app)
        }
        XCTAssertFalse(waitForPageCount("第 3 页，共 3 页", in: app, timeout: 1.5),
                       "关闭拉动加页后不应再自动新增页面")
        XCTAssertTrue(waitForPageCount("第 2 页，共 2 页", in: app, timeout: 2),
                      "页码应保持在最后一页")
        XCTAssertFalse(
            app.descendants(matching: .any)["editor.pullToAddPage"].exists,
            "关闭开关后不应显示虚影页"
        )
    }

    // MARK: - 添加页面气泡与「在之前」插入

    func testNewPagePopoverInsertsBeforeCurrentPage() throws {
        let app = launchApp()
        createNotebook(named: "BeforePage", paper: "grid", in: app)
        openNotebook(named: "BeforePage", in: app)
        XCTAssertTrue(waitForPageCount("第 1 页，共 1 页", in: app))

        app.buttons["editor.addPage"].tap()
        XCTAssertTrue(app.buttons["newPage.add"].waitForExistence(timeout: 5),
                      "点击添加页面应弹出气泡卡片")
        XCTAssertTrue(app.buttons["newPage.template.grid"].exists)
        XCTAssertTrue(app.buttons["newPage.importPDF"].exists)
        app.buttons["newPage.add"].tap()
        XCTAssertTrue(waitForPageCount("第 2 页，共 2 页", in: app))

        app.buttons["editor.addPage"].tap()
        let before = app.buttons["newPage.position.before"]
        XCTAssertTrue(before.waitForExistence(timeout: 5), "气泡应提供「在之前」位置")
        before.tap()
        app.buttons["newPage.template.grid"].tap()
        app.buttons["newPage.add"].tap()

        XCTAssertTrue(waitForPageCount("第 2 页，共 3 页", in: app),
                      "在第 2 页之前插入后，新页应成为第 2 页")
        let inserted = app.descendants(matching: .any)["editor.page.2"].firstMatch
        XCTAssertTrue(inserted.waitForExistence(timeout: 5))
        XCTAssertEqual(inserted.value as? String, "方格")
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.3"].waitForExistence(timeout: 5))
    }

    // MARK: - GoodNotes 页面 100% 最小下限与固定中心缩放

    func testHorizontalPinchNeverShrinksBelowHundredPercentAndKeepsPageCentered() throws {
        let app = launchApp()
        createNotebook(named: "CenterZoom", paper: "blank", in: app)
        openNotebook(named: "CenterZoom", in: app)

        app.buttons["editor.addPage"].tap()
        XCTAssertTrue(app.buttons["newPage.add"].waitForExistence(timeout: 5))
        app.buttons["newPage.add"].tap()
        XCTAssertTrue(waitForPageCount("第 2 页，共 2 页", in: app))

        let viewport = app.scrollViews["editor.viewport"]
        let zoomText = app.staticTexts["editor.zoom"]
        let page2 = app.descendants(matching: .any)["editor.page.2"].firstMatch
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        XCTAssertTrue(page2.waitForExistence(timeout: 5))

        // 1. 双指捏合尝试缩到 100% 以下：弹性回弹后锁定 100%，绝不可变成 50% 双页并排，且保持正中。
        viewport.pinch(withScale: 0.45, velocity: -3)
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(zoomText.label, "100%", "最小缩放回弹后应锁定为适配屏幕 100%，不可缩到 50%")
        XCTAssertFalse(app.descendants(matching: .any)["editor.page.1"].isHittable && page2.frame.width < viewport.frame.width * 0.4,
                       "捏合缩小时不应把多页同时缩成小纸片并排")
        XCTAssertEqual(page2.frame.midX, viewport.frame.midX, accuracy: 6, "100% 下当前页应水平居中")
        XCTAssertEqual(page2.frame.midY, viewport.frame.midY, accuracy: 6, "100% 下当前页应垂直居中")

        // 2. 双指张开放大：围绕当前单页丝滑放大，且捏合缩回后弹性归位到 100% 正中。
        viewport.pinch(withScale: 4, velocity: 3)
        let zoomedIn = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != '100%'"),
            object: zoomText
        )
        XCTAssertEqual(XCTWaiter.wait(for: [zoomedIn], timeout: 5), .completed,
                       "双指张开后比例应增大，实际 \(zoomText.label)")
        XCTAssertEqual(page2.frame.midX, viewport.frame.midX, accuracy: 16,
                       "放大时当前页水平中心不应跑偏，page2=\(page2.frame), viewport=\(viewport.frame)")

        for _ in 0..<4 {
            viewport.pinch(withScale: 0.25, velocity: -4)
            Thread.sleep(forTimeInterval: 0.5)
            if zoomText.label == "100%" { break }
        }
        XCTAssertEqual(zoomText.label, "100%", "双指捏合缩回后应弹性归位到 100%")
        XCTAssertEqual(page2.frame.midX, viewport.frame.midX, accuracy: 6, "缩回 100% 后不应停在半页偏移处")
        XCTAssertEqual(page2.frame.midY, viewport.frame.midY, accuracy: 6, "缩回 100% 后应回到垂直正中")
    }
}
