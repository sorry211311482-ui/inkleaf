import CoreGraphics
import Foundation

// MARK: - 选区锚点与页边批注持久化模型

/// 页边锚点所在页边方向。
enum AIMarginSide: String, Codable, Hashable, Sendable {
    case trailing
    case leading
}

/// 页边批注视觉主题色（现代克制色板）。
enum AIMarginNoteTint: String, Codable, CaseIterable, Hashable, Sendable {
    case indigo
    case teal
    case amber
    case rose
}

/// 独立可编码的矩形结构（避免部分系统版本 CGRect 编码冗余，确保跨平台 JSON 稳定）。
struct AIMarginCodableRect: Codable, Hashable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(_ rect: CGRect) {
        self.x = Double(rect.origin.x)
        self.y = Double(rect.origin.y)
        self.width = Double(rect.size.width)
        self.height = Double(rect.size.height)
    }

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

/// 划词选区的精确坐标锚点（随 AIQuoteContext 透传，供一键固定为页边批注）。
struct AIQuotedSelectionAnchor: Codable, Hashable, Sendable {
    var pageID: UUID
    var pdfAssetID: UUID?
    var pdfPageIndex: Int?
    /// 原始未旋转 PDF crop-box 坐标（Y 向上），同时兼容原生 PDF 与 #171-#172 OCR。
    var linePDFRects: [AIMarginCodableRect]
    /// 文本来源（native / ocr / hybrid）。
    var textSource: PDFPageTextSource?
    /// 非 PDF 页或整页批注的归一化回退矩形（0...1，左上原点）。
    var normalizedFallbackRect: AIMarginCodableRect?
}

/// 持久化在 `Page.aiMarginNotes` 中的单条 AI 页边锚点批注。
struct AIMarginNote: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    /// 原文摘录（用于展开卡片顶部引用条与折叠态摘要）。
    var quotedText: String
    /// AI 回复或用户编辑后的 Markdown/LaTeX 正文（交由 AIMarkdownMathView 渲染）。
    var contentMarkdown: String
    /// 关联的原始 PDF/OCR 行坐标锚点（未旋转 PDF crop-box 坐标）。
    var linePDFRects: [AIMarginCodableRect]
    /// 文本来源（native / ocr / hybrid）。
    var textSource: PDFPageTextSource?
    /// 非 PDF 页或无选区时的归一化回退锚点（0...1）。
    var normalizedFallbackRect: AIMarginCodableRect?
    /// 停靠页边（默认 `.trailing`）。
    var preferredSide: AIMarginSide
    /// 主题色标签。
    var tint: AIMarginNoteTint
    /// 折叠状态（默认 `true`，重开笔记可保持收起不遮挡正文）。
    var isCollapsed: Bool
    /// 关联的 AI 会话与回复消息 ID（用于「在侧栏定位」）。
    var conversationID: UUID?
    var assistantMessageID: UUID?
    var modelName: String?
    var createdAt: Date
    var modifiedAt: Date
}

/// 从 AI 侧栏发起「固定为页边批注」的请求载体。
struct AIMarginNotePinRequest: Equatable, Sendable {
    var conversationID: UUID?
    var assistantMessageID: UUID
    var quotedText: String
    var contentMarkdown: String
    var modelName: String?
    var anchor: AIQuotedSelectionAnchor?
}

/// 从 PDFTextSelectionView 回传给 EditorView 的富选区负载。
struct PDFTextSelectionPayload: Equatable, Sendable {
    var text: String
    var linePDFRects: [CGRect]
    var source: PDFPageTextSource
}

// MARK: - 纯函数几何布局输出（AIMarginNoteLayoutEngine）

struct AIMarginNoteVisualLayout: Identifiable, Equatable, Sendable {
    var id: UUID { noteID }
    let noteID: UUID
    /// 投影到当前 pageSize + extraRotation 的原文逐行高亮矩形。
    let highlightViewRects: [CGRect]
    /// 高亮包围盒（为空时表示仅回退锚点）。
    let highlightUnionRect: CGRect
    /// 折叠态页边胶囊的中心点（页面坐标，已完成多条批注纵向防重叠排布）。
    let pillCenter: CGPoint
    /// 折叠态页边胶囊的实际占区（页面坐标，已按 1/zoom 反缩放）。
    let pillFrame: CGRect
    /// 展开态浮卡的布局矩形（页面坐标，已按 1/zoom 反缩放并钳制在 visibleRegion 内）。
    let expandedCardFrame: CGRect
    /// 原文高亮边缘连线起点（页面坐标）。
    let connectorStart: CGPoint
    /// 页边锚点/展开卡连线终点（页面坐标）。
    let connectorEnd: CGPoint
    /// 实际停靠边（受旋转/左右空间影响后的最终边）。
    let resolvedSide: AIMarginSide
}
