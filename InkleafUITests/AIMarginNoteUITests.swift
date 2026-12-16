import UIKit
import XCTest

/// #181 Rime 风格纸外页边 AI 问答端到端 UI 验收：
/// 覆盖划词就地解释（不强弹侧栏）-> 纸外无框流式公式回答 -> 保留批注 -> 收起纸外微锚点 -> 展开/编辑 -> 继续追问 -> 重启持久化 -> 删除。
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

    private func captureIfRequested(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["INKLEAF_SCREENSHOT_DIR"], !dir.isEmpty else {
            return
        }
        let url = URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("\(name).png")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url, options: .atomic)
    }

    func testPinMarginNoteCollapseExpandEditLocatePersistAndDelete() throws {
        var app = launch([
            "-resetLibrary", "-resetSettings",
            "-seedPerformancePDF", "3",
            "-mockAIService", "-seedMockAIKey"
        ], orientation: .landscapeLeft)

        let page = openSeededPDF(pageCount: 3, in: app)
        Thread.sleep(forTimeInterval: 0.5)

        // 1. 划词并触发 AI 解释 -> 就地在纸外右侧流式出答案，不强弹全高聊天侧栏
        let pdfTextButton = app.buttons["tool.pdfText"]
        XCTAssertTrue(pdfTextButton.waitForExistence(timeout: 5))
        pdfTextButton.tap()
        Thread.sleep(forTimeInterval: 0.3)

        XCTAssertTrue(selectPDFText(in: app, page: page), "应成功划选 PDF 文本并弹出浮条")
        app.buttons["pdfText.explain"].tap()

        let card = app.descendants(matching: .any)["marginNote.card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8), "点击解释后应就地在纸外展开无框回答")

        let sidebar = app.descendants(matching: .any)["aiSidebar.container"].firstMatch
        XCTAssertFalse(sidebar.exists, "划词解释不应强弹全高 AI 侧边栏")

        let body = app.descendants(matching: .any)["marginNote.body"].firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 8), "纸外回答应完整渲染 Markdown 与公式内容")

        // 2. 点击「保留批注」将本次回答落盘为页边批注
        let saveToggle = app.buttons["marginNote.saveToggle"].firstMatch
        XCTAssertTrue(saveToggle.waitForExistence(timeout: 6), "纸外回答底部应显示「保留批注」动作")
        saveToggle.tap()
        Thread.sleep(forTimeInterval: 0.6)
        captureIfRequested("rime_external_margin_answer_landscape")

        // 3. 关闭收起 -> 卡片消失，白纸外缘出现轻巧微锚点
        let collapseButton = app.buttons["marginNote.collapse"].firstMatch
        XCTAssertTrue(collapseButton.waitForExistence(timeout: 4))
        collapseButton.tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 4), "点击关闭后纸外回答应收起")

        let pill = firstMarginNotePill(in: app)
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "收起后白纸右边缘外侧应保留微锚点胶囊")
        Thread.sleep(forTimeInterval: 0.4)
        captureIfRequested("rime_external_margin_collapsed_anchor_landscape")

        // 4. 点击微锚点重新展开
        pill.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5), "点击纸外微锚点应平滑重新展开批注")

        // 5. 行内编辑并保存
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
        XCTAssertTrue(body.waitForExistence(timeout: 4), "保存编辑后应切回 Markdown 阅读态")

        // 6. 点击「继续追问」无缝打开 AI 侧边栏并聚焦本次对话
        let locateButton = app.buttons["marginNote.locateInSidebar"].firstMatch
        XCTAssertTrue(locateButton.waitForExistence(timeout: 4), "纸外回答应提供「继续追问」按钮")
        locateButton.tap()
        XCTAssertTrue(sidebar.waitForExistence(timeout: 6), "点击继续追问后应自动打开 AI 侧边栏")
        XCTAssertFalse(app.buttons["aiMessage.insertNote"].exists, "旧糊屏「插为批注」按钮应已移除")

        // 等待防抖写盘落盘
        Thread.sleep(forTimeInterval: 1.5)

        // 7. 重启应用（不重置书架）验证持久化
        app.terminate()
        app = launch(["-mockAIService", "-seedMockAIKey"], orientation: .landscapeLeft)
        _ = openSeededPDF(pageCount: 3, in: app)
        Thread.sleep(forTimeInterval: 0.6)

        let persistedPill = firstMarginNotePill(in: app)
        XCTAssertTrue(persistedPill.waitForExistence(timeout: 8), "重开笔记后已保留的纸外微锚点应完整保留")
        persistedPill.tap()

        let persistedCard = app.descendants(matching: .any)["marginNote.card"].firstMatch
        XCTAssertTrue(persistedCard.waitForExistence(timeout: 5), "重开后点击微锚点应能正常展开纸外批注")

        // 8. 删除页边批注
        let deleteButton = app.buttons["marginNote.delete"].firstMatch
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 4))
        deleteButton.tap()
        XCTAssertTrue(persistedCard.waitForNonExistence(timeout: 4), "删除后纸外回答应消失")
        XCTAssertTrue(persistedPill.waitForNonExistence(timeout: 4), "删除后微锚点应消失")
    }
}
