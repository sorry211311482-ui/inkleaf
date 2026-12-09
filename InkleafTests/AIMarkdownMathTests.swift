import XCTest
import SwiftUI
@testable import Inkleaf

/// #137 / #136 原生 Markdown + LaTeX 解析器、公式排版器与原生 AI 视图单测。
final class AIMarkdownMathTests: XCTestCase {

    // MARK: - 块级结构解析

    func testParsesHeadingsLevelsOneThroughFour() {
        let md = """
        # 一级标题
        ## 二级标题
        ### 三级 **加粗**
        #### 四级 `$x^2$`
        """

        let blocks = AIMarkdownMathParser.parse(md)
        XCTAssertEqual(blocks.count, 4)

        guard case .heading(let l1, let i1) = blocks[0],
              case .heading(let l2, _) = blocks[1],
              case .heading(let l3, let i3) = blocks[2],
              case .heading(let l4, let i4) = blocks[3]
        else {
            return XCTFail("应解析出 4 个标题块，实际：\(blocks)")
        }

        XCTAssertEqual(l1, 1)
        XCTAssertEqual(i1, [.text("一级标题")])
        XCTAssertEqual(l2, 2)
        XCTAssertEqual(l3, 3)
        XCTAssertEqual(i3, [.text("三级 "), .bold([.text("加粗")])])
        XCTAssertEqual(l4, 4)
        XCTAssertEqual(i4, [.text("四级 "), .code("$x^2$")])
    }

    func testParsesUnorderedAndOrderedLists() {
        let md = """
        - 第一项 **重点**
        * 第二项 `code`
        + 第三项

        1. 步骤一
        2. 步骤二 $x^2$
        """

        let blocks = AIMarkdownMathParser.parse(md)
        XCTAssertEqual(blocks.count, 2)

        guard case .unorderedList(let uItems) = blocks[0],
              case .orderedList(let oItems) = blocks[1]
        else {
            return XCTFail("应解析出无序与有序列表，实际：\(blocks)")
        }

        XCTAssertEqual(uItems.count, 3)
        XCTAssertEqual(uItems[0].inlines, [.text("第一项 "), .bold([.text("重点")])])
        XCTAssertEqual(uItems[1].inlines, [.text("第二项 "), .code("code")])
        XCTAssertEqual(oItems.count, 2)
        XCTAssertEqual(oItems[0].ordinal, 1)
        XCTAssertEqual(oItems[1].ordinal, 2)
        XCTAssertEqual(oItems[1].inlines, [.text("步骤二 "), .inlineMath("x^2")])
    }

    func testParsesBlockquoteAndCodeBlock() {
        let md = """
        > 引用第一行
        > 包含 *斜体* 与公式 \\(a + b\\)

        ```swift
        let answer = 42
        print(answer)
        ```
        """

        let blocks = AIMarkdownMathParser.parse(md)
        XCTAssertEqual(blocks.count, 2)

        guard case .blockquote(let quotedBlocks) = blocks[0] else {
            return XCTFail("首块应为引用块：\(blocks[0])")
        }
        XCTAssertFalse(quotedBlocks.isEmpty)

        guard case .codeBlock(let language, let code) = blocks[1] else {
            return XCTFail("第二块应为代码块：\(blocks[1])")
        }
        XCTAssertEqual(language, "swift")
        XCTAssertEqual(code, "let answer = 42\nprint(answer)")
    }

    func testParsesUnclosedCodeBlockSafelyDuringStreaming() {
        let streaming = """
        ```python
        def fib(n):
            return n
        """

        let blocks = AIMarkdownMathParser.parse(streaming)
        XCTAssertEqual(blocks.count, 1)
        guard case .codeBlock(let lang, let code) = blocks[0] else {
            return XCTFail("流式未闭合代码块应安全解析为 codeBlock：\(blocks)")
        }
        XCTAssertEqual(lang, "python")
        XCTAssertTrue(code.contains("def fib(n):"))
    }

    func testParsesMarkdownTableWithAlignmentsAndInlineMath() {
        let md = """
        | 变量 | 含义 | 公式 |
        | :--- | :---: | ---: |
        | $Q$ | 查询矩阵 | $QK^T$ |
        | $d_k$ | 维度 | \\(\\sqrt{d_k}\\) |
        """

        let blocks = AIMarkdownMathParser.parse(md)
        XCTAssertEqual(blocks.count, 1)

        guard case .table(let headers, let alignments, let rows) = blocks[0] else {
            return XCTFail("应解析出表格块，实际：\(blocks)")
        }

        XCTAssertEqual(headers.count, 3)
        XCTAssertEqual(alignments, [.leading, .center, .trailing])
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0][0], [.inlineMath("Q")])
        XCTAssertEqual(rows[0][2], [.inlineMath("QK^T")])
        XCTAssertEqual(rows[1][2], [.inlineMath("\\sqrt{d_k}")])
    }

    // MARK: - 行内格式与金额防误判

    func testParsesRichInlineFormattingWithoutBreakingSnakeCase() {
        let inlines = AIMarkdownMathParser.parseInlines(
            "使用 **粗体**、*斜体*、***粗斜体***、~~删除线~~、`foo_bar`、变量 my_var_name 与 [文档](https://example.com)"
        )

        XCTAssertTrue(inlines.contains(.bold([.text("粗体")])))
        XCTAssertTrue(inlines.contains(.italic([.text("斜体")])))
        XCTAssertTrue(inlines.contains(.boldItalic([.text("粗斜体")])))
        XCTAssertTrue(inlines.contains(.strikethrough([.text("删除线")])))
        XCTAssertTrue(inlines.contains(.code("foo_bar")))
        XCTAssertTrue(inlines.contains(.link(label: "文档", url: "https://example.com")))

        let plainText = inlines.compactMap { inline -> String? in
            if case .text(let s) = inline { return s }
            return nil
        }.joined()
        XCTAssertTrue(plainText.contains("my_var_name"), "下划线变量名不应被误判为斜体")
    }

    func testInlineMathDelimitersDollarAndParentheses() {
        let inlines = AIMarkdownMathParser.parseInlines("设 $x^2 + y^2 = r^2$，则 \\(\\alpha + \\beta = \\pi\\)。")
        let mathItems = inlines.compactMap { inline -> String? in
            if case .inlineMath(let latex) = inline { return latex }
            return nil
        }

        XCTAssertEqual(mathItems, ["x^2 + y^2 = r^2", "\\alpha + \\beta = \\pi"])
    }

    func testCurrencyAmountsAreNotMisclassifiedAsInlineMath() {
        let currencyCases = [
            "这本书售价 $20。",
            "价格从 $20 涨到 $30，涨幅不小。",
            "区间为 $5.5-$10.5 或 $5.5/$10.5。",
            "Between $5.50 and $12.99, we save $7.49.",
            "售价$20元，优惠$5元。",
            "转义金额 \\$100 和 \\$200。"
        ]

        for sample in currencyCases {
            let inlines = AIMarkdownMathParser.parseInlines(sample)
            let hasMath = inlines.contains {
                if case .inlineMath = $0 { return true }
                return false
            }
            XCTAssertFalse(hasMath, "金额文本不应被误判为行内公式：\(sample) -> \(inlines)")
        }
    }

    func testMixedCurrencyAndRealInlineMathInSameSentence() {
        let case1 = AIMarkdownMathParser.parseInlines("It costs $20 when $x > 0$.")
        XCTAssertEqual(case1, [.text("It costs $20 when "), .inlineMath("x > 0"), .text(".")])

        let case2 = AIMarkdownMathParser.parseInlines("价格$20，公式$a+b=c$")
        XCTAssertEqual(case2, [.text("价格$20，公式"), .inlineMath("a+b=c")])

        let case3 = AIMarkdownMathParser.parseInlines("$20 per unit ($n$ units)")
        XCTAssertEqual(case3, [.text("$20 per unit ("), .inlineMath("n"), .text(" units)")])
    }

    // MARK: - 块级公式

    func testParsesDollarAndBracketMathBlocks() {
        let md = """
        注意注意力机制公式：

        $$
        \\text{Attention}(Q, K, V) = \\text{softmax}\\left(\\frac{QK^T}{\\sqrt{d_k}}\\right)V
        $$

        \\[ E = mc^2 \\]
        """

        let blocks = AIMarkdownMathParser.parse(md)
        XCTAssertEqual(blocks.count, 3)

        guard case .mathBlock(let attention) = blocks[1],
              case .mathBlock(let einstein) = blocks[2]
        else {
            return XCTFail("应解析出两个块级公式：\(blocks)")
        }

        XCTAssertTrue(attention.contains("\\frac{QK^T}{\\sqrt{d_k}}"))
        XCTAssertEqual(einstein, "E = mc^2")
    }

    func testMidParagraphDisplayMathSplitsCleanlyExceptInsideInlineCode() {
        let md = "代码 `$$literal$$` 保留原样，公式 $$a^2 + b^2 = c^2$$ 独立居中。"
        let blocks = AIMarkdownMathParser.parse(md)

        XCTAssertEqual(blocks.count, 3)
        guard case .paragraph(let before) = blocks[0],
              case .mathBlock(let formula) = blocks[1],
              case .paragraph(let after) = blocks[2]
        else {
            return XCTFail("应拆分为 段落 + 公式块 + 段落，实际：\(blocks)")
        }

        XCTAssertTrue(before.contains(.code("$$literal$$")))
        XCTAssertEqual(formula, "a^2 + b^2 = c^2")
        XCTAssertEqual(after, [.text("独立居中。")])
    }

    // MARK: - LaTeX 格式化器

    func testLaTeXSuperscriptsAndSubscripts() {
        XCTAssertEqual(AILaTeXFormatter.format("x^2"), "x²")
        XCTAssertEqual(AILaTeXFormatter.format("d_k"), "dₖ")
        XCTAssertEqual(AILaTeXFormatter.format("QK^T"), "QKᵀ")
        XCTAssertEqual(AILaTeXFormatter.format("x_{i+1}"), "xᵢ₊₁")
        XCTAssertEqual(AILaTeXFormatter.format("e^{-x^2}"), "e⁻ˣ²")
    }

    func testLaTeXFractionsAndSquareRoots() {
        XCTAssertEqual(AILaTeXFormatter.format("\\frac{a}{b}"), "a/b")
        XCTAssertEqual(AILaTeXFormatter.format("\\frac{a+b}{c+d}"), "(a+b)/(c+d)")
        XCTAssertEqual(AILaTeXFormatter.format("\\sqrt{d_k}"), "√(dₖ)")
        XCTAssertEqual(AILaTeXFormatter.format("\\sqrt[3]{x}"), "³√(x)")

        let ast = AILaTeXFormatter.parse("\\frac{QK^T}{\\sqrt{d_k}}")
        XCTAssertEqual(ast.count, 1)
        guard case .fraction(let numerator, let denominator) = ast[0] else {
            return XCTFail("应解析为 fraction AST 节点：\(ast)")
        }
        XCTAssertEqual(AILaTeXFormatter.renderPlain(numerator), "QKᵀ")
        XCTAssertEqual(AILaTeXFormatter.renderPlain(denominator), "√(dₖ)")

        let sumAST = AILaTeXFormatter.parse("\\sum_{i=1}^{n} x_i")
        guard case .bigOperator(let symbol, let lower, let upper) = sumAST.first else {
            return XCTFail("应解析为 bigOperator 节点：\(sumAST)")
        }
        XCTAssertEqual(symbol, "∑")
        XCTAssertEqual(AILaTeXFormatter.renderPlain(lower ?? []), "i=1")
        XCTAssertEqual(AILaTeXFormatter.renderPlain(upper ?? []), "n")
    }

    func testLaTeXGreekOperatorsAndTextShells() {
        let greek = AILaTeXFormatter.format("\\alpha + \\beta + \\gamma + \\theta + \\lambda + \\pi + \\Omega")
        XCTAssertEqual(greek, "α + β + γ + θ + λ + π + Ω")

        let ops = AILaTeXFormatter.format(
            "\\sum \\prod \\int \\infty \\pm \\times \\cdot \\div \\le \\ge \\neq \\approx \\equiv \\to \\Rightarrow \\Leftrightarrow \\in \\notin \\subset \\cup \\cap \\forall \\exists \\partial \\nabla \\ldots"
        )
        for expected in ["∑", "∏", "∫", "∞", "±", "×", "·", "÷", "≤", "≥", "≠", "≈", "≡", "→", "⇒", "⇔", "∈", "∉", "⊂", "∪", "∩", "∀", "∃", "∂", "∇", "…"] {
            XCTAssertTrue(ops.contains(expected), "格式化结果应包含 \(expected)，实际：\(ops)")
        }

        let attention = AILaTeXFormatter.format(
            "\\text{Attention}(Q, K, V) = \\mathrm{softmax}\\left(\\frac{\\mathbf{Q}K^T}{\\sqrt{d_k}}\\right)V"
        )
        XCTAssertTrue(attention.contains("Attention"))
        XCTAssertTrue(attention.contains("softmax"))
        XCTAssertTrue(attention.contains("QKᵀ/√(dₖ)"))
        XCTAssertFalse(attention.contains("\\text"))
        XCTAssertFalse(attention.contains("\\mathrm"))
        XCTAssertFalse(attention.contains("\\mathbf"))
        XCTAssertFalse(attention.contains("\\left"))
        XCTAssertFalse(attention.contains("\\right"))
    }

    func testLaTeXAttributedStringAppliesBaselineOffsetForScripts() {
        let attr = AILaTeXFormatter.attributedString(from: "x_i^2", fontSize: 16)
        var foundPositiveOffset = false
        var foundNegativeOffset = false

        for run in attr.runs {
            if let offset = run.baselineOffset {
                if offset > 0 { foundPositiveOffset = true }
                if offset < 0 { foundNegativeOffset = true }
            }
        }

        XCTAssertTrue(foundPositiveOffset, "上标应设置正值 baselineOffset")
        XCTAssertTrue(foundNegativeOffset, "下标应设置负值 baselineOffset")
    }

    // MARK: - 畸形与未闭合输入安全降级

    func testMalformedAndUnclosedInputsDegradeSafelyWithoutCrashing() {
        let malformedMarkdown = [
            "未闭合块级公式：\n$$\n\\frac{a}{b}",
            "未闭合括号公式：\n\\[ E = mc^2",
            "未闭合行内公式 $x + 1 和 \\(y + 2",
            "孤立符号 $$ 与 \\ 与 `未闭合反引号",
            String(repeating: "> ", count: 20) + "极深嵌套引用"
        ]

        for sample in malformedMarkdown {
            let blocks = AIMarkdownMathParser.parse(sample)
            XCTAssertFalse(blocks.isEmpty, "畸形 Markdown 仍应安全产出可渲染块：\(sample)")
            // 未闭合块级公式不得误成 mathBlock
            if sample.contains("未闭合块级公式") || sample.contains("未闭合括号公式") {
                XCTAssertFalse(
                    blocks.contains {
                        if case .mathBlock = $0 { return true }
                        return false
                    },
                    "未闭合块级公式应安全降级为普通段落：\(blocks)"
                )
            }
        }

        let malformedLaTeX = [
            "\\unknowncmd{x}",
            "\\frac{a",
            "\\frac{a}{b",
            "\\sqrt{x",
            "x^{1+",
            "x^",
            "x_",
            "{{{unclosed",
            "trailing\\"
        ]

        for sample in malformedLaTeX {
            let formatted = AILaTeXFormatter.format(sample)
            XCTAssertFalse(formatted.isEmpty, "畸形 LaTeX 应安全降级且不崩溃：\(sample)")
            let attributed = AILaTeXFormatter.attributedString(from: sample)
            XCTAssertFalse(attributed.characters.isEmpty)
        }

        XCTAssertTrue(
            AILaTeXFormatter.format("\\unknowncmd + \\alpha").contains("\\unknowncmd"),
            "未知 LaTeX 命令应原样保留"
        )
    }

    // MARK: - 侧边栏与设置页基础辅助验证

    @MainActor
    func testCompactModelNameAndViewsRenderCleanlyWithExistentialController() {
        XCTAssertEqual(EditorAISidebarView.compactModelName("google/gemini-2.5-flash"), "gemini-2.5-flash")
        XCTAssertEqual(EditorAISidebarView.compactModelName("deepseek-chat"), "deepseek-chat")
        XCTAssertEqual(EditorAISidebarView.compactModelName("   "), "选择模型")

        let translateMsg = AIMessage(
            role: .user,
            content: AIConfiguration.defaultTranslationPrompt.replacingOccurrences(of: "{targetLanguage}", with: "简体中文")
        )
        XCTAssertEqual(EditorAISidebarView.displayContent(for: translateMsg), "翻译选中内容")
        let customMsg = AIMessage(role: .user, content: "推导一下 Attention 的缩放因子")
        XCTAssertEqual(EditorAISidebarView.displayContent(for: customMsg), "推导一下 Attention 的缩放因子")

        let controller: any AIChatSessionProviding = MockAISessionController()
        let sidebarHost = UIHostingController(
            rootView: EditorAISidebarView(controller: controller, callbacks: AINotebookActionCallbacks())
        )
        let settingsHost = UIHostingController(rootView: AISettingsSheet(controller: controller))
        let markdownHost = UIHostingController(
            rootView: AIMarkdownMathView(
                "# 公式演示\n\n售价 $20，公式 $x^2 + d_k$。\n\n$$\\frac{QK^T}{\\sqrt{d_k}}$$"
            )
        )

        for host in [sidebarHost, settingsHost, markdownHost] {
            host.view.frame = CGRect(x: 0, y: 0, width: 380, height: 700)
            host.view.layoutIfNeeded()
            XCTAssertGreaterThan(host.view.bounds.width, 0)
        }
    }

    // MARK: - #146 Gemini 设置页、Token 格式化与多来源/深浅色渲染验证

    func testFormattedTokenCountBoundaryValues() {
        XCTAssertEqual(AISettingsSheet.formattedTokenCount(-10), "0")
        XCTAssertEqual(AISettingsSheet.formattedTokenCount(0), "0")
        XCTAssertEqual(AISettingsSheet.formattedTokenCount(850), "850")
        XCTAssertEqual(AISettingsSheet.formattedTokenCount(999), "999")
        XCTAssertEqual(AISettingsSheet.formattedTokenCount(1_000), "1K")
        XCTAssertEqual(AISettingsSheet.formattedTokenCount(1_250), "1.3K")
        XCTAssertEqual(AISettingsSheet.formattedTokenCount(12_400), "12.4K")
        XCTAssertEqual(AISettingsSheet.formattedTokenCount(120_000), "120K")
        XCTAssertEqual(AISettingsSheet.formattedTokenCount(999_950), "1M")
        XCTAssertEqual(AISettingsSheet.formattedTokenCount(1_500_000), "1.5M")
    }

    @MainActor
    func testSettingsAndSidebarRenderAcrossKeySourcesUsageAndColorSchemes() {
        let nonEmptyUsage = AIUsageSummary(
            requestsToday: 12,
            requestsThisWeek: 48,
            estimatedInputTokensWeek: 18_400,
            estimatedOutputTokensWeek: 24_600,
            lastUpdatedAt: Date()
        )
        let keySources: [AIAPIKeySource] = [.none, .keychain, .localBuildConfig]
        let colorSchemes: [ColorScheme] = [.light, .dark]

        for source in keySources {
            for scheme in colorSchemes {
                let mock = MockAISessionController()
                mock.configuration = .default
                mock.usageSummary = nonEmptyUsage
                mock.keySources[.gemini] = source
                mock.hasActiveAPIKey = (source != .none)
                if source == .keychain {
                    mock.storedKeys[.gemini] = "AIza-test-keychain-value"
                }

                let uiStyle: UIUserInterfaceStyle = (scheme == .dark ? .dark : .light)
                let controller: any AIChatSessionProviding = mock

                let settingsHost = UIHostingController(
                    rootView: AISettingsSheet(controller: controller)
                        .preferredColorScheme(scheme)
                )
                settingsHost.overrideUserInterfaceStyle = uiStyle
                settingsHost.view.frame = CGRect(x: 0, y: 0, width: 620, height: 820)
                settingsHost.view.layoutIfNeeded()
                XCTAssertGreaterThan(settingsHost.view.bounds.width, 0)
                XCTAssertGreaterThan(settingsHost.view.bounds.height, 0)

                let sidebarHost = UIHostingController(
                    rootView: EditorAISidebarView(controller: controller, callbacks: AINotebookActionCallbacks())
                        .preferredColorScheme(scheme)
                )
                sidebarHost.overrideUserInterfaceStyle = uiStyle
                sidebarHost.view.frame = CGRect(x: 0, y: 0, width: 380, height: 720)
                sidebarHost.view.layoutIfNeeded()
                XCTAssertGreaterThan(sidebarHost.view.bounds.width, 0)
                XCTAssertGreaterThan(sidebarHost.view.bounds.height, 0)
            }
        }

        let resetMock = MockAISessionController()
        resetMock.usageSummary = nonEmptyUsage
        resetMock.resetUsageStats()
        XCTAssertEqual(resetMock.resetUsageCount, 1)
        XCTAssertEqual(resetMock.usageSummary, .empty)
    }
}

// MARK: - 仅测试用的最小契约替身

@MainActor
private final class MockAISessionController: AIChatSessionProviding {
    var configuration: AIConfiguration = .default
    var hasActiveAPIKey: Bool = false
    var conversations: [AIConversation] = []
    var activeConversationID: UUID?
    var activeConversation: AIConversation? { conversations.first { $0.id == activeConversationID } }
    var isStreaming: Bool = false
    var streamingContent: String = ""
    var lastErrorMessage: String?
    var draftInput: String = ""
    var pendingQuote: AIQuoteContext?
    var pendingImage: AIImageAttachment?
    var isTestingConnection: Bool = false
    var lastConnectionTest: AIConnectionTestResult?
    var usageSummary: AIUsageSummary = .empty
    var keySources: [AIProviderPreset: AIAPIKeySource] = [:]
    var storedKeys: [AIProviderPreset: String] = [:]
    var resetUsageCount: Int = 0

    func apiKey(for provider: AIProviderPreset) -> String {
        storedKeys[provider] ?? ""
    }

    func hasAPIKey(for provider: AIProviderPreset) -> Bool {
        apiKeySource(for: provider) != .none
    }

    func apiKeySource(for provider: AIProviderPreset) -> AIAPIKeySource {
        if let explicit = keySources[provider] {
            return explicit
        }
        return (storedKeys[provider]?.isEmpty == false) ? .keychain : .none
    }

    func saveSettings(configuration: AIConfiguration, apiKey: String?) {
        self.configuration = configuration
        if let apiKey, !apiKey.isEmpty {
            storedKeys[configuration.provider] = apiKey
            keySources[configuration.provider] = .keychain
            hasActiveAPIKey = true
        }
    }

    func clearAPIKey(for provider: AIProviderPreset) {
        storedKeys.removeValue(forKey: provider)
        if keySources[provider] == .keychain {
            keySources[provider] = AIAPIKeySource.none
        }
        hasActiveAPIKey = hasAPIKey(for: configuration.provider)
    }

    func resetUsageStats() {
        resetUsageCount += 1
        usageSummary = .empty
    }

    func switchModel(_ model: String) { configuration.model = model }
    func switchProvider(_ preset: AIProviderPreset) { configuration.applyPreset(preset) }
    func testConnection() async -> AIConnectionTestResult { .success(latencyMs: 120, replyPreview: "OK") }
    func loadNotebook(id: UUID, name: String, isReadOnlyDocument: Bool) {}
    func createNewConversation() {}
    func selectConversation(_ id: UUID) { activeConversationID = id }
    func deleteConversation(_ id: UUID) {}
    func sendDraft() {}
    func triggerQuickAction(_ action: AIQuickAction, quote: AIQuoteContext?, pageContext: AIPageContextSnapshot?) {}
    func stopStreaming() {}
    func retryLastMessage() {}
    func regenerateMessage(_ messageID: UUID) {}
    func clearError() { lastErrorMessage = nil }
    func buildFlashcardDraft(from assistantMessage: AIMessage) -> AIFlashcardDraft {
        AIFlashcardDraft(question: "Q", answer: assistantMessage.content)
    }
}
