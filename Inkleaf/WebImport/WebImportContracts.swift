import Foundation
import CoreGraphics

// MARK: - 版式、留白与纸张底色配置

/// 网页导入 PDF 的版式模式。
enum WebImportLayoutMode: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    /// 标准分页 A4（595.28 × 841.89 pt），适合打印与按页翻阅批注。
    case paginatedA4
    /// 连续长卷（A4 宽度自适应总高度），适合技术长文与代码块连续阅读。
    case continuousRoll

    var id: String { rawValue }

    var title: String {
        switch self {
        case .paginatedA4: return "分页 A4"
        case .continuousRoll: return "连续长卷"
        }
    }

    var subtitle: String {
        switch self {
        case .paginatedA4: return "标准分页，适合逐页批注与打印"
        case .continuousRoll: return "无分页截断，适合长文连续阅读"
        }
    }

    var systemImage: String {
        switch self {
        case .paginatedA4: return "doc.on.doc"
        case .continuousRoll: return "scroll"
        }
    }

    /// 映射到 Inkleaf 纸张尺寸。
    var paperSize: PaperSize {
        switch self {
        case .paginatedA4: return .a4
        case .continuousRoll: return .roll
        }
    }
}

/// 网页排版留白档位。
enum WebImportMarginPreset: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    /// 紧凑留白（24pt）。
    case compact
    /// 标准留白（42pt）。
    case standard
    /// 宽裕留白（64pt），为侧边手写批注预留更多空间。
    case generous

    var id: String { rawValue }

    var title: String {
        switch self {
        case .compact: return "紧凑"
        case .standard: return "标准"
        case .generous: return "宽裕"
        }
    }

    /// 四周页边距（单位：pt）。
    var points: CGFloat {
        switch self {
        case .compact: return 24
        case .standard: return 42
        case .generous: return 64
        }
    }
}

/// 网页排版纸张底色主题。
enum WebImportPaperTheme: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case pureWhite
    case eyeCareCream
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pureWhite: return "纯白"
        case .eyeCareCream: return "护眼米黄"
        case .dark: return "暗色"
        }
    }

    /// 映射到 Inkleaf 既有 `PaperColor`。
    var paperColor: PaperColor {
        switch self {
        case .pureWhite: return .white
        case .eyeCareCream: return .cream
        case .dark: return .dark
        }
    }

    /// 打印/排版 HTML 使用的页面背景色（与 `PaperBackground` 纸面色一致）。
    var backgroundHex: String {
        switch self {
        case .pureWhite: return "#FFFFFF"
        case .eyeCareCream: return "#F8F5E6"
        case .dark: return "#1F2129"
        }
    }

    var textHex: String {
        switch self {
        case .pureWhite: return "#1A1A1A"
        case .eyeCareCream: return "#24201A"
        case .dark: return "#E5E7EB"
        }
    }

    var secondaryTextHex: String {
        switch self {
        case .pureWhite: return "#5F6368"
        case .eyeCareCream: return "#6B6254"
        case .dark: return "#9CA3AF"
        }
    }

    var codeBackgroundHex: String {
        switch self {
        case .pureWhite: return "#F5F7FA"
        case .eyeCareCream: return "#EFEAD8"
        case .dark: return "#2A2D38"
        }
    }

    var borderHex: String {
        switch self {
        case .pureWhite: return "#E2E6EC"
        case .eyeCareCream: return "#DDD5C0"
        case .dark: return "#3A3E4C"
        }
    }

    var linkHex: String {
        switch self {
        case .pureWhite: return "#1D5FD6"
        case .eyeCareCream: return "#1E56A0"
        case .dark: return "#6EA8FE"
        }
    }
}

/// 网页导入与排版选项。
struct WebImportOptions: Codable, Hashable, Sendable {
    var layoutMode: WebImportLayoutMode
    var marginPreset: WebImportMarginPreset
    var paperTheme: WebImportPaperTheme
    var customTitle: String?

    static let `default` = WebImportOptions()

    init(
        layoutMode: WebImportLayoutMode = .paginatedA4,
        marginPreset: WebImportMarginPreset = .standard,
        paperTheme: WebImportPaperTheme = .pureWhite,
        customTitle: String? = nil
    ) {
        self.layoutMode = layoutMode
        self.marginPreset = marginPreset
        self.paperTheme = paperTheme
        self.customTitle = customTitle
    }
}

// MARK: - 抽取与渲染产物模型

/// 正文中抽取到的标题锚点（仅覆盖 h1–h3，用于生成 PDFOutline）。
struct WebExtractedHeading: Codable, Hashable, Identifiable, Sendable {
    var anchorID: String
    /// 标题层级（1、2 或 3）。
    var level: Int
    var text: String

    var id: String { anchorID }

    init(anchorID: String, level: Int, text: String) {
        self.anchorID = anchorID
        self.level = level
        self.text = text
    }
}

/// 隐式 WKWebView 清洗抽取后的结构化正文结果。
struct WebExtractedArticle: Codable, Hashable, Sendable {
    /// 清理追踪参数后的规范化请求 URL。
    var sourceURL: URL
    /// 重定向或 SPA 路由解析后的最终页面 URL。
    var finalURL: URL
    var title: String
    var siteName: String?
    var byline: String?
    /// 清洗后的安全正文 HTML 片段（保留标题锚点、代码块、表格、图片与引用）。
    var sanitizedHTML: String
    var headings: [WebExtractedHeading]
    var extractedAt: Date

    init(
        sourceURL: URL,
        finalURL: URL,
        title: String,
        siteName: String? = nil,
        byline: String? = nil,
        sanitizedHTML: String,
        headings: [WebExtractedHeading] = [],
        extractedAt: Date = Date()
    ) {
        self.sourceURL = sourceURL
        self.finalURL = finalURL
        self.title = title
        self.siteName = siteName
        self.byline = byline
        self.sanitizedHTML = sanitizedHTML
        self.headings = headings
        self.extractedAt = extractedAt
    }
}

/// 矢量 PDF 渲染产物（用于弹窗预览与书库入库）。
struct WebImportPDFArtifact: Codable, Hashable, Sendable {
    var pdfFileURL: URL
    var pageCount: Int
    var outlineCount: Int
    var title: String
    var sourceURL: URL
    var options: WebImportOptions

    init(
        pdfFileURL: URL,
        pageCount: Int,
        outlineCount: Int,
        title: String,
        sourceURL: URL,
        options: WebImportOptions
    ) {
        self.pdfFileURL = pdfFileURL
        self.pageCount = pageCount
        self.outlineCount = outlineCount
        self.title = title
        self.sourceURL = sourceURL
        self.options = options
    }
}

// MARK: - 错误定义

/// 网页导入全链路统一错误类型。
enum WebImportError: Error, LocalizedError, Equatable, Hashable, Sendable {
    case invalidURL
    case unsupportedScheme(String)
    case loadTimedOut
    case networkFailed(String)
    case emptyContent
    case pdfRenderFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "请输入有效的网页链接。"
        case .unsupportedScheme(let scheme):
            let display = scheme.isEmpty ? "未知协议" : scheme
            return "仅支持 http 或 https 网页链接（当前为 \(display)）。"
        case .loadTimedOut:
            return "网页加载超时，请检查网络或稍后重试。"
        case .networkFailed(let detail):
            let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "网页加载失败，请检查网络连接。" : "网页加载失败：\(trimmed)"
        case .emptyContent:
            return "未能从该网页提取到可阅读的正文内容。"
        case .pdfRenderFailed(let detail):
            let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "无法将网页排版为矢量 PDF。" : "PDF 生成失败：\(trimmed)"
        case .cancelled:
            return "已取消网页导入。"
        }
    }
}

// MARK: - 三路并行模块契约协议

/// 网页正文清洗抽取引擎协议（离屏 WKWebView + URL 清理）。
@MainActor
protocol WebContentExtracting {
    func extractArticle(from rawURL: String) async throws -> WebExtractedArticle
    func cancelCurrentExtraction()
}

extension WebContentExtracting {
    func cancelCurrentExtraction() {}
}

/// 网页正文排版与矢量 PDF（含 H1–H3 目录大纲）生成协议。
@MainActor
protocol WebPDFGenerating {
    func generatePDF(
        from article: WebExtractedArticle,
        options: WebImportOptions
    ) async throws -> WebImportPDFArtifact
}

/// 网页导入端到端协调协议（串联抽取、实时 PDF 预览渲染与书库入库）。
@MainActor
protocol WebImportCoordinating {
    func extractArticle(from rawURL: String) async throws -> WebExtractedArticle

    func renderPreviewPDF(
        from article: WebExtractedArticle,
        options: WebImportOptions
    ) async throws -> WebImportPDFArtifact

    func commitImport(
        _ artifact: WebImportPDFArtifact,
        into library: LibraryModel,
        folderID: UUID?
    ) throws -> Notebook

    func importWebPage(
        from rawURL: String,
        options: WebImportOptions,
        into library: LibraryModel,
        folderID: UUID?
    ) async throws -> Notebook

    func cancelCurrentTask()
}

extension WebImportCoordinating {
    func importWebPage(
        from rawURL: String,
        options: WebImportOptions,
        into library: LibraryModel,
        folderID: UUID?
    ) async throws -> Notebook {
        let article = try await extractArticle(from: rawURL)
        let artifact = try await renderPreviewPDF(from: article, options: options)
        return try commitImport(artifact, into: library, folderID: folderID)
    }

    func cancelCurrentTask() {}
}
