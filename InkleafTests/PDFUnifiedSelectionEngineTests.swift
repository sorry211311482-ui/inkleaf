import PDFKit
import XCTest
@testable import Inkleaf

final class PDFUnifiedSelectionEngineTests: XCTestCase {
    private let engine = DefaultPDFUnifiedSelectionEngine()

    private func center(_ token: PDFTextToken) -> CGPoint {
        CGPoint(x: token.pdfRect.midX, y: token.pdfRect.midY)
    }

    func testHybridWordAndReverseCrossLineDragUseTokenOrder() async throws {
        let url = try PDFOCRFixture.withFile(PDFOCRFixture.mixedData())
        defer { try? FileManager.default.removeItem(at: url) }
        let pdf = try XCTUnwrap(PDFDocumentCache.shared.page(at: url, index: 0))
        let document = try await PDFPageOCRService().resolveDocument(for: url, pageIndex: 0)
        let start = try XCTUnwrap(document.tokens.first { $0.text == "reference" })
        let orchid = try XCTUnwrap(document.tokens.first { $0.text == "Orchid" })
        let end = try XCTUnwrap(document.tokens.first { $0.text == "closing" })
        let word = try XCTUnwrap(engine.wordSelection(in: document, page: pdf, atPDFPoint: center(orchid)))
        XCTAssertEqual(word.text, "Orchid")
        XCTAssertEqual(word.source, .ocr)
        XCTAssertEqual(word.linePDFRects, [orchid.pdfRect])
        XCTAssertNil(engine.wordSelection(in: document, page: pdf, atPDFPoint: CGPoint(x: 395, y: 20)))

        let selection = try XCTUnwrap(engine.dragSelection(
            in: document, page: pdf, fromPDFPoint: center(end), toPDFPoint: center(start)
        ))
        XCTAssertEqual(selection.text, "reference\nOrchid archive\nNative closing")
        XCTAssertEqual(selection.source, .hybrid)
        XCTAssertEqual(selection.tokenRange, start.id...end.id)
        XCTAssertEqual(selection.linePDFRects.count, 3)
        XCTAssertEqual(selection.linePDFRects.first, start.pdfRect)
        XCTAssertEqual(selection.startPDFPoint.x, start.pdfRect.minX, accuracy: 0.01)
        XCTAssertEqual(selection.endPDFPoint.x, end.pdfRect.maxX, accuracy: 0.01)
    }

    func testBothHandlesSnapToSingleChineseCharacters() async throws {
        let scan = PDFOCRFixture.scan([
            ("中文文字测试", CGPoint(x: 40, y: 120)),
            ("Orchid archive", CGPoint(x: 40, y: 200))
        ])
        let url = try PDFOCRFixture.withFile(PDFOCRFixture.data { _, _ in scan.draw(at: .zero) })
        defer { try? FileManager.default.removeItem(at: url) }
        let pdf = try XCTUnwrap(PDFDocumentCache.shared.page(at: url, index: 0))
        let document = try await PDFPageOCRService().resolveDocument(for: url, pageIndex: 0)
        let first = try XCTUnwrap(document.tokens.first)
        let third = document.tokens[2]
        let testCharacter = document.tokens[5]
        let chinese = try XCTUnwrap(engine.wordSelection(in: document, page: pdf, atPDFPoint: center(third)))
        XCTAssertEqual(chinese.text, "文")
        XCTAssertEqual(chinese.tokenRange, third.id...third.id)
        let handleStart = try XCTUnwrap(engine.handleSelection(
            in: document, page: pdf, startPDFPoint: center(first), endPDFPoint: chinese.endPDFPoint
        ))
        XCTAssertEqual(handleStart.text, "中文文")
        let handleEnd = try XCTUnwrap(engine.handleSelection(
            in: document, page: pdf, startPDFPoint: chinese.startPDFPoint, endPDFPoint: center(testCharacter)
        ))
        XCTAssertEqual(handleEnd.text, "文字测试")
        let crossed = try XCTUnwrap(engine.handleSelection(
            in: document, page: pdf, startPDFPoint: center(testCharacter), endPDFPoint: center(third)
        ))
        XCTAssertEqual(crossed, handleEnd)
    }

    func testNativeWordAndRotatedHandlesUseOriginalCropCoordinates() async throws {
        let url = try PDFOCRFixture.withFile(PDFOCRFixture.rotatedData(isScan: false))
        defer { try? FileManager.default.removeItem(at: url) }
        let pdf = try XCTUnwrap(PDFDocumentCache.shared.page(at: url, index: 0))
        let document = try await PDFPageOCRService().resolveDocument(for: url, pageIndex: 0)
        let token = try XCTUnwrap(document.tokens.first)
        let word = try XCTUnwrap(engine.wordSelection(in: document, page: pdf, atPDFPoint: center(token)))
        XCTAssertEqual(word.source, .native)
        XCTAssertEqual(word.text, "Quartz")
        XCTAssertLessThan(word.startPDFPoint.y, word.endPDFPoint.y)
        XCTAssertEqual(engine.handleSelection(in: document, page: pdf,
                                             startPDFPoint: word.startPDFPoint, endPDFPoint: word.endPDFPoint), word)
    }
}
