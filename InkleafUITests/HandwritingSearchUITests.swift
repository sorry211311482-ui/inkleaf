import XCTest

/// #133 模拟器实际写入 PDF 批注，只固定 OCR 识别词，验证编辑器与书架共用真实索引。
final class HandwritingSearchUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testHandwritingSearchAcrossEditorAndShelfOpensTheChosenPDFPage() throws {
        #if DEBUG && targetEnvironment(simulator)
        let query = "INKLEAFINK"
        let notebook = "PDF 性能测试 4 页"
        let app = XCUIApplication()
        app.launchArguments = [
            "-resetLibrary", "-resetSettings", "-seedPerformancePDF", "4",
            "-settings.fingerDrawing", "YES", "-settings.scrollDirection", "horizontal"
        ]
        app.launchEnvironment["INKLEAF_UI_TEST_HANDWRITING_TEXT"] = query
        app.launch()

        let cell = app.descendants(matching: .any)["library.notebook.\(notebook)"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 30))
        cell.tap()
        waitForPage(1, in: app)
        drawInk(on: 1, in: app)

        app.buttons["editor.pages"].tap()
        let pageThreeThumbnail = app.buttons["pages.page.3"]
        XCTAssertTrue(pageThreeThumbnail.waitForExistence(timeout: 5))
        pageThreeThumbnail.tap()
        waitForPage(3, in: app)
        drawInk(on: 3, in: app)

        app.buttons["editor.find"].tap()
        let findField = app.textFields["find.field"]
        XCTAssertTrue(findField.waitForExistence(timeout: 5))
        findField.tap()
        findField.typeText(query)
        let firstMatch = app.buttons["searchSidebar.result.1"]
        let laterMatch = app.buttons["searchSidebar.result.2"]
        assertLabel(firstMatch, contains: "第 1 页，\(query)")
        assertLabel(laterMatch, contains: "第 3 页，\(query)")

        laterMatch.tap()
        waitForPage(3, in: app)
        firstMatch.tap()
        waitForPage(1, in: app)
        app.buttons["editor.backToLibrary"].tap()

        searchShelf(for: query, in: app)
        let shelfFirst = app.descendants(matching: .any)["library.search.content.\(notebook).1"].firstMatch
        let shelfLater = app.descendants(matching: .any)["library.search.content.\(notebook).3"].firstMatch
        XCTAssertTrue(shelfFirst.waitForExistence(timeout: 10))
        XCTAssertTrue(shelfLater.waitForExistence(timeout: 10))
        shelfLater.tap()
        waitForPage(3, in: app)
        XCTAssertTrue(findField.waitForExistence(timeout: 10))
        XCTAssertEqual(findField.value as? String, query)
        assertLabel(app.staticTexts["find.count"], equals: "2/2")

        // 清除指定 PDF 页批注，另一页同词应继续在两个搜索入口中命中。
        app.buttons["editor.more"].tap()
        let clearInk = app.buttons["editor.more.clearPage"]
        XCTAssertTrue(clearInk.waitForExistence(timeout: 5))
        clearInk.tap()
        assertLabel(app.staticTexts["find.count"], equals: "1/1")
        assertLabel(firstMatch, contains: "第 1 页，\(query)")
        XCTAssertFalse(laterMatch.exists)

        app.buttons["editor.backToLibrary"].tap()
        searchShelf(for: query, in: app)
        XCTAssertTrue(shelfFirst.waitForExistence(timeout: 10))
        let noStaleHit = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: shelfLater
        )
        XCTAssertEqual(XCTWaiter.wait(for: [noStaleHit], timeout: 10), .completed)
        #else
        throw XCTSkip("此用例需要 Debug 模拟器中固定的手写识别词。")
        #endif
    }

    private func drawInk(on pageNumber: Int, in app: XCUIApplication) {
        let paper = app.descendants(matching: .any)["editor.page.\(pageNumber)"].firstMatch
        XCTAssertTrue(paper.waitForExistence(timeout: 5))
        let center = paper.coordinate(withNormalizedOffset: CGVector(dx: 0.37, dy: 0.70))
        center.withOffset(CGVector(dx: -45, dy: 0))
            .press(forDuration: 0.05, thenDragTo: center.withOffset(CGVector(dx: 45, dy: 0)))
    }

    private func searchShelf(for query: String, in app: XCUIApplication) {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        if field.value as? String != query {
            field.tap()
            field.typeText(query)
        }
    }

    private func waitForPage(_ pageNumber: Int, in app: XCUIApplication) {
        assertLabel(app.staticTexts["editor.pageIndicator"], equals: "第 \(pageNumber) 页，共 4 页")
    }

    private func assertLabel(_ element: XCUIElement, equals label: String) {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label == %@", label), object: element
        )
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 10), .completed,
                       "应显示 \(label)，实际为 \(element.exists ? element.label : "未出现")")
    }

    private func assertLabel(_ element: XCUIElement, contains label: String) {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label CONTAINS %@", label), object: element
        )
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 15), .completed,
                       "结果应包含 \(label)，实际为 \(element.exists ? element.label : "未出现")")
    }
}
