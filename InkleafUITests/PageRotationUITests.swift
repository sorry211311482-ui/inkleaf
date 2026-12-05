import XCTest

/// #113 页面旋转：顺时针 / 逆时针 90° 与重启持久化。
final class PageRotationUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp(reset: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = (reset ? ["-resetLibrary"] : [])
            + ["-settings.fingerDrawing", "NO"]
        app.launch()
        return app
    }

    private func createNotebook(named name: String, in app: XCUIApplication) {
        let createButton = app.buttons["library.emptyState.create"].exists
            ? app.buttons["library.emptyState.create"]
            : app.buttons["library.newNotebook"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10))
        createButton.tap()

        let field = app.textFields["newNotebook.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        app.buttons["newNotebook.create"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["library.notebook.\(name)"].waitForExistence(timeout: 5)
        )
    }

    private func openNotebook(named name: String, in app: XCUIApplication) {
        let cell = app.descendants(matching: .any)["library.notebook.\(name)"]
        XCTAssertTrue(cell.waitForExistence(timeout: 10))
        cell.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 10)
        )
    }

    private func aspectRatio(of element: XCUIElement) -> CGFloat {
        let frame = element.frame
        guard frame.height > 0 else { return 0 }
        return frame.width / frame.height
    }

    @discardableResult
    private func waitForAspect(_ element: XCUIElement, landscape: Bool,
                               timeout: TimeInterval = 8) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            let ratio = aspectRatio(of: element)
            if landscape ? ratio > 1.05 : ratio < 0.95 {
                print("INKLEAF_ROTATION_UI aspect=\(String(format: "%.3f", ratio))")
                return true
            }
            Thread.sleep(forTimeInterval: 0.15)
        } while Date() < deadline
        print("INKLEAF_ROTATION_UI timeout aspect=\(String(format: "%.3f", aspectRatio(of: element)))")
        return false
    }

    private func openMoreMenu(in app: XCUIApplication) {
        let more = app.buttons["editor.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.more.pageHeader"].waitForExistence(timeout: 5)
        )
    }

    func testPDFPageRotatesToLandscape() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-resetLibrary", "-seedPerformancePDF", "5",
            "-settings.fingerDrawing", "NO"
        ]
        app.launch()

        let name = "PDF 性能测试 5 页"
        let cell = app.descendants(matching: .any)["library.notebook.\(name)"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 120), "应生成 PDF 测试笔记本")
        cell.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.pdf.page.1"].waitForExistence(timeout: 20)
        )

        let page = app.descendants(matching: .any)["editor.page.1"].firstMatch
        XCTAssertTrue(waitForAspect(page, landscape: false), "PDF 页初始应为竖版")

        openMoreMenu(in: app)
        let rotateCW = app.buttons["editor.more.rotateCW"]
        XCTAssertTrue(rotateCW.waitForExistence(timeout: 5))
        rotateCW.tap()
        XCTAssertTrue(waitForAspect(page, landscape: true),
                      "PDF 页顺时针旋转后也应变横版")
    }

    func testRotatePageClockwisePersistsAndCounterClockwiseRestores() throws {
        var app = launchApp(reset: true)
        createNotebook(named: "RotatePage", in: app)
        openNotebook(named: "RotatePage", in: app)

        let page = app.descendants(matching: .any)["editor.page.1"].firstMatch
        XCTAssertTrue(waitForAspect(page, landscape: false), "初始页面应为竖版")

        openMoreMenu(in: app)
        let rotateCW = app.buttons["editor.more.rotateCW"]
        XCTAssertTrue(rotateCW.waitForExistence(timeout: 5), "更多菜单应有顺时针旋转")
        rotateCW.tap()
        XCTAssertTrue(waitForAspect(page, landscape: true), "顺时针旋转后页面应变横版")

        // 等待自动保存落盘后模拟退出重开。
        Thread.sleep(forTimeInterval: 1.5)
        app.terminate()

        app = launchApp(reset: false)
        openNotebook(named: "RotatePage", in: app)
        let reopenedPage = app.descendants(matching: .any)["editor.page.1"].firstMatch
        XCTAssertTrue(waitForAspect(reopenedPage, landscape: true),
                      "重开后旋转角度应持久保留")

        openMoreMenu(in: app)
        let rotateCCW = app.buttons["editor.more.rotateCCW"]
        XCTAssertTrue(rotateCCW.waitForExistence(timeout: 5), "更多菜单应有逆时针旋转")
        rotateCCW.tap()
        XCTAssertTrue(waitForAspect(reopenedPage, landscape: false),
                      "逆时针旋转应恢复竖版")
    }
}
