import XCTest

/// UI 测试：模拟用户操作做端到端验证。
final class InkleafUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testAppLaunchesToRootView() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.otherElements["root.placeholder"].waitForExistence(timeout: 10)
                      || app.staticTexts["Inkleaf"].waitForExistence(timeout: 2))
    }
}
