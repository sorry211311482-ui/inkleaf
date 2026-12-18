import XCTest
import SwiftUI
@testable import Inkleaf

/// #137 / #136 原生 Markdown + LaTeX 解析器、公式排版器与原生 AI 视图单测。
final class AIMarkdownMathTests: XCTestCase {
    @MainActor
    func testCachedASTsReuseCompleteInputsSkipStreamingAndPurgeOnMemoryWarning() {
        let markdown = AIMarkdownMathParser.cache
        let latex = AILaTeXFormatter.cache
        markdown.removeAll()
        latex.removeAll()
        let body = "**段落** $x^2$\n\n$$\\sqrt{d_k}$$"
        let formula = "\\sqrt{d_k}"
        XCTAssertEqual(AIMarkdownMathParser.parse(body), AIMarkdownMathParser.parse(body))
        XCTAssertEqual(AILaTeXFormatter.parse(formula), AILaTeXFormatter.parse(formula))
        XCTAssertEqual(markdown.hitCount, 1)
        XCTAssertEqual(latex.hitCount, 1)
        for index in 0..<160 {
            _ = AIMarkdownMathParser.parse(body + String(index), isStreaming: true)
            _ = AILaTeXFormatter.parse(formula + String(index), isStreaming: true)
        }
        XCTAssertEqual(markdown.count, 1)
        XCTAssertEqual(latex.count, 1)
        for index in 0...markdown.capacity { _ = AIMarkdownMathParser.parse(body + String(index)) }
        for index in 0...latex.capacity { _ = AILaTeXFormatter.parse(formula + String(index)) }
        XCTAssertEqual(markdown.count, markdown.capacity)
        XCTAssertEqual(latex.count, latex.capacity)
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertEqual(markdown.count, 0)
        XCTAssertEqual(latex.count, 0)
    }

    func testASTEvictionKeepsRecentlyReadInputsAndBypassesOversizedStrings() {
        let cache = AIParseCache<Int>(capacity: 2, maxBytes: 3)
        XCTAssertEqual(cache.value(for: "a") { 1 }, 1)
        XCTAssertEqual(cache.value(for: "b") { 2 }, 2)
        XCTAssertEqual(cache.value(for: "a") { -1 }, 1)
        XCTAssertEqual(cache.value(for: "c") { 3 }, 3)
        XCTAssertEqual(cache.value(for: "long") { 4 }, 4)
        XCTAssertEqual(cache.value(for: "long") { 5 }, 5)
        XCTAssertEqual(cache.value(for: "a") { -1 }, 1)
        XCTAssertEqual(cache.value(for: "b") { 22 }, 22)
        XCTAssertEqual(cache.count, 2)
    }

    @MainActor
    func testEquatableBodyTracksTextSizeAndExplicitStyle() {
        let view = AIMarkdownMathView("ABC", fontSize: 13, colorScheme: .dark)
        XCTAssertEqual(view, AIMarkdownMathView(content: "ABC", fontSize: 13, colorScheme: .dark))
        XCTAssertNotEqual(view, AIMarkdownMathView("abc", fontSize: 13, colorScheme: .dark))
        XCTAssertNotEqual(view, AIMarkdownMathView("ABC", fontSize: 14, colorScheme: .dark))
        XCTAssertNotEqual(view, AIMarkdownMathView("ABC", fontSize: 13, colorScheme: .light))
        XCTAssertNotEqual(view, AIMarkdownMathView("ABC", fontSize: 13, colorScheme: .dark, isStreaming: true))
    }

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

    // MARK: - #174 无花括号样式命令、嵌套上下标、TeX 间距、行内防拆断与原生矩阵/分段函数

    func testUnbracedAndBracedStyleCommandsLeaveNoRawCommands() {
        XCTAssertEqual(AILaTeXFormatter.format("\\mathbb R"), "ℝ")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathbb{R}"), "ℝ")
        XCTAssertEqual(AILaTeXFormatter.format("SL_n(\\mathbb R)"), "SLₙ(ℝ)")
        XCTAssertEqual(AILaTeXFormatter.format("GL_n(\\mathbb{C})"), "GLₙ(ℂ)")
        XCTAssertEqual(AILaTeXFormatter.format("M_n(\\mathbb R)"), "Mₙ(ℝ)")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathbb Z"), "ℤ")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathbb Q"), "ℚ")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathbb N"), "ℕ")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathbb F"), "𝔽")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathbb K"), "𝕂")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathbb 1"), "𝟙")
        XCTAssertEqual(AILaTeXFormatter.format("\\Bbb C"), "ℂ")

        XCTAssertEqual(AILaTeXFormatter.format("\\mathbf x"), "x")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathbf{A}"), "A")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathrm d"), "d")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathrm{SL}_n"), "SLₙ")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathit f"), "f")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathcal G"), "𝒢")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathcal{F}"), "ℱ")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathscr L"), "ℒ")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathfrak g"), "𝔤")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathfrak{sl}_n"), "𝔰𝔩ₙ")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathsf T"), "T")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathtt{id}"), "id")
        XCTAssertEqual(AILaTeXFormatter.format("\\operatorname{GL}_n"), "GLₙ")
        XCTAssertEqual(AILaTeXFormatter.format("\\operatorname*{arg\\,min}"), "arg min")
        XCTAssertEqual(AILaTeXFormatter.format("\\boldsymbol\\alpha"), "α")
        XCTAssertEqual(AILaTeXFormatter.format("\\bm v"), "v")

        // 确认样式节点准确映射到对应 TextStyle
        XCTAssertEqual(AILaTeXFormatter.parse("\\mathsf T"), [.text("T", style: .sansSerif)])
        XCTAssertEqual(AILaTeXFormatter.parse("\\mathtt{id}"), [.text("id", style: .monospaced)])
        XCTAssertEqual(AILaTeXFormatter.parse("\\mathbf x"), [.text("x", style: .bold)])
        XCTAssertEqual(AILaTeXFormatter.parse("\\text{中文说明}"), [.text("中文说明", style: .prose)])
        XCTAssertEqual(AILaTeXFormatter.parse("\\textrm{中文}"), [.text("中文", style: .prose)])

        let combined = AILaTeXFormatter.format(
            "\\mathbb R, \\mathbf x, \\mathrm d, \\mathcal G, \\mathfrak g, \\mathsf T, \\mathtt{id}, \\operatorname*{arg\\,min}, \\bm\\theta"
        )
        for forbidden in ["\\mathbb", "\\mathbf", "\\mathrm", "\\mathcal", "\\mathfrak", "\\mathsf", "\\mathtt", "\\operatorname", "\\bm"] {
            XCTAssertFalse(combined.contains(forbidden), "不应裸露原始命令 \(forbidden)，实际：\(combined)")
        }
    }

    func testNestedBracesScriptsAndProseMixing() {
        XCTAssertEqual(AILaTeXFormatter.format("b^{-1}"), "b⁻¹")
        XCTAssertEqual(AILaTeXFormatter.format("A \\in M_n(\\mathbb{R})"), "A ∈ Mₙ(ℝ)")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathbf{x_i^2}"), "xᵢ²")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathrm{GL}_n(\\mathbb{R})"), "GLₙ(ℝ)")
        XCTAssertEqual(AILaTeXFormatter.format("\\mathbf{\\alpha}_k"), "αₖ")

        let mixed = AILaTeXFormatter.format("\\text{当 } A \\in M_n(\\mathbb R) \\text{ 时}")
        XCTAssertTrue(mixed.contains("当"))
        XCTAssertTrue(mixed.contains("A ∈ Mₙ(ℝ)"))
        XCTAssertTrue(mixed.contains("时"))
        XCTAssertFalse(mixed.contains("\\text"))
        XCTAssertFalse(mixed.contains("\\mathbb"))

        // 验证 \mathbf{x_i^2} 递归保留粗体与上下标结构
        let boldScriptAST = AILaTeXFormatter.parse("\\mathbf{x_i^2}")
        guard case .script(let base, let sup, let sub) = boldScriptAST.first else {
            return XCTFail("应解析为嵌套 script 节点：\(boldScriptAST)")
        }
        XCTAssertEqual(base, [.text("x", style: .bold)])
        XCTAssertEqual(sub, [.text("i", style: .bold)])
        XCTAssertEqual(sup, [.text("2", style: .bold)])
    }

    func testAlgebraicLogicSymbolsNegationAndDelimiterModifiers() {
        let sample = AILaTeXFormatter.format(
            "\\det(A), \\ker(f), \\dim(V), \\operatorname{tr}(A), \\rank(A), \\Aut(G), \\Hom(V,W), \\bigl( x \\middle| y \\bigr), \\in, \\notin, \\not\\in, \\not=, \\not\\subset, \\not\\mid, \\not\\equiv, \\neq, \\leq, \\geq, \\subset, \\subseteq, \\subsetneq, \\forall, \\exists, \\to, \\mapsto, \\hookrightarrow, \\twoheadrightarrow, \\cdot, \\times, \\triangleleft, \\trianglelefteq, \\ltimes, \\rtimes, \\coloneqq, \\triangleq"
        )

        for expected in [
            "det(A)", "ker(f)", "dim(V)", "tr(A)", "rank(A)", "Aut(G)", "Hom(V,W)",
            "∈", "∉", "≠", "⊄", "∤", "≢", "≤", "≥", "⊂", "⊆", "⊊",
            "∀", "∃", "→", "↦", "↪", "↠", "·", "×", "◁", "⊴", "⋉", "⋊", "≔", "≜"
        ] {
            XCTAssertTrue(sample.contains(expected), "应包含符号 \(expected)，实际：\(sample)")
        }

        for forbidden in ["\\bigl", "\\bigr", "\\middle", "\\not", "\\operatorname", "\\triangleleft", "\\coloneqq"] {
            XCTAssertFalse(sample.contains(forbidden), "不应残留命令 \(forbidden)，实际：\(sample)")
        }
    }

    func testOperatorAndPipeSpacingDistinguishesUnaryMinus() {
        let setBuilderAttr = AILaTeXFormatter.attributedString(from: "\\{A \\in M_n(\\mathbb R) \\mid \\det(A)=1\\}")
        let setBuilderText = String(setBuilderAttr.characters)
        // `∣` 与 `=` 两侧均应有舒适间距（不贴死）
        XCTAssertFalse(setBuilderText.contains(")∣"), "集合竖线左侧不应贴死：\(setBuilderText)")
        XCTAssertFalse(setBuilderText.contains("∣d"), "集合竖线右侧不应贴死：\(setBuilderText)")
        XCTAssertFalse(setBuilderText.contains(")=1"), "等号两侧不应贴死：\(setBuilderText)")

        let rawPipeAttr = AILaTeXFormatter.attributedString(from: "M_n(\\mathbb R)|det(A)=1")
        let rawPipeText = String(rawPipeAttr.characters)
        XCTAssertFalse(rawPipeText.contains(")|"), "集合竖线 `|` 左侧不应贴死：\(rawPipeText)")
        XCTAssertFalse(rawPipeText.contains("|d"), "集合竖线 `|` 右侧不应贴死：\(rawPipeText)")
        XCTAssertFalse(rawPipeText.contains(")=1"), "等号两侧不应贴死：\(rawPipeText)")

        // 一元负号保持紧贴无多余前导/尾随空格
        let invAtoms = AILaTeXFormatter.layoutAtoms(from: AILaTeXFormatter.parse("-1"))
        XCTAssertEqual(invAtoms.first?.kind, .unaryOp, "前导负号应识别为一元运算符")

        let negXText = String(AILaTeXFormatter.attributedString(from: "-x").characters)
            .replacingOccurrences(of: "\u{2060}", with: "")
        XCTAssertEqual(negXText, "−x", "一元负号 `-x` 不应插入多余空格")

        let parenNegXText = String(AILaTeXFormatter.attributedString(from: "(-x)").characters)
            .replacingOccurrences(of: "\u{2060}", with: "")
        XCTAssertEqual(parenNegXText, "(−x)", "括号内一元负号 `(-x)` 不应插入多余空格")

        // 算子后接变量留轻间距，后接 `(` 保持紧凑
        let detAText = String(AILaTeXFormatter.attributedString(from: "\\det A").characters)
        XCTAssertTrue(detAText.contains("\u{202F}"), "`\\det A` 应在算子与变量间保留窄间距：\(detAText)")
        let detParenText = String(AILaTeXFormatter.attributedString(from: "\\det(A)").characters)
        XCTAssertFalse(detParenText.contains("\u{202F}"), "`\\det(A)` 后接左括号应保持紧凑：\(detParenText)")
    }

    @MainActor
    func testInlineMathNonBreakingProtectionAndNarrowWidthLayout() {
        let shortSamples = [
            "SL_n(\\mathbb R)",
            "GL_n(\\mathbb R)",
            "M_n(\\mathbb R)",
            "b^{-1}",
            "\\det(A) = 1"
        ]

        for sample in shortSamples {
            let attr = AILaTeXFormatter.attributedString(from: sample, fontSize: 15)
            let rawText = String(attr.characters)
            XCTAssertFalse(rawText.contains(" "), "短行内公式不应包含普通可断行空格 U+0020：\(sample) -> \(rawText)")
            XCTAssertFalse(rawText.contains("\\"), "短行内公式不应裸露反斜杠命令：\(sample) -> \(rawText)")
        }

        // 长行内公式（> 24 字符）在顶层关系符后保留自然折行点
        let longFormula = "SL_n(\\mathbb R) = \\{A \\in M_n(\\mathbb R) \\mid \\det(A) = 1\\}"
        let longAttr = AILaTeXFormatter.attributedString(from: longFormula, fontSize: 15)
        let longText = String(longAttr.characters)
        XCTAssertTrue(longText.contains(" "), "长行内公式应在顶层关系符后保留可折行空格")

        // 在窄侧栏宽度（320pt）中混合中英文与多个行内公式布局不崩溃
        let narrowMarkdown = """
        在李群理论中，特殊线性群 $SL_n(\\mathbb R)$ 是 $GL_n(\\mathbb R)$ 的闭子群，定义于矩阵空间 $M_n(\\mathbb R)$ 中，满足逆元 $b^{-1}$ 存在且 $\\det(A) = 1$。
        """
        let host = UIHostingController(rootView: AIMarkdownMathView(narrowMarkdown, fontSize: 14.5))
        host.view.frame = CGRect(x: 0, y: 0, width: 320, height: 600)
        host.view.layoutIfNeeded()
        XCTAssertGreaterThan(host.view.bounds.width, 0)
        XCTAssertGreaterThan(host.view.bounds.height, 0)
    }

    @MainActor
    func testMatrixCasesASTAndStreamingTruncationDegradeSafely() {
        // 1. pmatrix / bmatrix / cases 解析为原生 .matrix AST 节点
        let pmatrixAST = AILaTeXFormatter.parse("\\begin{pmatrix} a & b \\\\ c & d \\end{pmatrix}")
        guard case .matrix(let pDelim, let pRows) = pmatrixAST.first else {
            return XCTFail("pmatrix 应解析为 .matrix 节点：\(pmatrixAST)")
        }
        XCTAssertEqual(pDelim, .parentheses)
        XCTAssertEqual(pRows.count, 2)
        XCTAssertEqual(pRows[0].count, 2)
        XCTAssertEqual(AILaTeXFormatter.renderPlain(pRows[1][1]), "d")

        let bmatrixAST = AILaTeXFormatter.parse("\\begin{bmatrix} 1 & 0 \\\\ 0 & 1 \\end{bmatrix}")
        guard case .matrix(let bDelim, let bRows) = bmatrixAST.first else {
            return XCTFail("bmatrix 应解析为 .matrix 节点：\(bmatrixAST)")
        }
        XCTAssertEqual(bDelim, .brackets)
        XCTAssertEqual(bRows.count, 2)

        let casesAST = AILaTeXFormatter.parse("f(x) = \\begin{cases} x^2 & x \\ge 0 \\\\ -x & x < 0 \\end{cases}")
        let hasCasesMatrix = casesAST.contains { node in
            if case .matrix(.cases, let rows) = node {
                return rows.count == 2
            }
            return false
        }
        XCTAssertTrue(hasCasesMatrix, "cases 应解析为 2 行 .matrix(.cases, ...) 节点：\(casesAST)")

        // 2. 流式截断与畸形样式命令安全降级，绝不崩溃或死循环
        let streamingTruncated = [
            "\\mathbb",
            "\\mathbb{",
            "\\mathbf ",
            "\\mathcal{",
            "\\mathfrak",
            "\\text{未闭合",
            "\\operatorname*{",
            "\\not",
            "\\begin{pmatrix} 1 & 2"
        ]
        for sample in streamingTruncated {
            let nodes = AILaTeXFormatter.parse(sample)
            XCTAssertFalse(nodes.isEmpty, "流式截断输入应安全产出 AST：\(sample)")
            let plain = AILaTeXFormatter.renderPlain(nodes)
            XCTAssertFalse(plain.isEmpty, "流式截断输入应安全产出纯文本：\(sample)")
            let attr = AILaTeXFormatter.attributedString(from: sample)
            XCTAssertFalse(attr.characters.isEmpty, "流式截断输入应安全产出 AttributedString：\(sample)")
        }

        // 3. 块级矩阵与分段函数卡片在深浅色下均正常渲染
        let blockMathMarkdown = """
        $$
        SL_n(\\mathbb R) = \\{A \\in M_n(\\mathbb R) \\mid \\det(A) = 1\\}
        $$

        $$
        \\begin{pmatrix} a & b \\\\ c & d \\end{pmatrix}, \\quad
        f(x) = \\begin{cases} x^2 & \\text{当 } x \\ge 0 \\\\ -x & \\text{当 } x < 0 \\end{cases}
        $$
        """
        for scheme in [ColorScheme.light, ColorScheme.dark] {
            let host = UIHostingController(
                rootView: AIMarkdownMathView(blockMathMarkdown, fontSize: 14.5)
                    .preferredColorScheme(scheme)
            )
            host.overrideUserInterfaceStyle = (scheme == .dark ? .dark : .light)
            host.view.frame = CGRect(x: 0, y: 0, width: 380, height: 700)
            host.view.layoutIfNeeded()
            XCTAssertGreaterThan(host.view.bounds.width, 0)
            XCTAssertGreaterThan(host.view.bounds.height, 0)
        }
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
