import PDFKit
import UIKit
import XCTest
@testable import Inkleaf

enum PDFOCRFixture {
    static let size = CGSize(width: 420, height: 595)

    static func data(pageCount: Int = 1, draw: (CGContext, Int) -> Void) -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).pdfData { context in
            for index in 0..<pageCount {
                context.beginPage()
                draw(context.cgContext, index)
            }
        }
    }

    static func drawText(_ text: String, at point: CGPoint, size: CGFloat = 25) {
        (text as NSString).draw(at: point, withAttributes: [
            .font: UIFont.systemFont(ofSize: size, weight: .medium),
            .foregroundColor: UIColor.black
        ])
    }

    static func scan(_ lines: [(String, CGPoint)]) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for (text, origin) in lines { drawText(text, at: origin) }
        }
    }

    static func mixedData() -> Data {
        let native = "Selectable reference"
        let top = CGPoint(x: 40, y: 110)
        let scanned = scan([
            (native, top),
            ("Orchid archive", CGPoint(x: 40, y: 230))
        ])
        return data { _, _ in
            scanned.draw(at: .zero)
            drawText(native, at: top)
            drawText("Native closing text", at: CGPoint(x: 40, y: 355))
        }
    }

    static func rotatedData(isScan: Bool = true) throws -> Data {
        let image = scan([("Quartz", CGPoint(x: 45, y: 130))])
        let data = data { context, _ in
            context.translateBy(x: 40, y: 515)
            context.rotate(by: -.pi / 2)
            if isScan {
                image.draw(at: .zero)
            } else {
                drawText("Quartz", at: CGPoint(x: 45, y: 130))
            }
        }
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(pdf.page(at: 0))
        page.rotation = 90
        page.setBounds(CGRect(x: 34, y: 33, width: 366, height: 530), for: .cropBox)
        return try XCTUnwrap(pdf.dataRepresentation())
    }

    static func withFile(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func darkPixels(in image: UIImage, pdfRect: CGRect) -> Int {
        guard let cgImage = image.cgImage else { return 0 }
        let rect = CGRect(x: pdfRect.minX, y: image.size.height - pdfRect.maxY,
                          width: pdfRect.width, height: pdfRect.height)
            .applying(CGAffineTransform(scaleX: image.scale, y: image.scale)).integral
        guard let crop = cgImage.cropping(to: rect) else { return 0 }
        let width = crop.width
        let height = crop.height
        var pixels = [UInt8](repeating: 255, count: width * height)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                    bitsPerComponent: 8, bytesPerRow: width,
                                    space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return pixels.filter { $0 < 140 }.count
    }

    static func displayRect(_ rect: CGRect, page: PDFPage, scale: CGFloat, extraRotation: Int) -> CGRect {
        let box = page.bounds(for: .cropBox)
        let size = extraRotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
        return PDFTextSelectionView.pdfRectToViewRect(
            rect, page: page, pageSize: CGSize(width: size.width * scale, height: size.height * scale),
            extraRotation: extraRotation
        )
    }
}

final class PDFPageOCRServiceTests: XCTestCase {
    func testRecognizesScannedChineseAndEnglishWithIndividualGlyphBounds() async throws {
        let scan = PDFOCRFixture.scan([
            ("中文文字测试", CGPoint(x: 40, y: 120)),
            ("Orchid botanical archive", CGPoint(x: 40, y: 200))
        ])
        let url = try PDFOCRFixture.withFile(PDFOCRFixture.data { _, _ in scan.draw(at: .zero) })
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(PDFDocumentCache.shared.page(at: url, index: 0)?.string?.isEmpty != false)
        let document = try await PDFPageOCRService().resolveDocument(for: url, pageIndex: 0)
        XCTAssertEqual(document.source, .ocr)
        XCTAssertTrue(document.hasUsableBodyText)
        XCTAssertFalse(document.isBlank)
        XCTAssertTrue(document.fullText.contains("中文文字测试"), document.fullText)
        XCTAssertTrue(document.fullText.localizedCaseInsensitiveContains("orchid botanical archive"), document.fullText)
        let chinese = try XCTUnwrap(document.lines.first { $0.text.contains("中文") })
        let glyphs = Array(document.tokens[chinese.tokenIndices])
        XCTAssertEqual(glyphs.map(\.text), ["中", "文", "文", "字", "测", "试"])
        for (index, glyph) in glyphs.enumerated() {
            XCTAssertEqual((document.fullText as NSString).substring(with: glyph.utf16Range), glyph.text)
            XCTAssertEqual(glyph.pdfRect.midX, 52.5 + 25 * CGFloat(index), accuracy: 7)
            XCTAssertGreaterThan(PDFOCRFixture.darkPixels(in: scan, pdfRect: glyph.pdfRect), 30)
            XCTAssertEqual(glyph.pdfRect.midY, 460, accuracy: 9)
            XCTAssertLessThan(glyph.pdfRect.width, 39)
        }
        for (left, right) in zip(glyphs, glyphs.dropFirst()) {
            XCTAssertLessThanOrEqual(left.pdfRect.maxX, right.pdfRect.minX + 1)
        }
        let word = try XCTUnwrap(document.tokens.first { $0.text.lowercased() == "orchid" })
        XCTAssertEqual(word.pdfRect.minX, 40, accuracy: 6)
        XCTAssertEqual(word.pdfRect.midY, 380, accuracy: 9)
    }

    func testPageNumbersAndShortHeadersDoNotCountAsBody() async throws {
        let pageNumber = PDFOCRFixture.data(pageCount: 4) { _, index in
            let text = ["12", "- 12 -", "Page 3", "Newsletter"][index]
            PDFOCRFixture.drawText(text, at: CGPoint(x: 40, y: index == 3 ? 12 : 557), size: 15)
        }
        let url = try PDFOCRFixture.withFile(pageNumber)
        defer { try? FileManager.default.removeItem(at: url) }
        let service = PDFPageOCRService()
        for index in 0..<4 {
            let document = try await service.resolveDocument(for: url, pageIndex: index)
            XCTAssertFalse(document.hasUsableBodyText, document.fullText)
            XCTAssertFalse(document.isBlank)
        }
    }

    func testNativePageNumberAndScannedBodyAreBothKept() async throws {
        let scan = PDFOCRFixture.scan([("Scanned botanical chapter", CGPoint(x: 40, y: 230))])
        let url = try PDFOCRFixture.withFile(PDFOCRFixture.data { _, _ in
            scan.draw(at: .zero)
            PDFOCRFixture.drawText("Page 3", at: CGPoint(x: 170, y: 557), size: 15)
        })
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(PDFDocumentCache.shared.page(at: url, index: 0)?.string, "Page 3")
        let document = try await PDFPageOCRService().resolveDocument(for: url, pageIndex: 0)
        XCTAssertEqual(document.source, .hybrid)
        XCTAssertTrue(document.hasUsableBodyText)
        XCTAssertEqual(document.lines.map(\.source), [.ocr, .native])
        XCTAssertTrue(document.fullText.contains("Scanned botanical chapter"), document.fullText)
        XCTAssertTrue(document.fullText.hasSuffix("Page 3"), document.fullText)
    }

    func testHybridReadingOrderKeepsNativeAndRemovesOverlappingOCR() async throws {
        let url = try PDFOCRFixture.withFile(PDFOCRFixture.mixedData())
        defer { try? FileManager.default.removeItem(at: url) }
        let document = try await PDFPageOCRService().resolveDocument(for: url, pageIndex: 0)
        XCTAssertEqual(document.source, .hybrid)
        XCTAssertEqual(document.lines.map(\.text), ["Selectable reference", "Orchid archive", "Native closing text"])
        XCTAssertEqual(document.lines.map(\.source), [.native, .ocr, .native])
        for line in document.lines {
            XCTAssertEqual((document.fullText as NSString).substring(with: line.utf16Range), line.text)
        }
    }

    func testScannedColumnsReadDownBeforeMovingRight() async throws {
        let scan = PDFOCRFixture.scan([
            ("Left one", CGPoint(x: 35, y: 130)), ("Right one", CGPoint(x: 265, y: 130)),
            ("Left two", CGPoint(x: 35, y: 177)), ("Right two", CGPoint(x: 265, y: 177))
        ])
        let url = try PDFOCRFixture.withFile(PDFOCRFixture.data { _, _ in scan.draw(at: .zero) })
        defer { try? FileManager.default.removeItem(at: url) }
        let document = try await PDFPageOCRService().resolveDocument(for: url, pageIndex: 0)
        XCTAssertEqual(document.lines.map { $0.text.split(separator: " ").last.map(String.init) },
                       ["one", "two", "one", "two"])
        XCTAssertEqual(document.lines.map { $0.pdfRect.minX < 200 }, [true, true, false, false])
        XCTAssertEqual(document.lines.map { $0.pdfRect.midY > 425 }, [true, false, true, false])
    }

    func testBlankPageHasNoBodyOrTokens() async throws {
        let url = try PDFOCRFixture.withFile(PDFOCRFixture.data { _, _ in })
        defer { try? FileManager.default.removeItem(at: url) }
        let document = try await PDFPageOCRService().resolveDocument(for: url, pageIndex: 0)
        XCTAssertTrue(document.isBlank)
        XCTAssertFalse(document.hasUsableBodyText)
        XCTAssertTrue(document.fullText.isEmpty)
        XCTAssertTrue(document.tokens.isEmpty)
        XCTAssertTrue(document.lines.isEmpty)
    }

    func testOriginalRotationAndOffsetCropReturnRawPDFCoordinates() async throws {
        for isScan in [true, false] {
            let url = try PDFOCRFixture.withFile(PDFOCRFixture.rotatedData(isScan: isScan))
            defer { try? FileManager.default.removeItem(at: url) }
            let page = try XCTUnwrap(PDFDocumentCache.shared.page(at: url, index: 0))
            let document = try await PDFPageOCRService().resolveDocument(for: url, pageIndex: 0)
            XCTAssertEqual(document.source, isScan ? .ocr : .native)
            let word = try XCTUnwrap(document.tokens.first { $0.text.localizedCaseInsensitiveContains("Quartz") },
                                     document.fullText)
            XCTAssertEqual(word.pdfRect.midX, 183, accuracy: 9)
            XCTAssertEqual(word.pdfRect.minY, 125, accuracy: 9)
            let regular = PDFOCRFixture.displayRect(word.pdfRect, page: page, scale: 1, extraRotation: 0)
            let zoomed = PDFOCRFixture.displayRect(word.pdfRect, page: page, scale: 2.77, extraRotation: 90)
            XCTAssertGreaterThan(regular.width, regular.height)
            XCTAssertGreaterThan(zoomed.height, zoomed.width)
            XCTAssertEqual(zoomed.height / regular.width, 2.77, accuracy: 0.05)
        }
    }

    func testCacheReuseAndSameNameReplacementInvalidateDocumentImagesAndOCR() async throws {
        let initial = PDFOCRFixture.scan([("Orchid", CGPoint(x: 40, y: 230))])
        let updated = PDFOCRFixture.scan([("Quartz", CGPoint(x: 70, y: 210))])
        let url = try PDFOCRFixture.withFile(PDFOCRFixture.data { _, _ in initial.draw(at: .zero) })
        defer { try? FileManager.default.removeItem(at: url) }
        let service = PDFPageOCRService()
        let cache = PDFDocumentCache()
        let pdf = try XCTUnwrap(cache.document(at: url))
        let imageSize = CGSize(width: 100, height: 143)
        XCTAssertNotNil(cache.pageImage(for: url, pageIndex: 0, size: imageSize, scale: 1))
        XCTAssertNotNil(cache.thumbnail(for: url, pageIndex: 0, size: imageSize))

        let first = try await service.resolveDocument(for: url, pageIndex: 0)
        let second = try await service.resolveDocument(for: url, pageIndex: 0)
        XCTAssertTrue(first.fullText.contains("Orchid"), first.fullText)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first, service.cachedDocument(for: url, pageIndex: 0))
        XCTAssertTrue(cache.document(at: url) === pdf)

        try PDFOCRFixture.data { _, _ in updated.draw(at: .zero) }.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 3)], ofItemAtPath: url.path)
        XCTAssertNil(service.cachedDocument(for: url, pageIndex: 0))
        XCTAssertNil(cache.cachedPageImage(for: url, pageIndex: 0, size: imageSize, scale: 1))
        XCTAssertNil(cache.cachedAnyPageImage(for: url, pageIndex: 0))
        XCTAssertNil(cache.cachedThumbnail(for: url, pageIndex: 0, size: imageSize))
        XCTAssertFalse(cache.document(at: url) === pdf)
        let refreshed = try await service.resolveDocument(for: url, pageIndex: 0)
        XCTAssertNotEqual(first.cacheKey, refreshed.cacheKey)
        XCTAssertTrue(refreshed.fullText.contains("Quartz"), refreshed.fullText)
        XCTAssertEqual(cache.cachedDocumentCount, 1)
    }

    func testReplacementWhileRecognitionIsRunningCannotPublishOldText() async throws {
        let original = PDFOCRFixture.data { _, _ in }
        let url = try PDFOCRFixture.withFile(original)
        defer { try? FileManager.default.removeItem(at: url) }
        let gate = RecognitionGate()
        let started = expectation(description: "old recognition began")
        let service = PDFPageOCRService { key in
            await gate.wait(for: key.pageIndex, started: started)
            return PDFPageTextDocument(cacheKey: key, source: .ocr, fullText: "obsolete",
                                       hasUsableBodyText: true, lines: [], tokens: [], isBlank: false)
        }
        let pending = Task { try await service.resolveDocument(for: url, pageIndex: 0) }
        await fulfillment(of: [started], timeout: 5)
        let old = try XCTUnwrap(PDFPageOCRService.cacheKey(for: url, pageIndex: 0))
        try original.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 5)], ofItemAtPath: url.path)
        let current = try XCTUnwrap(PDFPageOCRService.cacheKey(for: url, pageIndex: 0))
        XCTAssertEqual(old.fingerprint.fileSize, current.fingerprint.fileSize)
        XCTAssertNotEqual(old.fingerprint.modificationTimeInterval, current.fingerprint.modificationTimeInterval)
        await gate.release(page: 0)
        do {
            _ = try await pending.value
            XCTFail("Old text survived file replacement")
        } catch PDFPageOCRService.ResolutionError.sourceChanged {}
        XCTAssertNil(service.cachedDocument(for: url, pageIndex: 0))
    }

    func testCancellationRejectsLatePageAndKeepsActivePage() async throws {
        let url = try PDFOCRFixture.withFile(PDFOCRFixture.data(pageCount: 2) { _, _ in })
        defer { try? FileManager.default.removeItem(at: url) }
        let gate = RecognitionGate()
        let oldPageStarted = expectation(description: "old page recognition began")
        let activePageStarted = expectation(description: "active page recognition began")
        let service = PDFPageOCRService { key in
            await gate.wait(for: key.pageIndex, started: key.pageIndex == 0 ? oldPageStarted : activePageStarted)
            return PDFPageTextDocument(cacheKey: key, source: .ocr, fullText: "page \(key.pageIndex)",
                                       hasUsableBodyText: true, lines: [], tokens: [], isBlank: false)
        }
        let obsolete = Task { try await service.resolveDocument(for: url, pageIndex: 0) }
        let active = Task { try await service.resolveDocument(for: url, pageIndex: 1) }
        await fulfillment(of: [oldPageStarted, activePageStarted], timeout: 5)
        let activeKey = try XCTUnwrap(PDFPageOCRService.cacheKey(for: url, pageIndex: 1))
        service.cancelTasks(except: activeKey)
        await gate.release(page: 1)
        await gate.release(page: 0)
        do {
            _ = try await obsolete.value
            XCTFail("Cancelled recognition returned a result")
        } catch is CancellationError {}
        let resolved = try await active.value
        XCTAssertEqual(resolved.cacheKey, activeKey)
        XCTAssertEqual(resolved.fullText, "page 1")
        XCTAssertNil(service.cachedDocument(for: url, pageIndex: 0))
        XCTAssertEqual(service.cachedDocument(for: url, pageIndex: 1), resolved)
    }

    func testCancellingLastCallerPreventsCachingLateResult() async throws {
        let url = try PDFOCRFixture.withFile(PDFOCRFixture.data { _, _ in })
        defer { try? FileManager.default.removeItem(at: url) }
        let gate = RecognitionGate()
        let started = expectation(description: "shared recognition began")
        let service = PDFPageOCRService { key in
            await gate.wait(for: key.pageIndex, started: started)
            return PDFPageTextDocument(cacheKey: key, source: .ocr, fullText: "shared",
                                       hasUsableBodyText: true, lines: [], tokens: [], isBlank: false)
        }
        let first = Task { try await service.resolveDocument(for: url, pageIndex: 0) }
        await fulfillment(of: [started], timeout: 5)
        // Complete after cancelling the only subscriber. A new reader then owns a fresh job.
        first.cancel()
        await gate.release(page: 0)
        do {
            _ = try await first.value
            XCTFail("Cancelled caller received text")
        } catch is CancellationError {}
        XCTAssertNil(service.cachedDocument(for: url, pageIndex: 0))
    }
}

private actor RecognitionGate {
    private var releases: [Int: CheckedContinuation<Void, Never>] = [:]

    func wait(for page: Int, started: XCTestExpectation) async {
        await withCheckedContinuation { continuation in
            releases[page] = continuation
            started.fulfill()
        }
    }

    func release(page: Int) {
        releases.removeValue(forKey: page)?.resume()
    }
}
