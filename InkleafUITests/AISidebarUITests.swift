import UIKit
import XCTest

/// #134–#139 原生 AI 侧边栏端到端 UI 验收：
/// 覆盖空 Key 引导与连接测试、阅读模式 PDF 划词翻译与公式渲染、一键插为批注与生成闪卡页、以及书架设置入口与竖屏自适应。
final class AISidebarUITests: XCTestCase {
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

    private func captureIfRequested(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["INKLEAF_SCREENSHOT_DIR"], !dir.isEmpty else {
            return
        }
        let url = URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("\(name).png")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url, options: .atomic)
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

    private func assertSidebarFits(_ sidebar: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5))
        let frame = sidebar.frame
        XCTAssertGreaterThan(frame.width, 0, "AI 侧边栏应有可见宽度")
        XCTAssertLessThanOrEqual(frame.width, 541, "AI 侧边栏不应超过最大宽度")
        XCTAssertLessThanOrEqual(frame.maxX, app.frame.maxX + 1, "AI 侧边栏右边缘不应超出屏幕")

        for identifier in ["aiSidebar.close", "aiSidebar.settingsButton"] {
            let button = app.buttons[identifier]
            XCTAssertTrue(button.isHittable, "\(identifier) 应可点击")
            assertHorizontallyContained(button, in: sidebar)
        }
    }

    private func assertHorizontallyContained(_ element: XCUIElement, in sidebar: XCUIElement) {
        XCTAssertGreaterThanOrEqual(element.frame.minX, sidebar.frame.minX - 1, "\(element) 左侧不应超出 AI 侧边栏")
        XCTAssertLessThanOrEqual(element.frame.maxX, sidebar.frame.maxX + 1, "\(element) 右侧不应超出 AI 侧边栏")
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
            if app.buttons["pdfText.translate"].waitForExistence(timeout: 2) { return true }
        }
        coordinate(pdfX: 130, pdfTopY: 242).tap()
        return app.buttons["pdfText.translate"].waitForExistence(timeout: 2)
    }

    // MARK: - 1. 空 Key 引导 -> 设置表单保存 Key -> 连接测试通过

    func testAISettingsOnboardingAndConnectionTest() throws {
        let app = launch([
            "-resetLibrary", "-resetSettings",
            "-seedPerformancePDF", "3",
            "-mockAIService"
        ], orientation: .landscapeLeft)

        _ = openSeededPDF(pageCount: 3, in: app)

        let aiButton = app.buttons["editor.aiSidebar"]
        XCTAssertTrue(aiButton.waitForExistence(timeout: 5), "顶栏右侧应显示 AI 助手按钮")
        aiButton.tap()

        let sidebar = app.descendants(matching: .any)["aiSidebar.container"].firstMatch
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5), "点击后应展开原生 AI 侧边栏")

        let openSettings = app.buttons["aiSidebar.openSettings"]
        XCTAssertTrue(openSettings.waitForExistence(timeout: 5), "未配置 Key 时应展示前往配置引导")
        XCTAssertTrue(
            app.descendants(matching: .any)["aiSidebar.getGeminiKeyLink"].firstMatch.waitForExistence(timeout: 3),
            "空态引导卡应包含 Google AI Studio 获取外链"
        )
        captureIfRequested("01_ai_sidebar_onboarding")
        openSettings.tap()

        let sheet = app.descendants(matching: .any)["aiSettings.sheet"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), "应弹出 AI 设置表单")
        XCTAssertTrue(
            app.descendants(matching: .any)["aiSettings.apiKeyPortalLink"].firstMatch.waitForExistence(timeout: 3),
            "设置页顶部应包含 Google AI Studio 直达链接"
        )
        XCTAssertTrue(
            app.descendants(matching: .any)["aiSettings.usageCard"].firstMatch.waitForExistence(timeout: 3),
            "设置页应展示本机用量统计卡片"
        )
        XCTAssertTrue(
            app.buttons["aiSettings.advancedToggle"].waitForExistence(timeout: 3),
            "设置页应提供其他服务商与高级设置折叠入口"
        )
        captureIfRequested("02_ai_settings_gemini_empty")

        let keyField = app.descendants(matching: .any)["aiSettings.apiKey"].firstMatch
        XCTAssertTrue(keyField.waitForExistence(timeout: 5), "设置表单应包含 API Key 输入框")
        keyField.tap()
        keyField.typeText("AIza-test-gemini-123456")

        let testButton = app.buttons["aiSettings.testConnection"]
        XCTAssertTrue(testButton.waitForExistence(timeout: 5))
        testButton.tap()

        let successRow = app.descendants(matching: .any)["aiSettings.testResult.success"].firstMatch
        XCTAssertTrue(successRow.waitForExistence(timeout: 8), "连接测试应返回成功状态")

        let refreshButton = app.buttons["aiSettings.refreshModels"]
        XCTAssertTrue(refreshButton.waitForExistence(timeout: 5), "应提供在线拉取最新模型按钮")
        refreshButton.tap()
        let refreshFeedback = app.descendants(matching: .any)["aiSettings.refreshModelsFeedback"].firstMatch
        XCTAssertTrue(refreshFeedback.waitForExistence(timeout: 8), "拉取模型后应展示同步数量反馈")

        app.buttons["aiSettings.save"].tap()
        captureIfRequested("03_ai_settings_gemini_connected")
        app.buttons["aiSettings.done"].tap()
        XCTAssertFalse(sheet.waitForExistence(timeout: 2), "完成设置后应关闭表单")
        XCTAssertFalse(openSettings.waitForExistence(timeout: 2), "保存密钥后不应再提示未配置引导")
    }

    // MARK: - 2. 阅读模式 PDF 划词翻译 -> 流式公式渲染 -> 插为批注 & 生成闪卡页

    func testReadOnlyPDFSelectionTranslateInsertNoteAndFlashcard() throws {
        let app = launch([
            "-resetLibrary", "-resetSettings",
            "-seedPerformancePDF", "3",
            "-mockAIService", "-seedMockAIKey"
        ], orientation: .landscapeLeft)

        let page = openSeededPDF(pageCount: 3, in: app)
        Thread.sleep(forTimeInterval: 0.6)
        captureIfRequested("01_pdf_edit_three_tiers_dark")

        // 进入阅读模式：常规编辑工具应禁用，但 PDF 划词与 AI 按钮均可用
        let readOnlyButton = app.buttons["editor.readOnlyToggle"]
        XCTAssertTrue(readOnlyButton.waitForExistence(timeout: 5))
        readOnlyButton.tap()
        Thread.sleep(forTimeInterval: 0.3)

        let penButton = app.buttons["tool.inkPrimary"]
        let pdfTextButton = app.buttons["tool.pdfText"]
        XCTAssertTrue(pdfTextButton.waitForExistence(timeout: 5))
        XCTAssertFalse(penButton.isEnabled, "阅读模式下画笔应禁用")
        XCTAssertTrue(pdfTextButton.isEnabled, "阅读模式下仍应允许启用 PDF 文字选择")
        XCTAssertTrue(app.buttons["editor.aiSidebar"].isEnabled, "阅读模式下 AI 侧栏按钮应保持可用")

        pdfTextButton.tap()
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertTrue(selectPDFText(in: app, page: page), "阅读模式下划选 PDF 文字应弹出含翻译的操作条")
        XCTAssertTrue(app.buttons["pdfText.explain"].exists)
        XCTAssertTrue(app.buttons["pdfText.ask"].exists)
        captureIfRequested("02_pdf_text_selection_bar")

        // 点击「翻译」就地在纸外右侧流式出带公式回复，不强弹全高 AI 侧边栏
        app.buttons["pdfText.translate"].tap()

        let marginCard = app.descendants(matching: .any)["marginNote.card"].firstMatch
        XCTAssertTrue(marginCard.waitForExistence(timeout: 8), "点击翻译后应就地在纸外呈现流式回答")
        let sidebar = app.descendants(matching: .any)["aiSidebar.container"].firstMatch
        XCTAssertFalse(sidebar.exists, "划词翻译不应强制弹出全高 AI 侧边栏")

        let copyLatexInMargin = app.buttons["复制 LaTeX 公式"].firstMatch
        XCTAssertTrue(copyLatexInMargin.waitForExistence(timeout: 8), "纸外回答应原生渲染 LaTeX 块级公式")

        // 点「继续追问」无缝切到完整 AI 侧栏，验证旧「插为批注」已移除且公式/复制/固定页边/闪卡正常
        let continueButton = app.buttons["marginNote.locateInSidebar"].firstMatch
        XCTAssertTrue(continueButton.waitForExistence(timeout: 5), "纸外回答底部应提供「继续追问」")
        continueButton.tap()
        XCTAssertTrue(sidebar.waitForExistence(timeout: 6), "点击继续追问后应展开 AI 侧边栏")

        let pinMarginButton = app.buttons["aiMessage.pinMarginNote"].firstMatch
        XCTAssertTrue(pinMarginButton.waitForExistence(timeout: 10), "流式回复完成后应显示「固定页边」按钮")
        XCTAssertFalse(app.buttons["aiMessage.insertNote"].exists, "旧的「插为批注」按钮应已彻底移除")

        let copyLatexButton = sidebar.buttons["复制 LaTeX 公式"].firstMatch
        XCTAssertTrue(copyLatexButton.waitForExistence(timeout: 5), "侧栏应原生渲染 LaTeX 块级公式卡片并提供复制 LaTeX 按钮")
        assertSidebarFits(sidebar, in: app)
        assertHorizontallyContained(copyLatexButton, in: sidebar)
        captureIfRequested("03_pdf_ai_sidebar_dark")

        let copyButton = app.buttons["aiMessage.copy"].firstMatch
        XCTAssertTrue(copyButton.exists)

        // 一键生成闪卡页：总页数应从 3 页变为 4 页
        let insertFlashcardButton = app.buttons["aiMessage.insertFlashcard"].firstMatch
        XCTAssertTrue(insertFlashcardButton.waitForExistence(timeout: 5))
        insertFlashcardButton.tap()

        let pageIndicator = app.staticTexts["editor.pageIndicator"]
        XCTAssertTrue(pageIndicator.waitForExistence(timeout: 5))
        let pageCountIncreased = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS '共 4 页' OR label CONTAINS '/ 4'"),
            object: pageIndicator
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [pageCountIncreased], timeout: 8),
            .completed,
            "生成闪卡页后文档总页数应从 3 增至 4，实际：\(pageIndicator.label)"
        )
    }

    // MARK: - #173 欢迎卡、「+」菜单与截图确认

    func testPageActionsFromWelcomeAndComposerUseCurrentPDF() {
        let app = launch(["-resetLibrary", "-resetSettings", "-seedPerformancePDF", "2",
                          "-mockAIService", "-seedMockAIKey"])
        _ = openSeededPDF(pageCount: 2, in: app)
        app.buttons["editor.aiSidebar"].tap()
        let actions = [("summarizePage", "总结本页要点"), ("translatePage", "翻译本页内容"), ("flashcard", "生成复习闪卡")]
        for entry in ["quick", "menu"] {
            for (name, title) in actions {
                if entry == "menu" { app.buttons["aiSidebar.composer.actions"].tap() }
                let action = app.buttons["aiSidebar.\(entry).\(name)"]
                XCTAssertTrue(action.waitForExistence(timeout: 5))
                action.tap()
                XCTAssertTrue(app.buttons["aiMessage.pinMarginNote"].firstMatch.waitForExistence(timeout: 12))
                XCTAssertFalse(app.buttons["aiMessage.insertNote"].exists)
                XCTAssertTrue(app.staticTexts[title].exists)
                XCTAssertTrue(app.staticTexts["当前页 · 第 1 页"].exists)
                XCTAssertFalse(app.buttons["aiSidebar.attachmentConfirm.send"].exists)
                app.buttons["aiSidebar.sessionsMenu"].tap()
                app.buttons["aiSidebar.newConversation"].tap()
                XCTAssertTrue(app.buttons["aiSidebar.quick.summarizePage"].waitForExistence(timeout: 5))
            }
        }
    }

    func testPageAttachmentPreviewCancelAndConfirm() {
        let app = launch(["-resetLibrary", "-resetSettings", "-seedPerformancePDF", "2",
                          "-mockAIService", "-seedMockAIKey"])
        _ = openSeededPDF(pageCount: 2, in: app)
        app.buttons["editor.aiSidebar"].tap()
        let composer = app.buttons["aiSidebar.composer.actions"]
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        let send = app.buttons["aiSidebar.attachmentConfirm.send"]
        func openPreview() {
            composer.tap()
            app.buttons["aiSidebar.menu.withAttachment"].tap()
            // 系统二级菜单只向 XCUITest 暴露标题。
            app.buttons["翻译本页"].tap()
            XCTAssertTrue(send.waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["aiSidebar.attachmentConfirm.textOnly"].exists)
            XCTAssertTrue(app.staticTexts["Google Gemini"].exists)
            XCTAssertTrue(app.staticTexts["gemini-4-hydrogen"].exists)
            XCTAssertTrue(app.staticTexts["第 1 页"].firstMatch.exists)
            XCTAssertFalse(app.buttons["aiMessage.pinMarginNote"].exists)
            let preview = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            preview.name = "本页翻译发送前预览"
            preview.lifetime = .keepAlways
            add(preview)
        }
        openPreview()
        app.buttons["aiSidebar.attachmentConfirm.cancel"].tap()
        XCTAssertTrue(send.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["aiMessage.pinMarginNote"].exists)
        openPreview()
        send.tap()
        XCTAssertTrue(app.buttons["aiMessage.pinMarginNote"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["翻译本页内容"].exists)
        XCTAssertTrue(app.staticTexts["附带本页截图"].exists)
    }

    func testDockedSidebarKeepsFormulaInBoundsWhileResizing() {
        let app = launch([
            "-resetLibrary", "-resetSettings",
            "-seedPerformancePDF", "2",
            "-mockAIService", "-seedMockAIKey"
        ])
        _ = openSeededPDF(pageCount: 2, in: app)
        app.buttons["editor.aiSidebar"].tap()

        let sidebar = app.descendants(matching: .any)["aiSidebar.container"].firstMatch
        let summarize = app.buttons["aiSidebar.quick.summarizePage"]
        XCTAssertTrue(summarize.waitForExistence(timeout: 5))
        summarize.tap()

        let copyLatex = app.buttons["复制 LaTeX 公式"].firstMatch
        XCTAssertTrue(copyLatex.waitForExistence(timeout: 10), "模拟回复应包含公式卡片")
        assertSidebarFits(sidebar, in: app)
        assertHorizontallyContained(copyLatex, in: sidebar)

        let handle = app.descendants(matching: .any)["editor.aiSidebar.resizeHandle"].firstMatch
        XCTAssertTrue(handle.exists, "停靠侧边栏应提供拖拽手柄")

        func resize(by dx: CGFloat) {
            let frame = handle.frame
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(
                CGVector(dx: frame.midX - app.frame.minX, dy: frame.midY - app.frame.minY)
            )
            start.press(
                forDuration: 0.1,
                thenDragTo: start.withOffset(CGVector(dx: dx, dy: 0)),
                withVelocity: .slow,
                thenHoldForDuration: 0.15
            )
        }

        let originalWidth = sidebar.frame.width
        resize(by: -110)
        let enlargedWidth = sidebar.frame.width
        XCTAssertGreaterThan(enlargedWidth, originalWidth + 20, "向左拖动应加宽侧边栏")
        assertSidebarFits(sidebar, in: app)

        resize(by: 220)
        XCTAssertLessThan(sidebar.frame.width, enlargedWidth - 20, "向右拖动应缩窄已加宽的侧边栏")
        assertSidebarFits(sidebar, in: app)
        assertHorizontallyContained(copyLatex, in: sidebar)

        app.buttons["aiSidebar.close"].tap()
        XCTAssertFalse(sidebar.waitForExistence(timeout: 2), "缩窄后仍应能点击关闭")
    }

    // MARK: - 3. 书架设置入口与竖屏自适应收起

    func testLibrarySettingsAIEntryAndPortraitSidebarToggle() throws {
        let app = launch([
            "-resetLibrary", "-resetSettings",
            "-seedPerformancePDF", "2",
            "-mockAIService", "-seedMockAIKey"
        ], orientation: .portrait)

        let settingsButton = app.buttons["library.settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "书架应有设置按钮")
        settingsButton.tap()

        let aiSettingsEntry = app.buttons["settings.aiSettings"]
        XCTAssertTrue(aiSettingsEntry.waitForExistence(timeout: 5), "全局设置应挂载 AI 助手入口")
        aiSettingsEntry.tap()

        let aiSheet = app.descendants(matching: .any)["aiSettings.sheet"].firstMatch
        XCTAssertTrue(aiSheet.waitForExistence(timeout: 5), "应打开 AI 设置页")
        app.buttons["aiSettings.done"].tap()
        app.buttons["settings.done"].tap()

        _ = openSeededPDF(pageCount: 2, in: app)
        Thread.sleep(forTimeInterval: 0.5)
        captureIfRequested("04_pdf_portrait_fitwidth")
        let aiButton = app.buttons["editor.aiSidebar"]
        XCTAssertTrue(aiButton.waitForExistence(timeout: 5))
        aiButton.tap()

        let sidebar = app.descendants(matching: .any)["aiSidebar.container"].firstMatch
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5), "竖屏下点击顶栏按钮应展开 AI 侧边栏")

        let closeButton = app.buttons["aiSidebar.close"]
        assertSidebarFits(sidebar, in: app)
        closeButton.tap()
        XCTAssertFalse(sidebar.waitForExistence(timeout: 2), "点击关闭按钮应收起 AI 侧边栏")
    }

    // MARK: - 4. 页面主体框内直配 OpenAI API + Codex 风格对话框内嵌模型选择器

    func testInlineOpenAIAPIConfigAndCodexComposerModelPicker() throws {
        let app = launch([
            "-resetLibrary", "-resetSettings",
            "-seedPerformancePDF", "2",
            "-mockAIService"
        ], orientation: .landscapeLeft)

        _ = openSeededPDF(pageCount: 2, in: app)

        let aiButton = app.buttons["editor.aiSidebar"]
        XCTAssertTrue(aiButton.waitForExistence(timeout: 5))
        aiButton.tap()

        let sidebar = app.descendants(matching: .any)["aiSidebar.container"].firstMatch
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5))

        // 验证模型选择器位于底部 Codex 风格对话框卡片内部
        let composerCard = app.descendants(matching: .any)["aiSidebar.composerCard"].firstMatch
        let modelMenu = app.buttons["aiSidebar.modelMenu"]
        XCTAssertTrue(composerCard.waitForExistence(timeout: 5))
        XCTAssertTrue(modelMenu.waitForExistence(timeout: 5))
        XCTAssertTrue(
            composerCard.frame.insetBy(dx: -4, dy: -4).contains(CGPoint(x: modelMenu.frame.midX, y: modelMenu.frame.midY)),
            "模型选择器应内嵌在底部对话框卡片内"
        )

        // 验证顶部服务商菜单已净化：仅保留服务商切换列表，不包含用量统计与重复配置入口
        let providerMenu = app.buttons["aiSidebar.providerMenu"]
        XCTAssertTrue(providerMenu.waitForExistence(timeout: 5))
        providerMenu.tap()
        let customProviderItem = app.buttons["自定义 / Ollama"]
        XCTAssertTrue(customProviderItem.waitForExistence(timeout: 3), "点开顶部服务商菜单应展示服务商列表")
        XCTAssertFalse(app.buttons["用量统计与高级设置…"].exists, "顶部服务商菜单不应包含「用量统计与高级设置…」")
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "API…")).firstMatch.exists,
            "顶部服务商菜单不应包含重复的「配置 … API…」入口"
        )
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
        XCTAssertFalse(customProviderItem.waitForExistence(timeout: 2), "点击空白处后应收起服务商菜单")

        // 验证底部模型选择菜单已净化：仅保留模型列表与在线刷新，不包含自定义模型名与服务商重复项
        modelMenu.tap()
        let refreshModelsItem = app.buttons["从接口刷新可用模型"]
        XCTAssertTrue(refreshModelsItem.waitForExistence(timeout: 3), "点开底部模型菜单应展示「从接口刷新可用模型」")
        XCTAssertFalse(app.buttons["输入自定义模型名…"].exists, "底部模型菜单不应包含「输入自定义模型名…」")
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "切换服务商（")).firstMatch.exists,
            "底部模型菜单不应混入「切换服务商（…）」子菜单"
        )
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "API…")).firstMatch.exists,
            "底部模型菜单不应混入「配置 … API…」入口"
        )
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
        XCTAssertFalse(refreshModelsItem.waitForExistence(timeout: 2), "点击空白处后应收起模型菜单")

        // 一键切到 OpenAI 页面：未配 API 时主体框内直接展示「配置 API」主按钮
        let openAIPill = app.buttons["aiSidebar.providerPill.openAI"]
        XCTAssertTrue(openAIPill.waitForExistence(timeout: 5))
        openAIPill.tap()

        let configureBtn = app.buttons["aiSidebar.configureAPIButton"]
        XCTAssertTrue(configureBtn.waitForExistence(timeout: 5), "进入未配置 API 的 OpenAI 页面时，主体框应直接显示配置 API 按钮")
        XCTAssertTrue(app.staticTexts["尚未配置 OpenAI API"].exists)

        // 点击「配置 API」直接在页面主体框原地展开 API Key 与 Base URL 表单
        configureBtn.tap()
        let inlineCard = app.descendants(matching: .any)["aiSidebar.inlineAPICard"].firstMatch
        XCTAssertTrue(inlineCard.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(inlineCard.frame.minX, sidebar.frame.minX - 1, "内嵌 API 配置卡左侧不应被裁切出侧边栏")
        XCTAssertLessThanOrEqual(inlineCard.frame.maxX, sidebar.frame.maxX + 1, "内嵌 API 配置卡右侧不应超出侧边栏")
        XCTAssertTrue(app.textFields["aiSidebar.inlineBaseURL"].exists)

        let inlineKeyField = app.descendants(matching: .any)["aiSidebar.inlineAPIKey"].firstMatch
        XCTAssertTrue(inlineKeyField.waitForExistence(timeout: 5))
        inlineKeyField.tap()
        inlineKeyField.typeText("sk-test-openai-inline")

        app.buttons["aiSidebar.inlineTestConnection"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["aiSidebar.inlineTestResult.success"].firstMatch.waitForExistence(timeout: 8),
            "页面内嵌连接测试应成功"
        )

        app.buttons["aiSidebar.inlineSaveAPI"].tap()
        XCTAssertFalse(configureBtn.waitForExistence(timeout: 2), "保存后应收起配置卡并进入可提问状态")
        XCTAssertTrue(app.buttons["aiSidebar.quick.summarizePage"].waitForExistence(timeout: 3))
    }
}
