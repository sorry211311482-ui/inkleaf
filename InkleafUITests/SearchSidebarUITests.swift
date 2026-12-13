import XCTest

/// #118 GoodNotes 风格左侧停靠搜索边栏。
final class SearchSidebarUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    private func waitForPageIndicator(_ label: String, in app: XCUIApplication,
                                      timeout: TimeInterval = 15) {
        let indicator = app.staticTexts["editor.pageIndicator"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 10))
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", label),
            object: indicator
        )
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed,
                       "页码应变为“\(label)”，实际“\(indicator.label)”")
    }

    func testDockedSearchSidebarSearchesPDFTextAndOutline() throws {
        let app = launch([
            "-resetLibrary", "-seedPerformancePDF", "5",
            "-settings.fingerDrawing", "NO"
        ])

        let cell = app.descendants(matching: .any)["library.notebook.PDF 性能测试 5 页"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 180), "书架应出现 5 页 PDF 笔记本")
        cell.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.pdf.page.1"].firstMatch
                .waitForExistence(timeout: 30),
            "应打开 PDF 第 1 页"
        )

        // 第 1 页加入用户大纲，供稍后的「大纲」分段筛选。
        app.buttons["editor.more"].tap()
        let addOutline = app.buttons["editor.more.outline"]
        XCTAssertTrue(addOutline.waitForExistence(timeout: 5))
        addOutline.tap()
        let titleField = app.textFields["outline.titleField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        titleField.tap()
        titleField.typeText("第一章 总览")
        app.buttons["outline.save"].tap()

        // 打开搜索：左侧停靠边栏应与画布并排。
        app.buttons["editor.find"].tap()
        let sidebar = app.descendants(matching: .any)["searchSidebar"].firstMatch
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5), "应滑出左侧停靠搜索边栏")
        let viewport = app.scrollViews["editor.viewport"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(
            sidebar.frame.maxX, viewport.frame.minX + 4,
            "搜索边栏应与画布并排而不是覆盖画布；边栏 \(sidebar.frame)，画布 \(viewport.frame)"
        )
        XCTAssertTrue(app.buttons["searchSidebar.close"].exists)
        XCTAssertTrue(app.buttons["searchSidebar.tab.notes"].exists)
        XCTAssertTrue(app.buttons["searchSidebar.tab.outline"].exists)
        XCTAssertTrue(app.buttons["find.previous"].exists)
        XCTAssertTrue(app.buttons["find.next"].exists)
        XCTAssertTrue(app.staticTexts["find.count"].exists)

        // 「笔记」分段：输入只出现在 PDF 第 3 页的关键词。
        let field = app.textFields["find.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("INKLEAF_PDF_PAGE_003")

        let result = app.buttons["searchSidebar.result.1"]
        XCTAssertTrue(result.waitForExistence(timeout: 10), "应实时列出 PDF 文字命中")
        XCTAssertTrue(result.label.contains("第 3 页"), "结果应显示第 3 页，实际：\(result.label)")
        XCTAssertTrue(result.label.contains("INKLEAF_PDF_PAGE_003"),
                      "结果摘要应包含关键词，实际：\(result.label)")
        XCTAssertEqual(app.staticTexts["find.count"].label, "1/1",
                       "命中计数应保持既有格式")

        // 点击结果：右侧跳页并保持左侧列表可见。
        result.tap()
        waitForPageIndicator("第 3 页，共 5 页", in: app)
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.pdf.page.3"].firstMatch
                .waitForExistence(timeout: 15),
            "应跳转到 PDF 第 3 页"
        )
        XCTAssertTrue(app.buttons["searchSidebar.result.1"].exists,
                      "点击结果后左侧结果列表应保持可见，方便继续浏览")
        XCTAssertTrue(app.buttons["searchSidebar.close"].exists,
                      "点击结果后搜索边栏应保持展开")

        // 切到「大纲」分段，清空关键词后筛选用户大纲并跳转。
        app.buttons["searchSidebar.tab.outline"].tap()
        let clear = app.buttons["searchSidebar.clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        clear.tap()
        let outlineField = app.textFields["find.field"]
        outlineField.tap()
        outlineField.typeText("第一章")

        let outlineResult = app.buttons["searchSidebar.outlineResult.1"]
        XCTAssertTrue(outlineResult.waitForExistence(timeout: 10), "大纲分段应实时筛选用户大纲")
        XCTAssertTrue(outlineResult.label.contains("第一章"),
                      "大纲结果应包含章节标题，实际：\(outlineResult.label)")
        XCTAssertTrue(outlineResult.label.contains("第 1 页"),
                      "大纲结果应显示页码，实际：\(outlineResult.label)")

        outlineResult.tap()
        waitForPageIndicator("第 1 页，共 5 页", in: app)
        XCTAssertTrue(app.buttons["searchSidebar.outlineResult.1"].exists,
                      "大纲跳转后边栏应保持展开")

        // 关闭并重开：高亮与结果清空，空状态恢复。
        app.buttons["searchSidebar.close"].tap()
        let hidden = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: sidebar
        )
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 5), .completed,
                       "点击关闭后搜索边栏应收起")

        app.buttons["editor.find"].tap()
        XCTAssertTrue(app.buttons["searchSidebar.close"].waitForExistence(timeout: 5),
                      "再次点击查找应重新展开搜索边栏")
        XCTAssertTrue(app.descendants(matching: .any)["searchSidebar.empty"].exists,
                      "重开时搜索框为空并显示空状态")
    }
}
