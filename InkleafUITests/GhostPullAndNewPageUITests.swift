import XCTest

/// #126：末页虚影页拉动加页、关闭开关后不再加页、添加页面气泡与「在之前」插入。
final class GhostPullAndNewPageUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp(pageFitMode: String = "fitWidth", pdfPages: Int? = nil,
                           scrollDirection: String = "horizontal") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-resetLibrary",
            "-settings.fingerDrawing", "NO",
            "-settings.scrollDirection", scrollDirection,
            "-settings.pageFitMode", pageFitMode,
            "-settings.pullToAddPage", "YES"
        ]
        if let pdfPages { app.launchArguments += ["-seedPerformancePDF", "\(pdfPages)"] }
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

    // MARK: - 按整页或按宽度适配的单页缩放

    private func zoomPercent(_ zoomText: XCUIElement) -> Int? {
        Int(zoomText.label.filter(\.isNumber))
    }

    private func waitForZoom(_ zoomText: XCUIElement, in range: ClosedRange<Int>) {
        XCTAssertTrue(zoomText.waitForExistence(timeout: 5))
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.zoomPercent(zoomText).map(range.contains) ?? false
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed,
                       "缩放应停在 \(range)，实际 \(zoomText.label)")
    }

    private func enterReadingMode(in app: XCUIApplication) {
        let readOnly = app.buttons["editor.readOnlyToggle"]
        XCTAssertTrue(readOnly.waitForExistence(timeout: 5))
        if !readOnly.isSelected { readOnly.tap() }
    }

    private func spreadPinch(in viewport: XCUIElement) {
        // XCTest starts a spread with the touch points only a few points apart.
        // A larger synthetic spread gets past UIKit's recognition slop.
        viewport.pinch(withScale: 8, velocity: 6)
    }

    func testHorizontalFitPagePinchSettlesBelowHundredPercentAndKeepsPageCentered() throws {
        let app = launchApp(pageFitMode: "fitPage", pdfPages: 2)
        openNotebook(named: "PDF 性能测试 2 页", in: app)
        // 阅读模式没有悬浮工具栏，整页可以在完整视口内上下对称居中。
        enterReadingMode(in: app)

        let viewport = app.scrollViews["editor.viewport"]
        let zoomText = app.staticTexts["editor.zoom"]
        let page2 = app.descendants(matching: .any)["editor.page.2"].firstMatch
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        viewport.swipeLeft()
        XCTAssertTrue(waitForPageCount("第 2 页，共 2 页", in: app))
        XCTAssertTrue(page2.waitForExistence(timeout: 5))

        waitForZoom(zoomText, in: 100...100)
        let initialPageWidth = page2.frame.width
        viewport.pinch(withScale: 0.65, velocity: -2)
        waitForZoom(zoomText, in: 55...85)
        XCTAssertLessThan(page2.frame.width, initialPageWidth * 0.9)
        XCTAssertFalse(app.descendants(matching: .any)["editor.page.1"].isHittable,
                       "缩小的是当前纸面，不是整个分页器")
        XCTAssertEqual(page2.frame.midX, viewport.frame.midX, accuracy: 6)
        XCTAssertEqual(page2.frame.midY, viewport.frame.midY, accuracy: 6)

        // 只有低于真正的下限才回弹。
        viewport.pinch(withScale: 0.45, velocity: -3)
        waitForZoom(zoomText, in: 50...50)
        XCTAssertEqual(page2.frame.midX, viewport.frame.midX, accuracy: 6)
        XCTAssertEqual(page2.frame.midY, viewport.frame.midY, accuracy: 6)

        // 放大后纸面仍有横向空间时，先平移纸面，不重置倍率。
        spreadPinch(in: viewport)
        waitForZoom(zoomText, in: 101...400)
        let enlarged = try XCTUnwrap(zoomPercent(zoomText))
        if page2.frame.width > viewport.frame.width + 20 {
            viewport.swipeRight()
            XCTAssertTrue(waitForPageCount("第 2 页，共 2 页", in: app))
        }
        XCTAssertEqual(zoomPercent(zoomText), enlarged)
    }

    func testHorizontalSwipesKeepReducedAndEnlargedZoomUntilExplicitReset() throws {
        let app = launchApp(pdfPages: 2)
        openNotebook(named: "PDF 性能测试 2 页", in: app)
        enterReadingMode(in: app)
        let viewport = app.scrollViews["editor.viewport"]
        let zoomText = app.staticTexts["editor.zoom"]
        let first = "第 1 页，共 2 页"
        let second = "第 2 页，共 2 页"

        viewport.pinch(withScale: 0.65, velocity: -2)
        waitForZoom(zoomText, in: 55...85)
        let reduced = try XCTUnwrap(zoomPercent(zoomText))
        viewport.swipeLeft()
        XCTAssertTrue(waitForPageCount(second, in: app))
        waitForZoom(zoomText, in: reduced...reduced)
        viewport.swipeRight()
        XCTAssertTrue(waitForPageCount(first, in: app))
        waitForZoom(zoomText, in: reduced...reduced)

        spreadPinch(in: viewport)
        waitForZoom(zoomText, in: 120...400)
        let enlarged = try XCTUnwrap(zoomPercent(zoomText))
        let page1 = app.descendants(matching: .any)["editor.page.1"].firstMatch
        XCTAssertGreaterThan(page1.frame.width, viewport.frame.width + 20)
        viewport.swipeLeft()
        XCTAssertTrue(waitForPageCount(first, in: app))
        for _ in 0..<6 {
            viewport.swipeLeft()
            if waitForPageCount(second, in: app, timeout: 0.8) { break }
        }
        XCTAssertTrue(waitForPageCount(second, in: app))
        waitForZoom(zoomText, in: enlarged...enlarged)

        openMoreMenu(in: app)
        let reset = app.buttons["editor.more.resetZoom"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        reset.tap()
        waitForZoom(zoomText, in: 100...100)
        XCTAssertTrue(waitForPageCount(second, in: app))
    }

    func testLandscapeFitWidthPinchKeepsReducedZoomAfterRelease() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchApp(pdfPages: 1)
        openNotebook(named: "PDF 性能测试 1 页", in: app)

        let viewport = app.scrollViews["editor.viewport"]
        let zoomText = app.staticTexts["editor.zoom"]
        let page = app.descendants(matching: .any)["editor.page.1"].firstMatch
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(viewport.frame.width, viewport.frame.height)
        waitForZoom(zoomText, in: 100...100)
        let initialPaperWidth = page.frame.width

        viewport.pinch(withScale: 0.65, velocity: -2)
        waitForZoom(zoomText, in: 50...85)
        let reduced = try XCTUnwrap(zoomPercent(zoomText))
        XCTAssertTrue(page.frame.intersects(viewport.frame))
        XCTAssertLessThan(page.frame.width, initialPaperWidth * 0.90, "纸面应与缩放指示同步缩小")
        XCTAssertEqual(zoomPercent(zoomText), reduced, "松手后缩放不能回到 100%")
    }

    func testVerticalPinchKeepsReducedAndEnlargedZoomAfterRelease() throws {
        let app = launchApp(pdfPages: 3, scrollDirection: "vertical")
        openNotebook(named: "PDF 性能测试 3 页", in: app)
        // Keep both synthetic contact points clear of the editing tools.
        enterReadingMode(in: app)
        let viewport = app.scrollViews["editor.viewport"]
        let zoomText = app.staticTexts["editor.zoom"]
        let initialPage = app.descendants(matching: .any)["editor.page.1"].firstMatch
        waitForZoom(zoomText, in: 100...100)
        let initialWidth = initialPage.frame.width

        viewport.pinch(withScale: 0.65, velocity: -2)
        waitForZoom(zoomText, in: 55...85)
        let reduced = try XCTUnwrap(zoomPercent(zoomText))
        XCTAssertLessThan(initialPage.frame.width, initialWidth * 0.90)
        XCTAssertEqual(zoomPercent(zoomText), reduced)

        spreadPinch(in: viewport)
        waitForZoom(zoomText, in: 120...400)
        let enlarged = try XCTUnwrap(zoomPercent(zoomText))
        viewport.swipeUp(velocity: .slow)
        XCTAssertEqual(zoomPercent(zoomText), enlarged, "长卷滚动和页面状态回写不能重置放大倍率")
    }
}
