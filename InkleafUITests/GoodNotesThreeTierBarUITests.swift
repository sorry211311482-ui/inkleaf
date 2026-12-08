import XCTest

/// #117 GoodNotes 截图级三层顶栏：
/// Row 1 多笔记本标签、Row 2 皇家蓝主工具栏、Row 3 画布上方悬浮二级属性胶囊。
final class GoodNotesThreeTierBarUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(orientation: UIDeviceOrientation = .portrait) -> XCUIApplication {
        XCUIDevice.shared.orientation = orientation
        let app = XCUIApplication()
        app.launchArguments = [
            "-resetLibrary", "-resetSettings",
            "-settings.fingerDrawing", "YES"
        ]
        app.launch()
        return app
    }

    private func createNotebook(named name: String, in app: XCUIApplication) {
        let createButton = app.buttons["library.emptyState.create"].exists
            ? app.buttons["library.emptyState.create"]
            : app.buttons["library.newNotebook"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10), "书架应有新建入口")
        createButton.tap()
        let nameField = app.textFields["newNotebook.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText(name)
        app.buttons["newNotebook.create"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["library.notebook.\(name)"].waitForExistence(timeout: 10)
        )
    }

    private func openEditor(named name: String, in app: XCUIApplication) {
        app.descendants(matching: .any)["library.notebook.\(name)"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 10),
            "应进入编辑器"
        )
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func assertWithinScreen(_ identifier: String, in app: XCUIApplication,
                                    file: StaticString = #filePath, line: UInt = #line) {
        let target = element(identifier, in: app)
        XCTAssertTrue(target.exists, "应显示 \(identifier)", file: file, line: line)
        XCTAssertTrue(app.frame.insetBy(dx: -1, dy: -1).contains(target.frame),
                      "\(identifier) 应完整位于屏幕内，实际 \(target.frame)，屏幕 \(app.frame)",
                      file: file, line: line)
    }

    // MARK: - 1. 三层严格从上到下、无重叠且底部留空

    func testThreeTiersStackVerticallyAndLeaveBottomEmpty() throws {
        let app = launch()
        createNotebook(named: "ThreeTiers", in: app)
        openEditor(named: "ThreeTiers", in: app)

        let back = app.buttons["editor.backToLibrary"]
        let inkPrimary = app.buttons["tool.inkPrimary"]
        let eraser = app.buttons["tool.eraser"]
        let undo = app.buttons["tool.undo"]
        let blue = app.buttons["tool.quickColor.blue"]
        for target in [back, inkPrimary, eraser, undo, blue] {
            XCTAssertTrue(target.waitForExistence(timeout: 5), "应显示 \(target)")
        }

        XCTAssertLessThan(back.frame.maxY, inkPrimary.frame.minY,
                          "Row 1 应在 Row 2 画笔入口上方")
        XCTAssertLessThan(back.frame.maxY, eraser.frame.minY,
                          "Row 1 应在 Row 2 橡皮擦上方")
        XCTAssertLessThan(eraser.frame.maxY, undo.frame.minY,
                          "Row 2 橡皮擦应在 Row 3 撤销胶囊上方")
        XCTAssertLessThan(eraser.frame.maxY, blue.frame.minY,
                          "Row 2 橡皮擦应在 Row 3 快捷色点上方")

        let threshold = app.frame.height * 0.35
        let identifiers = [
            "editor.backToLibrary",
            "editor.tab.info", "editor.readOnlyToggle",
            "editor.pages", "editor.find",
            "editor.pageIndicator",
            "tool.lasso", "tool.inkPrimary", "tool.eraser",
            "tool.text", "tool.shape", "tool.image", "tool.tape", "tool.laser", "tool.pdfText",
            "editor.aiSidebar", "editor.addPage", "editor.share", "editor.more",
            "tool.undo", "tool.redo",
            "tool.pen", "tool.ballpoint", "tool.pencil", "tool.marker",
            "tool.quickWidth.thin", "tool.quickWidth.medium", "tool.quickWidth.thick",
            "tool.width", "tool.color",
            "tool.quickColor.black", "tool.quickColor.blue", "tool.quickColor.red",
            "tool.quickColor.green", "tool.quickColor.orange",
            "tool.favorite.add"
        ]
        for identifier in identifiers {
            let target = element(identifier, in: app)
            XCTAssertTrue(target.exists, "应显示 \(identifier)")
            XCTAssertLessThan(target.frame.maxY, threshold,
                              "\(identifier) 应位于屏幕顶部 35% 内，实际 \(target.frame)，屏幕高 \(app.frame.height)")
        }

        // #142 顶栏第一行右上角冗余暗淡兼容图标区应彻底移除，不再出现于主工具栏。
        for removed in ["editor.bookmarks", "editor.outline", "editor.insert",
                        "editor.bookmark.toggle", "editor.focus", "editor.settings"] {
            XCTAssertFalse(app.buttons[removed].exists,
                           "Row 1 净化后不应再显示冗余按钮 \(removed)")
        }
        let invisibleZoom = app.staticTexts["editor.zoom"]
        if invisibleZoom.exists {
            XCTAssertLessThanOrEqual(invisibleZoom.frame.width, 2,
                                     "若保留无障碍缩放探针，其视觉宽度不应超过 2pt")
        }
    }

    // MARK: - 2. Row 2 / Row 3 零重复图标

    func testPrimaryToolsDoNotDuplicateInAttributeCapsule() throws {
        let app = launch()
        createNotebook(named: "NoDuplicates", in: app)
        openEditor(named: "NoDuplicates", in: app)

        for identifier in ["tool.eraser", "tool.pen", "tool.lasso",
                           "tool.pdfText", "tool.shape", "tool.text", "tool.image",
                           "tool.marker", "tool.tape", "tool.laser"] {
            XCTAssertEqual(app.buttons.matching(identifier: identifier).count, 1,
                           "\(identifier) 应只出现一次（Row 2 主工具或 Row 3 画笔快捷，顶栏不再重复荧光笔）")
        }
        XCTAssertFalse(app.buttons["tool.highlighterPrimary"].exists,
                       "顶栏第 2 个画笔已统一承载全部笔种，不应再重复出现第 4 个荧光笔按钮")
        XCTAssertEqual(app.buttons.matching(identifier: "tool.inkPrimary").count, 1,
                       "画笔模式下 Row 2 主入口应使用 tool.inkPrimary")

        let marker = app.buttons["tool.marker"]
        marker.tap()
        XCTAssertTrue(marker.isSelected, "Row 3 荧光笔应可选中")
        let primaryPen = app.buttons["tool.inkPrimary"]
        XCTAssertTrue(primaryPen.isSelected, "选中荧光笔时顶栏统一画笔入口保持激活")
        app.buttons["tool.pen"].tap()
        XCTAssertTrue(app.buttons["tool.pen"].isSelected)

        app.buttons["tool.eraser"].tap()
        XCTAssertTrue(app.buttons["tool.eraserOptionsMenu"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "tool.eraser").count, 1,
                       "橡皮擦模式仍只应有一个 tool.eraser")
        XCTAssertEqual(app.buttons.matching(identifier: "tool.pen").count, 1,
                       "橡皮擦模式下 Row 2 画笔入口应回退为唯一的 tool.pen")
        XCTAssertEqual(app.buttons.matching(identifier: "tool.inkPrimary").count, 0,
                       "橡皮擦模式下不应再出现 tool.inkPrimary")

        app.buttons["tool.pen"].tap()
        XCTAssertTrue(app.buttons["tool.inkPrimary"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "tool.pen").count, 1,
                       "回到画笔模式后 tool.pen 只应存在于 Row 3")
    }

    // MARK: - 3. Row 2 切橡皮擦 → Row 3 显示橡皮擦二级属性

    func testEraserRowTwoShowsEraserAttributesInRowThree() throws {
        let app = launch()
        createNotebook(named: "EraserAttributes", in: app)
        openEditor(named: "EraserAttributes", in: app)

        XCTAssertTrue(app.buttons["tool.quickColor.blue"].waitForExistence(timeout: 5))
        app.buttons["tool.eraser"].tap()

        for identifier in ["tool.eraserOptionsMenu",
                           "tool.eraserSize.small", "tool.eraserSize.medium", "tool.eraserSize.large",
                           "tool.eraserHighlighterOnly"] {
            XCTAssertTrue(app.buttons[identifier].waitForExistence(timeout: 5),
                          "橡皮擦模式应显示 \(identifier)")
        }
        XCTAssertFalse(app.buttons["tool.quickColor.blue"].exists,
                       "橡皮擦模式不应再堆叠画笔快捷色点")
        XCTAssertFalse(app.buttons["tool.quickWidth.thin"].exists,
                       "橡皮擦模式不应再堆叠画笔横线笔粗")

        let menu = app.buttons["tool.eraserOptionsMenu"]
        XCTAssertEqual(menu.value as? String, "标准", "默认应为标准（局部）擦除")
        menu.tap()
        XCTAssertTrue(app.buttons["tool.eraserMode.whole"].waitForExistence(timeout: 5))
        app.buttons["tool.eraserMode.whole"].tap()
        XCTAssertEqual(menu.value as? String, "笔画", "点击笔画擦除后胶囊应显示笔画")
        menu.tap()
        XCTAssertTrue(app.buttons["tool.eraserMode.partial"].waitForExistence(timeout: 5))
        app.buttons["tool.eraserMode.partial"].tap()
        XCTAssertEqual(menu.value as? String, "标准", "点击标准擦除后应恢复标准")

        let small = app.buttons["tool.eraserSize.small"]
        let large = app.buttons["tool.eraserSize.large"]
        XCTAssertTrue(app.buttons["tool.eraserSize.medium"].isSelected, "默认应为中号橡皮擦")
        small.tap()
        XCTAssertTrue(small.isSelected, "点击小号后应选中")
        large.tap()
        XCTAssertTrue(large.isSelected, "点击大号后应选中")
        XCTAssertFalse(small.isSelected)

        let highlighterOnly = app.buttons["tool.eraserHighlighterOnly"]
        let initial = highlighterOnly.isSelected
        highlighterOnly.tap()
        XCTAssertNotEqual(highlighterOnly.isSelected, initial, "只擦荧光笔开关应切换选中状态")
        highlighterOnly.tap()
        XCTAssertEqual(highlighterOnly.isSelected, initial, "再次点击应恢复原状态")
    }

    // MARK: - 4. Row 3 的 tool.pen 切回画笔并恢复画笔二级属性

    func testPenInRowThreeRestoresInkAttributes() throws {
        let app = launch()
        createNotebook(named: "BackToInk", in: app)
        openEditor(named: "BackToInk", in: app)

        app.buttons["tool.eraser"].tap()
        XCTAssertTrue(app.buttons["tool.eraserOptionsMenu"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tool.eraser"].isSelected)
        XCTAssertFalse(app.buttons["tool.inkPrimary"].exists)

        app.buttons["tool.pen"].tap()
        XCTAssertTrue(app.buttons["tool.inkPrimary"].waitForExistence(timeout: 5),
                      "切回画笔后 Row 2 主入口应恢复 tool.inkPrimary")
        XCTAssertTrue(app.buttons["tool.inkPrimary"].isSelected)
        XCTAssertFalse(app.buttons["tool.eraser"].isSelected)
        XCTAssertFalse(app.buttons["tool.eraserOptionsMenu"].exists,
                       "切回画笔后橡皮擦二级属性应收起")

        for identifier in ["tool.pen", "tool.ballpoint", "tool.pencil", "tool.marker",
                           "tool.quickWidth.thin", "tool.quickWidth.medium", "tool.quickWidth.thick",
                           "tool.quickColor.black", "tool.quickColor.blue", "tool.quickColor.red",
                           "tool.quickColor.green", "tool.quickColor.orange"] {
            XCTAssertTrue(app.buttons[identifier].waitForExistence(timeout: 5),
                          "画笔模式应恢复 \(identifier)")
        }
        XCTAssertTrue(app.buttons["tool.pen"].isSelected, "当前笔种应是钢笔")
    }

    // MARK: - 5. 横竖屏不越界 + 全屏专注模式隐藏与恢复三层

    func testLandscapePortraitAndFocusModeKeepAllTiersIntact() throws {
        let app = launch(orientation: .portrait)
        createNotebook(named: "TierRotation", in: app)
        openEditor(named: "TierRotation", in: app)

        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        Thread.sleep(forTimeInterval: 1.0)
        for identifier in ["editor.backToLibrary", "tool.inkPrimary", "tool.eraser",
                           "editor.more", "tool.undo", "tool.quickColor.blue"] {
            assertWithinScreen(identifier, in: app)
        }

        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 1.0)
        for identifier in ["editor.backToLibrary", "tool.inkPrimary", "tool.eraser",
                           "editor.more", "tool.undo", "tool.quickColor.blue"] {
            assertWithinScreen(identifier, in: app)
        }

        app.buttons["editor.more"].tap()
        let focusButton = app.buttons["editor.more.focus"]
        XCTAssertTrue(focusButton.waitForExistence(timeout: 5),
                      "更多菜单中应提供全屏专注模式入口")
        focusButton.tap()
        XCTAssertTrue(app.buttons["editor.focus.exit"].waitForExistence(timeout: 5),
                      "全屏后应出现退出按钮")
        for identifier in ["editor.backToLibrary", "tool.eraser", "tool.undo", "tool.inkPrimary"] {
            XCTAssertFalse(element(identifier, in: app).exists,
                           "全屏专注模式应隐藏 \(identifier)")
        }

        app.buttons["editor.focus.exit"].tap()
        for identifier in ["editor.backToLibrary", "tool.eraser", "tool.undo", "tool.inkPrimary"] {
            XCTAssertTrue(element(identifier, in: app).waitForExistence(timeout: 5),
                          "退出全屏应恢复 \(identifier)")
        }
        XCTAssertLessThan(app.buttons["editor.backToLibrary"].frame.maxY,
                          app.buttons["tool.eraser"].frame.minY,
                          "恢复后 Row 1 仍应在 Row 2 上方")
        XCTAssertLessThan(app.buttons["tool.eraser"].frame.maxY,
                          app.buttons["tool.undo"].frame.minY,
                          "恢复后 Row 2 仍应在 Row 3 上方")
    }
}
