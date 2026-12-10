import XCTest

/// #158：书库「从网页导入」入口、静默剪贴板横幅、导入预览配置弹窗与编辑器「打开原网页」入口验收。
final class WebImportUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - 辅助

    private func launchApp(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resetLibrary", "-ui-test-web-import-stub"] + extraArguments
        app.launch()
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func waitForLabel(_ expected: String, on element: XCUIElement, timeout: TimeInterval = 6) {
        let predicate = NSPredicate(format: "label CONTAINS %@", expected)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(
            XCTWaiter.wait(for: [expectation], timeout: timeout),
            .completed,
            "期望元素文案包含「\(expected)」，实际为「\(element.label)」"
        )
    }

    // MARK: - 1. 书库「+」入口 → 预览与配置切换 → 导入并打开编辑器 + 原网页入口

    func testWebImportFlowPreviewOptionsAndOpenSourceURL() throws {
        let app = launchApp()
        XCTAssertTrue(app.staticTexts["还没有笔记本"].waitForExistence(timeout: 10))

        // 1) 点击书库「+ 新建」打开气泡菜单，进入「从网页导入」
        let newMenu = app.buttons["library.newMenu"]
        XCTAssertTrue(newMenu.waitForExistence(timeout: 5))
        newMenu.tap()

        let importWebRow = app.buttons["library.newMenu.importWebpage"]
        XCTAssertTrue(importWebRow.waitForExistence(timeout: 5), "新建菜单第三组应包含「从网页导入」")
        importWebRow.tap()

        // 2) 输入链接并点击解析
        let urlField = app.textFields["webImport.urlField"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 8), "应弹出「从网页导入」配置弹窗")
        urlField.tap()
        urlField.typeText("https://example.com/swiftui-guide")

        let fetchButton = app.buttons["webImport.fetchButton"]
        XCTAssertTrue(fetchButton.waitForExistence(timeout: 5))
        fetchButton.tap()

        // 3) 验证实时矢量 PDF 预览与状态徽章（默认分页 A4 为 2 页）
        let preview = element("webImport.pdfPreview", in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 8), "解析完成后应显示实时矢量 PDF 预览")

        let pageBadge = element("webImport.badge.pageCount", in: app)
        XCTAssertTrue(pageBadge.waitForExistence(timeout: 5))
        waitForLabel("2 页", on: pageBadge)

        let hostBadge = element("webImport.badge.host", in: app)
        XCTAssertTrue(hostBadge.waitForExistence(timeout: 5))
        waitForLabel("example.com", on: hostBadge)

        attachScreenshot(named: "01_webImport_paginatedA4_preview")

        // 4) 切换版式模式（分页 -> 连续长卷）、留白档位（宽裕）与纸张底色（护眼米黄 / 暗色）
        let rollButton = app.segmentedControls["webImport.layoutMode"].buttons["连续长卷"]
        XCTAssertTrue(rollButton.waitForExistence(timeout: 5))
        rollButton.tap()
        waitForLabel("1 页", on: pageBadge)

        let generousMargin = app.segmentedControls["webImport.marginPreset"].buttons["宽裕"]
        XCTAssertTrue(generousMargin.waitForExistence(timeout: 5))
        generousMargin.tap()

        let creamTheme = app.buttons["webImport.paperTheme.eyeCareCream"]
        XCTAssertTrue(creamTheme.waitForExistence(timeout: 5))
        creamTheme.tap()

        let darkTheme = app.buttons["webImport.paperTheme.dark"]
        XCTAssertTrue(darkTheme.waitForExistence(timeout: 5))
        darkTheme.tap()

        attachScreenshot(named: "02_webImport_continuousRoll_darkTheme")

        // 5) 点击「导入为笔记」并自动进入编辑器
        let confirmButton = app.buttons["webImport.confirmImportButton"]
        XCTAssertTrue(confirmButton.waitForExistence(timeout: 5))
        let enabledExpectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isEnabled == true"),
            object: confirmButton
        )
        XCTAssertEqual(XCTWaiter.wait(for: [enabledExpectation], timeout: 6), .completed)
        confirmButton.tap()

        XCTAssertTrue(
            element("editor.page.1", in: app).waitForExistence(timeout: 10),
            "导入成功后应直接打开编辑器展示第 1 页"
        )

        // 6) 打开编辑器右上角「更多」菜单，确认展示「打开原网页」及域名
        let moreButton = app.buttons["editor.more"]
        XCTAssertTrue(moreButton.waitForExistence(timeout: 8))
        moreButton.tap()

        let openSourceRow = app.buttons["editor.more.openSourceURL"]
        XCTAssertTrue(
            openSourceRow.waitForExistence(timeout: 5),
            "带有 sourceURL 的网页导入笔记应在更多菜单显示「打开原网页」"
        )
        XCTAssertTrue(openSourceRow.label.contains("example.com") || app.staticTexts["example.com"].exists)

        attachScreenshot(named: "03_editor_moreMenu_openSourceURL")
    }

    // MARK: - 2. 静默剪贴板横幅显示与一键拉起弹窗

    func testClipboardBannerShowsAndLaunchesWebImportSheet() throws {
        let app = launchApp(extraArguments: [
            "-ui-test-clipboard-url",
            "https://swift.org/blog/swift-6"
        ])
        XCTAssertTrue(app.staticTexts["还没有笔记本"].waitForExistence(timeout: 10))

        let banner = element("library.clipboardURLBanner", in: app)
        XCTAssertTrue(banner.waitForExistence(timeout: 6), "检测到剪贴板链接时应在书架顶部显示一键导入横幅")

        attachScreenshot(named: "04_library_clipboardURLBanner")

        let importButton = app.buttons["library.clipboardURLBanner.import"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 5))
        importButton.tap()

        // 弹窗自动读取链接并触发解析与预览
        let preview = element("webImport.pdfPreview", in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 8), "点击横幅「一键导入」应弹出弹窗并自动解析预览")

        let hostBadge = element("webImport.badge.host", in: app)
        XCTAssertTrue(hostBadge.waitForExistence(timeout: 5))
        waitForLabel("swift.org", on: hostBadge)

        attachScreenshot(named: "05_clipboard_autoParsed_sheet")
    }

    // MARK: - 3. 普通非网页笔记不展示「打开原网页」

    func testOrdinaryNotebookHidesOpenSourceURL() throws {
        let app = launchApp()
        XCTAssertTrue(app.staticTexts["还没有笔记本"].waitForExistence(timeout: 10))

        let createButton = app.buttons["library.emptyState.create"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 5))
        createButton.tap()

        let nameField = app.textFields["newNotebook.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText("PlainNote")
        app.buttons["newNotebook.create"].tap()

        let notebookCard = element("library.notebook.PlainNote", in: app)
        XCTAssertTrue(notebookCard.waitForExistence(timeout: 5))
        notebookCard.tap()

        XCTAssertTrue(element("editor.page.1", in: app).waitForExistence(timeout: 10))

        let moreButton = app.buttons["editor.more"]
        XCTAssertTrue(moreButton.waitForExistence(timeout: 8))
        moreButton.tap()

        XCTAssertTrue(
            element("editor.more.pageHeader", in: app).waitForExistence(timeout: 5),
            "更多菜单应正常弹出"
        )
        XCTAssertFalse(
            app.buttons["editor.more.openSourceURL"].exists,
            "普通非网页笔记不应显示「打开原网页」入口"
        )
    }
}
