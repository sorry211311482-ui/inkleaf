import UIKit
import XCTest

/// #184 高对比磨砂可拖动多开浮卡 UI 边界验收：
/// 1. 4 -> 5 张打开、唯一身份、级联错位、第 6 张超限提示与保持原 5 张、收起后再开、重叠切卡胶囊；
/// 2. 连续拖动 A -> B -> A、四边视口钳制、置顶切换与他卡位置不动；
/// 3. 单卡编辑 / 收起 / 删除隔离，以及 90° 旋转后视口钳制与拖动条可达。
final class FloatingMarginCardUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    private func launchSeeded(orientation: UIDeviceOrientation = .landscapeLeft) -> (XCUIApplication, XCUIElement, [String]) {
        XCUIDevice.shared.orientation = orientation
        let app = XCUIApplication()
        app.launchArguments = ["-resetLibrary", "-resetSettings", "-seedMarginNotes", "6"]
        app.launch()

        let all = app.descendants(matching: .any)
        let cell = all["library.notebook.PDF 性能测试 3 页"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 25), "书架应出现种子 PDF 笔记本")
        cell.tap()

        let page = all["editor.pdf.page.1"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20), "应打开 PDF 第 1 页")

        let markers = all.matching(NSPredicate(format: "identifier BEGINSWITH 'marginNote.underline.'"))
        XCTAssertTrue(markers.firstMatch.waitForExistence(timeout: 10), "应渲染 6 条种子批注蓝色虚线")
        let sortedIDs = markers.allElementsBoundByIndex
            .sorted { $0.frame.midY < $1.frame.midY }
            .map(\.identifier)
        XCTAssertEqual(sortedIDs.count, 6, "种子 PDF 首页应有 6 条蓝色虚线下划线")

        let pdfTextButton = app.buttons["tool.pdfText"]
        XCTAssertTrue(pdfTextButton.waitForExistence(timeout: 5), "应找到 PDF 文本选择工具按钮")
        pdfTextButton.tap()
        Thread.sleep(forTimeInterval: 0.2)

        return (app, page, sortedIDs)
    }

    private func openWindowIDs(in app: XCUIApplication) -> [String] {
        let windows = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'marginNote.window.'"))
            .allElementsBoundByIndex
        return windows.map { $0.identifier.replacingOccurrences(of: "marginNote.window.", with: "") }
    }

    private func windowElement(cardID: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["marginNote.window.\(cardID)"].firstMatch
    }

    private func dragHandle(cardID: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["marginNote.drag.\(cardID)"].firstMatch
    }

    private func drag(_ element: XCUIElement, to destination: XCUICoordinate) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: destination)
    }

    private func captureIfRequested(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["INKLEAF_SCREENSHOT_DIR"], !dir.isEmpty else {
            return
        }
        let url = URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("\(name).png")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url, options: .atomic)
    }

    private func assertFrameWithinScreen(_ frame: CGRect, app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let screen = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(frame.minX, screen.minX - 2, "卡片左边界越出视口", file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.minY, screen.minY - 2, "卡片上边界越出视口", file: file, line: line)
        XCTAssertLessThanOrEqual(frame.maxX, screen.maxX + 2, "卡片右边界越出视口", file: file, line: line)
        XCTAssertLessThanOrEqual(frame.maxY, screen.maxY + 2, "卡片下边界越出视口", file: file, line: line)
    }

    // MARK: - 1. 多开容量上限、级联错位、超限提示、收起再开与重叠切卡胶囊

    func testMultiCardCapacityLimitCascadeAndSwitcher() throws {
        let (app, _, underlines) = launchSeeded(orientation: .landscapeLeft)
        let all = app.descendants(matching: .any)

        // 依次打开前 4 张
        var seenIDs = Set<String>()
        for i in 0..<4 {
            all[underlines[i]].firstMatch.tap()
            let ids = openWindowIDs(in: app)
            XCTAssertEqual(ids.count, i + 1, "打开第 \(i + 1) 张后应有 \(i + 1) 张浮卡")
            seenIDs = Set(ids)
            XCTAssertEqual(seenIDs.count, i + 1, "每张浮卡必须拥有唯一 cardID")
        }

        // 核对初始级联错位且拖动条可达
        let fourFrames = seenIDs.map { windowElement(cardID: $0, in: app).frame }
        let distinctOrigins = Set(fourFrames.map { "\(Int($0.minX.rounded())),\(Int($0.minY.rounded()))" })
        XCTAssertGreaterThanOrEqual(distinctOrigins.count, 3, "多开卡片应级联错位，避免完全叠死在同一原点")
        for id in seenIDs {
            XCTAssertTrue(dragHandle(cardID: id, in: app).exists, "每张卡片顶部拖动条应存在")
        }

        // 打开第 5 张
        all[underlines[4]].firstMatch.tap()
        let fiveIDs = openWindowIDs(in: app)
        XCTAssertEqual(fiveIDs.count, 5, "同页应支持展开 5 张批注卡")
        XCTAssertEqual(Set(fiveIDs).count, 5, "5 张卡应各自具有唯一身份")

        // 点第 6 张 -> 出现超限提示且原有 5 张保持不变
        all[underlines[5]].firstMatch.tap()
        let notice = all["marginNote.capacityNotice"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 3), "尝试打开第 6 张时应弹出柔和超限提示")
        XCTAssertEqual(Set(openWindowIDs(in: app)), Set(fiveIDs), "超限后原有 5 张卡片身份与数量应完全不变")

        // 验证多开切换胶囊：展开列表并一键置顶其中一张
        let switcherToggle = app.buttons["marginNote.switcher.toggle"].firstMatch
        XCTAssertTrue(switcherToggle.waitForExistence(timeout: 4), "同页多开时应显示轻量化已开批注切换胶囊")
        switcherToggle.tap()
        let switcherMenu = all["marginNote.switcher.menu"].firstMatch
        XCTAssertTrue(switcherMenu.waitForExistence(timeout: 3), "点击切换胶囊应展开当前页已开批注列表")
        Thread.sleep(forTimeInterval: 0.3)
        captureIfRequested("multi_card_5_cascade_switcher")

        let firstID = fiveIDs[0]
        let firstSwitcherItem = app.buttons["marginNote.switcher.item.\(firstID)"].firstMatch
        XCTAssertTrue(firstSwitcherItem.waitForExistence(timeout: 2), "切换菜单中应包含每张已开批注条目")
        firstSwitcherItem.tap()
        XCTAssertTrue(switcherMenu.waitForNonExistence(timeout: 3), "选择切卡条目后菜单应自动收起")

        // 收起第 1 张（现在在最前）后再点第 6 张 -> 应成功打开
        let collapseButton = windowElement(cardID: firstID, in: app).buttons["marginNote.collapse"].firstMatch
        XCTAssertTrue(collapseButton.waitForExistence(timeout: 3))
        collapseButton.tap()
        XCTAssertEqual(openWindowIDs(in: app).count, 4, "收起 1 张后应剩余 4 张")

        all[underlines[5]].firstMatch.tap()
        XCTAssertEqual(openWindowIDs(in: app).count, 5, "收起 1 张后应可继续打开第 6 张")
    }

    // MARK: - 2. 连续拖动 A -> B -> A、四边视口钳制、置顶切换与他卡位置不动

    func testSequentialDragClampAndRaiseIsolation() throws {
        let (app, page, underlines) = launchSeeded(orientation: .landscapeLeft)
        let all = app.descendants(matching: .any)

        // 打开卡片 A 并拖到白纸正文上方（验证高对比度与拖动）
        all[underlines[0]].firstMatch.tap()
        guard let cardAID = openWindowIDs(in: app).first else {
            return XCTFail("应打开卡片 A")
        }
        let windowA = windowElement(cardID: cardAID, in: app)
        let dragA = dragHandle(cardID: cardAID, in: app)
        XCTAssertTrue(dragA.waitForExistence(timeout: 4))

        let initialFrameA = windowA.frame
        let paperCenter = page.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.36))
        drag(dragA, to: paperCenter)
        Thread.sleep(forTimeInterval: 0.4)

        let movedFrameA = windowA.frame
        XCTAssertGreaterThan(
            hypot(movedFrameA.minX - initialFrameA.minX, movedFrameA.minY - initialFrameA.minY),
            40,
            "拖动卡片 A 顶部拖动条后卡片位置应明显移动"
        )
        assertFrameWithinScreen(movedFrameA, app: app)
        captureIfRequested("single_card_over_white_paper")

        // 打开卡片 B，将 B 拖向右下角边缘 -> 验证钳制且 A 位置不动
        all[underlines[1]].firstMatch.tap()
        let idsAfterB = openWindowIDs(in: app)
        guard let cardBID = idsAfterB.first(where: { $0 != cardAID }) else {
            return XCTFail("应打开卡片 B")
        }
        let windowB = windowElement(cardID: cardBID, in: app)
        let dragB = dragHandle(cardID: cardBID, in: app)
        XCTAssertTrue(dragB.waitForExistence(timeout: 4))

        let frameABeforeDragB = windowA.frame
        let bottomRightEdge = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.98))
        drag(dragB, to: bottomRightEdge)
        Thread.sleep(forTimeInterval: 0.3)

        let clampedFrameB = windowB.frame
        assertFrameWithinScreen(clampedFrameB, app: app)
        XCTAssertEqual(windowA.frame.minX, frameABeforeDragB.minX, accuracy: 2.0, "拖动 B 时 A 的横坐标不应改变")
        XCTAssertEqual(windowA.frame.minY, frameABeforeDragB.minY, accuracy: 2.0, "拖动 B 时 A 的纵坐标不应改变")

        // 再拖卡片 A 到左上边缘 -> 验证 A -> B -> A 连续拖动、钳制且 B 位置不动
        let frameBBeforeDragA2 = windowB.frame
        let topLeftEdge = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.05))
        drag(dragA, to: topLeftEdge)
        Thread.sleep(forTimeInterval: 0.3)

        let clampedFrameA2 = windowA.frame
        assertFrameWithinScreen(clampedFrameA2, app: app)
        XCTAssertEqual(windowB.frame.minX, frameBBeforeDragA2.minX, accuracy: 2.0, "再次拖动 A 时 B 的横坐标不应改变")
        XCTAssertEqual(windowB.frame.minY, frameBBeforeDragA2.minY, accuracy: 2.0, "再次拖动 A 时 B 的纵坐标不应改变")
    }

    // MARK: - 3. 单卡编辑 / 收起 / 删除隔离与旋转 90° 视口钳制

    func testCardEditDeleteCollapseIsolationAndRotationClamp() throws {
        let (app, _, underlines) = launchSeeded(orientation: .landscapeLeft)
        let all = app.descendants(matching: .any)

        // 打开 A 并拖到左侧，再打开 B（右侧），确保两卡分离无遮挡
        all[underlines[0]].firstMatch.tap()
        guard let cardAID = openWindowIDs(in: app).first else {
            return XCTFail("应打开卡片 A")
        }
        let windowA = windowElement(cardID: cardAID, in: app)
        let dragA = dragHandle(cardID: cardAID, in: app)
        XCTAssertTrue(dragA.waitForExistence(timeout: 4))
        let leftTarget = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.35))
        drag(dragA, to: leftTarget)
        Thread.sleep(forTimeInterval: 0.3)

        all[underlines[1]].firstMatch.tap()
        guard let cardBID = openWindowIDs(in: app).first(where: { $0 != cardAID }) else {
            return XCTFail("应打开卡片 B")
        }
        let windowB = windowElement(cardID: cardBID, in: app)
        XCTAssertTrue(windowB.waitForExistence(timeout: 4))

        let savedFrameA = windowA.frame

        // 编辑 B 并保存 -> A 位置与阅读态不受影响
        let editB = windowB.buttons["marginNote.edit"].firstMatch
        XCTAssertTrue(editB.waitForExistence(timeout: 3))
        editB.tap()

        let editorB = windowB.textViews["marginNote.editor"].firstMatch
        XCTAssertTrue(editorB.waitForExistence(timeout: 4), "卡片 B 应进入编辑态")
        XCTAssertTrue(windowA.descendants(matching: .any)["marginNote.body"].firstMatch.exists, "编辑 B 时卡片 A 应保持阅读态")

        editorB.tap()
        editorB.typeText("\n隔离测试补充")
        let saveB = windowB.buttons["marginNote.saveEdit"].firstMatch
        XCTAssertTrue(saveB.waitForExistence(timeout: 3))
        saveB.tap()
        XCTAssertTrue(windowB.descendants(matching: .any)["marginNote.body"].firstMatch.waitForExistence(timeout: 4))

        XCTAssertEqual(windowA.frame.minX, savedFrameA.minX, accuracy: 2.0, "编辑 B 后卡片 A 位置不应偏移")
        XCTAssertEqual(windowA.frame.minY, savedFrameA.minY, accuracy: 2.0, "编辑 B 后卡片 A 位置不应偏移")

        // 收起 B -> A 保持存在且位置不变
        let collapseB = windowB.buttons["marginNote.collapse"].firstMatch
        XCTAssertTrue(collapseB.waitForExistence(timeout: 3))
        collapseB.tap()
        XCTAssertTrue(windowB.waitForNonExistence(timeout: 4), "收起 B 后 B 应消失")
        XCTAssertTrue(windowA.exists, "收起 B 后 A 应仍存在")
        XCTAssertEqual(windowA.frame.minX, savedFrameA.minX, accuracy: 2.0)

        // 重开 B 并删除 B -> 下划线减少为 5，A 保持不受影响
        all[underlines[1]].firstMatch.tap()
        guard let cardB2ID = openWindowIDs(in: app).first(where: { $0 != cardAID }) else {
            return XCTFail("应重新打开卡片 B")
        }
        let windowB2 = windowElement(cardID: cardB2ID, in: app)
        let deleteB = windowB2.buttons["marginNote.delete"].firstMatch
        XCTAssertTrue(deleteB.waitForExistence(timeout: 4))
        deleteB.tap()
        XCTAssertTrue(windowB2.waitForNonExistence(timeout: 4), "删除 B 后 B 应消失")
        XCTAssertTrue(windowA.exists, "删除 B 后 A 应保持打开")

        let remainingUnderlines = all.matching(NSPredicate(format: "identifier BEGINSWITH 'marginNote.underline.'"))
        XCTAssertEqual(remainingUnderlines.count, 5, "删除 B 后首页蓝色虚线应从 6 条减为 5 条")

        // 旋转 90° 到竖屏 -> 验证 A 依然钳制在视口内且拖动条可达
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(windowA.exists, "旋转 90° 后卡片 A 应保持打开")
        assertFrameWithinScreen(windowA.frame, app: app)
        XCTAssertTrue(dragA.exists && dragA.isHittable, "旋转 90° 后卡片 A 顶部拖动条应仍可达")
    }
}
