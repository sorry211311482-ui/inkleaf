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
        XCTAssertFalse(straight.isSelected, "荧光笔默认应关闭自动拉直，保持自由手绘")
        straight.tap()
        XCTAssertTrue(straight.isSelected, "点击开关后应开启绘制直线")
        straight.tap()
        XCTAssertFalse(straight.isSelected)
        app.buttons["tool.pen"].tap()
        XCTAssertFalse(straight.exists)
    }

    func testStraightenedMarkerCanUndoAndRedoInOneStep() throws {
        let app = openEditor()
        app.buttons["tool.marker"].tap()
        let straight = app.buttons["tool.highlighter.straightLine"]
        if !straight.isSelected { straight.tap() }
        XCTAssertTrue(straight.isSelected)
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
        let menu = app.buttons["tool.eraserOptionsMenu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let restore = app.buttons["tool.eraserAutoDeselect"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        restore.tap()
        from.press(forDuration: 0.05, thenDragTo: to)
        XCTAssertTrue(app.buttons["tool.pen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tool.pen"].isSelected)
    }

    func testBlackInkIsVisibleInDarkModeAndAllFourPensAreClearlyShown() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-resetLibrary", "-resetSettings",
            "-settings.fingerDrawing", "YES",
            "-settings.appearance", "dark"
        ]
        app.launch()
        let create = app.buttons["library.emptyState.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        create.tap()
        app.buttons["newNotebook.create"].tap()
        enterNotebook(app)

        // 验证圆珠笔 / 钢笔 / 铅笔 / 荧光笔四款画笔顺序清晰且均无空白缺失。
        let ordered = [
            ("tool.ballpoint", "圆珠笔"),
            ("tool.pen", "钢笔"),
            ("tool.pencil", "铅笔"),
            ("tool.marker", "荧光笔")
        ]
        var lastMaxX: CGFloat = 0
        for (id, expectedLabel) in ordered {
            let btn = app.buttons[id]
            XCTAssertTrue(btn.exists && btn.isHittable, "\(id) 应可见且可点击")
            XCTAssertEqual(btn.label, expectedLabel)
            XCTAssertGreaterThan(btn.frame.minX, lastMaxX - 2, "画笔应按 圆珠笔→钢笔→铅笔→荧光笔 依次排列")
            lastMaxX = btn.frame.maxX
        }

        // 深色模式下选择黑色圆珠笔粗笔在白纸中央画线，验证黑色笔迹清晰可见而非反相隐形。
        app.buttons["tool.ballpoint"].tap()
        app.buttons["tool.quickColor.black"].tap()
        app.buttons["tool.quickWidth.thick"].tap()

        let mid = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.50))
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.36, dy: 0.50))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.64, dy: 0.50))

        func minBrightnessInPatch() throws -> Double {
            let shot = XCUIScreen.main.screenshot().image
            let patch = CGRect(x: mid.screenPoint.x - 10, y: mid.screenPoint.y - 10, width: 20, height: 20)
                .applying(CGAffineTransform(scaleX: shot.scale, y: shot.scale))
            let crop = try XCTUnwrap(shot.cgImage?.cropping(to: patch))
            let w = crop.width, h = crop.height
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            let ctx = try XCTUnwrap(CGContext(
                data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
            var darkest = 255.0
            for idx in stride(from: 0, to: bytes.count, by: 4) {
                let lum = (Double(bytes[idx]) + Double(bytes[idx + 1]) + Double(bytes[idx + 2])) / 3.0
                if lum < darkest { darkest = lum }
            }
            return darkest
        }

        let before = try minBrightnessInPatch()
        XCTAssertGreaterThan(before, 220, "书写前白纸应明亮（实际 \(before)）")
        from.press(forDuration: 0.05, thenDragTo: to)
        Thread.sleep(forTimeInterval: 0.25)
        let after = try minBrightnessInPatch()
        XCTAssertLessThan(after, 80, "深色模式下黑色笔迹在白纸上必须清晰呈深黑色（实际最暗像素 \(after)）")

        // 验证圆珠笔槽位点开「笔画设置」包含 纯色 / 虚线 / 点线 三种样式，且顶栏不再有重复荧光笔按钮。
        XCTAssertFalse(app.buttons["tool.highlighterPrimary"].exists, "顶栏不应重复出现第 4 个荧光笔按钮")
        let thinSlot = app.buttons["tool.quickWidth.thin"]
        if !thinSlot.isSelected { thinSlot.tap() }
        thinSlot.tap()
        XCTAssertTrue(app.buttons["tool.strokeStyle.dashed"].waitForExistence(timeout: 3), "笔画设置应包含虚线选项")
        XCTAssertTrue(app.buttons["tool.strokeStyle.dotted"].exists, "笔画设置应包含点线选项")
        app.buttons["tool.strokeStyle.dashed"].tap()
        XCTAssertTrue(app.buttons["tool.strokeStyle.dashed"].isSelected)

        // 验证画笔长按停留自动拉直为直线并可一步撤销。
        app.buttons["完成"].tap()
        let holdStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.34, dy: 0.62))
        let holdEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.66, dy: 0.63))
        holdStart.press(forDuration: 0.05, thenDragTo: holdEnd, withVelocity: .default, thenHoldForDuration: 0.65)
        XCTAssertTrue(app.buttons["tool.undo"].isEnabled, "停留拉直笔画应写入撤销栈")
    }
}
