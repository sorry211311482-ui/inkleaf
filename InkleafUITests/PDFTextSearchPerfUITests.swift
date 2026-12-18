import UIKit
import XCTest

/// #82 PDF 文字选择与复制、#84 搜索 PDF 文字内容、#105 200 页 PDF 性能验收。
final class PDFTextSearchPerfUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - 启动与定位

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    private func libraryCell(pageCount: Int, in app: XCUIApplication,
                             timeout: TimeInterval = 180) -> XCUIElement {
        let name = "PDF 性能测试 \(pageCount) 页"
        let cell = app.descendants(matching: .any)["library.notebook.\(name)"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: timeout),
                      "书架应出现 \(pageCount) 页 PDF 笔记本")
        return cell
    }

    private func pdfPage(_ index: Int, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["editor.pdf.page.\(index)"].firstMatch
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

    /// 在 PDF 页面上拖动选字；返回是否出现复制操作条。
    ///
    /// PDFPageRenderer 与选择层共用满幅等比变换：页面大于 PDF 原始尺寸时同样等比放大铺满。
    @discardableResult
    private func selectPDFText(in app: XCUIApplication, page: XCUIElement) -> Bool {
        let frame = page.frame
        let scale = min(frame.width / 595, frame.height / 842)
        let marginX = (frame.width - 595 * scale) / 2
        let marginY = (frame.height - 842 * scale) / 2
        func coordinate(pdfX: CGFloat, pdfTopY: CGFloat) -> XCUICoordinate {
            let x = (marginX + pdfX * scale) / max(1, frame.width)
            let y = (marginY + pdfTopY * scale) / max(1, frame.height)
            return page.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }

        // 依次尝试关键词、标题与正文行，任何一段可选文字都可以验证复制。
        let candidates: [(y: CGFloat, x0: CGFloat, x1: CGFloat)] = [
            (242, 44, 238),     // INKLEAF_PDF_PAGE_001
            (58, 44, 260),      // 标题
            (106, 44, 300),     // 正文第 1 行
            (145, 44, 300)      // 正文第 4 行
        ]
        for candidate in candidates {
            let start = coordinate(pdfX: candidate.x0, pdfTopY: candidate.y)
            let end = coordinate(pdfX: candidate.x1, pdfTopY: candidate.y)
            start.press(forDuration: 0.15, thenDragTo: end)
            if app.buttons["pdfText.copy"].waitForExistence(timeout: 2) { return true }
        }
        // 单击选词作为兜底。
        coordinate(pdfX: 130, pdfTopY: 242).tap()
        return app.buttons["pdfText.copy"].waitForExistence(timeout: 2)
    }

    /// 统计屏幕区域内接近橙色的像素数，用于确认查找高亮。
    private func orangePixelCount(in region: CGRect) -> Int {
        let image = XCUIScreen.main.screenshot().image
        guard image.size.width > 0, image.size.height > 0 else { return 0 }
        let scaleX = image.scale
        let pixelRect = CGRect(
            x: region.minX * scaleX,
            y: region.minY * scaleX,
            width: region.width * scaleX,
            height: region.height * scaleX
        ).integral.intersection(CGRect(x: 0, y: 0, width: image.size.width * scaleX,
                                       height: image.size.height * scaleX))
        guard pixelRect.width > 1, pixelRect.height > 1,
              let crop = image.cgImage?.cropping(to: pixelRect) else { return 0 }
        let width = crop.width
        let height = crop.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0 }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
        var count = 0
        for offset in stride(from: 0, to: buffer.count, by: 4) {
            let red = Int(buffer[offset])
            let green = Int(buffer[offset + 1])
            let blue = Int(buffer[offset + 2])
            // 系统橙：R 高、G 中、B 低。
            if red > 200, green > 90, green < 210, blue < 120 { count += 1 }
        }
        return count
    }

    private static func parseOpenMillis(_ value: String) -> Double {
        guard let range = value.range(of: "openMillis=") else { return .infinity }
        let number = value[range.upperBound...].prefix { $0.isNumber || $0 == "." }
        return Double(number) ?? .infinity
    }

    // MARK: - #82 拖动选字并复制

    func testPDFTextSelectionAndCopy() throws {
        let app = launch([
            "-resetLibrary", "-seedPerformancePDF", "5",
            "-settings.fingerDrawing", "NO"
        ])
        let cell = libraryCell(pageCount: 5, in: app)
        cell.tap()
        XCTAssertTrue(pdfPage(1, in: app).waitForExistence(timeout: 30))

        let tool = app.buttons["tool.pdfText"]
        XCTAssertTrue(tool.waitForExistence(timeout: 5), "工具栏应有 PDF 文字选择按钮")
        tool.tap()
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(tool.isSelected, "点击后应选中 PDF 文字选择工具")
        let layer = app.descendants(matching: .any)["pdfText.layer"].firstMatch
        XCTAssertTrue(layer.waitForExistence(timeout: 5), "PDF 文字选择层应覆盖在活跃 PDF 页上")

        let page = pdfPage(1, in: app)
        XCTAssertTrue(page.exists)
        XCTAssertTrue(selectPDFText(in: app, page: page), "在 PDF 文字上拖动应出现复制操作条")

        app.buttons["pdfText.copy"].tap()
        let toast = app.staticTexts["pdfText.copiedToast"]
        XCTAssertTrue(toast.waitForExistence(timeout: 3), "复制后应显示“已复制”提示")

        // UI 测试进程无权直接读取剪贴板，由应用进程回读后暴露在提示的 accessibilityValue 中。
        let copied = (toast.value as? String) ?? ""
        print("INKLEAF_PDF_TEXT_UI copied=\(copied)")
        XCTAssertTrue(
            copied.uppercased().contains("INKLEAF_PDF_PAGE_001"),
            "剪贴板应包含 PDF 中选中的文字，实际：\(copied)"
        )

        app.buttons["pdfText.clear"].tap()
        XCTAssertFalse(app.buttons["pdfText.copy"].exists, "清除后不应再显示复制操作条")
    }

    // 测试入口注入系统的“上一个工具”动作，经过与笔身双击相同的编辑器处理路径。
    func testPencilDoubleTapRestoresMarkerAndPDFSelectionAcrossPages() {
        let app = launch([
            "-resetLibrary", "-resetSettings", "-seedPerformancePDF", "3", "-pencilTestTrigger",
            "-settings.fingerDrawing", "NO", "-settings.scrollDirection", "horizontal"
        ])
        libraryCell(pageCount: 3, in: app).tap()
        let page = pdfPage(1, in: app)
        XCTAssertTrue(page.waitForExistence(timeout: 30))
        let pencilTap = app.buttons["editor.test.pencilDoubleTap"]
        let marker = app.buttons["tool.marker"]
        let selection = app.buttons["tool.pdfText"]
        let hud = app.descendants(matching: .any)["editor.pencilHUD"].firstMatch
        marker.tap()
        selection.tap()
        XCTAssertTrue(selectPDFText(in: app, page: page))
        pencilTap.tap()
        XCTAssertTrue(marker.waitForExistence(timeout: 5))
        XCTAssertTrue(marker.isSelected)
        XCTAssertFalse(app.buttons["pdfText.copy"].exists)
        XCTAssertEqual(hud.label, "荧光笔")

        app.scrollViews["editor.viewport"].swipeLeft()
        waitForPageIndicator("第 2 页，共 3 页", in: app)
        pencilTap.tap()
        XCTAssertTrue(selection.isSelected)
        XCTAssertEqual(hud.label, "PDF 文字选择")
        pencilTap.tap()
        XCTAssertTrue(marker.waitForExistence(timeout: 5))
        XCTAssertTrue(marker.isSelected)

        let lasso = app.buttons["tool.lasso"]
        lasso.tap()
        lasso.tap()
        app.buttons["tool.laser"].tap()
        pencilTap.tap()
        XCTAssertTrue(lasso.isSelected)
        pencilTap.tap()
        XCTAssertTrue(app.buttons["tool.laser"].isSelected)
    }

    // MARK: - #84 书架搜索 PDF 文字并跳转高亮

    func testLibrarySearchFindsPDFTextAndJumpsToHighlightedPage() throws {
        let app = launch(["-resetLibrary", "-seedPerformancePDF", "5"])
        _ = libraryCell(pageCount: 5, in: app)

        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "书架应有搜索框")
        field.tap()
        field.typeText("INKLEAF_PDF_PAGE_003")

        let result = app.descendants(matching: .any)[
            "library.search.content.PDF 性能测试 5 页.3"
        ].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 20),
                      "搜索只出现在 PDF 第 3 页的关键词应列出笔记本与页码")
        result.tap()

        waitForPageIndicator("第 3 页，共 5 页", in: app)
        XCTAssertTrue(pdfPage(3, in: app).waitForExistence(timeout: 15),
                      "应跳转到 PDF 第 3 页")

        let findField = app.textFields["find.field"]
        XCTAssertTrue(findField.waitForExistence(timeout: 10), "应自动打开查找栏")
        XCTAssertEqual(findField.value as? String, "INKLEAF_PDF_PAGE_003",
                       "查找栏应带入书架搜索词")
        let count = app.staticTexts["find.count"]
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        XCTAssertNotEqual(count.label, "0", "查找栏应显示命中")
        XCTAssertEqual(count.label, "1/1", "PDF 中唯一关键词应只有一个命中")

        // 关键词位于首页可见区域；等待滚动与高亮绘制后抽样橙色描边。
        Thread.sleep(forTimeInterval: 1.0)
        let page = pdfPage(3, in: app)
        let frame = page.frame
        let contentScale = min(frame.width / 595, frame.height / 842)
        let marginX = (frame.width - 595 * contentScale) / 2
        let marginY = (frame.height - 842 * contentScale) / 2
        let highlightRegion = CGRect(
            x: frame.minX + marginX + 34 * contentScale,
            y: frame.minY + marginY + 222 * contentScale,
            width: 240 * contentScale,
            height: 46 * contentScale
        )
        let orange = orangePixelCount(in: highlightRegion)
        print("INKLEAF_PDF_SEARCH_UI orangePixels=\(orange) region=\(highlightRegion)")
        XCTAssertGreaterThan(orange, 10, "跳转后应在 PDF 关键词上显示橙色高亮")
    }

    // MARK: - #105 200 页 PDF 冷启动与滚动性能

    func test200PagePDFColdOpenAndFastScrollWithinBudget() throws {
        // 首次启动生成并导入 200 页含矢量文字与嵌入图片的 PDF。
        var app = launch([
            "-resetLibrary", "-seedPerformancePDF", "200",
            "-perfProbe", "-settings.fingerDrawing", "NO",
            "-settings.scrollDirection", "vertical"
        ])
        _ = libraryCell(pageCount: 200, in: app, timeout: 300)
        app.terminate()

        var openSeconds: [Double] = []
        for attempt in 1...3 {
            app = launch(["-perfProbe", "-settings.fingerDrawing", "NO", "-settings.scrollDirection", "vertical"])
            let cell = libraryCell(pageCount: 200, in: app, timeout: 60)
            // 让书架完成启动后的布局与动画，避免把 XCTest 的点击前同步计入打开耗时。
            Thread.sleep(forTimeInterval: 1.5)

            let start = Date()
            cell.tap()
            let page = pdfPage(1, in: app)
            // 只等待首页出现：视口在编辑器出现时已创建，随后再单独断言其可交互，
            // 避免多次 XCUITest 元素快照把测试框架耗时计入应用打开时间。
            let pageReady = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true"),
                object: page
            )
            let ready = XCTWaiter.wait(for: [pageReady], timeout: 30)
            XCTAssertEqual(ready, .completed, "第 \(attempt) 次打开应显示 PDF 首页")
            let harnessSeconds = Date().timeIntervalSince(start)

            let viewport = app.scrollViews["editor.viewport"]
            XCTAssertTrue(viewport.waitForExistence(timeout: 10),
                          "第 \(attempt) 次打开应显示可滚动视口")
            XCTAssertTrue(viewport.isHittable, "第 \(attempt) 次打开视口应可交互")

            // 应用内从点按卡片到首页 PDF 配置完成的耗时作为验收指标；XCTest 的
            // 元素查询与点击后同步会额外增加约 1~2 秒，只作为稳定性参考。
            let timing = (page.value as? String) ?? ""
            let openMillis = Self.parseOpenMillis(timing)
            openSeconds.append(openMillis / 1_000)
            print("INKLEAF_PDF_PERF_UI openAttempt\(attempt) appMs=\(timing) "
                  + "appSeconds=\(String(format: "%.3f", openMillis / 1_000)) "
                  + "harnessSeconds=\(String(format: "%.2f", harnessSeconds))")
            XCTAssertLessThanOrEqual(openMillis, 2_000,
                                     "200 页 PDF 第 \(attempt) 次打开应不超过 2 秒，应用内实际 \(openMillis) ms")
            XCTAssertLessThan(harnessSeconds, 3.0,
                              "XCUITest 点击到首页查询不应异常变慢，实际 \(harnessSeconds) 秒")

            waitForPageIndicator("第 1 页，共 200 页", in: app)
            if attempt < 3 {
                app.terminate()
            }
        }

        // 快速连续滚动多屏，确认画布数量与内存上限。
        let viewport = app.scrollViews["editor.viewport"]
        let indicator = app.staticTexts["editor.pageIndicator"]
        for _ in 0..<20 {
            viewport.swipeUp(velocity: .fast)
        }
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertNotEqual(indicator.label, "第 1 页，共 200 页", "快速滚动应切换页面")

        let canvasCount = app.staticTexts["perf.canvasCount"]
        XCTAssertTrue(canvasCount.waitForExistence(timeout: 10))
        let canvases = Int(canvasCount.label) ?? 99
        let peak = app.staticTexts["perf.peakMemoryMB"]
        XCTAssertTrue(peak.waitForExistence(timeout: 10))
        let peakMB = Double(peak.label) ?? 9999
        let current = app.staticTexts["perf.memoryMB"]
        let currentMB = Double(current.label) ?? 9999
        print("INKLEAF_PDF_PERF_UI openTimes=\(openSeconds.map { String(format: "%.2f", $0) }) "
              + "peakMB=\(String(format: "%.1f", peakMB)) "
              + "currentMB=\(String(format: "%.1f", currentMB)) canvases=\(canvases)")

        XCTAssertLessThanOrEqual(canvases, 3, "同时挂载的画布不应超过 3 个")
        XCTAssertLessThan(peakMB, 500, "快速滚动峰值内存应不超过 500 MB，实际 \(peakMB) MB")
        XCTAssertLessThan(currentMB, 500, "滚动结束时内存应保持有界，实际 \(currentMB) MB")
        XCTAssertTrue(indicator.exists, "快速滚动后编辑器应保持可用")
    }
}
