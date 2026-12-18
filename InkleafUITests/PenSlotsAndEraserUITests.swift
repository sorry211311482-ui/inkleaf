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

    func testRestoredBallpointFirstStrokeAndDoubleTapAfterReopening() throws {
        let app = openEditor()
        let pen = app.buttons["tool.pen"]
        pen.tap()
        app.buttons["penPopover.type.ballpoint"].tap()
        app.buttons["penPopover.close"].tap()
        app.buttons["tool.quickWidth.medium"].tap()
        let dashed = app.buttons["tool.strokeStyle.dashed"]
        let solid = app.buttons["tool.strokeStyle.solid"]
        dashed.tap()
        app.buttons["完成"].tap()
        let thin = app.buttons["tool.quickWidth.thin"]
        thin.tap()
        app.terminate()
        app.launchArguments = ["-settings.fingerDrawing", "YES", "-pencilTestTrigger"]
        app.launch()
        enterNotebook(app)
        XCTAssertEqual(pen.label, "圆珠笔")
        XCTAssertTrue(thin.isSelected)
        try assertFirstLine(in: app, y: 0.42, dashed: false)
        thin.tap()
        XCTAssertTrue(solid.isSelected)
        dashed.tap()
        app.buttons["完成"].tap()

        app.buttons["editor.backToLibrary"].tap()
        enterNotebook(app)
        XCTAssertTrue(thin.isSelected)
        try assertFirstLine(in: app, y: 0.54, dashed: true)
        thin.tap()
        XCTAssertTrue(dashed.isSelected)
        solid.tap()
        app.buttons["完成"].tap()
        try assertFirstLine(in: app, y: 0.66, dashed: false)

        app.buttons["tool.marker"].tap()
        app.buttons["tool.eraser"].tap()
        app.buttons["editor.backToLibrary"].tap()
        enterNotebook(app)
        XCTAssertTrue(app.buttons["tool.eraser"].isSelected)
        app.buttons["editor.test.pencilDoubleTap"].tap()
        XCTAssertTrue(app.buttons["tool.marker"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tool.marker"].isSelected)
    }

    // 检查横线中部有黑色笔迹的像素列占比，以区分连续书写、虚线和空白。
    private func assertFirstLine(in app: XCUIApplication, y: CGFloat, dashed: Bool) throws {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: y))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: y))
        start.press(forDuration: 0.05, thenDragTo: end)
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)).screenPoint
        let strip = CGRect(x: center.x - 100, y: center.y - 6, width: 200, height: 12)
        let rendered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let shot = XCUIScreen.main.screenshot().image
            let area = strip.applying(CGAffineTransform(scaleX: shot.scale, y: shot.scale))
            guard let image = shot.cgImage?.cropping(to: area),
                  let context = CGContext(data: nil, width: image.width, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: image.width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
                  let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let inkColumns = (0..<image.width).filter { x in
                (0..<image.height).contains { y in bytes[y * image.width + x] < 140 }
            }
            let ratio = Double(inkColumns.count) / Double(image.width)
            return dashed ? (0.2...0.88).contains(ratio) : ratio > 0.96
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [rendered], timeout: 5), .completed, dashed ? "应为虚线" : "应为实线")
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
        for (slot, width) in [("thin", "10 pt"), ("medium", "16 pt"), ("thick", "22 pt")] {
            let value = app.buttons["tool.quickWidth." + slot].value as? String
            XCTAssertTrue(value?.hasSuffix(width) == true)
        }
        // #149：直线绘制已收敛到荧光笔 Popover 内，胶囊条保持清爽
        XCTAssertFalse(app.switches["tool.highlighter.straightLine"].exists,
                       "未打开荧光笔 Popover 时不应在胶囊条上直接堆叠直线绘制开关")
        // 再次点击已选中的荧光笔弹出 Popover
        app.buttons["tool.marker"].tap()
        let straight = app.switches["tool.highlighter.straightLine"]
        XCTAssertTrue(straight.waitForExistence(timeout: 3), "荧光笔 Popover 应包含直线绘制开关")
        XCTAssertEqual(straight.value as? String, "已关闭", "荧光笔默认应关闭直线绘制")
        straight.tap()
        XCTAssertEqual(straight.value as? String, "已开启", "点击开关后应开启直线绘制")
        straight.tap()
        XCTAssertEqual(straight.value as? String, "已关闭")
        app.buttons["penPopover.close"].tap()
        app.buttons["tool.pen"].tap()
        XCTAssertFalse(straight.exists)
    }

    func testStraightenedMarkerCanUndoAndRedoInOneStep() throws {
        let app = openEditor()
        app.buttons["tool.marker"].tap()
        app.buttons["tool.marker"].tap()
        let straight = app.switches["tool.highlighter.straightLine"]
        XCTAssertTrue(straight.waitForExistence(timeout: 3))
        if (straight.value as? String) != "已开启" { straight.tap() }
        XCTAssertEqual(straight.value as? String, "已开启")
        app.buttons["penPopover.close"].tap()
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

        // 验证 #149 三联笔具入口（书写笔族 / 标准型铅笔 / 荧光笔）顺序清晰且均无空白缺失。
        let ordered = [
            ("tool.pen", "钢笔"),
            ("tool.pencil", "标准型铅笔"),
            ("tool.marker", "荧光笔")
        ]
        var lastMaxX: CGFloat = 0
        for (id, expectedLabel) in ordered {
            let btn = app.buttons[id]
            XCTAssertTrue(btn.exists && btn.isHittable, "\(id) 应可见且可点击")
            XCTAssertEqual(btn.label, expectedLabel)
            XCTAssertGreaterThan(btn.frame.minX, lastMaxX - 2, "画笔应按 书写笔族→标准型铅笔→荧光笔 依次排列")
            lastMaxX = btn.frame.maxX
        }

        // 通过书写笔族 Popover 切换到圆珠笔，深色模式下选择黑色粗笔在白纸中央画线，验证黑色笔迹清晰可见。
        app.buttons["tool.pen"].tap()
        let ballpointCard = app.buttons["penPopover.type.ballpoint"]
        XCTAssertTrue(ballpointCard.waitForExistence(timeout: 3), "书写笔 Popover 应提供圆珠笔卡片")
        ballpointCard.tap()
        app.buttons["penPopover.close"].tap()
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

    // MARK: - #149 & #150 5 种 GoodNotes 暗色圆角笔具 Popover 与动态槽位验收

    private func saveAcceptanceScreenshot(named name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let dir = URL(fileURLWithPath: "/tmp/inkleaf_149_150_screenshots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: dir.appendingPathComponent("\(name).png"))
    }

    func testFiveGoodNotesPenPopoversAndDynamicSlots() {
        let app = openEditor()
        saveAcceptanceScreenshot(named: "01_floating_capsule_writing")

        // 1. 钢笔 Popover
        XCTAssertTrue(app.buttons["tool.pen"].isSelected)
        app.buttons["tool.pen"].tap()
        XCTAssertTrue(app.staticTexts["penPopover.title"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["penPopover.title"].label, "钢笔")
        XCTAssertTrue(app.otherElements["penPopover.previewCurve.pen"].exists, "钢笔应展示 S 型笔迹预览曲线")
        XCTAssertTrue(app.buttons["penPopover.type.pen"].isSelected)
        XCTAssertTrue(app.sliders["penPopover.slider.tipSharpness"].exists)
        XCTAssertTrue(app.sliders["penPopover.slider.pressureSensitivity"].exists)
        XCTAssertTrue(app.sliders["penPopover.slider.tipFlatness"].exists)
        XCTAssertTrue(app.sliders["penPopover.slider.stabilization"].exists)
        XCTAssertTrue(app.buttons["penPopover.row.penSettings"].exists)
        XCTAssertTrue(app.buttons["penPopover.row.writingAids"].exists)
        XCTAssertTrue(app.buttons["penPopover.row.mathAssist"].exists)
        saveAcceptanceScreenshot(named: "02_popover_fountain_pen")

        // 2. 切到圆珠笔 Popover
        app.buttons["penPopover.type.ballpoint"].tap()
        XCTAssertEqual(app.staticTexts["penPopover.title"].label, "圆珠笔")
        XCTAssertTrue(app.otherElements["penPopover.previewCurve.ballpoint"].exists)
        XCTAssertTrue(app.buttons["penPopover.type.ballpoint"].isSelected)
        XCTAssertTrue(app.sliders["penPopover.slider.stabilization"].exists)
        XCTAssertTrue(app.buttons["penPopover.row.hoverShortcut"].exists, "圆珠笔应包含工具盘捷径（实验功能）")
        saveAcceptanceScreenshot(named: "03_popover_ballpoint")

        // 3. 切到画笔 Popover
        app.buttons["penPopover.type.brush"].tap()
        XCTAssertEqual(app.staticTexts["penPopover.title"].label, "画笔")
        XCTAssertTrue(app.otherElements["penPopover.previewCurve.brush"].exists)
        XCTAssertTrue(app.buttons["penPopover.type.brush"].isSelected)
        XCTAssertTrue(app.sliders["penPopover.slider.pressureSensitivity"].exists)
        XCTAssertTrue(app.sliders["penPopover.slider.stabilization"].exists)
        saveAcceptanceScreenshot(named: "04_popover_brush")

        app.buttons["penPopover.close"].tap()
        XCTAssertEqual(app.buttons["tool.pen"].label, "画笔", "关闭后书写笔族入口应记住当前选中的画笔")

        // 4. 切到标准型铅笔 + 独立笔宽槽位 + Popover
        app.buttons["tool.pencil"].tap()
        XCTAssertTrue(app.buttons["tool.pencil"].isSelected)
        for (slot, width) in [("thin", "1.6 pt"), ("medium", "3 pt"), ("thick", "5 pt")] {
            let value = app.buttons["tool.quickWidth." + slot].value as? String
            XCTAssertTrue(value?.hasSuffix(width) == true, "铅笔槽位 \(slot) 应为 \(width)，实际 \(value ?? "nil")")
        }
        saveAcceptanceScreenshot(named: "05_floating_capsule_pencil")

        app.buttons["tool.pencil"].tap()
        XCTAssertTrue(app.staticTexts["penPopover.title"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["penPopover.title"].label, "标准型铅笔")
        XCTAssertTrue(app.otherElements["penPopover.previewCurve.pencil"].exists)
        XCTAssertTrue(app.switches["penPopover.toggle.reduceLatency"].exists)
        XCTAssertTrue(app.buttons["penPopover.row.drawAndHold"].exists)
        XCTAssertTrue(app.buttons["penPopover.row.disconnectPencil"].exists)
        saveAcceptanceScreenshot(named: "06_popover_pencil")
        app.buttons["penPopover.close"].tap()

        // 5. 切到荧光笔 + 实心圆点笔宽槽位 + Popover
        app.buttons["tool.marker"].tap()
        XCTAssertTrue(app.buttons["tool.marker"].isSelected)
        saveAcceptanceScreenshot(named: "07_floating_capsule_highlighter")

        app.buttons["tool.marker"].tap()
        XCTAssertTrue(app.staticTexts["penPopover.title"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["penPopover.title"].label, "荧光笔")
        XCTAssertTrue(app.sliders["penPopover.slider.stabilization"].exists)
        XCTAssertTrue(app.switches["penPopover.toggle.reduceLatency"].exists)
        XCTAssertTrue(app.switches["tool.highlighter.straightLine"].exists)
        XCTAssertTrue(app.buttons["penPopover.row.disconnectPencil"].exists)
        saveAcceptanceScreenshot(named: "08_popover_highlighter")
        app.buttons["penPopover.close"].tap()
    }

    // MARK: - #151 笔具「设置」分组二级页面与 Apple Pencil 快捷能力

    func testPenSettingsSubsheetsAndApplePencilControls() {
        let app = openEditor()

        // 1. 钢笔：笔设置 > / 写作辅助 > / 数学助手 >
        app.buttons["tool.pen"].tap()
        XCTAssertTrue(app.staticTexts["penPopover.title"].waitForExistence(timeout: 3))

        app.buttons["penPopover.row.penSettings"].tap()
        XCTAssertEqual(app.staticTexts["penPopover.title"].label, "笔设置")
        XCTAssertTrue(app.switches["penPopover.sub.fingerDrawing"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["penPopover.sub.doubleTap"].exists)
        XCTAssertTrue(app.buttons["penPopover.sub.squeeze"].exists)
        XCTAssertTrue(app.switches["penPopover.sub.quickStabilization"].exists)
        app.buttons["penPopover.back"].tap()

        app.buttons["penPopover.row.writingAids"].tap()
        XCTAssertEqual(app.staticTexts["penPopover.title"].label, "写作辅助")
        let spellSwitch = app.switches["penPopover.sub.spellCheck"]
        XCTAssertTrue(spellSwitch.waitForExistence(timeout: 3))
        XCTAssertEqual(spellSwitch.value as? String, "已开启")
        spellSwitch.tap()
        XCTAssertEqual(spellSwitch.value as? String, "已关闭")
        XCTAssertTrue(app.buttons["penPopover.sub.openAIWriting"].exists)
        app.buttons["penPopover.back"].tap()

        app.buttons["penPopover.row.mathAssist"].tap()
        XCTAssertEqual(app.staticTexts["penPopover.title"].label, "数学助手")
        let mathSwitch = app.switches["penPopover.sub.mathAssist"]
        XCTAssertTrue(mathSwitch.waitForExistence(timeout: 3))
        XCTAssertEqual(mathSwitch.value as? String, "已关闭")
        mathSwitch.tap()
        XCTAssertEqual(mathSwitch.value as? String, "已开启")
        app.buttons["penPopover.back"].tap()

        // 2. 圆珠笔：工具盘捷径（实验功能）持久化切换
        app.buttons["penPopover.type.ballpoint"].tap()
        app.buttons["penPopover.row.hoverShortcut"].tap()
        XCTAssertEqual(app.staticTexts["penPopover.title"].label, "工具盘捷径")
        let shortcutSwitch = app.switches["penPopover.sub.hoverShortcut"]
        XCTAssertTrue(shortcutSwitch.waitForExistence(timeout: 3))
        XCTAssertEqual(shortcutSwitch.value as? String, "已关闭")
        shortcutSwitch.tap()
        XCTAssertEqual(shortcutSwitch.value as? String, "已开启")
        app.buttons["penPopover.back"].tap()
        app.buttons["penPopover.close"].tap()

        // 3. 标准型铅笔：绘制并对齐 > 与 断开 Apple Pencil
        app.buttons["tool.pencil"].tap()
        app.buttons["tool.pencil"].tap()
        XCTAssertTrue(app.buttons["penPopover.row.drawAndHold"].waitForExistence(timeout: 3))
        app.buttons["penPopover.row.drawAndHold"].tap()
        XCTAssertEqual(app.staticTexts["penPopover.title"].label, "绘制并对齐")
        let drawHoldSwitch = app.switches["penPopover.sub.drawAndHold"]
        XCTAssertTrue(drawHoldSwitch.waitForExistence(timeout: 3))
        XCTAssertEqual(drawHoldSwitch.value as? String, "已开启")
        drawHoldSwitch.tap()
        XCTAssertEqual(drawHoldSwitch.value as? String, "已关闭")
        app.buttons["penPopover.back"].tap()

        let disconnectBtn = app.buttons["penPopover.row.disconnectPencil"]
        XCTAssertTrue(disconnectBtn.waitForExistence(timeout: 3))
        disconnectBtn.tap()
        XCTAssertTrue(app.buttons["penPopover.row.openBluetoothSettings"].waitForExistence(timeout: 3),
                      "断开 Apple Pencil 后应给出手指书写反馈与蓝牙设置入口")
        disconnectBtn.tap()
        XCTAssertFalse(app.buttons["penPopover.row.openBluetoothSettings"].exists)
        app.buttons["penPopover.close"].tap()
    }

    // MARK: - #162 快捷颜色弹窗边界无溢出 + #163 五角星一键收藏/取消与笔↔橡皮弹簧切换 + #164 深浅色验收截图

    private func saveToolbarV2Screenshot(named name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let dir = URL(fileURLWithPath: "/tmp/inkleaf_162_164_screenshots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: dir.appendingPathComponent("\(name).png"))
    }

    func testQuickColorPopoverItemsStayInsideCardBounds() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-resetLibrary", "-resetSettings",
            "-settings.fingerDrawing", "YES",
            "-settings.appearance", "light"
        ]
        app.launch()
        let create = app.buttons["library.emptyState.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        create.tap()
        app.buttons["newNotebook.create"].tap()
        enterNotebook(app)

        saveToolbarV2Screenshot(named: "01_light_pen_toolbar")

        let slot = app.buttons["tool.quickColor.black"]
        if !slot.isSelected { slot.tap() }
        slot.tap()

        let card = app.descendants(matching: .any)["tool.slotPopover.card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 3), "快捷颜色弹窗容器应存在")
        let doneButton = app.buttons["完成"]
        XCTAssertTrue(doneButton.waitForExistence(timeout: 3), "弹窗顶部左侧完成/重置按钮应存在")

        let cardBounds = card.frame.insetBy(dx: -1.5, dy: -1.5)
        XCTAssertGreaterThan(card.frame.width, 300, "快捷颜色弹窗卡片宽度应至少 308pt，实际 \(card.frame.width)")
        XCTAssertTrue(cardBounds.contains(doneButton.frame),
                      "顶部完成按钮不应超出弹窗左/上边界：btn=\(doneButton.frame), card=\(card.frame)")

        for colorLabel in ["荧光黄", "荧光绿", "荧光粉", "荧光蓝", "荧光橙", "黑色", "浅灰色", "红色", "紫色"] {
            let dot = app.buttons[colorLabel].firstMatch
            XCTAssertTrue(dot.waitForExistence(timeout: 2), "色点 \(colorLabel) 应存在")
            XCTAssertGreaterThanOrEqual(dot.frame.minX, card.frame.minX - 1.0,
                                        "色点 \(colorLabel) 不应向左溢出弹窗：dot=\(dot.frame), card=\(card.frame)")
            XCTAssertLessThanOrEqual(dot.frame.maxX, card.frame.maxX + 1.0,
                                     "色点 \(colorLabel) 不应向右溢出弹窗：dot=\(dot.frame), card=\(card.frame)")
            XCTAssertLessThanOrEqual(dot.frame.maxY, card.frame.maxY + 1.0,
                                     "色点 \(colorLabel) 不应向下溢出弹窗：dot=\(dot.frame), card=\(card.frame)")
        }

        saveToolbarV2Screenshot(named: "02_light_quick_color_popover")
        doneButton.tap()

        app.buttons["tool.eraser"].tap()
        XCTAssertTrue(app.buttons["tool.eraserOptionsMenu"].waitForExistence(timeout: 3))
        saveToolbarV2Screenshot(named: "03_light_eraser_toolbar")
    }

    func testFavoriteStarToggleAndRepeatedPenEraserSpringTransitions() {
        let app = openEditor()

        let star = app.buttons["tool.favorite.add"]
        XCTAssertTrue(star.waitForExistence(timeout: 5))
        XCTAssertFalse(star.isSelected, "初始状态当前笔未收藏")
        XCTAssertEqual(star.value as? String, "未收藏")

        let favPredicate = NSPredicate(format: "identifier BEGINSWITH %@ AND identifier != %@",
                                       "tool.favorite.", "tool.favorite.add")
        XCTAssertEqual(app.buttons.matching(favPredicate).count, 0)

        // 1. 首次点击：点亮收藏并新增收藏笔
        star.tap()
        XCTAssertTrue(star.isSelected, "点击五角星后应高亮选中")
        XCTAssertEqual(star.value as? String, "已收藏")
        XCTAssertEqual(app.buttons.matching(favPredicate).count, 1, "收藏后右侧应出现 1 枚收藏笔")

        // 2. 再次点击：立刻取消收藏并恢复空心星
        star.tap()
        XCTAssertFalse(star.isSelected, "再次点击已收藏五角星应取消收藏")
        XCTAssertEqual(star.value as? String, "未收藏")
        XCTAssertEqual(app.buttons.matching(favPredicate).count, 0, "取消收藏后收藏笔应立即移除")

        // 3. 第三次点击：重新收藏闭环
        star.tap()
        XCTAssertTrue(star.isSelected, "再次点击应能重新收藏")
        XCTAssertEqual(star.value as? String, "已收藏")
        XCTAssertEqual(app.buttons.matching(favPredicate).count, 1)

        // 4. 笔 ↔ 橡皮反复切换，校验所有 accessibilityIdentifier 与橡皮尺寸值稳定可用
        for cycle in 1...3 {
            app.buttons["tool.eraser"].tap()
            XCTAssertTrue(app.buttons["tool.eraserOptionsMenu"].waitForExistence(timeout: 3),
                          "第 \(cycle) 轮切橡皮后应显示橡皮选项菜单")
            for (sizeID, expectedPt) in [("small", "16 pt"), ("medium", "36 pt"), ("large", "72 pt")] {
                let btn = app.buttons["tool.eraserSize.\(sizeID)"]
                XCTAssertTrue(btn.exists && btn.isHittable, "第 \(cycle) 轮橡皮尺寸 \(sizeID) 应可点击")
                let val = btn.value as? String ?? ""
                XCTAssertTrue(val.contains(expectedPt),
                              "橡皮尺寸 \(sizeID) 应暴露 \(expectedPt)，实际 \(val)")
            }
            if cycle == 1 {
                saveToolbarV2Screenshot(named: "03_light_eraser_toolbar")
            }

            app.buttons["tool.pen"].tap()
            XCTAssertTrue(app.buttons["tool.inkPrimary"].waitForExistence(timeout: 3),
                          "第 \(cycle) 轮切回画笔后顶栏应恢复 tool.inkPrimary")
            for id in ["tool.pen", "tool.pencil", "tool.marker",
                       "tool.quickWidth.thin", "tool.quickColor.black", "tool.favorite.add"] {
                XCTAssertTrue(app.buttons[id].exists, "第 \(cycle) 轮切回画笔后 \(id) 应存在")
            }
        }
    }

    func testDarkModeAdaptiveToolbarsAndColorPopoverScreenshots() {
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

        saveToolbarV2Screenshot(named: "04_dark_pen_toolbar")

        let slot = app.buttons["tool.quickColor.black"]
        if !slot.isSelected { slot.tap() }
        slot.tap()
        XCTAssertTrue(app.descendants(matching: .any)["tool.slotPopover.card"].firstMatch.waitForExistence(timeout: 3))
        saveToolbarV2Screenshot(named: "05_dark_quick_color_popover")
        app.buttons["完成"].tap()

        app.buttons["tool.eraser"].tap()
        XCTAssertTrue(app.buttons["tool.eraserOptionsMenu"].waitForExistence(timeout: 3))
        saveToolbarV2Screenshot(named: "06_dark_eraser_toolbar")
    }

    // MARK: - #169 & #170 新三档笔线图标、新三支笔矢量图标、新 S 型笔迹预览曲线与收紧后的笔宽上限

    private func savePenVisualsScreenshot(named name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let dir = URL(fileURLWithPath: "/tmp/inkleaf_169_170_screenshots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: dir.appendingPathComponent("\(name).png"))
    }

    func testPenVisuals169And170SliderCapsAndScreenshots() {
        let app = openEditor()
        savePenVisualsScreenshot(named: "01_light_floating_toolbar_fountain")

        // 1. 钢笔 Popover（新 S 型曲线 + 新三支笔卡片）
        app.buttons["tool.pen"].tap()
        XCTAssertTrue(app.otherElements["penPopover.previewCurve.pen"].waitForExistence(timeout: 3))
        savePenVisualsScreenshot(named: "02_popover_fountain_pen_scurve")

        // 2. 圆珠笔 Popover
        app.buttons["penPopover.type.ballpoint"].tap()
        XCTAssertTrue(app.otherElements["penPopover.previewCurve.ballpoint"].waitForExistence(timeout: 3))
        savePenVisualsScreenshot(named: "03_popover_ballpoint_scurve")

        // 3. 画笔 Popover
        app.buttons["penPopover.type.brush"].tap()
        XCTAssertTrue(app.otherElements["penPopover.previewCurve.brush"].waitForExistence(timeout: 3))
        savePenVisualsScreenshot(named: "04_popover_brush_scurve")
        app.buttons["penPopover.close"].tap()
        savePenVisualsScreenshot(named: "05_light_floating_toolbar_brush")

        // 4. 画笔笔宽上限验证（0.5...10.0 pt → 1.50 mm）
        let mediumSlot = app.buttons["tool.quickWidth.medium"]
        if !mediumSlot.isSelected { mediumSlot.tap() }
        mediumSlot.tap()
        let brushSlider = app.sliders["tool.slot.widthSlider"]
        XCTAssertTrue(brushSlider.waitForExistence(timeout: 3))
        brushSlider.adjust(toNormalizedSliderPosition: 1.0)
        brushSlider.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: brushSlider.coordinate(withNormalizedOffset: CGVector(dx: 1.05, dy: 0.5)))
        let brushWidthLabel = app.staticTexts["tool.slot.widthValueLabel"]
        XCTAssertTrue(brushWidthLabel.waitForExistence(timeout: 2))
        XCTAssertEqual(brushWidthLabel.label, "1.50 mm", "画笔笔宽滑杆上限应收紧为 1.50 mm（10.0 pt）")
        savePenVisualsScreenshot(named: "06_width_slider_brush_cap_150mm")
        app.buttons["完成"].tap()

        // 5. 切回钢笔验证笔宽上限（0.5...8.0 pt → 1.20 mm）
        app.buttons["tool.pen"].tap()
        app.buttons["penPopover.type.pen"].tap()
        app.buttons["penPopover.close"].tap()
        if !mediumSlot.isSelected { mediumSlot.tap() }
        mediumSlot.tap()
        let penSlider = app.sliders["tool.slot.widthSlider"]
        XCTAssertTrue(penSlider.waitForExistence(timeout: 3))
        penSlider.adjust(toNormalizedSliderPosition: 1.0)
        penSlider.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: penSlider.coordinate(withNormalizedOffset: CGVector(dx: 1.05, dy: 0.5)))
        let penWidthLabel = app.staticTexts["tool.slot.widthValueLabel"]
        XCTAssertTrue(penWidthLabel.waitForExistence(timeout: 2))
        XCTAssertEqual(penWidthLabel.label, "1.20 mm", "钢笔笔宽滑杆上限应收紧为 1.20 mm（8.0 pt）")
        savePenVisualsScreenshot(named: "07_width_slider_pen_cap_120mm")
        app.buttons["完成"].tap()

        // 6. 标准型铅笔悬浮条与 Popover（新水平石墨条 + 新有机微粒 S 曲线）
        app.buttons["tool.pencil"].tap()
        savePenVisualsScreenshot(named: "08_light_floating_toolbar_pencil")
        app.buttons["tool.pencil"].tap()
        XCTAssertTrue(app.otherElements["penPopover.previewCurve.pencil"].waitForExistence(timeout: 3))
        savePenVisualsScreenshot(named: "09_popover_pencil_scurve")
        app.buttons["penPopover.close"].tap()

        // 7. 荧光笔悬浮条（3 档比例克制实心圆点）
        app.buttons["tool.marker"].tap()
        savePenVisualsScreenshot(named: "10_light_floating_toolbar_marker")
    }
}
