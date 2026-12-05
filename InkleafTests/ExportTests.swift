import XCTest
import PencilKit
import UIKit
@testable import Inkleaf

/// 页面导出（图片 / PDF）单元测试。
final class ExportTests: XCTestCase {
    private func inkDrawing(dark: Bool = true) -> PKDrawing {
        let points = [
            PKStrokePoint(location: CGPoint(x: 100, y: 100), timeOffset: 0, size: CGSize(width: 8, height: 8),
                          opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
            PKStrokePoint(location: CGPoint(x: 400, y: 100), timeOffset: 0.1, size: CGSize(width: 8, height: 8),
                          opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        ]
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        return PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: dark ? .black : .white), path: path)])
    }

    private func darkPixelCount(in image: UIImage) -> Int {
        guard let cg = image.cgImage else { return 0 }
        let width = cg.width, height = cg.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &buffer, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0 }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        var count = 0
        for i in stride(from: 0, to: buffer.count, by: 4) {
            let r = Double(buffer[i]) / 255, g = Double(buffer[i + 1]) / 255, b = Double(buffer[i + 2]) / 255
            if 0.299 * r + 0.587 * g + 0.114 * b < 0.3 { count += 1 }
        }
        return count
    }

    func testPNGExportContainsInkAndCorrectWidth() throws {
        let page = Page(template: .blank)
        let data = try XCTUnwrap(PageExporter.pngData(
            page: page,
            drawing: inkDrawing(),
            elements: [],
            imageURL: { _ in nil },
            width: 600
        ))
        let image = try XCTUnwrap(UIImage(data: data))

        // PNG 没有 scale 元数据，解码后 size 为像素尺寸：600pt × 2x = 1200px。
        XCTAssertEqual(image.size.width, 1200, accuracy: 1)
        XCTAssertGreaterThan(darkPixelCount(in: image), 0, "导出的图片应包含笔迹")
    }

    func testPDFExportHasOnePagePerNotebookPage() throws {
        let first = Page(template: .blank)
        let second = Page(template: .grid)
        let data = PageExporter.pdfData(
            pages: [
                (page: first, drawing: inkDrawing(), elements: []),
                (page: second, drawing: PKDrawing(), elements: [])
            ],
            imageURL: { _ in nil },
            width: 600
        )

        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let document = try XCTUnwrap(CGPDFDocument(provider))
        XCTAssertEqual(document.numberOfPages, 2)
    }

    func testPDFSinglePageExport() throws {
        let page = Page(template: .lined)
        let data = PageExporter.pdfData(
            pages: [(page: page, drawing: inkDrawing(), elements: [])],
            imageURL: { _ in nil },
            width: 600
        )
        let document = try XCTUnwrap(CGPDFDocument(try XCTUnwrap(CGDataProvider(data: data as CFData))))
        XCTAssertEqual(document.numberOfPages, 1)
    }
}
