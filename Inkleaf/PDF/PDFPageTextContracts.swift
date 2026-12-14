import Foundation
import CoreGraphics
import PDFKit

struct PDFSourceFingerprint: Hashable, Codable, Sendable {
    let url: URL
    let fileSize: Int64
    let modificationTimeInterval: TimeInterval
}

struct PDFPageTextCacheKey: Hashable, Sendable {
    let fingerprint: PDFSourceFingerprint
    let pageIndex: Int
}

enum PDFPageTextSource: String, Codable, Equatable, Sendable {
    case native, ocr, hybrid
}

/// Ranges refer to `PDFPageTextDocument.fullText`. Rectangles use raw crop-box
/// coordinates (Y up), before combining native and editor rotations for display.
struct PDFTextToken: Identifiable, Equatable, Sendable {
    let id: Int
    let text: String
    let utf16Range: NSRange
    let pdfRect: CGRect
    let source: PDFPageTextSource
    let lineIndex: Int
}

/// A line in reading order with indices into the document's token array.
struct PDFTextLine: Identifiable, Equatable, Sendable {
    let id: Int
    let text: String
    let utf16Range: NSRange
    let pdfRect: CGRect
    let source: PDFPageTextSource
    let tokenIndices: Range<Int>
}

struct PDFPageTextDocument: Equatable, Sendable {
    let cacheKey: PDFPageTextCacheKey
    let source: PDFPageTextSource
    let fullText: String
    let hasUsableBodyText: Bool
    let lines: [PDFTextLine]
    let tokens: [PDFTextToken]
    let isBlank: Bool
}

/// Selection anchors and line rectangles share the tokens' unrotated PDF space.
struct PDFUnifiedTextSelection: Equatable, Sendable {
    let text: String
    let linePDFRects: [CGRect]
    let startPDFPoint: CGPoint
    let endPDFPoint: CGPoint
    let tokenRange: ClosedRange<Int>?
    let source: PDFPageTextSource
}

protocol PDFPageTextProviding: Sendable {
    func cachedDocument(for url: URL, pageIndex: Int) -> PDFPageTextDocument?
    func resolveDocument(for url: URL, pageIndex: Int, forceRefresh: Bool) async throws -> PDFPageTextDocument
    func cancelTasks(except activeKey: PDFPageTextCacheKey?)
}

protocol PDFUnifiedSelectionEngine {
    func wordSelection(in document: PDFPageTextDocument, page: PDFPage, atPDFPoint point: CGPoint) -> PDFUnifiedTextSelection?
    func dragSelection(in document: PDFPageTextDocument, page: PDFPage, fromPDFPoint start: CGPoint, toPDFPoint end: CGPoint) -> PDFUnifiedTextSelection?
    func handleSelection(in document: PDFPageTextDocument, page: PDFPage, startPDFPoint: CGPoint, endPDFPoint: CGPoint) -> PDFUnifiedTextSelection?
}
