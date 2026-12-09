import SwiftUI
import UIKit

// MARK: - Markdown + LaTeX AST

/// Markdown 表格列对齐方式。
enum AITableAlignment: Equatable, Sendable {
    case leading
    case center
    case trailing

    var horizontalAlignment: HorizontalAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var textAlignment: TextAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

/// 列表项（支持有序编号或无序圆点）。
struct AIMarkdownListItem: Equatable, Sendable {
    let ordinal: Int?
    let inlines: [AIMarkdownInline]
}

/// 块级 Markdown / LaTeX 节点。
indirect enum AIMarkdownBlock: Equatable, Sendable {
    case heading(level: Int, inlines: [AIMarkdownInline])
    case paragraph(inlines: [AIMarkdownInline])
    case unorderedList(items: [AIMarkdownListItem])
    case orderedList(items: [AIMarkdownListItem])
    case blockquote(blocks: [AIMarkdownBlock])
    case codeBlock(language: String?, code: String)
    case table(
        headers: [[AIMarkdownInline]],
        alignments: [AITableAlignment],
        rows: [[[AIMarkdownInline]]]
    )
    case mathBlock(latex: String)
    case thematicBreak
}

/// 行内 Markdown / LaTeX 节点。
indirect enum AIMarkdownInline: Equatable, Sendable {
    case text(String)
    case bold([AIMarkdownInline])
    case italic([AIMarkdownInline])
    case boldItalic([AIMarkdownInline])
    case strikethrough([AIMarkdownInline])
    case code(String)
    case link(label: String, url: String)
    case inlineMath(String)
}

// MARK: - LaTeX 数学公式 AST 与排版器

/// LaTeX 公式结构节点，用于块级公式原生排版（分数线、根号、上下标、大型算符）与行内格式化。
indirect enum AILaTeXNode: Equatable, Sendable {
    enum TextStyle: Equatable, Sendable {
        case mathVariable
        case upright
        case bold
        case italic
    }

    case text(String, style: TextStyle)
    case script(base: [AILaTeXNode], sup: [AILaTeXNode]?, sub: [AILaTeXNode]?)
    case fraction(numerator: [AILaTeXNode], denominator: [AILaTeXNode])
    case sqrt(index: [AILaTeXNode]?, radicand: [AILaTeXNode])
    case bigOperator(symbol: String, lower: [AILaTeXNode]?, upper: [AILaTeXNode]?)
    case lineBreak
}

/// 纯 Swift LaTeX 数学公式解析与原生格式化器。
///
/// - 支持上下标（`x^2`、`d_k`、`QK^T`、`x_{i+1}`、`e^{-x^2}`）
/// - 支持分式（`\frac{a}{b}`）、根号（`\sqrt{d_k}`、`\sqrt[n]{x}`）
/// - 支持常见希腊字母、集合/关系/微积分算符、`\text{}` / `\mathrm{}` / `\mathbf{}` 等命令剥壳
/// - 对未闭合括号与未知命令安全降级原样保留，绝不崩溃或死循环
enum AILaTeXFormatter {
    // MARK: 符号映射表

    static let greekAndSymbols: [String: String] = [
        // 小写希腊字母
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ",
        "epsilon": "ϵ", "varepsilon": "ε", "zeta": "ζ", "eta": "η",
        "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ",
        "omicron": "ο", "pi": "π", "varpi": "ϖ", "rho": "ρ",
        "varrho": "ϱ", "sigma": "σ", "varsigma": "ς", "tau": "τ",
        "upsilon": "υ", "phi": "ϕ", "varphi": "φ", "chi": "χ",
        "psi": "ψ", "omega": "ω",
        // 大写希腊字母
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ",
        "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ",
        "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        // 大型与微积分算符
        "sum": "∑", "prod": "∏", "coprod": "∐",
        "int": "∫", "iint": "∬", "iiint": "∭", "oint": "∮",
        "bigcup": "⋃", "bigcap": "⋂", "bigoplus": "⨁", "bigotimes": "⨂",
        "infty": "∞", "partial": "∂", "nabla": "∇",
        // 算术与点号
        "pm": "±", "mp": "∓", "times": "×", "cdot": "·", "div": "÷",
        "ast": "∗", "star": "⋆", "circ": "∘", "bullet": "•",
        "oplus": "⊕", "otimes": "⊗", "odot": "⊙", "dagger": "†",
        "ldots": "…", "cdots": "⋯", "dots": "…", "vdots": "⋮", "ddots": "⋱",
        // 关系与比较
        "le": "≤", "leq": "≤", "leqslant": "≤",
        "ge": "≥", "geq": "≥", "geqslant": "≥",
        "neq": "≠", "ne": "≠", "approx": "≈", "equiv": "≡",
        "sim": "∼", "simeq": "≃", "cong": "≅", "propto": "∝",
        "ll": "≪", "gg": "≫", "doteq": "≐", "asymp": "≍",
        "mid": "∣", "parallel": "∥", "perp": "⊥",
        // 箭头
        "to": "→", "rightarrow": "→", "longrightarrow": "⟶",
        "leftarrow": "←", "longleftarrow": "⟵",
        "leftrightarrow": "↔", "longleftrightarrow": "⟷",
        "mapsto": "↦", "uparrow": "↑", "downarrow": "↓",
        "Rightarrow": "⇒", "Longrightarrow": "⟹", "implies": "⇒",
        "Leftarrow": "⇐", "Longleftarrow": "⟸",
        "Leftrightarrow": "⇔", "Longleftrightarrow": "⟺", "iff": "⇔",
        // 集合与逻辑
        "in": "∈", "notin": "∉", "ni": "∋",
        "subset": "⊂", "subseteq": "⊆", "supset": "⊃", "supseteq": "⊇",
        "nsubseteq": "⊈", "cup": "∪", "cap": "∩", "setminus": "∖",
        "emptyset": "∅", "varnothing": "∅",
        "forall": "∀", "exists": "∃", "nexists": "∄",
        "neg": "¬", "lnot": "¬", "land": "∧", "wedge": "∧",
        "lor": "∨", "vee": "∨", "top": "⊤", "bot": "⊥",
        "vdash": "⊢", "models": "⊨", "therefore": "∴", "because": "∵",
        // 括号与杂项
        "langle": "⟨", "rangle": "⟩",
        "lfloor": "⌊", "rfloor": "⌋", "lceil": "⌈", "rceil": "⌉",
        "angle": "∠", "triangle": "△", "square": "□", "degree": "°",
        "hbar": "ℏ", "ell": "ℓ", "Re": "ℜ", "Im": "ℑ", "aleph": "ℵ",
        "prime": "′", "quad": "  ", "qquad": "    ",
        // 常见集合黑板粗体简写
        "R": "ℝ", "N": "ℕ", "Z": "ℤ", "Q": "ℚ", "C": "ℂ"
    ]

    private static let bigOperatorCommands: Set<String> = [
        "sum", "prod", "coprod", "int", "iint", "iiint", "oint", "bigcup", "bigcap"
    ]

    private static let uprightFunctions: Set<String> = [
        "sin", "cos", "tan", "cot", "sec", "csc",
        "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh",
        "log", "ln", "lg", "exp", "lim", "limsup", "liminf",
        "max", "min", "sup", "inf", "arg", "argmin", "argmax",
        "det", "dim", "gcd", "ker", "Pr", "deg", "hom", "mod", "bmod", "softmax"
    ]

    private static let textShellCommands: [String: AILaTeXNode.TextStyle] = [
        "text": .upright,
        "textrm": .upright,
        "mathrm": .upright,
        "mathsf": .upright,
        "mathtt": .upright,
        "operatorname": .upright,
        "mbox": .upright,
        "mathbf": .bold,
        "textbf": .bold,
        "boldsymbol": .bold,
        "bm": .bold,
        "mathit": .italic,
        "textit": .italic,
        "mathcal": .italic,
        "mathscr": .italic
    ]

    private static let blackboardBoldMap: [Character: Character] = [
        "R": "ℝ", "N": "ℕ", "Z": "ℤ", "Q": "ℚ", "C": "ℂ",
        "E": "𝔼", "P": "ℙ", "H": "ℍ", "F": "𝔽", "K": "𝕂"
    ]

    private static let accentCombiningMap: [String: String] = [
        "hat": "\u{0302}",
        "widehat": "\u{0302}",
        "bar": "\u{0304}",
        "overline": "\u{0304}",
        "vec": "\u{20D7}",
        "tilde": "\u{0303}",
        "widetilde": "\u{0303}",
        "dot": "\u{0307}",
        "ddot": "\u{0308}"
    ]

    private static let superscriptMap: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
        "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾",
        "a": "ᵃ", "b": "ᵇ", "c": "ᶜ", "d": "ᵈ", "e": "ᵉ",
        "f": "ᶠ", "g": "ᵍ", "h": "ʰ", "i": "ⁱ", "j": "ʲ",
        "k": "ᵏ", "l": "ˡ", "m": "ᵐ", "n": "ⁿ", "o": "ᵒ",
        "p": "ᵖ", "r": "ʳ", "s": "ˢ", "t": "ᵗ", "u": "ᵘ",
        "v": "ᵛ", "w": "ʷ", "x": "ˣ", "y": "ʸ", "z": "ᶻ",
        "A": "ᴬ", "B": "ᴮ", "D": "ᴰ", "E": "ᴱ", "G": "ᴳ",
        "H": "ᴴ", "I": "ᴵ", "J": "ᴶ", "K": "ᴷ", "L": "ᴸ",
        "M": "ᴹ", "N": "ᴺ", "O": "ᴼ", "P": "ᴾ", "R": "ᴿ",
        "T": "ᵀ", "U": "ᵁ", "V": "ⱽ", "W": "ᵂ",
        "α": "ᵅ", "β": "ᵝ", "γ": "ᵞ", "δ": "ᵟ", "ε": "ᵋ",
        "θ": "ᶿ", "ι": "ᶥ", "φ": "ᵠ", "χ": "ᵡ", "−": "⁻"
    ]

    private static let subscriptMap: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
        "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎",
        "a": "ₐ", "e": "ₑ", "h": "ₕ", "i": "ᵢ", "j": "ⱼ",
        "k": "ₖ", "l": "ₗ", "m": "ₘ", "n": "ₙ", "o": "ₒ",
        "p": "ₚ", "r": "ᵣ", "s": "ₛ", "t": "ₜ", "u": "ᵤ",
        "v": "ᵥ", "x": "ₓ",
        "β": "ᵦ", "γ": "ᵧ", "ρ": "ᵨ", "φ": "ᵩ", "χ": "ᵪ", "−": "₋"
    ]

    // MARK: 公开 API

    /// 将 LaTeX 字符串解析为结构化公式 AST。任何畸形或未闭合输入都会安全降级。
    static func parse(_ latex: String) -> [AILaTeXNode] {
        let cleaned = stripOuterEnvironments(latex.trimmingCharacters(in: .whitespacesAndNewlines))
        var cursor = Cursor(cleaned)
        return parseSequence(&cursor, stopAt: nil, depth: 0)
    }

    /// 将 LaTeX 公式转为美观可读的 Unicode 纯文本（适用于测试、无障碍朗读与单行摘要）。
    static func format(_ latex: String) -> String {
        let nodes = parse(latex)
        return renderPlain(nodes)
    }

    /// 将 LaTeX 公式渲染为支持真实上下标 `baselineOffset` 与缩小字号的 SwiftUI `AttributedString`。
    static func attributedString(
        from latex: String,
        fontSize: CGFloat = 15,
        foregroundColor: Color? = nil
    ) -> AttributedString {
        let nodes = parse(latex)
        return renderAttributed(nodes, fontSize: fontSize, foregroundColor: foregroundColor, scriptDepth: 0)
    }

    // MARK: 递归下降解析器

    private struct Cursor {
        let scalars: [Character]
        var index: Int = 0

        init(_ text: String) {
            self.scalars = Array(text)
        }

        var isAtEnd: Bool { index >= scalars.count }
        var current: Character? { isAtEnd ? nil : scalars[index] }

        mutating func advance() -> Character? {
            guard !isAtEnd else { return nil }
            let ch = scalars[index]
            index += 1
            return ch
        }

        mutating func skipSpaces() {
            while let ch = current, ch == " " || ch == "\t" || ch == "\n" || ch == "\r" {
                index += 1
            }
        }

        func peek(_ offset: Int = 0) -> Character? {
            let target = index + offset
            guard target >= 0, target < scalars.count else { return nil }
            return scalars[target]
        }
    }

    private static let maxDepth = 16

    private static func stripOuterEnvironments(_ input: String) -> String {
        var result = input
        // 清理常见排版环境标记，保留内部公式与换行
        let envNames = [
            "aligned", "align", "align*", "equation", "equation*",
            "gather", "gather*", "split", "cases", "pmatrix", "bmatrix", "vmatrix", "matrix"
        ]
        for env in envNames {
            let beginTag = "\\begin{\(env)}"
            let endTag = "\\end{\(env)}"
            if result.contains(beginTag) {
                if env == "cases" {
                    result = result.replacingOccurrences(of: beginTag, with: "{ ")
                    result = result.replacingOccurrences(of: endTag, with: "")
                } else if env == "pmatrix" {
                    result = result.replacingOccurrences(of: beginTag, with: "(")
                    result = result.replacingOccurrences(of: endTag, with: ")")
                } else if env == "bmatrix" {
                    result = result.replacingOccurrences(of: beginTag, with: "[")
                    result = result.replacingOccurrences(of: endTag, with: "]")
                } else if env == "vmatrix" {
                    result = result.replacingOccurrences(of: beginTag, with: "|")
                    result = result.replacingOccurrences(of: endTag, with: "|")
                } else {
                    result = result.replacingOccurrences(of: beginTag, with: "")
                    result = result.replacingOccurrences(of: endTag, with: "")
                }
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseSequence(
        _ cursor: inout Cursor,
        stopAt: Character?,
        depth: Int
    ) -> [AILaTeXNode] {
        guard depth < maxDepth else {
            let rest = String(cursor.scalars[cursor.index...])
            cursor.index = cursor.scalars.count
            return rest.isEmpty ? [] : [.text(rest, style: .upright)]
        }

        var nodes: [AILaTeXNode] = []

        while let ch = cursor.current {
            if let stopAt, ch == stopAt {
                _ = cursor.advance()
                break
            }

            if ch == "^" || ch == "_" {
                let savedIndex = cursor.index
                var testSup: [AILaTeXNode]?
                var testSub: [AILaTeXNode]?
                parseScripts(into: &cursor, sup: &testSup, sub: &testSub, depth: depth)
                let hasContent = (testSup?.isEmpty == false) || (testSub?.isEmpty == false)
                guard hasContent else {
                    // 末尾悬空的 `^` 或 `_` 安全原样保留
                    cursor.index = savedIndex + 1
                    nodes.append(.text(String(ch), style: .upright))
                    continue
                }

                // 附加到前一个原子节点上；若前面没有节点则作为空基底
                if let last = nodes.popLast() {
                    if case .bigOperator(let symbol, var lower, var upper) = last {
                        if let testSup { upper = (upper ?? []) + testSup }
                        if let testSub { lower = (lower ?? []) + testSub }
                        nodes.append(.bigOperator(symbol: symbol, lower: lower, upper: upper))
                    } else if case .script(let existingBase, var existingSup, var existingSub) = last {
                        if let testSup { existingSup = (existingSup ?? []) + testSup }
                        if let testSub { existingSub = (existingSub ?? []) + testSub }
                        nodes.append(.script(base: existingBase, sup: existingSup, sub: existingSub))
                    } else {
                        nodes.append(.script(base: [last], sup: testSup, sub: testSub))
                    }
                } else {
                    nodes.append(.script(base: [], sup: testSup, sub: testSub))
                }
                continue
            }

            if let atom = parseAtom(&cursor, depth: depth) {
                nodes.append(contentsOf: atom)
            }
        }

        return mergeAdjacentText(nodes)
    }

    private static func parseScripts(
        into cursor: inout Cursor,
        sup: inout [AILaTeXNode]?,
        sub: inout [AILaTeXNode]?,
        depth: Int
    ) {
        var iterations = 0
        while let ch = cursor.current, (ch == "^" || ch == "_"), iterations < 4 {
            iterations += 1
            _ = cursor.advance()
            cursor.skipSpaces()
            let arg = parseSingleArgument(&cursor, depth: depth + 1)
            if ch == "^" {
                if let existing = sup {
                    sup = existing + arg
                } else {
                    sup = arg
                }
            } else {
                if let existing = sub {
                    sub = existing + arg
                } else {
                    sub = arg
                }
            }
        }
    }

    /// 解析单个 LaTeX 参数：优先匹配 `{...}`，否则取单个命令或字符。
    private static func parseSingleArgument(_ cursor: inout Cursor, depth: Int) -> [AILaTeXNode] {
        cursor.skipSpaces()
        guard let ch = cursor.current else { return [] }
        if ch == "{" {
            _ = cursor.advance()
            return parseSequence(&cursor, stopAt: "}", depth: depth)
        }
        return parseAtom(&cursor, depth: depth) ?? []
    }

    /// 解析可选参数 `[...]`，如 `\sqrt[3]{x}`。
    private static func parseOptionalBracketArgument(_ cursor: inout Cursor, depth: Int) -> [AILaTeXNode]? {
        let saved = cursor.index
        cursor.skipSpaces()
        guard cursor.current == "[" else {
            cursor.index = saved
            return nil
        }
        // 确认后续存在闭合 `]`，避免吞掉整段公式
        var scan = cursor.index + 1
        var braceDepth = 0
        var foundClose = false
        while scan < cursor.scalars.count {
            let c = cursor.scalars[scan]
            if c == "{" { braceDepth += 1 }
            else if c == "}" { braceDepth = max(0, braceDepth - 1) }
            else if c == "]" && braceDepth == 0 {
                foundClose = true
                break
            }
            scan += 1
        }
        guard foundClose else {
            cursor.index = saved
            return nil
        }
        _ = cursor.advance() // consume '['
        return parseSequence(&cursor, stopAt: "]", depth: depth + 1)
    }

    private static func parseRawBracedString(_ cursor: inout Cursor) -> (content: String, closed: Bool)? {
        let saved = cursor.index
        cursor.skipSpaces()
        guard cursor.current == "{" else {
            cursor.index = saved
            return nil
        }
        _ = cursor.advance()
        var result = ""
        var depth = 1
        while let ch = cursor.advance() {
            if ch == "\\" {
                if let next = cursor.advance() {
                    if next == "{" || next == "}" || next == "%" || next == "$" || next == "_" || next == "&" {
                        result.append(next)
                    } else {
                        result.append("\\")
                        result.append(next)
                    }
                } else {
                    result.append("\\")
                }
            } else if ch == "{" {
                depth += 1
                result.append(ch)
            } else if ch == "}" {
                depth -= 1
                if depth == 0 {
                    return (result, true)
                }
                result.append(ch)
            } else {
                result.append(ch)
            }
        }
        return (result, false)
    }

    private static func parseAtom(_ cursor: inout Cursor, depth: Int) -> [AILaTeXNode]? {
        guard let ch = cursor.current else { return nil }

        // 分组 `{...}`
        if ch == "{" {
            let startIndex = cursor.index
            _ = cursor.advance()
            // 检查是否闭合；未闭合则安全降级原样保留 `{`
            if hasMatchingBrace(in: cursor.scalars, from: startIndex) {
                return parseSequence(&cursor, stopAt: "}", depth: depth + 1)
            } else {
                return [.text("{", style: .upright)]
            }
        }

        // 多余的 `}` 直接安全显示
        if ch == "}" {
            _ = cursor.advance()
            return [.text("}", style: .upright)]
        }

        // 对齐符 `&` -> 适度留白
        if ch == "&" {
            _ = cursor.advance()
            return [.text("  ", style: .upright)]
        }

        // 空白折叠为单个空格
        if ch == " " || ch == "\t" || ch == "\n" || ch == "\r" {
            cursor.skipSpaces()
            return [.text(" ", style: .upright)]
        }

        // LaTeX 命令 `\...`
        if ch == "\\" {
            return parseCommand(&cursor, depth: depth)
        }

        // 单个普通字符
        _ = cursor.advance()
        if ch == "-" {
            return [.text("−", style: .upright)]
        }
        let style: AILaTeXNode.TextStyle = ch.isLetter && ch.isASCII ? .mathVariable : .upright
        return [.text(String(ch), style: style)]
    }

    private static func hasMatchingBrace(in scalars: [Character], from openIndex: Int) -> Bool {
        var depth = 0
        var i = openIndex
        while i < scalars.count {
            let ch = scalars[i]
            if ch == "\\" {
                i += 2
                continue
            }
            if ch == "{" {
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0 { return true }
            }
            i += 1
        }
        return false
    }

    private static func parseCommand(_ cursor: inout Cursor, depth: Int) -> [AILaTeXNode] {
        _ = cursor.advance() // consume '\'
        guard let first = cursor.current else {
            return [.text("\\", style: .upright)]
        }

        // 换行命令 `\\`
        if first == "\\" {
            _ = cursor.advance()
            // 忽略可选间距如 `\\[4pt]`
            if cursor.current == "[" {
                _ = parseOptionalBracketArgument(&cursor, depth: depth + 1)
            }
            return [.lineBreak]
        }

        // 单字符控制符（非字母）
        if !first.isLetter {
            _ = cursor.advance()
            switch first {
            case ",", ";", ":", " ":
                return [.text(" ", style: .upright)]
            case "!":
                return []
            case "{", "}", "%", "$", "&", "_", "#":
                return [.text(String(first), style: .upright)]
            case "|":
                return [.text("‖", style: .upright)]
            default:
                return [.text("\\\(first)", style: .upright)]
            }
        }

        // 读取完整命令名
        var name = ""
        while let ch = cursor.current, ch.isLetter {
            name.append(ch)
            _ = cursor.advance()
        }

        // 1. `\left` / `\right` / `\big` 系列：剥离修饰词，保留紧随的分隔符
        if name == "left" || name == "right" || name == "big" || name == "Big" || name == "bigg" || name == "Bigg" {
            cursor.skipSpaces()
            if cursor.current == "." {
                _ = cursor.advance()
                return []
            }
            return []
        }

        // 2. 分式 `\frac`, `\dfrac`, `\tfrac`, `\cfrac`
        if name == "frac" || name == "dfrac" || name == "tfrac" || name == "cfrac" {
            let saved = cursor.index
            cursor.skipSpaces()
            guard cursor.current != nil else {
                return [.text("\\\(name)", style: .upright)]
            }
            // 若以 `{` 开头但未闭合，安全降级原样保留
            if cursor.current == "{", !hasMatchingBrace(in: cursor.scalars, from: cursor.index) {
                cursor.index = saved
                return [.text("\\\(name)", style: .upright)]
            }
            let numerator = parseSingleArgument(&cursor, depth: depth + 1)
            cursor.skipSpaces()
            guard cursor.current != nil else {
                cursor.index = saved
                return [.text("\\\(name)", style: .upright)]
            }
            if cursor.current == "{", !hasMatchingBrace(in: cursor.scalars, from: cursor.index) {
                cursor.index = saved
                return [.text("\\\(name)", style: .upright)]
            }
            let denominator = parseSingleArgument(&cursor, depth: depth + 1)
            guard !numerator.isEmpty || !denominator.isEmpty else {
                cursor.index = saved
                return [.text("\\\(name)", style: .upright)]
            }
            return [.fraction(numerator: numerator, denominator: denominator)]
        }

        // 3. 根号 `\sqrt[n]{x}` / `\sqrt{x}`
        if name == "sqrt" {
            let saved = cursor.index
            let rootIndex = parseOptionalBracketArgument(&cursor, depth: depth + 1)
            cursor.skipSpaces()
            guard cursor.current != nil else {
                cursor.index = saved
                return [.text("\\sqrt", style: .upright)]
            }
            if cursor.current == "{", !hasMatchingBrace(in: cursor.scalars, from: cursor.index) {
                cursor.index = saved
                return [.text("\\sqrt", style: .upright)]
            }
            let radicand = parseSingleArgument(&cursor, depth: depth + 1)
            return [.sqrt(index: rootIndex, radicand: radicand)]
        }

        // 4. 二项式系数 `\binom{n}{k}`
        if name == "binom" || name == "dbinom" || name == "tbinom" {
            let saved = cursor.index
            cursor.skipSpaces()
            if cursor.current == "{", hasMatchingBrace(in: cursor.scalars, from: cursor.index) {
                let top = parseSingleArgument(&cursor, depth: depth + 1)
                cursor.skipSpaces()
                if cursor.current == "{", hasMatchingBrace(in: cursor.scalars, from: cursor.index) {
                    let bottom = parseSingleArgument(&cursor, depth: depth + 1)
                    return [
                        .text("(", style: .upright),
                        .fraction(numerator: top, denominator: bottom),
                        .text(")", style: .upright)
                    ]
                }
            }
            cursor.index = saved
            return [.text("\\\(name)", style: .upright)]
        }

        // 5. 黑板粗体 `\mathbb{R}`
        if name == "mathbb" {
            let saved = cursor.index
            if let raw = parseRawBracedString(&cursor), raw.closed {
                let mapped = String(raw.content.map { blackboardBoldMap[$0] ?? $0 })
                return [.text(mapped, style: .upright)]
            }
            cursor.index = saved
            return [.text("\\mathbb", style: .upright)]
        }

        // 6. `\text{...}` / `\mathrm{...}` / `\mathbf{...}` 等剥壳命令
        if let style = textShellCommands[name] {
            let saved = cursor.index
            if let raw = parseRawBracedString(&cursor), raw.closed {
                return [.text(raw.content, style: style)]
            }
            cursor.index = saved
            return [.text("\\\(name)", style: .upright)]
        }

        // 7. 重音修饰 `\hat{x}`, `\vec{v}`, `\bar{x}` 等
        if let combining = accentCombiningMap[name] {
            let saved = cursor.index
            cursor.skipSpaces()
            if cursor.current == "{", !hasMatchingBrace(in: cursor.scalars, from: cursor.index) {
                cursor.index = saved
                return [.text("\\\(name)", style: .upright)]
            }
            let arg = parseSingleArgument(&cursor, depth: depth + 1)
            let plain = renderPlain(arg)
            if plain.count == 1 {
                return [.text(plain + combining, style: .mathVariable)]
            } else if !plain.isEmpty {
                return [.text(plain + combining, style: .upright)]
            }
            return [.text("\\\(name)", style: .upright)]
        }

        // 8. 限制位置修饰 `\limits` / `\nolimits` / `\displaystyle` / `\textstyle` 直接忽略
        if name == "limits" || name == "nolimits" || name == "displaystyle" || name == "textstyle" || name == "scriptstyle" {
            return []
        }

        // 9. 大型算符 `\sum`, `\prod`, `\int` 等
        if bigOperatorCommands.contains(name), let symbol = greekAndSymbols[name] {
            return [.bigOperator(symbol: symbol, lower: nil, upper: nil)]
        }

        // 10. 已知希腊字母与数学符号
        if let symbol = greekAndSymbols[name] {
            return [.text(symbol, style: .upright)]
        }

        // 11. 常见直立函数名（\sin, \cos, \log, \lim, \max...）
        if uprightFunctions.contains(name) {
            return [.text(name, style: .upright)]
        }

        // 12. 未知命令：安全降级，原样保留
        return [.text("\\\(name)", style: .upright)]
    }

    private static func mergeAdjacentText(_ nodes: [AILaTeXNode]) -> [AILaTeXNode] {
        var merged: [AILaTeXNode] = []
        for node in nodes {
            if case .text(let rhs, let rhsStyle) = node,
               case .text(let lhs, let lhsStyle)? = merged.last,
               lhsStyle == rhsStyle {
                merged[merged.count - 1] = .text(lhs + rhs, style: lhsStyle)
            } else {
                merged.append(node)
            }
        }
        return merged
    }

    // MARK: 纯文本 Unicode 渲染

    static func renderPlain(_ nodes: [AILaTeXNode]) -> String {
        var output = ""
        for node in nodes {
            switch node {
            case .text(let value, _):
                output += value
            case .lineBreak:
                output += "\n"
            case .script(let base, let sup, let sub):
                output += renderPlain(base)
                if let sub, !sub.isEmpty {
                    let subText = renderPlain(sub).trimmingCharacters(in: .whitespaces)
                    output += formatScriptPlain(subText, map: subscriptMap, fallbackPrefix: "_")
                }
                if let sup, !sup.isEmpty {
                    let supText = renderPlain(sup).trimmingCharacters(in: .whitespaces)
                    output += formatScriptPlain(supText, map: superscriptMap, fallbackPrefix: "^")
                }
            case .fraction(let num, let den):
                let numText = renderPlain(num).trimmingCharacters(in: .whitespaces)
                let denText = renderPlain(den).trimmingCharacters(in: .whitespaces)
                let wrappedNum = needsFractionParens(numText) ? "(\(numText))" : numText
                let wrappedDen = needsFractionParens(denText) ? "(\(denText))" : denText
                output += "\(wrappedNum)/\(wrappedDen)"
            case .sqrt(let index, let radicand):
                let body = renderPlain(radicand).trimmingCharacters(in: .whitespaces)
                if let index, !index.isEmpty {
                    let idxText = renderPlain(index).trimmingCharacters(in: .whitespaces)
                    output += formatScriptPlain(idxText, map: superscriptMap, fallbackPrefix: "^")
                }
                output += "√(\(body))"
            case .bigOperator(let symbol, let lower, let upper):
                output += symbol
                if let lower, !lower.isEmpty {
                    let lowText = renderPlain(lower).trimmingCharacters(in: .whitespaces)
                    output += formatScriptPlain(lowText, map: subscriptMap, fallbackPrefix: "_")
                }
                if let upper, !upper.isEmpty {
                    let upText = renderPlain(upper).trimmingCharacters(in: .whitespaces)
                    output += formatScriptPlain(upText, map: superscriptMap, fallbackPrefix: "^")
                }
            }
        }
        return output
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func formatScriptPlain(
        _ text: String,
        map: [Character: Character],
        fallbackPrefix: String
    ) -> String {
        guard !text.isEmpty else { return "" }
        let compact = text.replacingOccurrences(of: " ", with: "")
        // 若所有字符均存在对应 Unicode 上下标字符（含已是上下标字符），直接转成精致 Unicode
        var converted = ""
        var allMapped = true
        for ch in compact {
            if let mapped = map[ch] {
                converted.append(mapped)
            } else if map.values.contains(ch) {
                converted.append(ch)
            } else {
                allMapped = false
                break
            }
        }
        if allMapped && !converted.isEmpty {
            return converted
        }
        if compact.count == 1 {
            return "\(fallbackPrefix)\(compact)"
        }
        return "\(fallbackPrefix)(\(compact))"
    }

    private static func needsFractionParens(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.count <= 1 { return false }
        let binaryChars: Set<Character> = ["+", "-", "−", "=", " ", "/"]
        return trimmed.contains(where: { binaryChars.contains($0) })
    }

    // MARK: SwiftUI AttributedString 渲染（含真实 baselineOffset + 缩小字号）

    private static func renderAttributed(
        _ nodes: [AILaTeXNode],
        fontSize: CGFloat,
        foregroundColor: Color?,
        scriptDepth: Int
    ) -> AttributedString {
        var result = AttributedString()
        let scriptScale: CGFloat = scriptDepth == 0 ? 0.72 : 0.80
        let childSize = max(9, fontSize * scriptScale)

        for node in nodes {
            switch node {
            case .text(let value, let style):
                var segment = AttributedString(value)
                segment.font = fontForMathStyle(style, size: fontSize)
                if let foregroundColor {
                    segment.foregroundColor = foregroundColor
                }
                result.append(segment)

            case .lineBreak:
                result.append(AttributedString("\n"))

            case .script(let base, let sup, let sub):
                result.append(
                    renderAttributed(
                        base,
                        fontSize: fontSize,
                        foregroundColor: foregroundColor,
                        scriptDepth: scriptDepth
                    )
                )
                if let sub, !sub.isEmpty {
                    var subAttr = renderAttributed(
                        sub,
                        fontSize: childSize,
                        foregroundColor: foregroundColor,
                        scriptDepth: scriptDepth + 1
                    )
                    subAttr.baselineOffset = -fontSize * 0.22
                    result.append(subAttr)
                }
                if let sup, !sup.isEmpty {
                    var supAttr = renderAttributed(
                        sup,
                        fontSize: childSize,
                        foregroundColor: foregroundColor,
                        scriptDepth: scriptDepth + 1
                    )
                    supAttr.baselineOffset = fontSize * 0.34
                    result.append(supAttr)
                }

            case .fraction(let num, let den):
                let numPlain = renderPlain(num)
                let denPlain = renderPlain(den)
                let wrapNum = needsFractionParens(numPlain)
                let wrapDen = needsFractionParens(denPlain)

                if wrapNum {
                    result.append(styledPiece("(", style: .upright, size: fontSize, color: foregroundColor))
                }
                result.append(
                    renderAttributed(num, fontSize: fontSize, foregroundColor: foregroundColor, scriptDepth: scriptDepth)
                )
                if wrapNum {
                    result.append(styledPiece(")", style: .upright, size: fontSize, color: foregroundColor))
                }
                result.append(styledPiece(" / ", style: .upright, size: fontSize, color: foregroundColor))
                if wrapDen {
                    result.append(styledPiece("(", style: .upright, size: fontSize, color: foregroundColor))
                }
                result.append(
                    renderAttributed(den, fontSize: fontSize, foregroundColor: foregroundColor, scriptDepth: scriptDepth)
                )
                if wrapDen {
                    result.append(styledPiece(")", style: .upright, size: fontSize, color: foregroundColor))
                }

            case .sqrt(let index, let radicand):
                if let index, !index.isEmpty {
                    var idxAttr = renderAttributed(
                        index,
                        fontSize: childSize,
                        foregroundColor: foregroundColor,
                        scriptDepth: scriptDepth + 1
                    )
                    idxAttr.baselineOffset = fontSize * 0.32
                    result.append(idxAttr)
                }
                result.append(styledPiece("√(", style: .upright, size: fontSize, color: foregroundColor))
                result.append(
                    renderAttributed(radicand, fontSize: fontSize, foregroundColor: foregroundColor, scriptDepth: scriptDepth)
                )
                result.append(styledPiece(")", style: .upright, size: fontSize, color: foregroundColor))

            case .bigOperator(let symbol, let lower, let upper):
                result.append(styledPiece(symbol, style: .upright, size: fontSize * 1.12, color: foregroundColor))
                if let lower, !lower.isEmpty {
                    var lowAttr = renderAttributed(
                        lower,
                        fontSize: childSize,
                        foregroundColor: foregroundColor,
                        scriptDepth: scriptDepth + 1
                    )
                    lowAttr.baselineOffset = -fontSize * 0.24
                    result.append(lowAttr)
                }
                if let upper, !upper.isEmpty {
                    var upAttr = renderAttributed(
                        upper,
                        fontSize: childSize,
                        foregroundColor: foregroundColor,
                        scriptDepth: scriptDepth + 1
                    )
                    upAttr.baselineOffset = fontSize * 0.34
                    result.append(upAttr)
                }
            }
        }
        return result
    }

    private static func styledPiece(
        _ value: String,
        style: AILaTeXNode.TextStyle,
        size: CGFloat,
        color: Color?
    ) -> AttributedString {
        var piece = AttributedString(value)
        piece.font = fontForMathStyle(style, size: size)
        if let color { piece.foregroundColor = color }
        return piece
    }

    static func fontForMathStyle(_ style: AILaTeXNode.TextStyle, size: CGFloat) -> Font {
        switch style {
        case .mathVariable, .italic:
            return .system(size: size, weight: .regular, design: .serif).italic()
        case .upright:
            return .system(size: size, weight: .regular, design: .serif)
        case .bold:
            return .system(size: size, weight: .semibold, design: .serif)
        }
    }
}

// MARK: - Markdown + LaTeX 块级与行内解析器

/// 纯 Swift Markdown + LaTeX 解析器（零 WebView、零回溯卡顿、流式安全降级）。
enum AIMarkdownMathParser {
    private static let maxBlockquoteDepth = 6
    private static let maxInlineDepth = 6

    /// 将完整 Markdown 文本解析为块级 AST。
    static func parse(_ source: String) -> [AIMarkdownBlock] {
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        return parseBlocks(lines, depth: 0)
    }

    /// 将单段文本解析为行内 AST（含加粗、斜体、删除线、行内代码、链接与行内公式）。
    static func parseInlines(_ text: String) -> [AIMarkdownInline] {
        parseInlineSequence(text, depth: 0)
    }

    // MARK: 块级解析

    private static func parseBlocks(_ lines: [String], depth: Int) -> [AIMarkdownBlock] {
        var blocks: [AIMarkdownBlock] = []
        var i = 0
        let count = lines.count

        while i < count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 1. 空行跳过
            if trimmed.isEmpty {
                i += 1
                continue
            }

            // 2. 围栏代码块（``` 或 ~~~）；流式未闭合时自动收到末尾安全渲染
            if let fence = parseFenceOpening(trimmed) {
                var codeLines: [String] = []
                i += 1
                while i < count {
                    let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                    if isFenceClosing(candidate, marker: fence.marker, length: fence.length) {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                blocks.append(.codeBlock(language: fence.language, code: codeLines.joined(separator: "\n")))
                continue
            }

            // 3. 块级数学公式 `$$...$$`
            if let (mathBlock, nextIndex) = tryParseDollarMathBlock(lines: lines, start: i) {
                blocks.append(mathBlock)
                i = nextIndex
                continue
            }

            // 4. 块级数学公式 `\[...\]`
            if let (mathBlock, nextIndex) = tryParseBracketMathBlock(lines: lines, start: i) {
                blocks.append(mathBlock)
                i = nextIndex
                continue
            }

            // 5. 标题 `#`–`######`
            if let heading = parseHeading(trimmed) {
                blocks.append(heading)
                i += 1
                continue
            }

            // 6. 分割线 `---` / `***` / `___`
            if isThematicBreak(trimmed) {
                blocks.append(.thematicBreak)
                i += 1
                continue
            }

            // 7. 引用块 `>`
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix(">") {
                        var stripped = String(t.dropFirst())
                        if stripped.hasPrefix(" ") { stripped.removeFirst() }
                        quoteLines.append(stripped)
                        i += 1
                    } else {
                        break
                    }
                }
                if depth < maxBlockquoteDepth {
                    let nested = parseBlocks(quoteLines, depth: depth + 1)
                    if !nested.isEmpty {
                        blocks.append(.blockquote(blocks: nested))
                    }
                } else {
                    let fallback = quoteLines.joined(separator: "\n")
                    blocks.append(.paragraph(inlines: parseInlines(fallback)))
                }
                continue
            }

            // 8. Markdown 表格（表头 + 分隔行）
            if i + 1 < count,
               let alignments = parseTableSeparator(lines[i + 1]),
               let headerCells = splitTableRow(lines[i]),
               !headerCells.isEmpty {
                let columnCount = max(headerCells.count, alignments.count)
                let normalizedHeaders = padRow(headerCells, to: columnCount).map { parseInlines($0) }
                let normalizedAlignments = padAlignments(alignments, to: columnCount)
                var bodyRows: [[[AIMarkdownInline]]] = []
                i += 2
                while i < count {
                    let rowTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    guard !rowTrimmed.isEmpty, rowTrimmed.contains("|"),
                          let cells = splitTableRow(lines[i])
                    else { break }
                    bodyRows.append(padRow(cells, to: columnCount).map { parseInlines($0) })
                    i += 1
                }
                blocks.append(
                    .table(headers: normalizedHeaders, alignments: normalizedAlignments, rows: bodyRows)
                )
                continue
            }

            // 9. 无序列表 `- `, `* `, `+ `
            if parseUnorderedListItem(line) != nil {
                var items: [AIMarkdownListItem] = []
                while i < count, let content = parseUnorderedListItem(lines[i]) {
                    items.append(AIMarkdownListItem(ordinal: nil, inlines: parseInlines(content)))
                    i += 1
                }
                blocks.append(.unorderedList(items: items))
                continue
            }

            // 10. 有序列表 `1. `
            if parseOrderedListItem(line) != nil {
                var items: [AIMarkdownListItem] = []
                while i < count, let item = parseOrderedListItem(lines[i]) {
                    items.append(AIMarkdownListItem(ordinal: item.ordinal, inlines: parseInlines(item.content)))
                    i += 1
                }
                blocks.append(.orderedList(items: items))
                continue
            }

            // 11. 普通段落（合并连续非特殊行；如行内夹带 `$$...$$` 则拆分为段落+公式块）
            var paragraphLines: [String] = []
            while i < count {
                let current = lines[i]
                let currentTrimmed = current.trimmingCharacters(in: .whitespaces)
                if currentTrimmed.isEmpty { break }
                if !paragraphLines.isEmpty {
                    if isBlockStarter(lines: lines, index: i) { break }
                }
                paragraphLines.append(current)
                i += 1
            }
            let joined = paragraphLines.joined(separator: "\n")
            blocks.append(contentsOf: splitInlineDisplayMathBlocks(in: joined))
        }

        return blocks
    }

    private static func isBlockStarter(lines: [String], index: Int) -> Bool {
        let line = lines[index]
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if parseFenceOpening(trimmed) != nil { return true }
        if parseHeading(trimmed) != nil { return true }
        if isThematicBreak(trimmed) { return true }
        if trimmed.hasPrefix(">") { return true }
        if parseUnorderedListItem(line) != nil { return true }
        if parseOrderedListItem(line) != nil { return true }
        if tryParseDollarMathBlock(lines: lines, start: index) != nil { return true }
        if tryParseBracketMathBlock(lines: lines, start: index) != nil { return true }
        if index + 1 < lines.count,
           parseTableSeparator(lines[index + 1]) != nil,
           splitTableRow(line) != nil {
            return true
        }
        return false
    }

    private static func parseFenceOpening(_ trimmed: String) -> (marker: Character, length: Int, language: String?)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        var length = 0
        for ch in trimmed {
            if ch == first { length += 1 } else { break }
        }
        guard length >= 3 else { return nil }
        let info = String(trimmed.dropFirst(length)).trimmingCharacters(in: .whitespaces)
        // 若反引号围栏的 info 字符串本身再包含反引号，则是行内代码而非代码块
        if first == "`" && info.contains("`") { return nil }
        let lang = info.split(whereSeparator: { $0.isWhitespace }).first.map(String.init)
        return (first, length, lang?.isEmpty == true ? nil : lang)
    }

    private static func isFenceClosing(_ trimmed: String, marker: Character, length: Int) -> Bool {
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0 == marker }) else { return false }
        return trimmed.count >= length
    }

    /// 解析 `$$...$$` 块级公式；如果未闭合，返回 nil 使其安全降级为普通段落原样显示。
    private static func tryParseDollarMathBlock(
        lines: [String],
        start: Int
    ) -> (AIMarkdownBlock, Int)? {
        let trimmed = lines[start].trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("$$") else { return nil }

        let afterOpen = String(trimmed.dropFirst(2))
        // 情况 A：单行 `$$ ... $$`
        if let closeRange = afterOpen.range(of: "$$") {
            let trailing = String(afterOpen[closeRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            if trailing.isEmpty {
                let formula = String(afterOpen[..<closeRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                if !formula.isEmpty {
                    return (.mathBlock(latex: formula), start + 1)
                }
            }
            return nil
        }

        // 情况 B：多行 `$$\n...\n$$`
        var bodyLines: [String] = []
        if !afterOpen.trimmingCharacters(in: .whitespaces).isEmpty {
            bodyLines.append(afterOpen)
        }
        var j = start + 1
        while j < lines.count {
            let lineTrimmed = lines[j].trimmingCharacters(in: .whitespaces)
            if let closeRange = lineTrimmed.range(of: "$$") {
                let beforeClose = String(lineTrimmed[..<closeRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                if !beforeClose.isEmpty {
                    bodyLines.append(beforeClose)
                }
                let formula = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                return (.mathBlock(latex: formula), j + 1)
            }
            bodyLines.append(lines[j])
            j += 1
        }

        // 未找到闭合 `$$`：安全降级，原样按普通段落渲染
        return nil
    }

    /// 解析 `\[...\]` 块级公式；未闭合时返回 nil 安全降级。
    private static func tryParseBracketMathBlock(
        lines: [String],
        start: Int
    ) -> (AIMarkdownBlock, Int)? {
        let trimmed = lines[start].trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("\\[") else { return nil }

        let afterOpen = String(trimmed.dropFirst(2))
        if let closeRange = afterOpen.range(of: "\\]") {
            let trailing = String(afterOpen[closeRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            if trailing.isEmpty {
                let formula = String(afterOpen[..<closeRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                if !formula.isEmpty {
                    return (.mathBlock(latex: formula), start + 1)
                }
            }
            return nil
        }

        var bodyLines: [String] = []
        if !afterOpen.trimmingCharacters(in: .whitespaces).isEmpty {
            bodyLines.append(afterOpen)
        }
        var j = start + 1
        while j < lines.count {
            let lineTrimmed = lines[j].trimmingCharacters(in: .whitespaces)
            if let closeRange = lineTrimmed.range(of: "\\]") {
                let beforeClose = String(lineTrimmed[..<closeRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                if !beforeClose.isEmpty {
                    bodyLines.append(beforeClose)
                }
                let formula = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                return (.mathBlock(latex: formula), j + 1)
            }
            bodyLines.append(lines[j])
            j += 1
        }

        return nil
    }

    /// 将段落中夹带的完整 `$$...$$` 或 `\[...\]`（排除行内反引号内）拆出为独立公式块。
    private static func splitInlineDisplayMathBlocks(in paragraph: String) -> [AIMarkdownBlock] {
        guard paragraph.contains("$$") || paragraph.contains("\\[") else {
            return [.paragraph(inlines: parseInlines(paragraph))]
        }

        var results: [AIMarkdownBlock] = []
        let chars = Array(paragraph)
        var segmentStart = 0
        var i = 0
        var inBackticks = 0

        while i < chars.count {
            if chars[i] == "`" {
                var ticks = 0
                while i + ticks < chars.count, chars[i + ticks] == "`" { ticks += 1 }
                if inBackticks == 0 {
                    inBackticks = ticks
                } else if inBackticks == ticks {
                    inBackticks = 0
                }
                i += ticks
                continue
            }

            if inBackticks == 0 {
                // 检查未转义 `$$`
                let isEscaped = i > 0 && chars[i - 1] == "\\"
                if !isEscaped && i + 1 < chars.count && chars[i] == "$" && chars[i + 1] == "$" {
                    if let closeIdx = findUnescapedSequence(["$", "$"], in: chars, from: i + 2) {
                        let formula = String(chars[(i + 2)..<closeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !formula.isEmpty {
                            let before = String(chars[segmentStart..<i]).trimmingCharacters(in: .whitespacesAndNewlines)
                            if !before.isEmpty {
                                results.append(.paragraph(inlines: parseInlines(before)))
                            }
                            results.append(.mathBlock(latex: formula))
                            i = closeIdx + 2
                            segmentStart = i
                            continue
                        }
                    }
                }

                // 检查 `\[ ... \]`
                if i + 1 < chars.count && chars[i] == "\\" && chars[i + 1] == "[" {
                    if let closeIdx = findUnescapedSequence(["\\", "]"], in: chars, from: i + 2) {
                        let formula = String(chars[(i + 2)..<closeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !formula.isEmpty {
                            let before = String(chars[segmentStart..<i]).trimmingCharacters(in: .whitespacesAndNewlines)
                            if !before.isEmpty {
                                results.append(.paragraph(inlines: parseInlines(before)))
                            }
                            results.append(.mathBlock(latex: formula))
                            i = closeIdx + 2
                            segmentStart = i
                            continue
                        }
                    }
                }
            }
            i += 1
        }

        let trailing = String(chars[segmentStart...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !trailing.isEmpty {
            results.append(.paragraph(inlines: parseInlines(trailing)))
        }
        return results.isEmpty ? [.paragraph(inlines: parseInlines(paragraph))] : results
    }

    private static func findUnescapedSequence(
        _ target: [Character],
        in chars: [Character],
        from start: Int
    ) -> Int? {
        guard !target.isEmpty, start + target.count <= chars.count else { return nil }
        var i = start
        while i + target.count <= chars.count {
            var matched = true
            for k in 0..<target.count {
                if chars[i + k] != target[k] {
                    matched = false
                    break
                }
            }
            if matched {
                // 对 `$$` 检查前置反斜杠；对 `\]` 本身以反斜杠开头则看前一个不是反斜杠
                if i > start && chars[i - 1] == "\\" {
                    i += 1
                    continue
                }
                return i
            }
            i += 1
        }
        return nil
    }

    private static func parseHeading(_ trimmed: String) -> AIMarkdownBlock? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let rest = String(trimmed.dropFirst(hashes))
        guard rest.first == " " || rest.first == "\t" else { return nil }
        let content = rest.trimmingCharacters(in: .whitespaces)
        guard !content.isEmpty else { return nil }
        return .heading(level: hashes, inlines: parseInlines(content))
    }

    private static func isThematicBreak(_ trimmed: String) -> Bool {
        let stripped = trimmed.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3, let first = stripped.first,
              first == "-" || first == "*" || first == "_"
        else { return false }
        return stripped.allSatisfy { $0 == first }
    }

    private static func parseUnorderedListItem(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return nil }
        let first = trimmed.first!
        guard first == "-" || first == "*" || first == "+" else { return nil }
        let secondIndex = trimmed.index(after: trimmed.startIndex)
        guard trimmed[secondIndex] == " " || trimmed[secondIndex] == "\t" else { return nil }
        return String(trimmed[trimmed.index(after: secondIndex)...]).trimmingCharacters(in: .whitespaces)
    }

    private static func parseOrderedListItem(_ line: String) -> (ordinal: Int, content: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        var digitCount = 0
        for ch in trimmed {
            if ch.isNumber && ch.isASCII { digitCount += 1 } else { break }
        }
        guard digitCount >= 1, digitCount <= 6 else { return nil }
        let dotIdx = trimmed.index(trimmed.startIndex, offsetBy: digitCount)
        guard dotIdx < trimmed.endIndex, trimmed[dotIdx] == "." else { return nil }
        let spaceIdx = trimmed.index(after: dotIdx)
        guard spaceIdx < trimmed.endIndex,
              trimmed[spaceIdx] == " " || trimmed[spaceIdx] == "\t"
        else { return nil }
        let ordinal = Int(trimmed[..<dotIdx]) ?? 1
        let content = String(trimmed[trimmed.index(after: spaceIdx)...]).trimmingCharacters(in: .whitespaces)
        return (ordinal, content)
    }

    private static func parseTableSeparator(_ line: String) -> [AITableAlignment]? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|"), trimmed.contains("-") else { return nil }
        guard let cells = splitTableRow(trimmed), !cells.isEmpty else { return nil }
        var alignments: [AITableAlignment] = []
        for rawCell in cells {
            let cell = rawCell.trimmingCharacters(in: .whitespaces)
            guard !cell.isEmpty else { return nil }
            let startsColon = cell.hasPrefix(":")
            let endsColon = cell.hasSuffix(":")
            var inner = cell
            if startsColon { inner.removeFirst() }
            if endsColon && !inner.isEmpty { inner.removeLast() }
            guard inner.count >= 1, inner.allSatisfy({ $0 == "-" }) else { return nil }
            if startsColon && endsColon {
                alignments.append(.center)
            } else if endsColon {
                alignments.append(.trailing)
            } else {
                alignments.append(.leading)
            }
        }
        return alignments
    }

    private static func splitTableRow(_ line: String) -> [String]? {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") else { return nil }
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") && !trimmed.hasSuffix("\\|") { trimmed.removeLast() }

        var cells: [String] = []
        var current = ""
        let chars = Array(trimmed)
        var i = 0
        var inCode = false
        while i < chars.count {
            let ch = chars[i]
            if ch == "`" {
                inCode.toggle()
                current.append(ch)
                i += 1
                continue
            }
            if ch == "\\" && i + 1 < chars.count && chars[i + 1] == "|" {
                current.append("|")
                i += 2
                continue
            }
            if ch == "|" && !inCode {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
            i += 1
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func padRow(_ cells: [String], to count: Int) -> [String] {
        if cells.count == count { return cells }
        if cells.count > count { return Array(cells.prefix(count)) }
        return cells + Array(repeating: "", count: count - cells.count)
    }

    private static func padAlignments(_ alignments: [AITableAlignment], to count: Int) -> [AITableAlignment] {
        if alignments.count == count { return alignments }
        if alignments.count > count { return Array(alignments.prefix(count)) }
        return alignments + Array(repeating: .leading, count: count - alignments.count)
    }

    // MARK: 行内解析

    private static func parseInlineSequence(_ text: String, depth: Int) -> [AIMarkdownInline] {
        guard depth < maxInlineDepth else {
            return text.isEmpty ? [] : [.text(text)]
        }

        let chars = Array(text)
        var nodes: [AIMarkdownInline] = []
        var buffer = ""
        var i = 0

        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            nodes.append(.text(buffer))
            buffer = ""
        }

        while i < chars.count {
            let ch = chars[i]

            // 1. 反斜杠转义与 `\(...\)` 行内数学公式
            if ch == "\\" {
                if i + 1 < chars.count && chars[i + 1] == "(" {
                    if let closeIdx = findUnescapedSequence(["\\", ")"], in: chars, from: i + 2) {
                        let formula = String(chars[(i + 2)..<closeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !formula.isEmpty {
                            flushBuffer()
                            nodes.append(.inlineMath(formula))
                            i = closeIdx + 2
                            continue
                        }
                    }
                    // 未闭合 `\(`：安全降级，原样保留
                    buffer.append("\\")
                    buffer.append("(")
                    i += 2
                    continue
                }

                // 常见 Markdown 转义字符（`\$`, `\*`, `\_`, `` \` ``, `\\`, `\[`, `\]`）
                if i + 1 < chars.count {
                    let next = chars[i + 1]
                    if "$*_`\\[]()~#".contains(next) {
                        buffer.append(next)
                        i += 2
                        continue
                    }
                }
                buffer.append(ch)
                i += 1
                continue
            }

            // 2. 行内代码 `` `...` ``
            if ch == "`" {
                var tickCount = 0
                while i + tickCount < chars.count && chars[i + tickCount] == "`" {
                    tickCount += 1
                }
                if let closeIdx = findClosingBackticks(count: tickCount, in: chars, from: i + tickCount) {
                    var code = String(chars[(i + tickCount)..<closeIdx])
                    if code.count >= 2 && code.hasPrefix(" ") && code.hasSuffix(" ")
                        && !code.allSatisfy({ $0 == " " }) {
                        code.removeFirst()
                        code.removeLast()
                    }
                    flushBuffer()
                    nodes.append(.code(code))
                    i = closeIdx + tickCount
                    continue
                }
                buffer.append(contentsOf: repeatElement("`", count: tickCount))
                i += tickCount
                continue
            }

            // 3. 行内数学公式 `$...$`（严格防止将 `$20`、`$5.5` 等金额误判为公式）
            if ch == "$" {
                // 避免把未配对的 `$$` 当作空行内公式
                if i + 1 < chars.count && chars[i + 1] == "$" {
                    buffer.append("$$")
                    i += 2
                    continue
                }
                if let (formula, nextIndex) = tryParseInlineDollarMath(in: chars, openIndex: i) {
                    flushBuffer()
                    nodes.append(.inlineMath(formula))
                    i = nextIndex
                    continue
                }
                buffer.append("$")
                i += 1
                continue
            }

            // 4. 链接 `[label](url)`
            if ch == "[" {
                if let (label, url, nextIndex) = tryParseLink(in: chars, openIndex: i) {
                    flushBuffer()
                    nodes.append(.link(label: label, url: url))
                    i = nextIndex
                    continue
                }
                buffer.append(ch)
                i += 1
                continue
            }

            // 5. 删除线 `~~...~~`
            if ch == "~" && i + 1 < chars.count && chars[i + 1] == "~" {
                if let closeIdx = findClosingDelimiter(["~", "~"], in: chars, from: i + 2) {
                    let inner = String(chars[(i + 2)..<closeIdx])
                    if !inner.isEmpty {
                        flushBuffer()
                        nodes.append(.strikethrough(parseInlineSequence(inner, depth: depth + 1)))
                        i = closeIdx + 2
                        continue
                    }
                }
                buffer.append("~~")
                i += 2
                continue
            }

            // 6. 粗斜体 `***...***` / 粗体 `**...**` / 斜体 `*...*`
            if ch == "*" {
                if i + 2 < chars.count && chars[i + 1] == "*" && chars[i + 2] == "*" {
                    if let closeIdx = findClosingDelimiter(["*", "*", "*"], in: chars, from: i + 3) {
                        let inner = String(chars[(i + 3)..<closeIdx])
                        if !inner.isEmpty && !inner.hasPrefix(" ") && !inner.hasSuffix(" ") {
                            flushBuffer()
                            nodes.append(.boldItalic(parseInlineSequence(inner, depth: depth + 1)))
                            i = closeIdx + 3
                            continue
                        }
                    }
                }
                if i + 1 < chars.count && chars[i + 1] == "*" {
                    if let closeIdx = findClosingDelimiter(["*", "*"], in: chars, from: i + 2) {
                        let inner = String(chars[(i + 2)..<closeIdx])
                        if !inner.isEmpty && !inner.hasPrefix(" ") && !inner.hasSuffix(" ") {
                            flushBuffer()
                            nodes.append(.bold(parseInlineSequence(inner, depth: depth + 1)))
                            i = closeIdx + 2
                            continue
                        }
                    }
                }
                if let closeIdx = findClosingSingleEmphasis("*", in: chars, from: i + 1) {
                    let inner = String(chars[(i + 1)..<closeIdx])
                    if !inner.isEmpty && !inner.hasPrefix(" ") && !inner.hasSuffix(" ") {
                        flushBuffer()
                        nodes.append(.italic(parseInlineSequence(inner, depth: depth + 1)))
                        i = closeIdx + 1
                        continue
                    }
                }
                buffer.append(ch)
                i += 1
                continue
            }

            // 7. 下划线粗体 `__...__` / 斜体 `_..._`（避免打断 snake_case 标识符）
            if ch == "_" {
                let prevIsWord = i > 0 && isASCIIWordCharacter(chars[i - 1])
                if !prevIsWord {
                    if i + 1 < chars.count && chars[i + 1] == "_" {
                        if let closeIdx = findClosingDelimiter(["_", "_"], in: chars, from: i + 2) {
                            let afterIsWord = closeIdx + 2 < chars.count && isASCIIWordCharacter(chars[closeIdx + 2])
                            let inner = String(chars[(i + 2)..<closeIdx])
                            if !afterIsWord && !inner.isEmpty && !inner.hasPrefix(" ") && !inner.hasSuffix(" ") {
                                flushBuffer()
                                nodes.append(.bold(parseInlineSequence(inner, depth: depth + 1)))
                                i = closeIdx + 2
                                continue
                            }
                        }
                    }
                    if let closeIdx = findClosingSingleEmphasis("_", in: chars, from: i + 1) {
                        let afterIsWord = closeIdx + 1 < chars.count && isASCIIWordCharacter(chars[closeIdx + 1])
                        let inner = String(chars[(i + 1)..<closeIdx])
                        if !afterIsWord && !inner.isEmpty && !inner.hasPrefix(" ") && !inner.hasSuffix(" ") {
                            flushBuffer()
                            nodes.append(.italic(parseInlineSequence(inner, depth: depth + 1)))
                            i = closeIdx + 1
                            continue
                        }
                    }
                }
                buffer.append(ch)
                i += 1
                continue
            }

            buffer.append(ch)
            i += 1
        }

        flushBuffer()
        return nodes
    }

    /// 尝试解析行内 `$...$`，严格遵循 Pandoc / KaTeX 边界规则 + 金额防误判。
    private static func tryParseInlineDollarMath(
        in chars: [Character],
        openIndex: Int
    ) -> (formula: String, nextIndex: Int)? {
        let start = openIndex + 1
        guard start < chars.count else { return nil }

        // 规则 1：开 `$` 后不能紧跟空白或换行
        let firstChar = chars[start]
        if firstChar.isWhitespace || firstChar == "\n" { return nil }

        // 查找同一行内第一个未转义 `$`（行内公式内部不能包含未转义 `$`）
        var j = start
        var closeIndex: Int?
        while j < chars.count {
            let c = chars[j]
            if c == "\n" {
                // 不跨行配对，避免前面孤立的 `$20` 误配后面行的 `$`
                return nil
            }
            if c == "\\" && j + 1 < chars.count {
                j += 2
                continue
            }
            if c == "$" {
                closeIndex = j
                break
            }
            j += 1
        }

        guard let end = closeIndex, end > start else { return nil }

        // 规则 2：闭 `$` 前不能紧跟空白（如 `$20 to $30`）
        if chars[end - 1].isWhitespace { return nil }

        // 规则 3：闭 `$` 后不能紧跟数字（如 `$20-$30`、`$5.5/$10.5`、`$20,$30`）
        if end + 1 < chars.count && chars[end + 1].isASCII && chars[end + 1].isNumber {
            return nil
        }

        let candidate = String(chars[start..<end])
        guard !candidate.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }

        // 规则 4：防止中文/英文无空格金额误判（例如 `价格$20，公式$a+b$` 或 `$20 per unit ($n$)`）
        if looksLikeCurrencyProse(candidate) {
            return nil
        }

        return (candidate, end + 1)
    }

    /// 判断候选内容是否明显是以金额开头夹杂自然语言散文（而非数学表达式）。
    private static func looksLikeCurrencyProse(_ candidate: String) -> Bool {
        let chars = Array(candidate)
        guard let first = chars.first, first.isASCII && first.isNumber else {
            return false
        }

        // 跳过前导数字、小数点与千分位逗号（如 `20`、`5.5`、`1,000`）
        var idx = 0
        while idx < chars.count,
              (chars[idx].isASCII && chars[idx].isNumber) || chars[idx] == "." || chars[idx] == "," {
            idx += 1
        }
        guard idx < chars.count else {
            // 纯数字如 `$0$`、`$3.14$` 允许作为数学常量
            return false
        }

        // 若包含明确的 LaTeX 命令或数学算符，则认为是合法公式（如 `$2x + 1$`、`$20\text{ m}$`）
        let hasLaTeXCommand = candidate.contains("\\")
        let mathOperators: Set<Character> = ["=", "+", "^", "_", "<", ">", "*", "/"]
        let hasMathOperator = candidate.contains(where: { mathOperators.contains($0) })
        if hasLaTeXCommand { return false }

        let remainder = String(chars[idx...])

        // 情况 A：数字后紧跟中文字符或中文标点（且无 `\text{}`），例如 `20，公式`、`5.5元`
        if remainder.unicodeScalars.contains(where: { isCJKScalar($0) }) {
            return true
        }

        // 情况 B：数字后紧跟空白 + 多个英文散文词且不含数学算符（例如 `20 per unit (`、`5.5 dollars and`）
        if !hasMathOperator {
            if chars[idx].isWhitespace {
                let words = remainder
                    .split(whereSeparator: { !$0.isLetter })
                    .filter { $0.count >= 2 }
                if !words.isEmpty {
                    return true
                }
            }
            // 未闭合左括号也是跨句金额误配特征（如 `$20 ($x$)`）
            if hasUnbalancedParentheses(candidate) {
                return true
            }
        }

        return false
    }

    private static func isCJKScalar(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, // CJK Unified Ideographs
             0x3400...0x4DBF, // CJK Extension A
             0x3000...0x303F, // CJK Symbols and Punctuation
             0xFF00...0xFFEF: // Fullwidth Forms
            return true
        default:
            return false
        }
    }

    private static func hasUnbalancedParentheses(_ text: String) -> Bool {
        var depth = 0
        for ch in text {
            if ch == "(" { depth += 1 }
            else if ch == ")" {
                depth -= 1
                if depth < 0 { return true }
            }
        }
        return depth != 0
    }

    private static func findClosingBackticks(count: Int, in chars: [Character], from start: Int) -> Int? {
        var i = start
        while i < chars.count {
            if chars[i] == "`" {
                var run = 0
                while i + run < chars.count && chars[i + run] == "`" { run += 1 }
                if run == count { return i }
                i += run
            } else {
                i += 1
            }
        }
        return nil
    }

    private static func findClosingDelimiter(_ delimiter: [Character], in chars: [Character], from start: Int) -> Int? {
        var i = start
        var inCode = false
        while i + delimiter.count <= chars.count {
            if chars[i] == "\\" && i + 1 < chars.count {
                i += 2
                continue
            }
            if chars[i] == "`" {
                inCode.toggle()
                i += 1
                continue
            }
            if !inCode {
                var matched = true
                for k in 0..<delimiter.count {
                    if chars[i + k] != delimiter[k] {
                        matched = false
                        break
                    }
                }
                if matched { return i }
            }
            i += 1
        }
        return nil
    }

    private static func findClosingSingleEmphasis(_ marker: Character, in chars: [Character], from start: Int) -> Int? {
        var i = start
        var inCode = false
        while i < chars.count {
            if chars[i] == "\\" && i + 1 < chars.count {
                i += 2
                continue
            }
            if chars[i] == "`" {
                inCode.toggle()
                i += 1
                continue
            }
            if !inCode && chars[i] == marker {
                // 跳过成对的双标记 `**` / `__`
                if i + 1 < chars.count && chars[i + 1] == marker {
                    i += 2
                    continue
                }
                return i
            }
            i += 1
        }
        return nil
    }

    private static func tryParseLink(
        in chars: [Character],
        openIndex: Int
    ) -> (label: String, url: String, nextIndex: Int)? {
        var i = openIndex + 1
        var bracketDepth = 1
        while i < chars.count && bracketDepth > 0 {
            if chars[i] == "\\" && i + 1 < chars.count {
                i += 2
                continue
            }
            if chars[i] == "[" { bracketDepth += 1 }
            else if chars[i] == "]" { bracketDepth -= 1 }
            if bracketDepth > 0 { i += 1 }
        }
        guard bracketDepth == 0, i < chars.count, chars[i] == "]" else { return nil }
        let label = String(chars[(openIndex + 1)..<i])
        let parenStart = i + 1
        guard parenStart < chars.count, chars[parenStart] == "(" else { return nil }

        var j = parenStart + 1
        var parenDepth = 1
        while j < chars.count && parenDepth > 0 {
            if chars[j] == "\\" && j + 1 < chars.count {
                j += 2
                continue
            }
            if chars[j] == "(" { parenDepth += 1 }
            else if chars[j] == ")" { parenDepth -= 1 }
            if parenDepth > 0 { j += 1 }
        }
        guard parenDepth == 0, j < chars.count, chars[j] == ")" else { return nil }
        let url = String(chars[(parenStart + 1)..<j]).trimmingCharacters(in: .whitespaces)
        guard !url.isEmpty else { return nil }
        return (label, url, j + 1)
    }

    private static func isASCIIWordCharacter(_ ch: Character) -> Bool {
        ch.isASCII && (ch.isLetter || ch.isNumber)
    }
}

// MARK: - 原生 SwiftUI 渲染视图

/// 100% 原生 SwiftUI Markdown + LaTeX 数学公式渲染视图（适配浅色/深色模式，无 WKWebView）。
struct AIMarkdownMathView: View {
    let content: String
    var fontSize: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    init(_ content: String, fontSize: CGFloat = 15) {
        self.content = content
        self.fontSize = fontSize
    }

    init(content: String, fontSize: CGFloat = 15) {
        self.content = content
        self.fontSize = fontSize
    }

    var body: some View {
        let blocks = AIMarkdownMathParser.parse(content)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: AIMarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let inlines):
            let size = headingFontSize(level)
            Text(buildAttributedInlines(inlines, baseSize: size, defaultWeight: .semibold))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(.top, level <= 2 ? 4 : 2)

        case .paragraph(let inlines):
            Text(buildAttributedInlines(inlines, baseSize: fontSize, defaultWeight: .regular))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)

        case .unorderedList(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                            .font(.system(size: fontSize, weight: .bold))
                            .foregroundStyle(.secondary)
                        Text(buildAttributedInlines(item.inlines, baseSize: fontSize, defaultWeight: .regular))
                            .lineSpacing(3.5)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(.leading, 4)

        case .orderedList(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(item.ordinal ?? (index + 1)).")
                            .font(.system(size: fontSize - 1, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 18, alignment: .trailing)
                        Text(buildAttributedInlines(item.inlines, baseSize: fontSize, defaultWeight: .regular))
                            .lineSpacing(3.5)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(.leading, 2)

        case .blockquote(let nestedBlocks):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.accentColor.opacity(0.65))
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(nestedBlocks.enumerated()), id: \.offset) { _, nested in
                        AnyView(blockView(nested))
                    }
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .background(
                Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )

        case .codeBlock(let language, let code):
            AICodeBlockCardView(language: language, code: code)

        case .table(let headers, let alignments, let rows):
            AIMarkdownTableView(
                headers: headers,
                alignments: alignments,
                rows: rows,
                fontSize: max(12.5, fontSize - 1.5),
                renderInline: { inlines, isHeader in
                    buildAttributedInlines(
                        inlines,
                        baseSize: max(12.5, fontSize - 1.5),
                        defaultWeight: isHeader ? .semibold : .regular
                    )
                }
            )

        case .mathBlock(let latex):
            AIMathBlockCardView(latex: latex, baseFontSize: fontSize + 2)

        case .thematicBreak:
            Divider()
                .padding(.vertical, 4)
        }
    }

    private func headingFontSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: return fontSize + 6
        case 2: return fontSize + 4
        case 3: return fontSize + 2
        default: return fontSize + 0.5
        }
    }

    // MARK: 行内 AttributedString 组装

    private func buildAttributedInlines(
        _ inlines: [AIMarkdownInline],
        baseSize: CGFloat,
        defaultWeight: Font.Weight,
        isBold: Bool = false,
        isItalic: Bool = false,
        isStrikethrough: Bool = false
    ) -> AttributedString {
        var result = AttributedString()
        let effectiveWeight: Font.Weight = isBold ? .bold : defaultWeight
        let codeBackground = colorScheme == .dark
            ? Color.white.opacity(0.11)
            : Color.black.opacity(0.06)

        for inline in inlines {
            switch inline {
            case .text(let value):
                var attr = AttributedString(value)
                var font = Font.system(size: baseSize, weight: effectiveWeight)
                if isItalic { font = font.italic() }
                attr.font = font
                if isStrikethrough {
                    attr.strikethroughStyle = .single
                }
                result.append(attr)

            case .bold(let children):
                result.append(
                    buildAttributedInlines(
                        children,
                        baseSize: baseSize,
                        defaultWeight: defaultWeight,
                        isBold: true,
                        isItalic: isItalic,
                        isStrikethrough: isStrikethrough
                    )
                )

            case .italic(let children):
                result.append(
                    buildAttributedInlines(
                        children,
                        baseSize: baseSize,
                        defaultWeight: defaultWeight,
                        isBold: isBold,
                        isItalic: true,
                        isStrikethrough: isStrikethrough
                    )
                )

            case .boldItalic(let children):
                result.append(
                    buildAttributedInlines(
                        children,
                        baseSize: baseSize,
                        defaultWeight: defaultWeight,
                        isBold: true,
                        isItalic: true,
                        isStrikethrough: isStrikethrough
                    )
                )

            case .strikethrough(let children):
                result.append(
                    buildAttributedInlines(
                        children,
                        baseSize: baseSize,
                        defaultWeight: defaultWeight,
                        isBold: isBold,
                        isItalic: isItalic,
                        isStrikethrough: true
                    )
                )

            case .code(let value):
                var attr = AttributedString(" \(value) ")
                attr.font = .system(size: max(12, baseSize - 1), weight: .regular, design: .monospaced)
                attr.backgroundColor = codeBackground
                if isStrikethrough { attr.strikethroughStyle = .single }
                result.append(attr)

            case .link(let label, let rawURL):
                var attr = AttributedString(label.isEmpty ? rawURL : label)
                var font = Font.system(size: baseSize, weight: effectiveWeight)
                if isItalic { font = font.italic() }
                attr.font = font
                attr.foregroundColor = .accentColor
                attr.underlineStyle = .single
                if let url = URL(string: rawURL) {
                    attr.link = url
                }
                result.append(attr)

            case .inlineMath(let latex):
                let mathAttr = AILaTeXFormatter.attributedString(
                    from: latex,
                    fontSize: baseSize + 0.5
                )
                result.append(mathAttr)
            }
        }

        return result
    }
}

// MARK: - 代码块卡片

private struct AICodeBlockCardView: View {
    let language: String?
    let code: String

    @State private var didCopy = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text((language?.isEmpty == false ? language! : "CODE").uppercased())
                    .font(.caption2.weight(.semibold).monospaced())
                    .foregroundStyle(.secondary)

                Spacer(minLength: 0)

                Button {
                    UIPasteboard.general.string = code
                    withAnimation(.easeInOut(duration: 0.16)) {
                        didCopy = true
                    }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.6))
                        withAnimation(.easeInOut(duration: 0.16)) {
                            didCopy = false
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                        Text(didCopy ? "已复制" : "复制代码")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(didCopy ? Color.green : Color.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(didCopy ? "已复制代码" : "复制代码")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045))

            Divider().opacity(0.45)

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.system(size: 13, weight: .regular, design: .monospaced))
                    .foregroundStyle(.primary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .background(
            colorScheme == .dark
                ? Color(uiColor: UIColor(red: 0.08, green: 0.085, blue: 0.095, alpha: 1))
                : Color(uiColor: UIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1)),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.75)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Markdown 表格视图

private struct AIMarkdownTableView: View {
    let headers: [[AIMarkdownInline]]
    let alignments: [AITableAlignment]
    let rows: [[[AIMarkdownInline]]]
    let fontSize: CGFloat
    let renderInline: ([AIMarkdownInline], Bool) -> AttributedString

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(headers.enumerated()), id: \.offset) { colIndex, cell in
                        let alignment = colIndex < alignments.count ? alignments[colIndex] : .leading
                        Text(renderInline(cell, true))
                            .multilineTextAlignment(alignment.textAlignment)
                            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment.horizontalAlignment, vertical: .center))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.055))
                            .overlay(alignment: .trailing) {
                                if colIndex < headers.count - 1 {
                                    Rectangle()
                                        .fill(Color.primary.opacity(0.10))
                                        .frame(width: 0.5)
                                }
                            }
                    }
                }

                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    Divider().opacity(0.6)
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { colIndex, cell in
                            let alignment = colIndex < alignments.count ? alignments[colIndex] : .leading
                            Text(renderInline(cell, false))
                                .multilineTextAlignment(alignment.textAlignment)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment.horizontalAlignment, vertical: .center))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    rowIndex.isMultiple(of: 2)
                                        ? Color.clear
                                        : Color.primary.opacity(colorScheme == .dark ? 0.035 : 0.02)
                                )
                                .overlay(alignment: .trailing) {
                                    if colIndex < row.count - 1 {
                                        Rectangle()
                                            .fill(Color.primary.opacity(0.08))
                                            .frame(width: 0.5)
                                    }
                                }
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 块级数学公式卡片（支持上下分数线、根号与复制原始 LaTeX）

private struct AIMathBlockCardView: View {
    let latex: String
    let baseFontSize: CGFloat

    @State private var didCopy = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let nodes = AILaTeXFormatter.parse(latex)
        let lines = splitMathLines(nodes)

        let mathContent = VStack(alignment: .center, spacing: 8) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, lineNodes in
                AIMathSequenceView(nodes: lineNodes, fontSize: baseFontSize)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 22)
        .padding(.bottom, 16)

        ZStack(alignment: .topTrailing) {
            ViewThatFits(in: .horizontal) {
                mathContent
                    .frame(maxWidth: .infinity, alignment: .center)

                ScrollView(.horizontal, showsIndicators: false) {
                    mathContent
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity)

            Button {
                UIPasteboard.general.string = latex
                withAnimation(.easeInOut(duration: 0.16)) {
                    didCopy = true
                }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.6))
                    withAnimation(.easeInOut(duration: 0.16)) {
                        didCopy = false
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10, weight: .semibold))
                    if didCopy {
                        Text("已复制")
                            .font(.caption2.weight(.semibold))
                    }
                }
                .foregroundStyle(didCopy ? Color.green : Color.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    Color(uiColor: .systemBackground).opacity(colorScheme == .dark ? 0.55 : 0.85),
                    in: Capsule()
                )
                .overlay {
                    Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                }
            }
            .buttonStyle(.plain)
            .padding(6)
            .accessibilityLabel(didCopy ? "已复制 LaTeX 公式" : "复制 LaTeX 公式")
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .background(
            colorScheme == .dark
                ? Color.white.opacity(0.055)
                : Color.accentColor.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("数学公式：\(AILaTeXFormatter.format(latex))")
    }

    private func splitMathLines(_ nodes: [AILaTeXNode]) -> [[AILaTeXNode]] {
        var lines: [[AILaTeXNode]] = [[]]
        for node in nodes {
            if case .lineBreak = node {
                lines.append([])
            } else {
                lines[lines.count - 1].append(node)
            }
        }
        let nonEmpty = lines.filter { !$0.isEmpty }
        return nonEmpty.isEmpty ? [nodes] : nonEmpty
    }
}

/// 递归渲染块级公式节点：真实上下分数线、根号顶横线、上下限大型算符与上下标。
private struct AIMathSequenceView: View {
    let nodes: [AILaTeXNode]
    let fontSize: CGFloat

    var body: some View {
        HStack(alignment: .center, spacing: 1.5) {
            ForEach(Array(nodes.enumerated()), id: \.offset) { _, node in
                nodeView(node)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private func nodeView(_ node: AILaTeXNode) -> some View {
        switch node {
        case .text(let value, let style):
            Text(value)
                .font(AILaTeXFormatter.fontForMathStyle(style, size: fontSize))
                .foregroundStyle(.primary)

        case .lineBreak:
            EmptyView()

        case .script(let base, let sup, let sub):
            let scriptSize = max(10, fontSize * 0.68)
            HStack(alignment: .center, spacing: 0.5) {
                if !base.isEmpty {
                    AnyView(AIMathSequenceView(nodes: base, fontSize: fontSize))
                }
                VStack(alignment: .leading, spacing: 0) {
                    if let sup, !sup.isEmpty {
                        AnyView(AIMathSequenceView(nodes: sup, fontSize: scriptSize))
                            .offset(y: sub == nil ? -fontSize * 0.24 : -fontSize * 0.12)
                    }
                    if let sub, !sub.isEmpty {
                        AnyView(AIMathSequenceView(nodes: sub, fontSize: scriptSize))
                            .offset(y: sup == nil ? fontSize * 0.24 : fontSize * 0.12)
                    }
                }
            }

        case .fraction(let numerator, let denominator):
            let fracSize = max(11.5, fontSize * 0.86)
            VStack(spacing: 2.5) {
                AnyView(AIMathSequenceView(nodes: numerator, fontSize: fracSize))
                    .padding(.horizontal, 4)
                Rectangle()
                    .fill(Color.primary.opacity(0.85))
                    .frame(height: 1.1)
                AnyView(AIMathSequenceView(nodes: denominator, fontSize: fracSize))
                    .padding(.horizontal, 4)
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 3)

        case .sqrt(let index, let radicand):
            HStack(alignment: .center, spacing: 1) {
                if let index, !index.isEmpty {
                    AnyView(AIMathSequenceView(nodes: index, fontSize: max(9, fontSize * 0.58)))
                        .offset(y: -fontSize * 0.34)
                }
                Text("√")
                    .font(.system(size: fontSize * 1.12, weight: .regular, design: .serif))
                    .foregroundStyle(.primary)
                AnyView(AIMathSequenceView(nodes: radicand, fontSize: fontSize))
                    .padding(.top, 2.5)
                    .padding(.horizontal, 3)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(Color.primary.opacity(0.85))
                            .frame(height: 1.0)
                    }
            }

        case .bigOperator(let symbol, let lower, let upper):
            let limitSize = max(9.5, fontSize * 0.64)
            VStack(spacing: 0.5) {
                if let upper, !upper.isEmpty {
                    AnyView(AIMathSequenceView(nodes: upper, fontSize: limitSize))
                }
                Text(symbol)
                    .font(.system(size: fontSize * 1.38, weight: .regular, design: .serif))
                    .foregroundStyle(.primary)
                if let lower, !lower.isEmpty {
                    AnyView(AIMathSequenceView(nodes: lower, fontSize: limitSize))
                }
            }
            .padding(.horizontal, 2)
        }
    }
}
