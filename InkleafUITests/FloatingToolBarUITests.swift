import XCTest
import UIKit

/// GoodNotes 风格顶部双悬浮胶囊工具栏：#108 #109。
final class FloatingToolBarUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(orientation: UIDeviceOrientation? = nil) -> XCUIApplication {
        if let orientation {
            XCUIDevice.shared.orientation = orientation
        } else {
            XCUIDevice.shared.orientation = .portrait
        }
        let app = XCUIApplication()
        app.launchArguments = ["-resetLibrary", "-resetSettings", "-settings.fingerDrawing", "YES"]
        app.launch()
        return app
    }

    private func createNotebook(named name: String, paper: String = "blank",
                                in app: XCUIApplication) {
        let createButton = app.buttons["library.emptyState.create"].exists
            ? app.buttons["library.emptyState.create"]
            : app.buttons["library.newNotebook"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10), "书架应有新建入口")
        createButton.tap()
        let nameField = app.textFields["newNotebook.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText(name)
        let paperOption = app.buttons["newNotebook.paper.\(paper)"]
        if !paperOption.exists {
            app.swipeUp()
        }
        XCTAssertTrue(paperOption.waitForExistence(timeout: 5), "应有 \(paper) 纸张选项")
        paperOption.tap()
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

    private func drawLine(_ app: XCUIApplication, y: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: y))
            .press(forDuration: 0.05,
                   thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.70, dy: y)))
    }

    /// 统计区域内深色 / 彩色墨水像素数，用来比较笔迹覆盖面积和粗细。
    private func inkPixelCount(_ coordinate: XCUICoordinate, width: CGFloat = 100,
                               height: CGFloat = 50) throws -> Int {
        let image = XCUIScreen.main.screenshot().image
        let point = coordinate.screenPoint
        let region = CGRect(x: point.x - width / 2, y: point.y - height / 2,
                            width: width, height: height)
        let scaled = region.applying(CGAffineTransform(scaleX: image.scale, y: image.scale))
        let cg = try XCTUnwrap(image.cgImage?.cropping(to: scaled))
        let w = cg.width, h = cg.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let context = try XCTUnwrap(CGContext(
            data: &buffer, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var count = 0
        for offset in stride(from: 0, to: buffer.count, by: 4) {
            let r = Double(buffer[offset]) / 255
            let g = Double(buffer[offset + 1]) / 255
            let b = Double(buffer[offset + 2]) / 255
            if 0.299 * r + 0.587 * g + 0.114 * b < 0.75 {
                count += 1
            }
        }
        return count
    }

    private func redPixelCount(_ coordinate: XCUICoordinate, width: CGFloat = 44,
                               height: CGFloat = 44) throws -> Int {
        let image = XCUIScreen.main.screenshot().image
        let point = coordinate.screenPoint
        let region = CGRect(x: point.x - width / 2, y: point.y - height / 2,
                            width: width, height: height)
        let scaled = region.applying(CGAffineTransform(scaleX: image.scale, y: image.scale))
        let cg = try XCTUnwrap(image.cgImage?.cropping(to: scaled))
        let w = cg.width, h = cg.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let context = try XCTUnwrap(CGContext(
            data: &buffer, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var count = 0
        for offset in stride(from: 0, to: buffer.count, by: 4) {
            let r = Int(buffer[offset])
            let g = Int(buffer[offset + 1])
            let b = Int(buffer[offset + 2])
            if r > 130 && r > g + 45 && r > b + 45 {
                count += 1
            }
        }
        return count
    }

    private func assertTopToolbar(_ app: XCUIApplication,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let threshold = app.frame.height * 0.35
        for identifier in ["tool.undo", "tool.redo", "tool.pen", "tool.eraser"] {
            let element = app.buttons[identifier]
            XCTAssertTrue(element.exists, "应有 \(identifier)", file: file, line: line)
            XCTAssertLessThan(element.frame.maxY, threshold,
                              "\(identifier) 应位于屏幕上半区域，实际 \(element.frame)",
                              file: file, line: line)
        }
        XCTAssertLessThan(app.buttons["tool.undo"].frame.maxX,
                          app.buttons["tool.pen"].frame.minX,
                          "撤销 / 重做应与主工具栏分离为左侧胶囊",
                          file: file, line: line)
    }

    // MARK: - #108 顶部双悬浮胶囊

    func testFloatingCapsulesStayOnTopInPortraitAndLandscape() throws {
        let app = launch(orientation: .portrait)
        createNotebook(named: "FloatingLayout", in: app)
        openEditor(named: "FloatingLayout", in: app)
        assertTopToolbar(app)

        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(app.buttons["tool.pen"].waitForExistence(timeout: 5),
                      "横屏后工具栏应完整可见")
        assertTopToolbar(app)
        for identifier in ["tool.undo", "tool.pen", "tool.eraser"] {
            let frame = app.buttons[identifier].frame
            XCTAssertTrue(app.frame.insetBy(dx: -1, dy: -1).contains(frame),
                          "横屏时 \(identifier) 应完整位于屏幕内，实际 \(frame)")
        }

        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 0.8)
        assertTopToolbar(app)
    }

    func testFocusModeHidesBothFloatingCapsulesAndRestoresThem() throws {
        let app = launch()
        createNotebook(named: "FloatingFocus", in: app)
        openEditor(named: "FloatingFocus", in: app)
        assertTopToolbar(app)

        app.buttons["editor.more"].tap()
        let focusButton = app.buttons["editor.more.focus"]
        XCTAssertTrue(focusButton.waitForExistence(timeout: 5), "更多菜单中应提供全屏专注模式入口")
        focusButton.tap()
        let exit = app.buttons["editor.focus.exit"]
        XCTAssertTrue(exit.waitForExistence(timeout: 5), "全屏后应有退出按钮")
        XCTAssertFalse(app.buttons["tool.pen"].exists, "全屏应隐藏主悬浮胶囊")
        XCTAssertFalse(app.buttons["tool.undo"].exists, "全屏应隐藏撤销 / 重做胶囊")

        exit.tap()
        XCTAssertTrue(app.buttons["tool.pen"].waitForExistence(timeout: 5),
                      "退出全屏应恢复主悬浮胶囊")
        XCTAssertTrue(app.buttons["tool.undo"].waitForExistence(timeout: 5),
                      "退出全屏应恢复撤销 / 重做胶囊")
        assertTopToolbar(app)
    }

    // MARK: - #109 内联笔粗与快捷色点

    func testInlineQuickWidthsAndQuickRedColorWithoutPalette() throws {
        let app = launch()
        createNotebook(named: "QuickControls", in: app)
        openEditor(named: "QuickControls", in: app)

        XCTAssertTrue(app.buttons["tool.quickWidth.thin"].exists, "应有细笔粗快捷按钮")
        XCTAssertTrue(app.buttons["tool.quickWidth.medium"].exists, "应有中笔粗快捷按钮")
        XCTAssertTrue(app.buttons["tool.quickWidth.thick"].exists, "应有粗笔粗快捷按钮")

        if !app.buttons["tool.pen"].isSelected {
            app.buttons["tool.pen"].tap()
        }
        // 统一成黑色，避免上一个用例残留的红色影响像素统计。
        app.buttons["tool.quickColor.black"].tap()
        app.buttons["tool.quickWidth.thin"].tap()
        XCTAssertEqual(app.buttons["tool.width"].value as? String, "1.8 pt",
                       "细笔粗应立即把当前笔种更新为 1.8 pt")
        Thread.sleep(forTimeInterval: 0.9)
        drawLine(app, y: 0.32)
        Thread.sleep(forTimeInterval: 0.6)
        let thinPixels = try inkPixelCount(
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32))
        )

        app.buttons["tool.quickWidth.thick"].tap()
        XCTAssertTrue(app.buttons["tool.quickWidth.thick"].isSelected,
                      "粗笔粗应有选中高亮")
        XCTAssertEqual(app.buttons["tool.width"].value as? String, "5.2 pt",
                       "粗笔粗应立即把当前笔种更新为 5.2 pt")
        Thread.sleep(forTimeInterval: 0.9)
        drawLine(app, y: 0.44)
        Thread.sleep(forTimeInterval: 0.6)
        let thickPixels = try inkPixelCount(
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.44))
        )

        XCTAssertGreaterThan(thinPixels, 0, "细笔粗应画出笔迹")
        XCTAssertGreaterThan(thickPixels, 0, "粗笔粗应画出笔迹")
        XCTAssertGreaterThanOrEqual(thickPixels, thinPixels,
                                    "粗笔粗的覆盖面积不应小于细笔粗，细=\(thinPixels) 粗=\(thickPixels)")

        // 直接点快捷红点落笔，不打开颜色弹窗。
        XCTAssertTrue(app.buttons["tool.quickColor.red"].exists, "应有快捷红色点")
        app.buttons["tool.quickColor.red"].tap()
        XCTAssertTrue(app.buttons["tool.quickColor.red"].isSelected,
                      "快捷红色点应有选中高亮")
        drawLine(app, y: 0.56)
        Thread.sleep(forTimeInterval: 0.5)
        let red = try redPixelCount(
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.56))
        )
        XCTAssertGreaterThan(red, 20, "快捷红色点应立即画出红色笔迹")

        // 完整调色盘入口仍然保留。
        app.buttons["tool.color"].tap()
        XCTAssertTrue(app.buttons["黑色"].firstMatch.waitForExistence(timeout: 5),
                      "tool.color 仍应打开完整调色盘")
        app.buttons["黑色"].firstMatch.tap()
    }
}
