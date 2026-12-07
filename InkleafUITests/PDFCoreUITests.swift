import UIKit
import XCTest

/// PDF 核心能力的端到端 UI 测试：#76 #77 #78 #79 #106。
final class PDFCoreUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    private func openSeededPDF(pageCount: Int, in app: XCUIApplication,
                               timeout: TimeInterval = 120) -> XCUIElement {
        let name = "PDF 性能测试 \(pageCount) 页"
        let cell = app.descendants(matching: .any)["library.notebook.\(name)"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: timeout), "书架应出现导入的 \(pageCount) 页 PDF 笔记本")
        cell.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 60),
            "打开 PDF 笔记本后应显示第一页"
        )
        return cell
    }

    private func pageIndicator(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts["editor.pageIndicator"]
    }

    /// 统计屏幕某块区域内的深色像素数，用于确认笔迹存在 / 持久化。
    private func darkPixelCount(around coordinate: XCUICoordinate,
                                width: CGFloat = 140,
                                height: CGFloat = 90) -> Int {
        let image = XCUIScreen.main.screenshot().image
        let point = coordinate.screenPoint
        let region = CGRect(
            x: point.x - width / 2,
            y: point.y - height / 2,
            width: width,
            height: height
        )
        let pixelRegion = region.applying(CGAffineTransform(scaleX: image.scale, y: image.scale))
        guard let crop = image.cgImage?.cropping(to: pixelRegion) else { return 0 }
        let pixelWidth = crop.width
        let pixelHeight = crop.height
        guard pixelWidth > 0, pixelHeight > 0 else { return 0 }
        var buffer = [UInt8](repeating: 0, count: pixelWidth * pixelHeight * 4)
        guard let context = CGContext(
            data: &buffer,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: pixelWidth * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0 }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

        var count = 0
        for offset in stride(from: 0, to: buffer.count, by: 4) {
            let red = Double(buffer[offset]) / 255
            let green = Double(buffer[offset + 1]) / 255
            let blue = Double(buffer[offset + 2]) / 255
            // 兼容任意持久化笔色（黑、红、蓝、绿等）在白色 PDF 页面上的落笔像素。
            if red < 0.85 || green < 0.85 || blue < 0.85 {
                count += 1
            }
        }
        return count
    }

    private func drawLine(in app: XCUIApplication) -> XCUICoordinate {
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.withOffset(CGVector(dx: -45, dy: 0))
            .press(forDuration: 0.05, thenDragTo: center.withOffset(CGVector(dx: 45, dy: 8)))
        return center
    }

    // MARK: - #76 / #78 导入 PDF 与手写批注持久化

    func testSeededPDFShowsPageCountAndAnnotationPersists() throws {
        var app = launch([
            "-resetLibrary", "-seedPerformancePDF", "5",
            "-settings.fingerDrawing", "YES",
            "-settings.scrollDirection", "vertical"
        ])
        _ = openSeededPDF(pageCount: 5, in: app)

        let indicator = pageIndicator(app)
        XCTAssertTrue(indicator.waitForExistence(timeout: 5))
        XCTAssertEqual(indicator.label, "第 1 页，共 5 页", "PDF 页数应与原文档一致")

        // 显式切回钢笔与黑色，避免受上一次测试残留工具模式或笔色干扰。
        let penButton = app.buttons["tool.pen"]
        if penButton.waitForExistence(timeout: 5) { penButton.tap() }
        app.buttons["tool.color"].tap()
        let black = app.buttons["黑色"].firstMatch
        XCTAssertTrue(black.waitForExistence(timeout: 5), "颜色面板应包含黑色")
        black.tap()

        // 等 CATiledLayer 完成首屏矢量绘制后再采样。
        Thread.sleep(forTimeInterval: 1.2)
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let before = darkPixelCount(around: center)

        _ = drawLine(in: app)
        Thread.sleep(forTimeInterval: 1.5)   // 等自动保存（1 秒防抖）
        let afterDraw = darkPixelCount(around: center)
        print("INKLEAF_PDF_UI darkBefore=\(before) darkAfterDraw=\(afterDraw)")
        XCTAssertGreaterThan(afterDraw, before, "在 PDF 页面上应能用手指画出钢笔批注")

        app.terminate()

        // 不重置书架，退出重开确认页面与笔迹都在。
        app = launch(["-settings.fingerDrawing", "YES", "-settings.scrollDirection", "vertical"])
        _ = openSeededPDF(pageCount: 5, in: app)
        let reopenedIndicator = pageIndicator(app)
        XCTAssertTrue(reopenedIndicator.waitForExistence(timeout: 5))
        XCTAssertEqual(reopenedIndicator.label, "第 1 页，共 5 页")
        Thread.sleep(forTimeInterval: 1.2)

        let reopenedCenter = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let reopened = darkPixelCount(around: reopenedCenter)
        print("INKLEAF_PDF_UI darkReopened=\(reopened)")
        XCTAssertGreaterThan(reopened, before, "重开后 PDF 页面上的批注应保留")
    }

    func testSidebarCopiesInkFromColdPDFPageWithoutOpeningSource() throws {
        let settings = ["-settings.fingerDrawing", "YES", "-settings.scrollDirection", "horizontal"]
        let app = launch(["-resetLibrary", "-resetSettings", "-seedPerformancePDF", "4"] + settings)
        _ = openSeededPDF(pageCount: 4, in: app)

        func waitForPage(_ index: Int, count: Int) {
            let expected = "第 \(index) 页，共 \(count) 页"
            let indicator = pageIndicator(app)
            let expectation = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == %@", expected),
                object: indicator
            )
            XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 8), .completed,
                           "应打开 \(expected)，实际为 \(indicator.label)")
        }

        app.buttons["editor.pages"].tap()
        app.buttons["pages.page.3"].tap()
        waitForPage(3, count: 4)

        // 以纸面定位笔迹，不受重开时画布相对屏幕的平移影响。
        func inkPoint(on page: Int) -> XCUICoordinate {
            app.descendants(matching: .any)["editor.page.\(page)"].firstMatch
                .coordinate(withNormalizedOffset: CGVector(dx: 0.37, dy: 0.70))
        }

        let center = inkPoint(on: 3)
        let before = darkPixelCount(around: center, width: 70, height: 20)
        func assertInkVisible(on page: Int, _ message: String) {
            let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                self.darkPixelCount(around: inkPoint(on: page), width: 70, height: 20) > before + 20
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed, message)
        }

        center.withOffset(CGVector(dx: -45, dy: 0))
            .press(forDuration: 0.05, thenDragTo: center.withOffset(CGVector(dx: 45, dy: 0)))
        assertInkVisible(on: 3, "原页应确实画出笔迹")

        app.buttons["pages.page.1"].tap()
        waitForPage(1, count: 4)
        app.buttons["editor.backToLibrary"].tap()
        app.terminate()
        app.launchArguments = settings
        app.launch()
        _ = openSeededPDF(pageCount: 4, in: app)
        waitForPage(1, count: 4)

        app.buttons["editor.pages"].tap()
        let sourceMenu = app.buttons["sidebar.pageMenu.3"]
        XCTAssertTrue(sourceMenu.waitForExistence(timeout: 5))
        sourceMenu.tap()
        app.buttons["sidebar.pageAction.duplicate.3"].tap()
        XCTAssertTrue(app.buttons["pages.page.5"].waitForExistence(timeout: 5))
        app.buttons["pages.page.4"].tap()
        waitForPage(4, count: 5)
        assertInkVisible(on: 4, "不打开原页直接从侧栏复制，也应显示该页已保存的笔迹")

        app.buttons["editor.backToLibrary"].tap()
        let cell = app.descendants(matching: .any)["library.notebook.PDF 性能测试 4 页"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        cell.tap()
        app.buttons["editor.pages"].tap()
        app.buttons["pages.page.4"].tap()
        waitForPage(4, count: 5)
        assertInkVisible(on: 4, "退出重开后副本仍含笔迹")
    }

    // MARK: - #79 200 页 PDF 快速滚动与内存

    func testLargePDFScrollsWithThreeCanvasesAndBoundedMemory() throws {
        let app = launch([
            "-resetLibrary", "-seedPerformancePDF", "200",
            "-perfProbe", "-settings.fingerDrawing", "NO",
            "-settings.scrollDirection", "vertical"
        ])

        let name = "PDF 性能测试 200 页"
        let cell = app.descendants(matching: .any)["library.notebook.\(name)"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 150), "应生成并导入 200 页性能测试 PDF")

        let start = Date()
        cell.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["editor.page.1"].waitForExistence(timeout: 60),
            "200 页 PDF 应能打开"
        )
        let openSeconds = Date().timeIntervalSince(start)
        print("INKLEAF_PDF_PERF open200Seconds=\(String(format: "%.2f", openSeconds))")
        XCTAssertLessThan(openSeconds, 20, "200 页 PDF 打开耗时应在合理范围（实际 \(openSeconds) 秒）")

        let indicator = pageIndicator(app)
        XCTAssertTrue(indicator.waitForExistence(timeout: 10))
        XCTAssertEqual(indicator.label, "第 1 页，共 200 页")

        let canvasCount = app.staticTexts["perf.canvasCount"]
        XCTAssertTrue(canvasCount.waitForExistence(timeout: 10))
        let initialCanvases = Int(canvasCount.label) ?? 99
        XCTAssertLessThanOrEqual(initialCanvases, 3, "同时挂载的画布不应超过 3 个")

        let viewport = app.scrollViews["editor.viewport"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 10))
        for _ in 0..<10 { viewport.swipeUp(velocity: .fast) }
        XCTAssertNotEqual(indicator.label, "第 1 页，共 200 页", "快速滚动应切换页面")
        XCTAssertLessThanOrEqual(Int(canvasCount.label) ?? 99, 3, "滚动后画布仍应限制在 3 个")

        let peak = app.staticTexts["perf.peakMemoryMB"]
        XCTAssertTrue(peak.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.0)
        let peakMB = Double(peak.label) ?? 9999
        print("INKLEAF_PDF_PERF peakMB=\(String(format: "%.1f", peakMB)) "
              + "initialCanvases=\(initialCanvases) scrolledCanvases=\(canvasCount.label)")
        XCTAssertLessThan(peakMB, 500, "200 页 PDF 峰值内存应不超过 500 MB，实际 \(peakMB) MB")

        // 继续滚动，确认内存不会持续上涨。
        for _ in 0..<10 { viewport.swipeUp(velocity: .fast) }
        let footprint = app.staticTexts["perf.memoryMB"]
        XCTAssertTrue(footprint.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.0)
        let laterMB = Double(footprint.label) ?? 9999
        print("INKLEAF_PDF_PERF laterMB=\(String(format: "%.1f", laterMB)) "
              + "finalCanvases=\(canvasCount.label)")
        XCTAssertLessThan(laterMB, 500, "继续滚动后内存应保持有界，实际 \(laterMB) MB")
        XCTAssertTrue(indicator.exists, "快速滚动后编辑器应保持可用")
    }

    // MARK: - #106 高倍率缩放稳定性

    func testPDFPageStaysStableWhenZoomedToHighScale() throws {
        let app = launch([
            "-resetLibrary", "-seedPerformancePDF", "5",
            "-settings.fingerDrawing", "NO",
            "-settings.scrollDirection", "vertical"
        ])
        _ = openSeededPDF(pageCount: 5, in: app)

        let viewport = app.scrollViews["editor.viewport"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 10))
        let zoomText = app.staticTexts["editor.zoom"]
        var zoomValue = 0.0
        // 一次捏合手势在不同设备上的有效倍率不同；重复放大直到接近 400%。
        for _ in 0..<6 {
            viewport.pinch(withScale: 3, velocity: 3)
            Thread.sleep(forTimeInterval: 0.8)
            let zoomed = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label != '100%'"),
                object: zoomText
            )
            _ = XCTWaiter.wait(for: [zoomed], timeout: 8)
            zoomValue = Double(zoomText.label.replacingOccurrences(of: "%", with: "")) ?? 0
            if zoomValue >= 380 { break }
            Thread.sleep(forTimeInterval: 0.4)
        }
        print("INKLEAF_PDF_UI zoomPercent=\(zoomText.label)")
        XCTAssertGreaterThanOrEqual(zoomValue, 350, "应接近 400% 的高倍率（实际 \(zoomText.label)）")

        // 在高倍率下平移，CATiledLayer 重新取瓦片时不应崩溃或清空页面。
        Thread.sleep(forTimeInterval: 1.0)
        viewport.swipeLeft(velocity: .fast)
        viewport.swipeRight(velocity: .fast)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(app.descendants(matching: .any)["editor.page.1"].exists, "高倍率下 PDF 页面应保持可见")
        XCTAssertTrue(pageIndicator(app).exists, "高倍率下编辑器应保持可用")
    }
}
