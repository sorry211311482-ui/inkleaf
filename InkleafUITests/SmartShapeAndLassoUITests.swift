import XCTest

final class SmartShapeAndLassoUITests: XCTestCase {
    private func openEditor() -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-resetLibrary", "-resetSettings", "-settings.fingerDrawing", "YES"]
        app.launch()
        app.buttons["library.emptyState.create"].tap()
        app.buttons["newNotebook.create"].tap()
        let notebook = app.descendants(matching: .any)["library.notebook.未命名笔记本"]
        XCTAssertTrue(notebook.waitForExistence(timeout: 10))
        notebook.tap()
        XCTAssertTrue(app.buttons["tool.pen"].waitForExistence(timeout: 10))
        return app
    }

    private func box(in app: XCUIApplication) -> CGRect {
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.49)).screenPoint
        return CGRect(x: center.x - 70, y: center.y - 48, width: 140, height: 96)
    }

    private func trace(_ rect: CGRect) {
        let start = CGPoint(x: rect.minX, y: rect.minY)
        let points = [start, CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY),
                      CGPoint(x: rect.minX, y: rect.maxY), start]
        XCTAssertTrue(DrawPortraitTrace(points, UInt(points.count)))
    }

    func testOneTapSmartShapeCreatesFilledRectangle() throws {
        let app = openEditor()
        app.buttons["tool.shape"].tap()
        XCTAssertTrue(app.buttons["tool.shapeKind.auto"].isSelected)
        let fill = app.buttons["tool.shape.autoFill"]
        fill.tap()
        XCTAssertTrue(fill.isSelected)
        let rect = box(in: app)
        func interior() throws -> Data {
            let image = XCUIScreen.main.screenshot().image
            let area = rect.insetBy(dx: 32, dy: 25).applying(CGAffineTransform(scaleX: image.scale, y: image.scale))
            return try XCTUnwrap(UIImage(cgImage: XCTUnwrap(image.cgImage?.cropping(to: area))).pngData())
        }
        let before = try interior()
        trace(rect)
        let undo = app.buttons["tool.undo"]
        XCTAssertTrue(undo.isEnabled)
        XCTAssertNotEqual(try interior(), before)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.49)).tap()
        let handle = app.descendants(matching: .any)["editor.shape.handle.end"].firstMatch
        XCTAssertTrue(handle.exists)
        let originalX = handle.frame.midX
        let endpoint = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        endpoint.press(forDuration: 0.05, thenDragTo: endpoint.withOffset(CGVector(dx: 40, dy: 15)))
        XCTAssertGreaterThan(handle.frame.midX, originalX + 25)
        undo.tap()
        XCTAssertEqual(handle.frame.midX, originalX, accuracy: 2)
        undo.tap()
        XCTAssertEqual(try interior(), before)
    }

    func testLassoShowsHandlesAndMenuForInk() {
        let app = openEditor()
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.49))
        center.withOffset(CGVector(dx: -35, dy: -12)).press(forDuration: 0.04,
            thenDragTo: center.withOffset(CGVector(dx: 35, dy: 12)))
        app.buttons["tool.lasso"].tap()
        let filter = app.buttons["tool.lassoFilter.images"]
        XCTAssertTrue(filter.isSelected)
        filter.tap()
        XCTAssertFalse(filter.isSelected)
        trace(box(in: app))
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)["editor.lasso." + id].firstMatch }
        XCTAssertTrue(item("scaleHandle").waitForExistence(timeout: 3))
        XCTAssertTrue(item("rotateHandle").exists)
        let box = item("selectionBox")
        let width = box.frame.width
        let scale = item("scaleHandle").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        scale.press(forDuration: 0.05, thenDragTo: scale.withOffset(CGVector(dx: 20, dy: 10)))
        XCTAssertGreaterThan(box.frame.width, width + 12)
        let height = box.frame.height
        let rotate = item("rotateHandle").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        rotate.press(forDuration: 0.05, thenDragTo: rotate.withOffset(CGVector(dx: 48, dy: 30)))
        XCTAssertGreaterThan(box.frame.height, height + 8)
        let originalX = box.frame.midX
        let interior = box.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        interior.press(forDuration: 0.05, thenDragTo: interior.withOffset(CGVector(dx: 38, dy: 0)))
        XCTAssertGreaterThan(box.frame.midX, originalX + 25)
        box.tap()
        for action in ["recolor", "toText", "copy", "delete"] { XCTAssertTrue(item("menu." + action).exists) }
        item("menu.delete").tap()
        XCTAssertFalse(item("selectionBox").exists)
    }
}
