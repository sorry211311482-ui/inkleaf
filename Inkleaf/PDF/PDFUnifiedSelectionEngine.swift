import CoreGraphics
import Foundation
import PDFKit

struct DefaultPDFUnifiedSelectionEngine: PDFUnifiedSelectionEngine {
    func wordSelection(
        in document: PDFPageTextDocument, page: PDFPage, atPDFPoint point: CGPoint
    ) -> PDFUnifiedTextSelection? {
        let index = document.tokens.indices
            .filter { document.tokens[$0].pdfRect.contains(point) }
            .min { a, b in
                let first = document.tokens[a].pdfRect
                let second = document.tokens[b].pdfRect
                return distanceToCenter(point, first) < distanceToCenter(point, second)
            }
        guard let index else { return nil }
        return selection(index...index, in: document, transform: readingTransform(page))
    }

    func dragSelection(
        in document: PDFPageTextDocument, page: PDFPage, fromPDFPoint start: CGPoint, toPDFPoint end: CGPoint
    ) -> PDFUnifiedTextSelection? {
        let transform = readingTransform(page)
        guard let a = nearestToken(to: start, in: document, transform: transform),
              let b = nearestToken(to: end, in: document, transform: transform) else { return nil }
        return selection(min(a, b)...max(a, b), in: document, transform: transform)
    }

    func handleSelection(
        in document: PDFPageTextDocument, page: PDFPage, startPDFPoint start: CGPoint, endPDFPoint end: CGPoint
    ) -> PDFUnifiedTextSelection? {
        let transform = readingTransform(page)
        guard let a = nearestToken(to: start, in: document, transform: transform, preferLater: true),
              let b = nearestToken(to: end, in: document, transform: transform, preferLater: false) else { return nil }
        // At a shared boundary the leading handle snaps right and the trailing handle snaps left.
        // When both handles are at that boundary, keep a one-token selection.
        if a == b + 1, hypot(start.x - end.x, start.y - end.y) < 0.01 {
            return selection(a...a, in: document, transform: transform)
        }
        return selection(min(a, b)...max(a, b), in: document, transform: transform)
    }

    private func nearestToken(
        to point: CGPoint, in document: PDFPageTextDocument, transform: CGAffineTransform,
        preferLater: Bool = false
    ) -> Int? {
        let position = point.applying(transform)
        let line = document.lines.min { first, second in
            distanceToLine(position, first.pdfRect.applying(transform)) <
                distanceToLine(position, second.pdfRect.applying(transform))
        }
        return line?.tokenIndices.min { a, b in
            let x1 = horizontalGap(position, document.tokens[a].pdfRect.applying(transform))
            let x2 = horizontalGap(position, document.tokens[b].pdfRect.applying(transform))
            if x1 != x2 { return x1 < x2 }
            return preferLater ? a > b : a < b
        }
    }

    private func selection(
        _ range: ClosedRange<Int>, in document: PDFPageTextDocument, transform: CGAffineTransform
    ) -> PDFUnifiedTextSelection {
        let first = document.tokens[range.lowerBound]
        let last = document.tokens[range.upperBound]
        let utf16Range = NSRange(location: first.utf16Range.location,
                                 length: NSMaxRange(last.utf16Range) - first.utf16Range.location)
        var rects: [CGRect] = []
        var currentLine: Int?
        for token in document.tokens[range] {
            if currentLine == token.lineIndex, let previous = rects.popLast() {
                rects.append(previous.union(token.pdfRect))
            } else {
                currentLine = token.lineIndex
                rects.append(token.pdfRect)
            }
        }
        let firstBox = first.pdfRect.applying(transform)
        let lastBox = last.pdfRect.applying(transform)
        let inverse = transform.inverted()
        let sources = Set(document.tokens[range].map(\.source))
        return PDFUnifiedTextSelection(
            text: (document.fullText as NSString).substring(with: utf16Range),
            linePDFRects: rects,
            startPDFPoint: CGPoint(x: firstBox.minX, y: firstBox.midY).applying(inverse),
            endPDFPoint: CGPoint(x: lastBox.maxX, y: lastBox.midY).applying(inverse),
            tokenRange: range,
            source: sources.count == 1 ? first.source : .hybrid
        )
    }

    private func readingTransform(_ page: PDFPage) -> CGAffineTransform {
        PDFPageRenderer.drawingTransform(for: page, in: CGRect(x: 0, y: 0, width: 600, height: 600))
            ?? .identity
    }

    private func distanceToLine(_ point: CGPoint, _ rect: CGRect) -> CGFloat {
        let vertical = max(rect.minY - point.y, 0, point.y - rect.maxY)
        let horizontal = min(horizontalGap(point, rect) * 0.25, rect.height)
        return hypot(horizontal, vertical)
    }

    private func horizontalGap(_ point: CGPoint, _ rect: CGRect) -> CGFloat {
        max(rect.minX - point.x, 0, point.x - rect.maxX)
    }

    private func distanceToCenter(_ point: CGPoint, _ rect: CGRect) -> CGFloat {
        hypot(rect.midX - point.x, rect.midY - point.y)
    }
}
