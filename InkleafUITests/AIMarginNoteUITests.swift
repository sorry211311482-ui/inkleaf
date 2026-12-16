import UIKit
import XCTest

/// #178 AI 页边锚点批注端到端 UI 验收：
/// 覆盖划词解释 -> AI 侧栏一键固定页边 -> 展开/折叠切换 -> 行内编辑 -> 在侧栏定位 -> 重启持久化 -> 删除。
final class AIMarginNoteUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ arguments: [String], orientation: UIDeviceOrientation = .landscapeLeft) -> XCUIApplication {
        XCUIDevice.shared.orientation = orientation
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    private func openSeededPDF(pageCount: Int, in app: XCUIApplication) -> XCUIElement {
        let name = "PDF 性能测试 \(pageCount) 页"
        let cell = app.descendants(matching: .any)["library.notebook.\(name)"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 30), "书架应出现 \(pageCount) 页 PDF 笔记本")
        cell.tap()
        let page = app.descendants(matching: .any)["editor.pdf.page.1"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20), "应打开 PDF 第 1 页")
        return page
    }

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

        let candidates: [(y: CGFloat, x0: CGFloat, x1: CGFloat)] = [
            (242, 44, 238),
            (58, 44, 260),
            (106, 44, 300),
            (145, 44, 300)
        ]
        for candidate in candidates {
            let start = coordinate(pdfX: candidate.x0, pdfTopY: candidate.y)
            let end = coordinate(pdfX: candidate.x1, pdfTopY: candidate.y)
            start.press(forDuration: 0.15, thenDragTo: end)
            if app.buttons["pdfText.explain"].waitForExistence(timeout: 2) { return true }
        }
        coordinate(pdfX: 130, pdfTopY: 242).tap()
        return app.buttons["pdfText.explain"].waitForExistence(timeout: 2)
    }

    private func firstMarginNotePill(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'marginNote.pill.'")).firstMatch
    }

    func testPinMarginNoteCollapseExpandEditLocatePersistAndDelete() throws {
        var app = launch([
            "-resetLibrary", "-resetSettings",
            "-seedPerformancePDF", "3",
            "-mockAIService", "-seedMockAIKey"
        ], orientation: .landscapeLeft)

        let page = openSeededPDF(pageCount: 3, in: app)
        Thread.sleep(forTimeInterval: 0.5)

        // 1. 划词并触发 AI 解释
        let pdfTextButton = app.buttons["tool.pdfText"]
        XCTAssertTrue(pdfTextButton.waitForExistence(timeout: 5))
        pdfTextButton.tap()
        Thread.sleep(forTimeInterval: 0.3)

        XCTAssertTrue(selectPDFText(in: app, page: page), "应成功划选 PDF 文本并弹出浮条")
        app.buttons["pdfText.explain"].tap()

        let sidebar = app.descendants(matching: .any)["aiSidebar.container"].firstMatch
        XCTAssertTrue(sidebar.waitForExistence(timeout: 6), "点击解释后应展开 AI 侧边栏")

        let pinButton = app.buttons["aiMessage.pinMarginNote"].firstMatch
        XCTAssertTrue(pinButton.waitForExistence(timeout: 10), "AI 回复底部应出现「固定页边」按钮")

        // 2. 点击「固定页边」-> 卡片展开且页边胶囊出现
        pinButton.tap()

        let card = app.descendants(matching: .any)["marginNote.card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 6), "固定页边后应立即展开页边批注卡片")

        let pill = firstMarginNotePill(in: app)
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "页面边缘应出现折叠态页边胶囊锚点")

        // 3. 折叠与重新展开
        let collapseButton = app.buttons["marginNote.collapse"].firstMatch
        XCTAssertTrue(collapseButton.waitForExistence(timeout: 4))
        collapseButton.tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 4), "点击折叠后批注卡片应收起")
        XCTAssertTrue(pill.exists, "折叠后页边胶囊锚点应继续保留")

        pill.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5), "再次点击页边胶囊应重新展开卡片")

        // 4. 行内编辑并保存
        let editButton = app.buttons["marginNote.edit"].firstMatch
        XCTAssertTrue(editButton.waitForExistence(timeout: 4))
        editButton.tap()

        let editor = app.textViews["marginNote.editor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 4), "点击编辑后应切换为文本编辑器")
        editor.tap()
        editor.typeText("\n已补充自定义笔记")

        let saveButton = app.buttons["marginNote.saveEdit"].firstMatch
        XCTAssertTrue(saveButton.waitForExistence(timeout: 4))
        saveButton.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["marginNote.body"].firstMatch.waitForExistence(timeout: 4),
            "保存编辑后应切回 Markdown 阅读态"
        )

        // 5. 关闭侧栏 -> 通过页边卡片「在侧栏定位」回跳打开侧栏
        let closeSidebar = app.buttons["aiSidebar.close"].firstMatch
        if closeSidebar.exists {
            closeSidebar.tap()
            XCTAssertTrue(sidebar.waitForNonExistence(timeout: 4))
        }

        let locateButton = app.buttons["marginNote.locateInSidebar"].firstMatch
        XCTAssertTrue(locateButton.waitForExistence(timeout: 4), "关联 AI 回复的批注应提供「在侧栏定位」按钮")
        locateButton.tap()
        XCTAssertTrue(sidebar.waitForExistence(timeout: 6), "点击在侧栏定位后应自动打开 AI 侧边栏")

        // 等待防抖写盘落盘
        Thread.sleep(forTimeInterval: 1.5)

        // 6. 重启应用（不重置书架）验证持久化
        app.terminate()
        app = launch(["-mockAIService", "-seedMockAIKey"], orientation: .landscapeLeft)
        _ = openSeededPDF(pageCount: 3, in: app)
        Thread.sleep(forTimeInterval: 0.6)

        let persistedPill = firstMarginNotePill(in: app)
        XCTAssertTrue(persistedPill.waitForExistence(timeout: 8), "重开笔记后已固定的页边批注胶囊应完整保留")
        persistedPill.tap()

        let persistedCard = app.descendants(matching: .any)["marginNote.card"].firstMatch
        XCTAssertTrue(persistedCard.waitForExistence(timeout: 5), "重开后点击页边胶囊应能正常展开批注卡片")

        // 7. 删除页边批注
        let deleteButton = app.buttons["marginNote.delete"].firstMatch
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 4))
        deleteButton.tap()
        XCTAssertTrue(persistedCard.waitForNonExistence(timeout: 4), "删除后卡片应消失")
        XCTAssertTrue(persistedPill.waitForNonExistence(timeout: 4), "删除后页边胶囊应消失")
    }
}
