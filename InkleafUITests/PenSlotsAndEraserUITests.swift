import XCTest

final class PenSlotsAndEraserUITests: XCTestCase {
    private func openEditor() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-resetLibrary", "-resetSettings", "-settings.fingerDrawing", "YES"]
        app.launch()
        let create = app.buttons["library.emptyState.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        create.tap()
        app.buttons["newNotebook.create"].tap()
        enterNotebook(app)
        return app
    }

    private func enterNotebook(_ app: XCUIApplication) {
        let book = app.descendants(matching: .any)["library.notebook.未命名笔记本"]
        XCTAssertTrue(book.waitForExistence(timeout: 10))
        book.tap()
        XCTAssertTrue(app.buttons["tool.pen"].waitForExistence(timeout: 8))
    }

    func testWidthSlotCanBeEditedAndRestoredAfterLaunch() {
        let app = openEditor()
        let slot = app.buttons["tool.quickWidth.medium"]
        if !slot.isSelected { slot.tap() }
        slot.tap()
        let slider = app.sliders["tool.slot.widthSlider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 3))
        slider.adjust(toNormalizedSliderPosition: 0.8)
        let width = app.buttons["tool.width"].value as? String
        XCTAssertNotNil(width)
        XCTAssertNotEqual(width, "5 pt")
        app.terminate()
        app.launchArguments = []
        app.launch()
        enterNotebook(app)
        XCTAssertTrue(slot.isSelected)
        XCTAssertEqual(app.buttons["tool.width"].value as? String, width)
    }

    func testColorSlotAcceptsPaletteSelection() {
        let app = openEditor()
        let slot = app.buttons["tool.quickColor.black"]
        if !slot.isSelected { slot.tap() }
        slot.tap()
        let pink = app.buttons["荧光粉"]
        XCTAssertTrue(pink.waitForExistence(timeout: 3))
        pink.tap()
        XCTAssertTrue(slot.isSelected)
        XCTAssertEqual(slot.label, "快捷颜色，荧光粉")
        app.buttons["tool.marker"].tap()
        XCTAssertEqual(slot.label, "快捷颜色，荧光黄")
    }

    func testMarkerHasDedicatedSlotsAndStraightLineSwitch() {
        let app = openEditor()
        app.buttons["tool.marker"].tap()
        for (slot, width) in [("thin", "12 pt"), ("medium", "20 pt"), ("thick", "32 pt")] {
            let value = app.buttons["tool.quickWidth." + slot].value as? String
            XCTAssertTrue(value?.hasSuffix(width) == true)
        }
        let straight = app.buttons["tool.highlighter.straightLine"]
        XCTAssertTrue(straight.isSelected)
        straight.tap()
        XCTAssertFalse(straight.isSelected)
        app.buttons["tool.pen"].tap()
        XCTAssertFalse(straight.exists)
    }

    func testStraightenedMarkerCanUndoAndRedoInOneStep() throws {
        let app = openEditor()
        app.buttons["tool.marker"].tap()
        app.buttons["tool.quickWidth.thin"].tap()
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.43))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.47))
        // At this x the freehand drag is above the fitted horizontal centerline.
        let sample = app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.45))
        func sampleColor() throws -> [UInt8] {
            let image = XCUIScreen.main.screenshot().image
            let area = CGRect(origin: sample.screenPoint, size: CGSize(width: 2, height: 2))
                .applying(CGAffineTransform(scaleX: image.scale, y: image.scale))
            let crop = try XCTUnwrap(image.cgImage?.cropping(to: area))
            var rgb = [UInt8](repeating: 0, count: 4)
            let context = try XCTUnwrap(CGContext(data: &rgb, width: 1, height: 1, bitsPerComponent: 8,
                                                 bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return rgb
        }
        let blank = try sampleColor()
        from.press(forDuration: 0.1, thenDragTo: to)
        let fitted = try sampleColor()
        XCTAssertNotEqual(fitted, blank)
        app.buttons["tool.undo"].tap()
        XCTAssertEqual(try sampleColor(), blank)
        app.buttons["tool.redo"].tap()
        // PencilKit renders restored strokes asynchronously after the undo manager returns.
        let rendered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (try? sampleColor()) == fitted
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [rendered], timeout: 5), .completed)
    }

    func testEraserReturnsToPenOnLift() {
        let app = openEditor()
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.38, dy: 0.42))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.42))
        from.press(forDuration: 0.05, thenDragTo: to)
        XCTAssertTrue(app.buttons["tool.undo"].isEnabled)
        app.buttons["tool.eraser"].tap()
        let restore = app.buttons["tool.eraserAutoDeselect"]
        restore.tap()
        XCTAssertTrue(restore.isSelected)
        from.press(forDuration: 0.05, thenDragTo: to)
        XCTAssertTrue(app.buttons["tool.pen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tool.pen"].isSelected)
    }
}
